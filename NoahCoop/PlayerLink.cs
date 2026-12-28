using System;
using System.Collections.Generic;
using Game;
using GR;
using HarmonyLib;
using UnityEngine;

namespace NoahCoop
{
    // v0.5.1-b step 09 (D5, D7), a player's game: the player moves their own Noah natively, so there is no input delay, and
    // tells the server where it is. The server passes that on to the other player's game, which shows it (ServerPlayers).
    //   game -> server   N S 1 13 + attachment + counter (4) + player number + 0 + orientation (2) + x, y + way + animation
    //                    + its time + the sender's clock in ms + the room (RoomAddress)       a movement command
    //   server -> game   N S 1 14, the same for the other player, with the receiver's attachment, the server's own counter
    //                    and, after the player number, a mark that changes whenever that player's game connects anew
    //                    N S 1 15 + attachment + x, y + the room                              where the server's world is
    // What the other player looks like goes beside it (PlayerLook, N S 1 16 and 17).
    // Both kinds of movement are sent unreliably: a lost one is replaced by the next, and a late one is dropped.
    // The other Noah is shown a little in the past, between two positions it really had, so uneven arrival does not show.
    internal static class PlayerLink
    {
        internal const int Size = 44 + RoomAddress.Size, WorldSize = 20 + RoomAddress.Size;
        const float Lifetime = 2;

        struct Pose { internal float Sent, Time; internal Vector2 At; internal int Way, Effects, Animation; internal ushort Orientation; internal RoomAddress Room; }
        static readonly List<Pose> poses = new();   // the other player's, oldest first
        static readonly byte[] outgoing = new byte[Size];
        internal static RoomAddress Here => here;
        // The other player's name is shown while its Noah is.
        internal static BattleCharaData Shown => Active && visible && SecondPlayer.Active ? SecondPlayer.P2Chara : null;
        internal static int Other => other;
        static uint sent, received;
        static ulong link;   // the attachment that "received" counts for: the server's counter goes on whoever moves
        static int other, life;
        static float nextSend, heardAt, offset, delay, nextSpawn, nextBody, retry, worldAt;
        static RoomAddress world, here;
        static Vector2 worldPos;
        static bool haveHere, visible;
        static int followedSeed;
        static float nextEnd;

        internal static bool Active => !ServerMode.Active && !SteamLobby.PlayingOnline && RouteLink.Admission == JoinCode.Admitted && RouteLink.Slot != 0;
        // In the run's room together with the server: only the server's world moves on from there.
        internal static bool InServerRoom => Active && worldAt > 0 && haveHere && world.Dungeon.IsValid() && here.SameRoom(world);

        // This game's own copy of the server's run (step 12).
        internal static bool InRunCopy(StageManager stage) => followedSeed != 0 && stage.GetDungeonId().IsValid() && stage.GetDungeonSeed() == followedSeed;

        internal static void Reset()
        {
            NoahPictures.Clear();
            if (visible || SecondPlayer.Active || SecondPlayer.Hidden) SecondPlayer.Despawn("the co-op world is gone");
            poses.Clear(); visible = haveHere = false; PlayerLook.Reset(); clips.Clear(); playing.Clear();
            other = 0; heardAt = worldAt = nextSpawn = retry = 0;
        }

        // S52: the server says the other player no longer takes part (link lost, left or waiting). Hide at once; do not wait for movement to time out.
        internal static void Exclude(int slot)
        {
            if (other != slot && !visible && !SecondPlayer.Active) return;
            poses.Clear(); heardAt = 0;
            PlayerLook.ClearEffects(); NoahPictures.Clear();
            if (visible || SecondPlayer.Active)
            {
                Plugin.L.LogInfo($"[players] P{slot} is excluded: no longer taking part");
                SecondPlayer.Hide("no longer taking part");
            }
            visible = false;
        }

        internal static bool Fresh(float now) => poses.Count > 0 && now - heardAt < Lifetime;
        // How much longer than the quickest movement something the other player sent at this time of its clock has taken.
        internal static float Late(float sent) => poses.Count > 0 ? Time.realtimeSinceStartup - sent - offset : 0;

        // From RouteLink: already known to come from the server and to name this attachment.
        internal static void Receive(byte[] b, int size)
        {
            float now = Time.realtimeSinceStartup;
            if (b[3] == 15 && size == WorldSize)
            {
                worldPos = new Vector2(BitConverter.ToSingle(b, 12), BitConverter.ToSingle(b, 16));
                world = RoomAddress.Read(b.AsSpan(20)); worldAt = now;
                return;
            }
            ulong to = BitConverter.ToUInt64(b, 4);
            // What it looks like counts only beside its movement, over the same connection of both players, and in this player's room.
            if (b[3] == 17)
            {
                if (Active && size >= PlayerLook.Head && to == link && b[16] == other && RouteLink.TakesPart(other) && b[17] == life && Fresh(now) &&
                    haveHere && here.Map.IsValid() && RoomAddress.Read(b.AsSpan(24)).SameRoom(here))
                    PlayerLook.Receive(b, size);
                return;
            }
            // What happened to the other player's Noah (v0.5.2-b step 07), to be shown.
            if (b[3] == 30)
            {
                if (Active && size == Hurts.Size && to == link && b[16] == other && RouteLink.TakesPart(other)) HurtShow.Receive(b, to, here);
                return;
            }
            if (b[3] != 14 || size != Size || !Active || b[16] == RouteLink.Slot || !RouteLink.TakesPart(b[16])) return;
            uint seq = BitConverter.ToUInt32(b, 12);
            if (to == link && unchecked((int)(seq - received)) <= 0) return;   // late, also when it is from before the other player came back
            if (to != link || b[16] != other || b[17] != life) { link = to; other = b[16]; life = b[17]; poses.Clear(); PlayerLook.Forget(); }
            received = seq;
            var p = new Pose
            {
                Orientation = BitConverter.ToUInt16(b, 18), At = new Vector2(BitConverter.ToSingle(b, 20), BitConverter.ToSingle(b, 24)),
                Way = (sbyte)b[28], Effects = (int)(BitConverter.ToUInt32(b, 28) >> 8), Animation = BitConverter.ToInt32(b, 32), Time = BitConverter.ToSingle(b, 36), Sent = BitConverter.ToUInt32(b, 40) / 1000f, Room = RoomAddress.Read(b.AsSpan(44)),
            };
            if (poses.Count > 0 && !p.Room.SameRoom(poses[^1].Room)) poses.Clear();
            // offset is the shortest way a packet has taken (plus the two clocks' difference); lateness is what this one took beyond it.
            float late = now - p.Sent - offset;
            if (poses.Count == 0 || late < 0 || late > 5) { offset = now - p.Sent; late = 0; if (poses.Count == 0) delay = .1f; }
            else offset += .001f * (now - heardAt);   // two clocks never run quite alike
            delay = Mathf.Clamp(Mathf.Max(late + .05f, delay - .02f * (now - heardAt)), .07f, .6f);
            heardAt = now;
            poses.Add(p);
            if (poses.Count > 64) poses.RemoveAt(0);
        }

        // Every frame. False while this game is not in a co-op world on a server.
        internal static bool Tick()
        {
            if (!Active) { if (visible || worldAt > 0 || poses.Count > 0) Reset(); Free(); return false; }
            float now = Time.realtimeSinceStartup;
            if (now < retry) return true;
            try { Update(now); }
            catch (Exception e) { retry = now + 2; Plugin.L.LogWarning("[players] " + e.Message); }
            return true;
        }

        // Out of the co-op world and back in this player's own town: a run started from here on is the player's own again, also
        // one with the same seed, so it spawns its own enemies and is saved as ever. Only when the game is plainly in town:
        // on the way into the run this mod asked for, it is still to be kept out of the save.
        static void Free()
        {
            if (followedSeed == 0) return;
            try
            {
                var gm = ProbeBehaviour.Manager;
                if (gm == null || gm.WasCollected || !gm.IsGameStarted() || gm.IsLoading() || gm.mState.state != GameStateType.Main ||
                    !gm.IsFreePlay() || gm.GetStateTarget().IsReserve() || gm.GetStageMng() is not { } stage || stage.GetDungeonId().IsValid()) return;
                followedSeed = 0;
                Plugin.L.LogInfo("[players] back in this player's own town, outside the co-op world");
            }
            catch (Exception e) { Plugin.L.LogWarning("[players] " + e.Message); }
        }

        static void Update(float now)
        {
            var gm = ProbeBehaviour.Manager;
            var me = gm == null || gm.WasCollected || !gm.IsGameStarted() ? null : gm.GetPlayerCtrl()?.Character;
            // What a summon stone or a pickup loads while its room stays is no reason to vanish from the other game.
            bool playing = me?.Character != null && gm.GetStageMng() != null && (!gm.IsLoading() || haveHere && gm.mState.state is (GameStateType.Main or GameStateType.Get));
            haveHere = playing;
            if (playing)
            {
                var next = RoomAddress.Get(gm.GetStageMng());
                if (here.Map.IsValid() && next.Map.IsValid() && !next.SameRoom(here)) { PlayerLook.ClearEffects(); NoahPictures.Clear(); }
                here = next;
                if (now >= nextSend && !RouteLink.Cut) { nextSend = now + 1 / 30f; Send(gm, me, now); PlayerLook.Send(gm, me, here, now); }
                ServerEncounters.Repeat(now);
                Follow(gm, now);
            }
            bool together = playing && here.Map.IsValid() && RouteLink.TakesPart(other) && Fresh(now) && here.SameRoom(poses[^1].Room) && !gm.IsFadeMoving() &&
                            gm.mState.state is not (GameStateType.EnterDungeon or GameStateType.EndDungeon or GameStateType.EnterStage or GameStateType.NextStage or GameStateType.MapJump or GameStateType.ReturnTitle or GameStateType.LoadResult);
            if (!together)
            {
                if (visible) { Plugin.L.LogInfo($"[players] P{other} is not shown: {(!playing ? "this game is loading" : !RouteLink.TakesPart(other) ? "no longer taking part" : !Fresh(now) ? "nothing heard for 2 s" : "in another room")}"); PlayerLook.ClearEffects(); NoahPictures.Clear(); SecondPlayer.Hide("not in this room"); }
                visible = false;
                return;
            }
            if (!SecondPlayer.Active)
            {
                if (now < nextSpawn || !gm.IsFreePlay()) return;
                if (PlayerLook.Chara(now) is not { } chara) return;   // its skin is not known or not loaded yet
                nextSpawn = now + 2;
                SecondPlayer.Spawn(BattleCharaData.CharaType.Ally, chara);
                nextBody = 0; visible = false;   // also after this player changed skin, which takes the other one away
                if (!SecondPlayer.Active) return;
            }
            else if (PlayerLook.Chara(now) == null || !SecondPlayer.Active) { visible = false; return; }   // it changed its skin
            if (!visible)
            {
                Plugin.L.LogInfo($"[players] P{other} is shown in {here.Map}");
                // Zipper's halo follows its actor on its own. The game makes one only for the character this player controls.
                if (SecondPlayer.P2Chara is { } c && c.Parameter != null && c.GetRing() == null) c.CreateRing(c.Parameter.CharaId);
            }
            visible = true;
            PlayerLook.Update(SecondPlayer.P2Chara, now);
            if (now < nextBody) return;
            nextBody = now + .5f;
            // It only shows where the other player is. Collisions, hits and pickups belong to that player's own game.
            NoBody(SecondPlayer.P2Chara);
        }
        internal static void NoBody(BattleCharaData chara)
        {
            foreach (var c in chara.GetComponentsInChildren<Collider2D>(true)) if (c.enabled) c.enabled = false;
            foreach (var r in chara.GetComponentsInChildren<Rigidbody2D>(true)) if (r.simulated) r.simulated = false;
        }
        internal static ushort Orientation(BattleCharaData c)
        {
            var tr = c.transform;
            return (ushort)((Mathf.RoundToInt(tr.eulerAngles.y * (8192f / 360f)) & 8191) | (tr.localScale.x < 0 ? 0x2000 : 0) | (c.Character?.AnimState?.mMirrorEnabled == true ? 0x4000 : 0));
        }

        static void Send(GameManager gm, BattleCharaData me, float now)
        {
            var tr = me.transform; var b = outgoing;
            RouteLink.Sign(b, 13);
            var state = me.Character.AnimState; string clip = state?.mCurrentAnimData?.AnimData?.AnimName;
            BitConverter.GetBytes(++sent).CopyTo(b, 12);
            b[16] = (byte)RouteLink.Slot; b[17] = 0;
            BitConverter.GetBytes(Orientation(me)).CopyTo(b, 18);
            BitConverter.GetBytes(tr.position.x).CopyTo(b, 20); BitConverter.GetBytes(tr.position.y).CopyTo(b, 24);
            // The facing in the low byte; above it, which of its blinking and status pictures this game shows on its Noah.
            BitConverter.GetBytes(((int)me.Character.GetCharaWay() & 255) | NoahPictures.Own(me) << 8).CopyTo(b, 28);
            BitConverter.GetBytes(string.IsNullOrEmpty(clip) ? 0 : Animator.StringToHash(clip)).CopyTo(b, 32);
            BitConverter.GetBytes(state?.mCurrentAnimData?.ElapsedTime ?? 0f).CopyTo(b, 36);
            BitConverter.GetBytes((uint)(now * 1000)).CopyTo(b, 40);
            here.Write(b.AsSpan(44));
            RouteLink.Post(b, false);
        }

        // ---- Into the run and back (D5) ----
        // The run's room is the server's. A player in town, or in a run this game entered for the server, goes where the server is.
        // A run the player began alone is left alone.
        static void Follow(GameManager gm, float now)
        {
            if (worldAt == 0 || now - worldAt > 5 || (here.Dungeon.IsValid() && here.Seed != followedSeed)) return;
            // Never out of a menu, a scene or the results screen: the player finishes those first.
            if (gm.mState.state != GameStateType.Main || !gm.IsFreePlay() || gm.GetStateTarget().IsReserve()) return;
            bool worldInRun = world.Dungeon.IsValid();
            if (!worldInRun && !here.Dungeon.IsValid()) followedSeed = 0;
            if (here.Dungeon.IsValid() && (worldInRun ? world.Seed != here.Seed : !RouteLink.InRun))
            {
                // That run is over: this game's copy of it ends the game's own way, with its results screen.
                if (now < nextEnd) return;
                nextEnd = now + 10;
                Plugin.L.LogInfo("[players] the co-op run is over; leaving this game's copy of it");
                GameUtility.ReserveEndDungeon(EndDungeonType.Giveup);
                return;
            }
            if (!worldInRun || here.SameRoom(world)) return;
            followedSeed = world.Seed;
            var at = Fresh(now) && poses[^1].Room.SameRoom(world) ? poses[^1].At - new Vector2(1.5f, 0) : worldPos;   // Follow places it 1.5 to the right
            GuestEntry.Follow(gm, here, world, at, true);
        }

        // The run is the server's, so this game's copy of it stays out of the player's own save: the game would save it on
        // entering, and a player who closed the game would come back into that run alone. The save keeps the town the player
        // left; once the run has ended the game saves as ever, with what the player brings home (D3).
        static float saidSave;
        [HarmonyPrefix, HarmonyPatch(typeof(SaveDataManager), nameof(SaveDataManager.SaveGame), new[] { typeof(int), typeof(ulong) })]
        static bool BeforeSave(ref bool __result)
        {
            if (ServerMode.Active || followedSeed == 0) return true;
            // As long as the game cannot be read, this counts as the run: a save left out is made up for by the next one,
            // the run in the player's own save is not. The game has a room whenever it saves by itself.
            bool run = true, known = false;
            try
            {
                var gm = ProbeBehaviour.Manager; var stage = gm == null || gm.WasCollected ? null : gm.GetStageMng();
                if (stage != null)
                {
                    run = stage.GetDungeonId().IsValid() && stage.GetDungeonSeed() == followedSeed && gm.mState.state != GameStateType.EndDungeon;
                    known = true;
                }
            }
            catch (Exception e) { Plugin.L.LogWarning("[players] save check: " + e.Message); }
            if (!run) return true;
            __result = false;
            if (Time.realtimeSinceStartup - saidSave > 5)
            {
                saidSave = Time.realtimeSinceStartup;
                if (known) Plugin.L.LogInfo("[players] the co-op run is not written to this player's own save");
                else SteamLobby.Report("Your own game could not be saved just now. It is saved at the next chance.");
            }
            return false;
        }

        // ---- Showing the other Noah, after the game has moved everything ----
        static readonly Dictionary<IntPtr, Dictionary<int, string>> clips = new();
        static float nextRead;
        static readonly Dictionary<IntPtr, float> playing = new();   // how far each actor's animation was
        internal static void Render()
        {
            float now = Time.realtimeSinceStartup;
            if (haveHere) RemoteEffects.Capture();   // after the animations of this frame, before it is drawn
            if (!visible || !SecondPlayer.Active || poses.Count == 0 || now < retry) return;
            try
            {
                var chara = SecondPlayer.P2Chara;
                float t = now - offset - delay;
                while (poses.Count > 2 && poses[1].Sent <= t) poses.RemoveAt(0);
                Pose a = poses[0], b = poses.Count > 1 ? poses[1] : a;
                var at = a.At;
                if (t >= b.Sent) { a = b; at = b.At; }
                else if (t > a.Sent && (b.At - a.At).sqrMagnitude < 16) at = Vector2.Lerp(a.At, b.At, (t - a.Sent) / (b.Sent - a.Sent));   // further apart: it was moved, not walking
                Show(chara, at, a.Way, a.Orientation, a.Animation, a.Time);
                NoahPictures.Show(chara, a.Effects);
                PlayerLook.Render(chara, t);
            }
            catch (Exception e) { retry = now + 2; Plugin.L.LogWarning("[players] showing the other player: " + e.Message); }
        }

        internal static void Show(BattleCharaData chara, Vector2 at, int way, ushort orientation, int animation, float time)
        {
            Animate(chara, orientation, animation, time);
            chara.Character.SetPosition(at);
            if (way == (int)ActionWay.Right || way == (int)ActionWay.Left) chara.Character.SetWay((ActionWay)way);
            var tr = chara.transform; var scale = tr.localScale;
            scale.x = Mathf.Abs(scale.x) * ((orientation & 0x2000) != 0 ? -1 : 1);
            tr.localScale = scale;
            tr.rotation = Quaternion.Euler(0, (orientation & 8191) * (360f / 8192f), 0);
        }

        // The game's own animation state plays the clip, as in the two-game prototype (OnlinePlayers.Render).
        static void Animate(BattleCharaData chara, ushort orientation, int animation, float time)
        {
            var state = chara.Character.AnimState;
            if (state?.mAnimData == null) return;
            // An actor just made may still be loading its animations, so an unknown one is looked for again.
            float now = Time.realtimeSinceStartup;
            bool read = !clips.TryGetValue(chara.Pointer, out var names);
            if (!read && (!names.TryGetValue(animation, out var known) || !state.mAnimData.ContainsKey(known)) && now >= nextRead) { read = true; nextRead = now + .1f; }
            if (read)
            {
                if (clips.Count > 32) { clips.Clear(); playing.Clear(); }
                clips[chara.Pointer] = names = new Dictionary<int, string>();
                foreach (var kv in state.mAnimData)
                    if (kv.Value?.AnimClip != null)
                    {
                        names[Animator.StringToHash(kv.Key)] = kv.Key;
                        if (!string.IsNullOrEmpty(kv.Value.AnimName)) names[Animator.StringToHash(kv.Value.AnimName)] = kv.Key;
                    }
            }
            if (!names.TryGetValue(animation, out var key)) return;
            bool mirror = (orientation & 0x4000) != 0;
            if (state.mMirrorEnabled != mirror) state.SetMirrorEnable(mirror);
            // The same attack twice in a row is the same animation begun again.
            bool again = playing.TryGetValue(chara.Pointer, out float before) && time < before - .05f && !state.IsLoopAnimation();
            playing[chara.Pointer] = time;
            if (again || !state.CheckPlayAnimation(key)) state.PlayAnim(key, 0f, default);
        }
    }
}
