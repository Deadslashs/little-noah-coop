using System;
using System.Buffers.Binary;
using Game;
using GR;
using UnityEngine;

namespace NoahCoop
{
    // v0.5.1 session state (docs/PERSISTENT-SESSION.md §3, milestone v0.5.1). Logging only:
    // nothing here blocks, reserves or changes the game.
    //
    // The host owns one SessionState { sessionId, epoch, phase, room } and sends it on a
    // reliable channel whenever it changes, plus a once-a-second heartbeat so a late or
    // reconnecting guest always gets it. epoch goes up by one on every phase change, so
    // both sides can ignore packets left over from an older phase.
    //
    // The guest works out its own phase and room the same way, compares them with the
    // host's, and sends a report back. Both sides log, to BepInEx/NoahCoop-phase.log,
    // every session phase change and every change in agreement, with how long a
    // disagreement lasted, so a test can check "both sides agree on phase and room".
    internal static class SessionSync
    {
        internal enum Phase : byte { None, Title, Hub, EnteringRun, InRun, RunEnding, Result, ReturningHub }

        const int Size = 120;
        const byte Version = 1, HostState = 1, GuestReport = 2, GoldGift = 3, GoldClaim = 4, Leave = 5, Show = 6, Break = 7, Rules = 8, Wave = 9;
        static readonly byte[] outgoing = new byte[Size], incoming = new byte[Size];

        // Local phase tracking (both roles).
        static Phase local = Phase.None;
        static bool sawJumpSinceResult;

        // Host-owned session.
        static ulong sessionId;
        static uint epoch;
        static RoomAddress lastSentRoom;
        static Phase lastSentPhase = Phase.None;
        static float nextHeartbeat;
        static Phase guestPhase = Phase.None;

        // Guest view of the host session.
        static ulong hostSession;
        static uint hostEpoch;
        static Phase hostPhase = Phase.None;
        static RoomAddress hostRoom;
        static bool haveHost;
        static bool? agreed;
        static float disagreeSince;
        static float nextReport;

        internal static Phase LocalPhase => local;
        internal static ulong SessionId => SteamLobby.Hosting ? sessionId : hostSession;
        internal static uint Epoch => SteamLobby.Hosting ? epoch : hostEpoch;
        internal static Phase HostPhase => SteamLobby.Hosting ? local : hostPhase;

        internal static void Reset()
        {
            sessionId = 0; epoch = 0; lastSentPhase = Phase.None; guestPhase = Phase.None;
            hostSession = 0; hostEpoch = 0; hostPhase = Phase.None; haveHost = false;
            agreed = null; nextHeartbeat = nextReport = 0;
            GoldShare.Reset();
        }

        // Maps the game's state onto a session phase. Sequence measured by the v0.5.0 probe:
        // town Main -> EnterDungeon -> EnterStage -> MapJump -> Main (InRun) ... -> Dead ->
        // EndDungeon -> Main -> Menu (Results) -> Main -> MapJump -> town Main.
        static Phase Derive(GameManager gm, RoomAddress room)
        {
            if (gm == null || gm.WasCollected) return Phase.Title;
            var state = gm.mState != null ? gm.mState.state : GameStateType.ReturnTitle;
            bool inDungeon = room.Dungeon.IsValid();
            switch (state)
            {
                case GameStateType.ReturnTitle: return Phase.Title;
                case GameStateType.EnterDungeon:
                case GameStateType.EnterStage when local is Phase.Hub or Phase.EnteringRun:
                    return Phase.EnteringRun;
                case GameStateType.Dead:
                case GameStateType.EndDungeon:
                    return Phase.RunEnding;
                case GameStateType.LoadResult:
                    return Phase.Result;
            }
            if (local is Phase.RunEnding or Phase.Result or Phase.ReturningHub && !inDungeon)
            {
                // After a run: the Results menu, then the jump back to town.
                if (state == GameStateType.Menu && local != Phase.ReturningHub) { sawJumpSinceResult = false; return Phase.Result; }
                if (local == Phase.RunEnding && state == GameStateType.Main) return Phase.RunEnding;
                if (state == GameStateType.MapJump) sawJumpSinceResult = true;
                if (sawJumpSinceResult && state == GameStateType.Main && !gm.IsLoading()) return Phase.Hub;
                return Phase.ReturningHub;
            }
            if (local == Phase.EnteringRun && state != GameStateType.Main) return Phase.EnteringRun;
            if (inDungeon) return Phase.InRun;
            return room.Map.IsValid() ? Phase.Hub : local == Phase.None ? Phase.Title : local;
        }

        internal static void Tick()
        {
            try
            {
                // The single-process test peer has no Steam networking; session sync needs a real or dual-QA peer.
                if (!SteamLobby.PlayingOnline || TestPeer.Active) { if (sessionId != 0 || haveHost) Reset(); return; }
                var gm = ProbeBehaviour.Manager;
                var stage = gm != null && !gm.WasCollected ? gm.GetStageMng() : null;
                var room = stage != null ? RoomAddress.Get(stage) : default;
                var phase = Derive(gm, room);
                bool changed = phase != local;
                local = phase;

                if (SteamLobby.Hosting) HostTick(gm, room, changed);
                else GuestTick(gm, room, changed);
            }
            catch (Exception e)
            {
                if (e.Message != lastError) { lastError = e.Message; Plugin.L.LogWarning("[session] tick failed: " + e.Message); }
            }
        }
        static string lastError;

        // ---------- host ----------

        static void HostTick(GameManager gm, RoomAddress room, bool changed)
        {
            float now = Time.realtimeSinceStartup;
            if (sessionId == 0)
            {
                var r = new System.Random();
                sessionId = ((ulong)(uint)r.Next() << 32) | (uint)r.Next() | 1UL;
                epoch = 1;
                PhaseProbe.Write("session", $"host opened session {sessionId:X16} epoch={epoch} phase={local}");
            }
            else if (changed)
            {
                epoch++;
                PhaseProbe.Write("session", $"phase {lastSentPhase}->{local} epoch={epoch} {Room(room)}");
            }
            bool roomChanged = !room.SameRoom(lastSentRoom);
            if (changed || roomChanged || lastSentPhase != local || now >= nextHeartbeat)
            {
                Send(HostState, sessionId, epoch, local, gm, room);
                lastSentPhase = local; lastSentRoom = room;
                nextHeartbeat = now + 1f;
            }
            while (Receive(out var kind, out var sid, out var ep, out var ph, out _, out var gr))
            {
                if (kind == GoldClaim && sid == sessionId)
                {
                    GoldShare.OnGuestClaim(BinaryPrimitives.ReadInt32LittleEndian(incoming.AsSpan(28)), BinaryPrimitives.ReadUInt32LittleEndian(incoming.AsSpan(32)));
                    continue;
                }
                if (kind == Show) { if (sid == sessionId) GameShow.Receive(incoming[28], incoming[29]); continue; }
                if (kind == Break) { if (sid == sessionId) BreakSync.Receive(ChestSync.ReadKey(incoming.AsSpan(28))); continue; }
                if (kind == Wave) { if (sid == sessionId) EnemySpawns.Receive(ChestSync.ReadKey(incoming.AsSpan(28)), BinaryPrimitives.ReadUInt64LittleEndian(incoming.AsSpan(44))); continue; }
                if (kind != GuestReport || sid != sessionId) continue;
                if (ph != guestPhase)
                {
                    PhaseProbe.Write("session", $"guest reports phase={ph} (host={local}) epoch seen={ep}/{epoch} sameRoom={gr.SameRoom(room)}");
                    guestPhase = ph;
                }
            }
        }

        // ---------- guest ----------

        static void GuestTick(GameManager gm, RoomAddress room, bool changed)
        {
            float now = Time.realtimeSinceStartup;
            while (Receive(out var kind, out var sid, out var ep, out var ph, out _, out var hr))
            {
                if (kind == Show)
                {
                    if (sid == hostSession) GameShow.Receive(incoming[28], incoming[29]);
                    continue;
                }
                if (kind == Break)
                {
                    if (sid == hostSession) BreakSync.Receive(ChestSync.ReadKey(incoming.AsSpan(28)));
                    continue;
                }
                if (kind == Wave)
                {
                    if (sid == hostSession) EnemySpawns.Receive(ChestSync.ReadKey(incoming.AsSpan(28)), BinaryPrimitives.ReadUInt64LittleEndian(incoming.AsSpan(44)));
                    continue;
                }
                if (kind == Rules)
                {
                    if (sid == hostSession) RoomRules.Receive(incoming);
                    continue;
                }
                if (kind == Leave)
                {
                    if (sid == hostSession) GuestEntry.LeaveWithHost(incoming);
                    continue;
                }
                if (kind == GoldGift)
                {
                    if (sid == hostSession || hostSession == 0)
                        GoldShare.Receive(BinaryPrimitives.ReadInt32LittleEndian(incoming.AsSpan(28)), BinaryPrimitives.ReadUInt32LittleEndian(incoming.AsSpan(32)));
                    continue;
                }
                if (kind != HostState) continue;
                if (sid != hostSession)
                {
                    PhaseProbe.Write("session", $"joined host session {sid:X16} epoch={ep} hostPhase={ph}");
                    hostSession = sid; hostEpoch = 0; agreed = null;
                }
                if (ep < hostEpoch) { PhaseProbe.Write("session", $"ignored stale state epoch={ep} < {hostEpoch}"); continue; }
                if (ep != hostEpoch || ph != hostPhase)
                    PhaseProbe.Write("session", $"host phase {hostPhase}->{ph} epoch={ep}");
                hostEpoch = ep; hostPhase = ph; hostRoom = hr; haveHost = true;
            }
            if (!haveHost) return;

            if (changed) PhaseProbe.Write("session", $"local phase ->{local} (host={hostPhase}) {Room(room)}");

            bool roomMatters = local is Phase.InRun or Phase.Hub && hostPhase is Phase.InRun or Phase.Hub;
            bool agree = local == hostPhase && (!roomMatters || room.SameRoom(hostRoom));
            if (agreed != agree)
            {
                if (agree)
                    PhaseProbe.Write("session", agreed == null ? $"agree phase={local} epoch={hostEpoch}"
                        : $"re-aligned phase={local} epoch={hostEpoch} after {now - disagreeSince:F1}s");
                else
                {
                    disagreeSince = now;
                    PhaseProbe.Write("session", $"DISAGREE local={local} host={hostPhase} epoch={hostEpoch} " +
                        $"local {Room(room)} host {Room(hostRoom)}");
                }
                agreed = agree;
            }

            if (changed || now >= nextReport)
            {
                Send(GuestReport, hostSession, hostEpoch, local, gm, room);
                nextReport = now + 1f;
            }
        }

        // Host -> guest: the guest's share of gold the host picked up (kind 3; amount at 28, sequence at 32).
        internal static void SendGold(int amount, uint seq) => SendGoldPacket(GoldGift, amount, seq);
        // Guest -> host: gold the guest picked up that the host should referee (kind 4).
        internal static void SendGoldClaim(int amount, uint seq) => SendGoldPacket(GoldClaim, amount, seq);
        static void SendGoldPacket(byte kind, int amount, uint seq)
        {
            ulong sid = SteamLobby.Hosting ? sessionId : hostSession;
            if (sid == 0) return;
            var b = outgoing.AsSpan();
            b.Clear();
            BinaryPrimitives.WriteUInt64LittleEndian(b, SteamLobby.LobbyId);
            b[8] = (byte)'N'; b[9] = (byte)'S'; b[10] = Version; b[11] = kind;
            BinaryPrimitives.WriteUInt64LittleEndian(b[12..], sid);
            BinaryPrimitives.WriteUInt32LittleEndian(b[20..], SteamLobby.Hosting ? epoch : hostEpoch);
            b[24] = (byte)local;
            BinaryPrimitives.WriteInt32LittleEndian(b[28..], amount);
            BinaryPrimitives.WriteUInt32LittleEndian(b[32..], seq);
            SteamLobby.SendSession(outgoing);
        }

        // Either way: something the other game should show (GameShow codes; kind 6, code at 28, arg at 29).
        internal static void SendShow(byte code, byte arg = 0)
        {
            ulong sid = SteamLobby.Hosting ? sessionId : hostSession;
            if (sid == 0) return;
            var b = outgoing.AsSpan();
            b.Clear();
            BinaryPrimitives.WriteUInt64LittleEndian(b, SteamLobby.LobbyId);
            b[8] = (byte)'N'; b[9] = (byte)'S'; b[10] = Version; b[11] = Show;
            BinaryPrimitives.WriteUInt64LittleEndian(b[12..], sid);
            BinaryPrimitives.WriteUInt32LittleEndian(b[20..], SteamLobby.Hosting ? epoch : hostEpoch);
            b[24] = (byte)local;
            b[28] = code; b[29] = arg;
            SteamLobby.SendSession(outgoing);
        }

        // Either way: a breakable object was broken in this game (kind 7, object id at 28).
        internal static void SendBreak(IntKey128 id)
        {
            ulong sid = SteamLobby.Hosting ? sessionId : hostSession;
            if (sid == 0) return;
            var b = outgoing.AsSpan();
            b.Clear();
            BinaryPrimitives.WriteUInt64LittleEndian(b, SteamLobby.LobbyId);
            b[8] = (byte)'N'; b[9] = (byte)'S'; b[10] = Version; b[11] = Break;
            BinaryPrimitives.WriteUInt64LittleEndian(b[12..], sid);
            BinaryPrimitives.WriteUInt32LittleEndian(b[20..], SteamLobby.Hosting ? epoch : hostEpoch);
            b[24] = (byte)local;
            ChestSync.WriteKey(b[28..], id);
            SteamLobby.SendSession(outgoing);
        }

        // Either way: an enemy wave started in this game (kind 9): wave id at 28, the WorldSync
        // room key at 44. See EnemySpawns.
        internal static void SendWave(IntKey128 wave, ulong room)
        {
            ulong sid = SteamLobby.Hosting ? sessionId : hostSession;
            if (sid == 0) return;
            var b = outgoing.AsSpan();
            b.Clear();
            BinaryPrimitives.WriteUInt64LittleEndian(b, SteamLobby.LobbyId);
            b[8] = (byte)'N'; b[9] = (byte)'S'; b[10] = Version; b[11] = Wave;
            BinaryPrimitives.WriteUInt64LittleEndian(b[12..], sid);
            BinaryPrimitives.WriteUInt32LittleEndian(b[20..], SteamLobby.Hosting ? epoch : hostEpoch);
            b[24] = (byte)local;
            ChestSync.WriteKey(b[28..], wave);
            BinaryPrimitives.WriteUInt64LittleEndian(b[44..], room);
            SteamLobby.SendSession(outgoing);
        }

        // Host -> guest: the rules of the host's room (kind 8): challenge id at 28, flags at 44,
        // room key at 48. See RoomRules.
        internal static void SendRoomRules(IntKey128 room, IntKey128 mission, byte flags)
        {
            if (sessionId == 0) return;
            var b = outgoing.AsSpan();
            b.Clear();
            BinaryPrimitives.WriteUInt64LittleEndian(b, SteamLobby.LobbyId);
            b[8] = (byte)'N'; b[9] = (byte)'S'; b[10] = Version; b[11] = Rules;
            BinaryPrimitives.WriteUInt64LittleEndian(b[12..], sessionId);
            BinaryPrimitives.WriteUInt32LittleEndian(b[20..], epoch);
            b[24] = (byte)local;
            ChestSync.WriteKey(b[28..], mission);
            b[44] = flags;
            ChestSync.WriteKey(b[48..], room);
            SteamLobby.SendSession(outgoing);
        }

        // Host -> guest: the host is leaving this room now, so the guest leaves in the same moment
        // instead of following once the host has arrived (kind 5).
        // 28 host room key | 44 target type | 45 flags (bit0 map key, bit1 position, bit2 white-out)
        // 46 way | 48 target id | 64 warp id | 80 position x,y,z | 92 stage select | 96 host map id
        internal static void SendLeave(BaseStateTarget target, RoomAddress from)
        {
            if (sessionId == 0 || target == null) return;
            var b = outgoing.AsSpan();
            b.Clear();
            BinaryPrimitives.WriteUInt64LittleEndian(b, SteamLobby.LobbyId);
            b[8] = (byte)'N'; b[9] = (byte)'S'; b[10] = Version; b[11] = Leave;
            BinaryPrimitives.WriteUInt64LittleEndian(b[12..], sessionId);
            BinaryPrimitives.WriteUInt32LittleEndian(b[20..], epoch);
            b[24] = (byte)local;
            ChestSync.WriteKey(b[28..], from.Key);
            ChestSync.WriteKey(b[96..], from.Map);
            b[44] = (byte)target.Type;
            ChestSync.WriteKey(b[48..], target.Id);
            var jump = target.TryCast<MapJumpTarget>();
            if (jump != null)
            {
                byte flags = 0;
                if (jump.bEnableMapKey) flags |= 1;
                if (jump.bSetPos) flags |= 2;
                b[45] = flags; b[46] = (byte)jump.way;
                ChestSync.WriteKey(b[64..], jump.warpId);
                BinaryPrimitives.WriteSingleLittleEndian(b[80..], jump.pos.x);
                BinaryPrimitives.WriteSingleLittleEndian(b[84..], jump.pos.y);
                BinaryPrimitives.WriteSingleLittleEndian(b[88..], jump.pos.z);
            }
            var next = target.TryCast<NextStageTarget>();
            if (next != null)
            {
                if (next.bWhiteOut) b[45] |= 4;
                BinaryPrimitives.WriteInt32LittleEndian(b[92..], next.StageSelectIdx);
            }
            SteamLobby.SendSession(outgoing);
        }

        // ---------- wire format ----------        // 0 lobby id (u64) | 8 'N' 'S' | 10 version | 11 kind | 12 sessionId (u64) | 20 epoch (u32)
        // 24 phase | 25 game state | 26 flags (bit0 loading, bit1 dead) | 27 reserved | 28 RoomAddress (92)

        static void Send(byte kind, ulong sid, uint ep, Phase ph, GameManager gm, RoomAddress room)
        {
            var b = outgoing.AsSpan();
            b.Clear();
            BinaryPrimitives.WriteUInt64LittleEndian(b, SteamLobby.LobbyId);
            b[8] = (byte)'N'; b[9] = (byte)'S'; b[10] = Version; b[11] = kind;
            BinaryPrimitives.WriteUInt64LittleEndian(b[12..], sid);
            BinaryPrimitives.WriteUInt32LittleEndian(b[20..], ep);
            b[24] = (byte)ph;
            if (gm != null && !gm.WasCollected)
            {
                b[25] = gm.mState != null ? (byte)gm.mState.state : (byte)0;
                byte flags = 0;
                if (gm.IsLoading()) flags |= 1;
                var ctrl = gm.GetPlayerCtrl();
                if (ctrl?.Character != null && !ctrl.Character.WasCollected && ctrl.IsDeath()) flags |= 2;
                b[26] = flags;
            }
            room.Write(b[28..]);
            SteamLobby.SendSession(outgoing);
        }

        static bool Receive(out byte kind, out ulong sid, out uint ep, out Phase ph, out byte state, out RoomAddress room)
        {
            kind = 0; sid = 0; ep = 0; ph = Phase.None; state = 0; room = default;
            for (int guard = 0; guard < 32; guard++)
            {
                if (!SteamLobby.ReadSession(incoming, out uint size, out ulong sender)) return false;
                if (size != Size || !SteamLobby.IsPeer(sender)) continue;
                var b = incoming.AsSpan();
                if (BinaryPrimitives.ReadUInt64LittleEndian(b) != SteamLobby.LobbyId || b[8] != 'N' || b[9] != 'S' || b[10] != Version) continue;
                kind = b[11];
                sid = BinaryPrimitives.ReadUInt64LittleEndian(b[12..]);
                ep = BinaryPrimitives.ReadUInt32LittleEndian(b[20..]);
                ph = b[24] <= (byte)Phase.ReturningHub ? (Phase)b[24] : Phase.None;
                state = b[25];
                room = RoomAddress.Read(b[28..]);
                return true;
            }
            return false;
        }

        static string Room(RoomAddress r)
        {
            static string K(IntKey128 k) { try { return k.IsValid() ? k.ToString() : "-"; } catch { return "?"; } }
            return $"[{K(r.Dungeon)}/{r.Seed}/{K(r.Stage)}/{K(r.Map)}/{K(r.Key)}]";
        }
    }
}
