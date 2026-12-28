using System;
using System.Buffers.Binary;
using System.Collections.Generic;
using Game;
using GR;
using HarmonyLib;
using UnityEngine;

namespace NoahCoop
{
    internal static class RemoteEffects
    {
        // Only identifiers for locally loaded visual prefabs travel over Steam.
        const int Size = 62;
        static readonly byte[] send = new byte[Size], receive = new byte[Size];
        static readonly Dictionary<int, EffectComponent> assets = new();
        static float nextIndex, nextWarning;
        static bool replaying;
        // QA counters, logged every 5 s while effects are flowing
        static int seen, sent, got, made, noAsset, ended; static float nextStats;
        static readonly HashSet<string> nearby = new();
        static readonly HashSet<IntPtr> myAllies = new();
        static void Stats()
        {
            if (Time.realtimeSinceStartup < nextStats) return;
            nextStats = Time.realtimeSinceStartup + 5;
            if (seen + got == 0) return;
            Plugin.L.LogInfo($"[fx] seen {seen}, sent {sent}, received {got}, created {made}, unknown {noAsset}; not owned near me: {string.Join(",", nearby)}");
            seen = sent = got = made = noAsset = 0; nearby.Clear();
        }

        static void Warn(Exception ex)
        {
            if (Time.realtimeSinceStartup < nextWarning) return;
            nextWarning = Time.realtimeSinceStartup + 5;
            Plugin.L.LogWarning("[online] Remote visual effect: " + ex.Message);
        }

        static readonly List<EffectComponent> pending = new();
        [HarmonyPostfix, HarmonyPatch(typeof(EffectComponent), nameof(EffectComponent.OnEnable))]
        static void Enabled(EffectComponent __instance)
        {
            if (shown.Count + loose.Count > 0 && __instance != null) Reused(__instance);
            if (!replaying && !TestPeer.Active && (PlayerLink.Active || SteamLobby.PlayingOnline && OnlinePlayers.EffectRoom != 0) && pending.Count < 64)
                pending.Add(__instance);
        }

        // ---- On a server's world (PlayerLook) ----
        // Which effects are a player's: those the game attached to the own Noah or a Lilliput, and those made right beside
        // the own Noah without an owner (footsteps, the summon stone's light), as in the prototype below.
        // Those that go on until they are ended are told again every second, for a game that shows this player
        // only from now on. The animations of a shown actor would make some of its effects a second time: those are ended.
        static uint number;
        static float nextTold, nextLook;
        static readonly List<(EffectComponent Fx, uint Number, int Actor)> going = new();
        static readonly Dictionary<int, EffectComponent> shown = new();             // the other player's, by number
        // Thrown things are moved by an object of their own, which the other game does not have: it is told where they are.
        sealed class Flight { internal EffectComponent Fx; internal uint Number; internal Vector3 At; internal Quaternion Turn; internal bool Moved; }
        static readonly List<Flight> flying = new();                                // own ones that are fixed to no actor
        static readonly Dictionary<int, EffectComponent> loose = new();             // the other player's of that kind
        static readonly List<(uint, Vector3, Quaternion)> moves = new();
        static readonly List<(Vector3 At, float Until)> landed = new();             // where own thrown things have just ended
        // The burst where one lands is this player's too, however far away that is.
        static bool AtFlight(Vector3 at)
        {
            foreach (var f in flying) if (f.Moved && f.Fx != null && !f.Fx.WasCollected && (f.Fx.transform.position - at).sqrMagnitude < 1) return true;
            foreach (var l in landed) if ((l.At - at).sqrMagnitude < 1) return true;
            return false;
        }
        static float nextMove;
        static void Fly(float now)
        {
            landed.RemoveAll(l => now > l.Until);
            bool tell = now >= nextMove; if (tell) { nextMove = now + 1 / 30f; moves.Clear(); }
            for (int i = flying.Count - 1; i >= 0; i--)
            {
                var f = flying[i]; var fx = f.Fx;
                if (fx == null || fx.WasCollected || !fx.gameObject.activeInHierarchy || fx.bEnd || pending.Exists(p => p != null && p.Pointer == fx.Pointer))
                {
                    flying.RemoveAt(i); if (f.Moved) landed.Add((f.At, now + .2f));
                    continue;
                }
                if (!tell) continue;
                var at = fx.transform.position; var turn = fx.transform.rotation;
                bool moved = (at - f.At).sqrMagnitude > .0001f || f.Moved && Quaternion.Angle(turn, f.Turn) > 1;
                if (!moved) continue;
                if (!f.Moved) moves.Add((f.Number, f.At, f.Turn));
                f.Moved = true; f.At = at; f.Turn = turn; moves.Add((f.Number, at, turn));
            }
            if (tell && moves.Count > 0) PlayerLook.SendFly(moves, now);
        }
        // A beam is a line between two points that its own game sets: the effect's place says nothing about them.
        internal static bool Ends(EffectComponent fx, out Vector3 from, out Vector3 to)
        {
            from = to = default;
            var line = fx != null && !fx.WasCollected && fx.gameObject.activeInHierarchy && fx.IsLine() ? fx.mLine : null;
            if (line == null || line.positionCount < 2) return false;
            from = line.GetPosition(0); to = line.GetPosition(line.positionCount - 1);
            if (!line.useWorldSpace) { from = line.transform.TransformPoint(from); to = line.transform.TransformPoint(to); }
            return true;
        }
        internal static void Stretch(int n, Vector3 from, Vector3 to)
        {
            if (!shown.TryGetValue(n, out var fx) || !Ends(fx, out _, out _)) return;
            var line = fx.mLine;
            if (!line.useWorldSpace) { from = line.transform.InverseTransformPoint(from); to = line.transform.InverseTransformPoint(to); }
            line.SetPosition(0, from); line.SetPosition(line.positionCount - 1, to);
        }
        static float nextLine;
        internal static void Place(int n, Vector2 at, Quaternion turn)
        {
            if (!loose.TryGetValue(n, out var fx)) return;
            if (fx == null || fx.WasCollected || !fx.gameObject.activeInHierarchy) { loose.Remove(n); return; }
            fx.transform.position = new Vector3(at.x, at.y, fx.transform.position.z);
            if (Quaternion.Dot(turn, turn) is > .9f and < 1.1f) fx.transform.rotation = turn;
        }
        // The game uses its effect objects again: one that begins anew is no longer the one that was shown.
        static void Reused(EffectComponent fx)
        {
            foreach (var all in new[] { shown, loose })
                foreach (var (n, old) in all) if (old != null && old.Pointer == fx.Pointer) { all.Remove(n); break; }
        }
        static void CaptureLink()
        {
            if (RouteLink.Cut) return;
            var gm = SecondPlayer.Gm; var me = gm?.GetPlayerCtrl()?.Character; var other = PlayerLink.Shown;
            float now = Time.realtimeSinceStartup;
            for (int i = going.Count - 1; i >= 0; i--)
            {
                var (fx, n, _) = going[i];
                if (fx != null && !fx.WasCollected && fx.gameObject.activeInHierarchy && !fx.bEnd && !pending.Exists(p => p != null && p.Pointer == fx.Pointer)) continue;
                going.RemoveAt(i); PlayerLook.SendEnd(n, now);
            }
            Fly(now);
            if (me?.Character == null) return;
            if (now >= nextLook)   // one that began before this game was in the world, or before its actor was known
            {
                nextLook = now + 3;
                foreach (var fx in UnityEngine.Object.FindObjectsOfType<EffectComponent>())
                    if (fx != null && Loops(fx) && !fx.bEnd && PlayerLook.Own(fx.AttachObject?.Character, me) >= 0 && !going.Exists(g => g.Fx.Pointer == fx.Pointer) && !pending.Exists(p => p != null && p.Pointer == fx.Pointer)) pending.Add(fx);
            }
            if (pending.Count > 0) PlayerLook.ReadOwn(gm, null);   // a Lilliput may have come out since the last movement was sent
            foreach (var fx in pending)
            {
                if (fx == null || fx.WasCollected || !fx.gameObject.activeInHierarchy) continue;
                string name = fx.gameObject.name;
                if (fx.GetComponent<BattleCharaRing>() != null) continue;   // Zipper's halo: the game gives each actor its own
                var body = fx.AttachObject?.Character;
                int actor = PlayerLook.Own(body, me);
                if (actor < 0 && fx.transform.IsChildOf(me.transform)) actor = 0;
                var at = fx.transform.position;
                if (actor < 0)
                {
                    float own = PlayerLook.Nearest(at, me), theirs = other == null ? float.MaxValue : CompanionBag.Nearest(at, other);
                    if (body == null && AtFlight(at)) own = 0;
                    // A large one can begin well away from its actor. Its name tells whose Lilliput makes it.
                    bool by = body == null && other != null && CompanionBag.Makes(name) && (theirs < own || !PlayerLook.Makes(name));
                    if (body != null ? CompanionBag.Owns(body) : by || theirs < 1 && theirs < own) { fx.OnEffectEnd(true); ended++; continue; }
                    if (body != null && PlayerLook.Makes(name)) Plugin.L.LogWarning($"[players] the effect {name} is not told: not known as an own actor");
                    if (body != null || own > 9 || name.IndexOf("Enm", StringComparison.OrdinalIgnoreCase) >= 0 || name.IndexOf("Dead", StringComparison.OrdinalIgnoreCase) >= 0) continue;
                }
                sent++; number++;
                Tell(fx, number, actor, now);
                if (Ends(fx, out var from, out var to)) PlayerLook.SendLine(number, from, to, now);
                // Its end is told too: some last until their own game switches them off, like a beam, and would stay on for ever.
                if (going.Count < 256) going.Add((fx, number, actor));
                if (!(actor >= 0 && fx.IsAttach) && flying.Count < 64) flying.Add(new Flight { Fx = fx, Number = number, At = fx.transform.position, Turn = fx.transform.rotation });
            }
            if (now >= nextLine)
            {
                nextLine = now + 1 / 30f;
                foreach (var (fx, n, _) in going) if (Ends(fx, out var from, out var to)) PlayerLook.SendLine(n, from, to, now);
            }
            if (now < nextTold) return;
            nextTold = now + 1;
            foreach (var (fx, n, actor) in going) if (Loops(fx)) Tell(fx, n, actor, now);
        }
        static bool Loops(EffectComponent fx) => fx.IsLoop() || fx.bLoopEffect;
        static void Tell(EffectComponent fx, uint n, int actor, float now) =>
            PlayerLook.SendEffect(n, Animator.StringToHash(fx.gameObject.name.Replace("(Clone)", "").Trim()), Math.Max(actor, 0), actor >= 0 && fx.IsAttach, fx.transform.lossyScale.x < 0,
                fx.transform.position, fx.transform.rotation, fx.AttachBoneName, Mathf.Abs(fx.transform.lossyScale.y), now);

        static readonly HashSet<int> boneless = new();   // effects whose bone was not found: on the actor itself from the start
        internal static void Show(int n, int prefab, BattleCharaData actor, bool attached, bool inverted, Vector3 at, Quaternion q, IntKey128 bone, float size)
        {
            try
            {
                if (shown.TryGetValue(n, out var there)) { if (there != null && !there.WasCollected && there.gameObject.activeInHierarchy) return; shown.Remove(n); }
                got++;
                var asset = Find(prefab);
                if (asset == null) { noAsset++; return; }
                if (!(Quaternion.Dot(q, q) is > .9f and < 1.1f)) q = Quaternion.identity;
                var on = attached ? actor.Character?.GetEffectAttachObject() : null;
                var param = new EffectManager.CreateEffectParam { Position = at, Rotation = q };
                if (bone.ToString() == "0") boneless.Add(prefab);   // the game's own name for no bone at all
                if (on != null) { param.bAttach = true; param.AttachObject = on; param.AttachName = boneless.Contains(prefab) ? new IntKey128("") : bone; }
                replaying = true;
                var fx = GameMain.GetCurrent()?.GetEffectMng()?.CreateEffect(asset, ref param);
                // A bone the game does not find leaves the effect at the room's zero point. Its own game then has it on the actor itself.
                for (int k = 0; k < 2 && fx != null && on != null && fx.transform.position is { x: 0, y: 0 }; k++)
                {
                    fx.OnEffectEnd(true); boneless.Add(prefab);
                    param = new EffectManager.CreateEffectParam { Position = at, Rotation = q, bAttach = true, AttachObject = on };
                    if (k == 0) param.AttachName = new IntKey128("");
                    fx = GameMain.GetCurrent().GetEffectMng().CreateEffect(asset, ref param);
                    Plugin.L.LogDebug($"[players] {asset.gameObject.name}: no bone {bone}, attached to the actor ({k}) at {fx?.transform.position.ToString()}");
                }
                if (fx == null) return;
                made++;
                fx.StopHitCollision();
                if (inverted && on == null) fx.ScaleInvert(true);
                if (Mathf.Abs(fx.transform.lossyScale.y) is > .001f and var have && Mathf.Abs(have - size) > .01f) fx.transform.localScale *= size / have;
                if (on == null)
                {
                    fx.transform.rotation = q;
                    if (loose.Count > 64) foreach (int old in new List<int>(loose.Keys)) if (loose[old] == null || loose[old].WasCollected || !loose[old].gameObject.activeInHierarchy) loose.Remove(old);
                    loose[n] = fx;
                }
                if (shown.Count > 256) EndAll();
                shown[n] = fx;
            }
            catch (Exception e) { Warn(e); }
            finally { replaying = false; }
        }
        internal static void EndOne(int n, bool force = false)
        {
            bool free = loose.Remove(n, out var thrown);
            if (!shown.Remove(n, out var fx) && !free) return;
            fx ??= thrown;
            try { if (fx != null && !fx.WasCollected && (force ? fx.gameObject.activeSelf : fx.gameObject.activeInHierarchy)) fx.OnEffectEnd(force); } catch (Exception e) { Warn(e); }
        }
        internal static void EndAll() { foreach (int n in new List<int>(shown.Keys)) EndOne(n, true); foreach (int n in new List<int>(loose.Keys)) EndOne(n, true); }
        internal static void Capture()
        {
            try
            {
                if (PlayerLink.Active) { CaptureLink(); return; }
                var local = SecondPlayer.Gm?.GetPlayerCtrl()?.Character;
                if (local == null || OnlinePlayers.EffectRoom == 0) return;
                // My Lilliputs: their attack effects (slashes, swings, wind) are attached to them,
                // not to Noah, and must show in the partner's game too.
                myAllies.Clear();
                var allies = SecondPlayer.Gm.mAllyCharaMng?.charaList;
                if (allies != null && !CompanionBag.Controlling)
                    foreach (var entry in allies)
                        if (entry?.Chara?.Character != null) myAllies.Add(entry.Chara.Character.Pointer);
                var partner = SecondPlayer.Active ? SecondPlayer.P2Chara : null;
                foreach (var fx in pending)
                {
                    if (fx == null || fx.WasCollected || !fx.gameObject.activeInHierarchy) continue;
                    var actor = local.transform;
                    string name = fx.gameObject.name.Replace("(Clone)", "").Trim();
                    var offset = fx.transform.position - actor.position;
                    bool owned = fx.transform.IsChildOf(actor) ||
                        (fx.AttachObject != null && fx.AttachObject == local.Character.GetEffectAttachObject());
                    var ownerChara = fx.AttachObject?.Character;
                    if (!owned && ownerChara != null && myAllies.Contains(ownerChara.Pointer)) owned = true;
                    // Effects with no owner made right beside my Noah: the summon stone's glow and
                    // light beam, the summon flash, footsteps. Never enemy effects, never ones on
                    // the partner's copy.
                    if (!owned && ownerChara == null && offset.sqrMagnitude < 9f &&
                        (partner == null || !fx.transform.IsChildOf(partner.transform)) &&
                        name.IndexOf("Enm", StringComparison.OrdinalIgnoreCase) < 0 &&
                        name.IndexOf("Dead", StringComparison.OrdinalIgnoreCase) < 0) owned = true;
                    seen++;
                    if (!owned)
                    {
                        if (offset.sqrMagnitude < 9f && nearby.Count < 14)
                        {
                            string owner = fx.AttachObject?.Character != null ? fx.AttachObject.Character.gameObject.name : "-";
                            string par = fx.transform.parent != null ? fx.transform.parent.name : "-";
                            string combat = fx.mCombatData != null ? "combat" : "";
                            nearby.Add($"{name}[{owner}|{par}|{combat}|att={fx.IsAttach}]");
                        }
                        continue;
                    }
                    sent++;
                    var b = send.AsSpan();
                    BinaryPrimitives.WriteUInt64LittleEndian(b,SteamLobby.LobbyId);
                    BinaryPrimitives.WriteUInt32LittleEndian(b[8..],OnlinePlayers.EffectRoom);
                    BinaryPrimitives.WriteInt32LittleEndian(b[12..],Animator.StringToHash(name));
                    Put(b,16,offset.x); Put(b,20,offset.y); Put(b,24,offset.z);
                    var q=fx.transform.rotation;
                    Put(b,28,q.x); Put(b,32,q.y); Put(b,36,q.z); Put(b,40,q.w);
                    b[44..60].Clear();
                    b[44] = (byte)(fx.transform.lossyScale.x < 0 ? 1 : 0);
                    b[60]=0; b[61]=1;
                    SteamLobby.SendEffect(send);
                }
            }
            catch(Exception ex){Warn(ex);}
            finally { pending.Clear(); if (!PlayerLink.Active) Stats(); }
        }
        static int lastCommand;
        internal static void Attack(int mask)
        {
            if(mask==0 || TestPeer.Active || !OnlinePlayers.SameEffectRoom(OnlinePlayers.EffectRoom))return;
            Array.Clear(send);
            BinaryPrimitives.WriteUInt64LittleEndian(send,SteamLobby.LobbyId);
            BinaryPrimitives.WriteUInt32LittleEndian(send.AsSpan(8),OnlinePlayers.EffectRoom);
            BinaryPrimitives.WriteInt32LittleEndian(send.AsSpan(12),++lastCommand);
            send[60]=(byte)mask;send[61]=2;
            SteamLobby.SendEffect(send);
        }
        static void Put(Span<byte> b, int index, float value) => BinaryPrimitives.WriteSingleLittleEndian(b[index..], value);
        static float Get(ReadOnlySpan<byte> b, int index) => BinaryPrimitives.ReadSingleLittleEndian(b[index..]);

        static EffectComponent Find(int id)
        {
            if (assets.TryGetValue(id, out var asset) && asset != null) return asset;
            if (Time.realtimeSinceStartup < nextIndex) return null;
            nextIndex = Time.realtimeSinceStartup + 2;
            assets.Clear();
            foreach (var fx in Resources.FindObjectsOfTypeAll<EffectComponent>())
                if (fx != null && !fx.gameObject.scene.IsValid())
                    assets[Animator.StringToHash(fx.gameObject.name)] = fx;
            assets.TryGetValue(id, out asset);
            return asset;
        }

        internal static void Pickup(BattleCharaData actor)
        {
            try
            {
                var fx = Find(Animator.StringToHash("Pfb_Ef_GetSmn00"));
                if (fx == null) return;
                var param = new EffectManager.CreateEffectParam {
                    Position = actor.transform.position, Rotation = Quaternion.identity
                };
                GameMain.GetCurrent()?.GetEffectMng()?.CreateEffect(fx, ref param);
            }
            catch(Exception e) { Warn(e); }
        }

        internal static void Receive()
        {
            for (int i = 0; i < 32 && SteamLobby.ReadEffect(receive, out uint size, out ulong sender); i++)
            {
                var b = receive.AsSpan();
                if (TestPeer.Active || size != Size || b[61] is not (1 or 2) || !SteamLobby.IsPeer(sender) ||
                    BinaryPrimitives.ReadUInt64LittleEndian(b) != SteamLobby.LobbyId ||
                    !OnlinePlayers.SameEffectRoom(BinaryPrimitives.ReadUInt32LittleEndian(b[8..])) || !SecondPlayer.Active) continue;
                try
                {
                    if (b[61]==2) { if(b[60] is 1 or 2 or 4) CompanionBag.QueueAttack(b[60]); continue; }
                    var offset = new Vector3(Get(b,16),Get(b,20),Get(b,24));
                    var q = new Quaternion(Get(b,28),Get(b,32),Get(b,36),Get(b,40));
                    if (!(offset.sqrMagnitude < 4096f)) continue;
                    float length = Quaternion.Dot(q,q);
                    if (length == 0f) q = Quaternion.identity;
                    else if (!(length > .98f && length < 1.02f)) continue;
                    got++;
                    var asset = Find(BinaryPrimitives.ReadInt32LittleEndian(b[12..]));
                    if (asset == null) { noAsset++; continue; }
                    var actor = SecondPlayer.P2Chara;
                    bool attach = b[60] == 1;
                    var param = new EffectManager.CreateEffectParam {
                        Position = attach ? offset : actor.transform.position + offset, Rotation = q, bAttach = attach,
                        Transform = attach ? actor.transform : null, AttachObject = attach ? actor.Character.GetEffectAttachObject() : null,
                        AttachName = new IntKey128 { Value0 = BinaryPrimitives.ReadUInt64LittleEndian(b[44..]),
                            Value1 = BinaryPrimitives.ReadUInt64LittleEndian(b[52..]) }
                    };
                    replaying = true;
                    var made1 = GameMain.GetCurrent()?.GetEffectMng()?.CreateEffect(asset, ref param);
                    if (made1 != null)
                    {
                        made++;
                        made1.StopHitCollision();
                        if (!attach && b[44] == 1) made1.ScaleInvert(true);
                    }
                }
                catch (Exception ex) { Warn(ex); }
                finally { replaying = false; }
            }
        }
    }
}

