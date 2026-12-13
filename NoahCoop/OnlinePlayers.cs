using System;
using System.Buffers.Binary;
using Game;
using UnityEngine;

namespace NoahCoop
{
    // Each peer simulates its native player. Only the remote representation is driven by snapshots.
    internal static class OnlinePlayers
    {
        const int Bytes = 40 + RoomAddress.Size;
        static RoomAddress localAddress, remoteAddress;
        static readonly byte[] outgoing = new byte[Bytes], incoming = new byte[Bytes];
        static uint sent, received, remoteRoom, localRoom;
        static float nextSend, lastSeen, nextSpawn, nextRoomCheck, retry;
        static bool aligned, visible;
        static IntPtr lastLocal;
        static Vector2 target;
        static int facing, animation;
        static float phase;
        static ushort orientation;
        internal static uint EffectRoom => visible && aligned && havePose ? localRoom : 0;
        internal static bool SameEffectRoom(uint room) => room != 0 && EffectRoom == room && remoteRoom == room
            && localAddress.SameRoom(remoteAddress);
        static bool nativeClip, nativeTarget;
        static float recheckAt;
        static Vector2 displayPosition;
        static readonly System.Collections.Generic.Dictionary<int, AnimationClip> clips = new();
        static readonly System.Collections.Generic.Dictionary<int, string> clipNames = new();
        static AnimationClip playingClip;
        static int playingKey;
        static float clipTime;
        static Animator localAnimator, remoteAnimator;
        static bool havePose, remoteReady;
        static string message,previousClip;

        static void Status(string value)
        {
            if (message == value) return;
            message = value;
            SteamLobby.Report(value);
        }

        internal static void Reset()
        {
            PartyHud.Reset();
            HitOwnership.Reset();
            DamageRelay.Reset();
            PartySync.Reset();
            ChestSync.Reset();
            Companion.EndSession();
            GuestEntry.Reset();
            if (visible || SecondPlayer.Hidden) SecondPlayer.Despawn("peer left");
            visible = aligned = havePose = false;
            localAnimator = remoteAnimator = null; clips.Clear(); playingClip = null;
            lastLocal = IntPtr.Zero;
            remoteRoom = localRoom = received = sent = 0;
            nextRoomCheck = nextSpawn = retry = nextSend = 0;
            message = null;
        }

        static uint Room(GameManager gm)
        {
            var stage = gm.GetStageMng();
            if (stage == null) return 0;
            localAddress = RoomAddress.Get(stage);
            string name = stage.GetStageId().ToString() + "/" + stage.GetCurrentMapId().ToString();
            uint hash = 2166136261;
            foreach (char c in name) hash = unchecked((hash ^ c) * 16777619);
            return hash == 0 ? 1u : hash;
        }

        internal static void Tick()
        {
            float now = Time.realtimeSinceStartup;
            if (now < retry) return;
            try { UpdatePlayers(now); }
            catch (Exception ex)
            {
                retry = now + 2;
                Plugin.L.LogWarning("[online] Movement update: " + ex.Message);
            }
        }

        internal static void Render()
        {
            if (TestPeer.Active || !visible || !SecondPlayer.Active || Time.realtimeSinceStartup < retry) return;
            try
            {
                var other = SecondPlayer.P2Chara;
                float dt = Time.unscaledDeltaTime;
                displayPosition = (target - displayPosition).sqrMagnitude > 64f ? target :
                    Vector2.Lerp(displayPosition, target, 1f - Mathf.Exp(-18f * dt));
                if (nativeClip && clips.TryGetValue(animation, out var clip) && clip.length > 0f)
                {
                    if (playingClip != clip || playingKey != animation)
                    {
                        playingClip = clip;
                        playingKey = animation;
                        clipTime = Mathf.Max(0, phase);
                    }
                    else clipTime = Mathf.Max(0,phase) + Mathf.Min(.1f,Time.realtimeSinceStartup-lastSeen)*Time.timeScale;
                    var state = other.Character.AnimState;
                    // The game mirrors a Noah that faces left inside its animation graph (a mirror job).
                    // Sampling the clip straight onto the bones here, after the graph ran, threw that
                    // away: a left-facing partner showed the unmirrored pose and looked turned away.
                    // So when the game's own animation state can play the clip, let it; sample only
                    // as a fallback.
                    bool byGraph = false;
                    if ((orientation & 0x8000) != 0 && state != null && clipNames.TryGetValue(animation, out var key))
                    {
                        bool mirror = (orientation & 0x4000) != 0;
                        if (state.mMirrorEnabled != mirror) state.SetMirrorEnable(mirror);
                        byGraph = state.CheckPlayAnimation(key) || state.PlayAnim(key, 0f, default);
                    }
                    if (!byGraph)
                        clip.SampleAnimation(other.gameObject, clip.isLooping ? Mathf.Repeat(clipTime, clip.length) : Mathf.Min(clipTime, clip.length));
                }
                else if (!nativeClip && animation != 0 && remoteAnimator != null && remoteAnimator.HasState(0, animation))
                {
                    if (remoteAnimator.GetCurrentAnimatorStateInfo(0).fullPathHash != animation)
                        remoteAnimator.Play(animation, 0, phase);
                }
                other.Character.SetPosition(displayPosition);
                if (facing == (int)ActionWay.Right || facing == (int)ActionWay.Left)
                    other.Character.SetWay((ActionWay)facing);
                if ((orientation & 0x8000) != 0)
                {
                    var tr = other.transform;
                    var scale = tr.localScale;
                    scale.x = Mathf.Abs(scale.x) * ((orientation & 0x2000) != 0 ? -1 : 1);
                    tr.localScale = scale;
                    tr.rotation = Quaternion.Euler(0f, (orientation & 8191) * (360f / 8192f), 0f);
                }
            }
            catch (Exception ex)
            {
                retry = Time.realtimeSinceStartup + 2;
                Plugin.L.LogWarning("[online] Remote rendering: " + ex.Message);
            }
        }
        static void UpdatePlayers(float now)
        {
            var gm = SecondPlayer.Gm;
            var controller = gm == null ? null : gm.GetPlayerCtrl();
            var local = controller?.Character;
            var ptr = local == null ? IntPtr.Zero : local.Pointer;
            if (ptr != lastLocal)
            {
                lastLocal = ptr;
                aligned = false;
                nextRoomCheck = 0;
                localAnimator = local == null ? null : local.GetComponent<Animator>();
            }
            if (local == null) localRoom = 0;
            else if (now >= nextRoomCheck)
            {
                uint room = Room(gm);
                if (room != localRoom) aligned = false;
                localRoom = room;
                nextRoomCheck = now + .08f;
            }
            for (int i = 0; i < 64 && SteamLobby.ReadPose(incoming, out uint size, out ulong sender); i++)
            {
                if (size != Bytes || !SteamLobby.IsPeer(sender)) continue;
                var p = incoming.AsSpan();
                if (BinaryPrimitives.ReadUInt64LittleEndian(p) != SteamLobby.LobbyId) continue;
                uint seq = BinaryPrimitives.ReadUInt32LittleEndian(p[8..]);
                if (havePose && unchecked((int)(seq - received)) <= 0) continue;
                var pos = new Vector2(BinaryPrimitives.ReadSingleLittleEndian(p[16..]), BinaryPrimitives.ReadSingleLittleEndian(p[20..]));
                float t = BinaryPrimitives.ReadSingleLittleEndian(p[32..]);
                if (!float.IsFinite(pos.x) || !float.IsFinite(pos.y) || !float.IsFinite(t)) continue;
                uint room = BinaryPrimitives.ReadUInt32LittleEndian(p[12..]);
                if (room != remoteRoom || now - lastSeen >= 2f) aligned = false;
                remoteAddress = RoomAddress.Read(p[40..]);
                remoteRoom = room; remoteReady = p[36] == 1;
                received = seq; havePose = true; lastSeen = now;
                target = pos;
                facing = BinaryPrimitives.ReadInt32LittleEndian(p[24..]);
                animation = BinaryPrimitives.ReadInt32LittleEndian(p[28..]);
                orientation = BinaryPrimitives.ReadUInt16LittleEndian(p[38..]);
                phase = t; nativeClip = p[37] == 1;
                nativeTarget = p[37] == 2;
            }

            bool fresh = havePose && now - lastSeen < 2f;
            bool together = localRoom != 0 && fresh && remoteRoom == localRoom && localAddress.SameRoom(remoteAddress) && (!SteamLobby.Hosting || remoteReady);
            if (together && !aligned && !SteamLobby.Hosting && GuestEntry.InTransition(gm)) together = false;
            bool following = !SteamLobby.Hosting && fresh && remoteRoom != 0;
            string entry = following ? GuestEntry.Follow(gm, localAddress, remoteAddress, target, localRoom != 0) : null;
            // Pickup cut-ins temporarily set the player's cutscene flag. They
            // must not tear down an already aligned companion and her party.
            bool pauseCompanion = false;
            if (TestPeer.Active && together && GuestEntry.InTransition(gm))
            {
                // IsLoading also covers the pickup's icon / model requests.
                // Room identity, controller replacement and stage states are
                // the boundaries for actor lifetime, not transient asset loads.
                pauseCompanion = visible && aligned && SecondPlayer.Active &&
                    gm.mState.state is not (GameStateType.EnterDungeon or GameStateType.EndDungeon
                    or GameStateType.EnterStage or GameStateType.NextStage or GameStateType.MapJump
                    or GameStateType.ReturnTitle or GameStateType.LoadResult or GameStateType.Movie
                    or GameStateType.Event or GameStateType.Dead);
                if (!pauseCompanion) together = false;
            }
            if (!together)
            {
                Companion.Reset();
                // v0.5.2: keep the remote Noah (hidden) through room changes and loads while the
                // partner is connected and this side is in the hub or a run. Despawn otherwise.
                var phase = SessionSync.LocalPhase;
                bool keep = fresh && phase is SessionSync.Phase.Hub or SessionSync.Phase.EnteringRun or SessionSync.Phase.InRun;
                string why = $"waiting for matching room, state={gm?.mState?.state}, phase={phase}, aligned={aligned}, ready={remoteReady}, fresh={fresh}";
                if (visible) { if (keep) SecondPlayer.Hide(why); else SecondPlayer.Despawn(why); }
                else if (SecondPlayer.Hidden && !keep) SecondPlayer.Despawn(why);
                visible = aligned = false;
                if (following) { if (entry != null) Status(entry); }
                else Status(localRoom == 0 ? "Connected. Enter a playable area." :
                    !fresh || remoteRoom == 0 || (remoteRoom == localRoom && !remoteReady) ? "Connected. Waiting for the other Noah." : "Connected. Enter the same room to play together.");
            }
            else
            {
                if (!aligned && !SteamLobby.Hosting)
                {
                    var to = new Vector3(target.x + 1.5f, target.y, local.transform.position.z);
                    Plugin.L.LogInfo($"[online] Placing the guest next to the host: {local.transform.position} -> {to}");
                    controller.Warp(to, true);
                    recheckAt = now + 1f;
                }
                else if (recheckAt != 0 && now >= recheckAt && !SteamLobby.Hosting)
                {
                    // The room load can move the guest after the placement (it was found behind a
                    // locked door at the far entrance). Check once, a second later, and place again.
                    recheckAt = 0;
                    var at = local.transform.position;
                    if (Mathf.Abs(at.x - target.x) > 5f || Mathf.Abs(at.y - target.y) > 5f)
                    {
                        var to = new Vector3(target.x + 1.5f, target.y, at.z);
                        Plugin.L.LogWarning($"[online] Guest ended up away from the host after the room change ({at}); placing it again at {to}");
                        controller.Warp(to, true);
                    }
                }
                aligned = true;
                if (!SecondPlayer.Active && now >= nextSpawn)
                {
                    nextSpawn = now + 2f;
                    SecondPlayer.Spawn(BattleCharaData.CharaType.Ally);
                    remoteAnimator = null;
                }
                if (SecondPlayer.Active)
                {
                    var other = SecondPlayer.P2Chara;
                    if (TestPeer.Active)
                    {
                        if (pauseCompanion) Companion.Reset();
                        else Companion.Tick(local, nativeTarget ? target : (Vector2)local.transform.position);
                    }
                    else if (!visible || remoteAnimator == null)
                    {
                        remoteAnimator = other.GetComponent<Animator>();
                        clips.Clear(); clipNames.Clear();
                        var available = other.Character.AnimState?.mAnimData;
                        if (available != null)
                            foreach (var kv in available)
                                if (kv.Value?.AnimClip != null)
                                {
                                    clipNames[Animator.StringToHash(kv.Key)] = kv.Key;
                                    clips[Animator.StringToHash(kv.Key)] = kv.Value.AnimClip;
                                    if (!string.IsNullOrEmpty(kv.Value.AnimName))
                                        {
                                            int hash = Animator.StringToHash(kv.Value.AnimName);
                                            clips[hash] = kv.Value.AnimClip;
                                            clipNames[hash] = kv.Key;
                                        }
                                }
                        playingClip = null;
                        displayPosition = target;
                    }
                    visible = true;
                    Status(TestPeer.Active ? "P2 companion connected." : SteamLobby.Hosting ? "Connected. Your friend is P2." : "Connected. You are P2.");
                }
            }
            if (visible && SecondPlayer.Active) PartyHud.Update(local, SecondPlayer.P2Chara, localRoom, now);
            else PartyHud.Hide();
            if (!TestPeer.Active) WorldSync.Tick(gm,now);
            ChestSync.Tick(gm, now);
            BreakSync.Tick(gm, now);
            PartySync.Tick(visible && SecondPlayer.Active ? localRoom : 0, now);
            if (!TestPeer.Active && visible && SecondPlayer.Active)
                CompanionBag.Mirror(PartySync.Remote);
            RemoteEffects.Capture();
            RemoteEffects.Receive();
            DamageRelay.Receive();
            string currentClip=local?.Character?.AnimState?.mCurrentAnimData?.AnimData?.AnimName;
            if (!TestPeer.Active && currentClip!=previousClip && currentClip!=null)
            {
                bool starting = currentClip.Contains("_Atk0") && !currentClip.EndsWith("Lp");
                bool skill = currentClip.Contains("_Skill") && previousClip?.Contains("_Skill")!=true;
                if(starting || skill) RemoteEffects.Attack(starting ? 1 : currentClip.Contains("Skill2") ? 4 : 2);
            }
            if (now < nextSend && currentClip==previousClip) return;
            previousClip=currentClip;
            nextSend = now + 1f / 30f;
            var data = outgoing.AsSpan();
            BinaryPrimitives.WriteUInt64LittleEndian(data, SteamLobby.LobbyId);
            BinaryPrimitives.WriteUInt32LittleEndian(data[8..], ++sent);
            BinaryPrimitives.WriteUInt32LittleEndian(data[12..], localRoom);
            if (localRoom != 0)
            {
                var tr = local.transform;
                var pos = tr.position;
                int yaw = Mathf.RoundToInt(tr.eulerAngles.y * (8192f / 360f)) & 8191;
                ushort visual = (ushort)(0x8000 | yaw | (tr.localScale.x < 0 ? 0x2000 : 0)
                    | (local.Character.AnimState?.mMirrorEnabled == true ? 0x4000 : 0));
                BinaryPrimitives.WriteUInt16LittleEndian(data[38..], visual);
                BinaryPrimitives.WriteSingleLittleEndian(data[16..], pos.x);
                BinaryPrimitives.WriteSingleLittleEndian(data[20..], pos.y);
                BinaryPrimitives.WriteInt32LittleEndian(data[24..], (int)local.Character.GetCharaWay());
                var active = local.Character.AnimState?.mCurrentAnimData;
                string clipName = active?.AnimData?.AnimName;
                data[37] = (byte)(string.IsNullOrEmpty(clipName) ? 0 : 1);
                var anim = localAnimator == null || data[37] != 0 ? default : localAnimator.GetCurrentAnimatorStateInfo(0);
                BinaryPrimitives.WriteInt32LittleEndian(data[28..], data[37] == 1 ? Animator.StringToHash(clipName) : anim.fullPathHash);
                BinaryPrimitives.WriteSingleLittleEndian(data[32..], data[37] == 1 ? active.ElapsedTime : anim.normalizedTime);
            }
            data[36] = (byte)(aligned || SteamLobby.Hosting ? 1 : 0);
            localAddress.Write(data[40..]);
            SteamLobby.SendPose(outgoing);
        }
    }
}





