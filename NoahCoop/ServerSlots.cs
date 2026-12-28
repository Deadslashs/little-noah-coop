using System;
using System.Collections.Generic;
using System.Linq;
using System.Text;
using Game;
using Game.Core;
using UnityEngine;

namespace NoahCoop
{
    // v0.5.1-b step 06 (S09, S16, S18, S33, D7): letting two players into the world.
    // A game that may join (ServerAccess) asks to come in. Everything is checked again at that moment: the server's
    // readiness, that this is the account's one confirmed connection, permission, versions and both tutorials.
    //   slot 1   P1's account, and only it
    //   slot 2   one guest. While it is held, nobody else gets it
    // A slot belongs to a Steam account, not to a connection, and has one character of its own in the server's world.
    // The server's own Noah is no player: it has no slot, no attachment and no Steam account that could ask for one.
    // Players come in while the world is in town. During a run a slot stays with its account (S16), also across a restart
    // (ServerReservation); coming back into a run is v0.5.5-b. In town a player who left or fell silent gives the slot up.
    // Requests are N S 1 7 + the attachment + a counter, leaving is N S 1 9 likewise. The answer is N S 1 8 + the same
    // attachment + a JoinCode + the slot + lines, sent to the account that asked.
    internal static partial class ServerSlots
    {
        internal const float Silence = 15, Reconnect = 60;

        sealed class Slot
        {
            internal int Number;
            internal ulong Player, Attachment, From;
            internal bool Connected, Ready;   // Connected: takes part
            internal bool Waiting, Cancelled;   // step 12 (ServerLinks): its game is connected but not in; Steam cancelled its ticket
            internal bool Vote;   // step 16 (ServerPause): says yes to the shared pause, or to going on
            internal ulong VoteFor;
            internal long VoteId;
            internal float Seen, LostAt, JudgeFrom;
            internal BattleCharaData Chara;
        }
        static readonly Slot[] slots = { new Slot { Number = 1 }, new Slot { Number = 2 } };
        static readonly Dictionary<ulong, JoinCode> shown = new();   // attachment -> the last answer logged
        static int connected;
        static float nextCharacters, nextSpawn, nextMotionFault;

        // A run lasts from its start command until the world is back in town, whatever the game's dungeon ID says in between:
        // the start command returns without one and it follows by the next frame. The reservation (S16) must not depend on that.
        static bool run, runSeen;
        static float idleSince;
        static bool InDungeon(GameManager gm) => gm?.GetStageMng() is { } st && st.GetDungeonId().IsValid();
        static bool InRun(GameManager gm) => run || InDungeon(gm);
        static void FollowRun(GameManager gm, float now)
        {
            if (InDungeon(gm)) { bool began = !run; run = runSeen = true; Recall(); if (began) TellAll(); return; }
            if (!run) return;
            if (!InTown(gm)) { idleSince = 0; return; }
            if (idleSince == 0) idleSince = now;
            // Without a dungeon yet, town may only be the moment before it. After 10 s the start has failed.
            if (!runSeen && now - idleSince < 10) return;
            if (!runSeen) ServerMode.Log("Slots: the run did not start; the world is still in town");
            run = false; heldUntil = now + 15;
            TellAll();
        }

        static string Name(Slot s) => $"P{s.Number}";
        // Whether this connection has a place: taking part, waiting, or lost for the moment.
        internal static bool Attached(ulong attachment) => slots.Any(s => s.Attachment == attachment);

        // A request to come in. False when it names no attachment of this account.
        internal static bool Request(ulong from, byte[] packet)
        {
            ulong attachment = BitConverter.ToUInt64(packet, 4);
            var access = ServerAccess.Current(from, attachment, out ulong player, out int number);
            if (access == JoinCode.None) return false;
            if (Lost(attachment)) return true;
            float now = Time.realtimeSinceStartup;
            var code = access != JoinCode.Allowed ? access : Admit(player, attachment, number, now, out _);
            var mine = code == JoinCode.Admitted ? slots.First(s => s.Player == player) : null;
            if (mine != null) { mine.Seen = now; mine.From = from; Follow(mine); }
            int place = mine?.Number ?? (code == JoinCode.Reserved ? Wait(player, attachment, from, now) : 0);
            if (!shown.TryGetValue(attachment, out var last) || last != code)
            {
                if (shown.Count >= 256) shown.Clear();
                shown[attachment] = code;
                if (code != JoinCode.Admitted) ServerMode.Log($"Slots: attachment {number} stays out: {code}{(code == JoinCode.NotReady ? $" ({ServerMode.StatusStep})" : "")}; {Summary}");
            }
            Tell(from, packet, 4, code, mine?.Number ?? 0, place);
            return true;
        }

        static void Tell(ulong to, byte[] attachment, int at, JoinCode code, int number, int place)
        {
            var text = Encoding.UTF8.GetBytes($"{Party}\nplace={place}");
            var reply = new byte[Math.Max(24, 14 + text.Length)];
            reply[0] = 78; reply[1] = 83; reply[2] = 1; reply[3] = 8; Array.Copy(attachment, at, reply, 4, 8);
            reply[12] = (byte)code; reply[13] = (byte)number;
            text.CopyTo(reply, 14);
            ServerSteam.Send(to, reply);
        }

        static JoinCode Admit(ulong player, ulong attachment, int number, float now, out Slot slot)
        {
            slot = slots.FirstOrDefault(s => s.Player == player);
            if (slot != null && slot.Connected && slot.Attachment == attachment) return JoinCode.Admitted;   // already in
            // Without the server's Steam login only the very connection that Steam had confirmed for this place comes back (step 13).
            if (!(ServerMode.Ready || ServerMode.SteamAway && slot?.Attachment == attachment) || ServerMode.Stopping) return JoinCode.NotReady;
            // The same account again, while its first connection still counts: it never gets a second slot.
            if (slot != null && slot.Connected && now - slot.Seen <= Silence && ServerAccess.Counts(slot.Attachment)) return JoinCode.AlreadyIn;
            var gm = Manager;
            if (InRun(gm)) return slot != null ? JoinCode.Reserved : JoinCode.InRun;   // recognized, but live entry is v0.5.5-b
            if (!InTown(gm)) return JoinCode.NotReady;
            bool host = player == ServerAccess.Host();
            if (!host && ServerAccess.HostTutorialUnfinished()) return JoinCode.HostTutorial;   // S18: both, not only the guest's
            if (slot == null)
            {
                slot = slots[host ? 0 : 1];
                if (slot.Player != 0) { slot = null; return JoinCode.Full; }
            }
            bool back = slot.Player != 0;
            slot.Player = player; slot.Attachment = attachment; slot.Connected = true; slot.Seen = now; slot.From = 0; slot.Ready = slot.Vote = slot.Waiting = slot.Cancelled = false; slot.LostAt = slot.JudgeFrom = 0; Connected(slot);
            ServerMode.Log($"Slots: {Name(slot)} {(back ? "is connected again" : "came in")} as attachment {number}; {Summary}");
            Count();
            return JoinCode.Admitted;
        }

        // The player left on purpose: only the connection that holds the slot can say so.
        internal static bool Leave(ulong from, byte[] packet)
        {
            ulong attachment = BitConverter.ToUInt64(packet, 4);
            if (ServerAccess.Current(from, attachment, out _, out _) == JoinCode.None) return false;
            var s = slots.FirstOrDefault(x => x.Player != 0 && x.Attachment == attachment);
            if (s != null) Disconnect(s, "left");
            shown.Remove(attachment);
            return true;
        }

        static void Disconnect(Slot s, string why)
        {
            s.Connected = s.Waiting = s.Cancelled = false; s.Attachment = s.From = 0; s.Ready = false; s.LostAt = 0;
            LinkPulse.Forget(s.Number);
            RemoveCharacter(s, why);
            bool kept = InRun(Manager);
            if (!kept) s.Player = 0;
            ServerMode.Log($"Slots: {Name(s)} {why}; {(kept ? "the slot stays with that account during the run" : "the slot is free")}; {Summary}");
            Count();
        }

        static void Count()
        {
            Lead();
            RecountVotes(); ServerMode.FollowVotes();
            TellAll();
            SayLinks();
            int n = slots.Count(s => s.Connected || s.Waiting);   // a player whose link is lost is not here; one who waits is (S11, S51)
            if (n != connected) { connected = n; ServerMode.PlayersChanged(n); }   // S11
            SaySession();
        }

        static string Summary => $"players {slots.Count(s => s.Connected)} of {slots.Length}";

        // Every frame. hearing: packets can arrive at all; while they cannot, silence says nothing about the players (S32).
        internal static void Tick(bool hearing)
        {
            float now = Time.realtimeSinceStartup;
            CombatTime();
            var gm = Manager;
            FollowRun(gm, now);
            bool town = !run && InTown(gm);
            Links(gm, now, hearing);
            foreach (var s in slots)
            {
                if (s.Player == 0) continue;
                if (!s.Connected && s.LostAt == 0 && town && !Held(s, now)) { ServerMode.Log($"Slots: {Name(s)}'s slot is free again: the world is back in town without that player"); bool waited = s.Waiting; s.Player = s.Attachment = s.From = 0; s.Waiting = false; LinkPulse.Forget(s.Number); if (waited) Count(); else SaySession(); continue; }
                if (!s.Connected && !s.Waiting) continue;
                if (!hearing) { s.Seen = now + Silence; continue; }
                // The same player's game may be on its way back over a new connection, which Steam has to confirm first.
                float silent = now - s.Seen;
                // A game whose pulses are heard is judged by them (ServerLinks).
                if (silent > Reconnect || (silent > Silence && !LinkPulse.Of(s.Number).Heard && now - ServerAccess.Heard(s.Player) > Silence)) { Disconnect(s, $"has been silent for {silent:F0} s"); continue; }
                // A connection the server no longer lets join gives the slot up, but nobody is put out of a run (S16, S34).
                if (town && s.Connected && !ServerMode.SteamAway && ServerAccess.Refused(s.Attachment) is var code && code != JoinCode.None) Disconnect(s, $"may no longer join ({code})");
            }
            try { Movement(gm, now); }
            catch (Exception e) { if (now >= nextMotionFault) { nextMotionFault = now + 10; ServerMode.Log("Players: " + e.Message); } }
            try { ServerEncounters.Tick(now); }
            catch (Exception e) { if (now >= nextMotionFault) { nextMotionFault = now + 10; ServerMode.Log("Encounters: " + e.Message); } }
            try { EnemyState(gm, now); }
            catch (Exception e) { if (now >= nextMotionFault) { nextMotionFault = now + 10; ServerMode.Log("Enemies: " + e); } }
            if (now < nextCharacters) return;
            nextCharacters = now + .5f;
            try { Characters(gm, town, now); }
            catch (Exception e) { nextCharacters = now + 3; ServerMode.Log("Slots: characters: " + e.Message); }
        }

        // ---- One character per slot ----
        // An instance of the game's own Noah, made as the prototype makes its second one (SecondPlayer). Its player moves it
        // (step 09, ServerPlayers). It has no colliders. In town it is there as soon as the player is, in a run once that
        // player's game has reached the room.
        static GameManager Manager => ProbeBehaviour.Manager is { } gm && !gm.WasCollected ? gm : null;
        static bool InTown(GameManager gm) =>
            gm != null && gm.IsGameStarted() && !gm.IsLoading() && gm.GetStageMng() != null && !InDungeon(gm) && !gm.GetStateTarget().IsReserve();

        static bool Listed(GameManager gm, BattleCharaData c)
        {
            if (c == null || c.WasCollected || gm == null) return false;
            foreach (var kv in gm.GetActiveList()) if (kv.Value != null && kv.Value.Pointer == c.Pointer) return true;
            return false;
        }

        static void Characters(GameManager gm, bool town, float now)
        {
            bool inRun = InDungeon(gm) && haveRoom && !gm.GetStateTarget().IsReserve();
            if (!town && !inRun) { ClearCharacters("the world is changing"); return; }
            foreach (var s in slots)
            {
                if (s.Chara != null && !Listed(gm, s.Chara)) { s.Chara = null; ServerMode.Log($"Slots: the game released {Name(s)}'s character"); }
                if (inRun && s.Chara != null && !InRoom(s, now)) RemoveCharacter(s, "its player is not in this room");
                if (s.Connected && s.Chara == null && (town || InRoom(s, now)) && now >= nextSpawn && gm.mState.state == GameStateType.Main && gm.IsFreePlay()) Spawn(gm, s, now);
                if (s.Chara == null) continue;
                foreach (var c in s.Chara.GetComponentsInChildren<Collider2D>(true)) if (c.enabled) c.enabled = false;
                foreach (var b in s.Chara.GetComponentsInChildren<Rigidbody2D>(true)) if (b.simulated) b.simulated = false;
            }
        }

        static void Spawn(GameManager gm, Slot s, float now)
        {
            nextSpawn = now + 1;
            var own = gm.GetPlayerCtrl()?.Character;
            if (own?.Parameter == null) return;
            var id = own.Parameter.CharaId;
            gm.RegistChara(id);
            var made = gm.ActivateChara(BattleCharaData.CharaType.Ally, id);
            if (made == null || made.Pointer == own.Pointer || slots.Any(o => o.Chara != null && o.Chara.Pointer == made.Pointer))
            {
                nextSpawn = now + 5;
                ServerMode.Log($"Slots: the game made no separate character for {Name(s)}; trying again in 5 s");
                return;
            }
            if (!made.gameObject.activeSelf) made.gameObject.SetActive(true);
            s.Chara = made;
            made.Character?.SetPosition((Vector2)own.transform.position + new Vector2(1.5f * s.Number, 0));
            ServerMode.Log($"Slots: {Name(s)} has its own character, {made.gameObject.name} ({made.Pointer.ToInt64():X}); the server's Noah is another ({own.Pointer.ToInt64():X})");
        }

        static void RemoveCharacter(Slot s, string why)
        {
            var c = s.Chara;
            s.Chara = null;
            if (c == null) return;
            try
            {
                if (!c.WasCollected)
                {
                    foreach (var col in c.GetComponentsInChildren<Collider2D>(true)) if (col.enabled) col.enabled = false;
                    foreach (var body in c.GetComponentsInChildren<Rigidbody2D>(true)) if (body.simulated) body.simulated = false;
                }
                if (Listed(Manager, c)) Manager.DeactiveChara(c.Hdl, false);
            }
            catch (Exception e) { ServerMode.Log($"Slots: removing {Name(s)}'s character failed: {e.Message}"); return; }
            ServerMode.Log($"Slots: {Name(s)}'s character was removed ({why})");
        }

        internal static void ClearCharacters(string why) { foreach (var s in slots) RemoveCharacter(s, why); }
    }

    internal static partial class ServerMode
    {
        // Hosting is ending or a run is being closed: nobody new comes in.
        internal static bool HostingEnds => quitting || emptyStopping;   // on purpose: no restart follows
        internal static bool Stopping => quitting || emptyStopping || runEnding || stopStep != StopStep.None;
    }
}
