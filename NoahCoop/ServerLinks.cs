using System;
using System.Collections.Generic;
using System.Linq;
using Game;
using UnityEngine;

namespace NoahCoop
{
    // v0.5.1-b step 12 (S51, D5), the server: what happens when the link to a player's game is lost.
    //   at once      nothing heard for 3 s (LinkPulse), or the game has drawn no frame for 15 s: the player takes no part
    //                any more. Commands are refused, the character goes, nothing new is earned, and an active P2 leads when
    //                it was P1. The other player is told
    //   for 10 s     the link may come back by itself. The place is kept meanwhile, in town too
    //   back in time in town the player comes in again (S41: town is a safe place). In a run the player is connected but
    //                waits: no control, leadership or credit until safe entry (v0.5.5-b)
    //   after 10 s   the link is closed, once. The place stays reserved during a run (S16); the player's game has to
    //                connect anew. What still arrives over the closed link counts for nothing
    // A game that says it leaves, P1's process ending on this PC, and Steam cancelling the ticket of a silent game are
    // known ends: they skip the 10 s.
    // "Connected" on a slot means taking part. Every rule about playing asks only that: commands (Holder), what the other
    // game is sent, characters, encounters, and later rewards (TakesPart).
    internal static partial class ServerSlots
    {
        static int leader;
        internal static bool TakesPart(int number) => slots[number - 1].Connected;
        static readonly HashSet<ulong> closed = new();
        internal static bool Closed(ulong attachment) => closed.Contains(attachment);

        static void Follow(Slot s) =>
            LinkPulse.Follow(ServerSteam.Net, true, s.Number, s.From, s.Attachment, s.Connected ? LinkState.Playing : s.LostAt > 0 ? LinkState.Lost : LinkState.Waiting);

        // Steam tells about a cancelled ticket by account only, so it counts only while the link is silent too.
        internal static void TicketCancelled(ulong attachment) { foreach (var s in slots) if (s.Attachment == attachment) s.Cancelled = true; }

        static void Links(GameManager gm, float now, bool hearing)
        {
            foreach (var s in slots)
            {
                if (s.Attachment == 0) continue;
                var l = LinkPulse.Of(s.Number);
                if (!l.Followed) continue;
                if (l.Says == LinkState.Leaving) { Disconnect(s, "left: its game was closed"); continue; }
                if (s.Number == 1 && l.Age > .5f && LinkPulse.Ended(l.Pid)) { Disconnect(s, "is gone: its game has ended"); continue; }
                if (s.Cancelled && l.Age > 1) { Disconnect(s, "is gone: Steam cancelled its game's ticket"); continue; }
                if (l.Age < 1) s.Cancelled = false;
                // While the server itself cannot hear anybody, silence says nothing about the players (S32).
                if (!hearing) { s.JudgeFrom = now + LinkPulse.LostAfter; continue; }
                bool frozen = l.Busy > Silence, down = now >= s.JudgeFrom && (l.Down || frozen);
                if (down && s.LostAt == 0) Lose(s, now, frozen ? $"its game has not moved for {l.Busy:F0} s" : l.Age > LinkPulse.LostAfter ? $"nothing heard for {l.Age:F1} s" : $"it has not heard the server for {l.Deaf:F1} s");
                // The deadline first: a link that comes back after it is over, also when this frame comes late.
                else if (s.LostAt > 0 && now - s.LostAt >= LinkPulse.Keep) Close(s, now);
                else if (s.LostAt > 0 && !down && l.Up) Restore(s, now);
            }
        }

        // A lost link comes back only by its pulses (Restore). A request to come in that was under way when it failed proves
        // nothing, and gets no answer. A game that connects anew has another attachment.
        static bool Lost(ulong attachment) => slots.Any(s => s.LostAt > 0 && s.Attachment == attachment);

        static void Lose(Slot s, float now, string why)
        {
            bool part = s.Connected;
            s.LostAt = now; s.Connected = s.Waiting = s.Ready = false;
            LinkPulse.Say(s.Number, LinkState.Lost);
            ServerMode.Log($"Links: the link to {Name(s)} is lost ({why}). {(part ? "It takes no part and earns nothing from now on" : "It was waiting to come in")}; its place is kept, and the link may come back for {LinkPulse.Keep:F0} s");
            RemoveCharacter(s, "its link is lost");
            Count();
        }

        static void Restore(Slot s, float now)
        {
            float lost = now - s.LostAt; ulong from = s.From;
            s.LostAt = 0; s.Seen = now;
            var code = ServerAccess.Current(from, s.Attachment, out ulong player, out int number);
            if (code == JoinCode.Allowed && player == s.Player) code = Admit(s.Player, s.Attachment, number, now, out _);
            bool back = code == JoinCode.Admitted;
            s.From = from; s.Waiting = !back;
            Follow(s);
            ServerMode.Log($"Links: the link to {Name(s)} is back after {lost:F1} s. {(back ? "The world is in town, so it takes part again" : "It waits: no control, leadership or credit until it can come in safely")}");
            if (back) TellAll(); else Count();
        }

        static void Close(Slot s, float now)
        {
            ulong attachment = s.Attachment, from = s.From;
            ServerMode.Log($"Links: the link to {Name(s)} did not come back within {now - s.LostAt:F1} s and is closed");
            if (closed.Count >= 256) closed.Clear();
            closed.Add(attachment);
            Disconnect(s, "is away");
            ServerAccess.Close(attachment, from);
        }

        // A player of the run whose game is connected but may not come in yet: bound to its place, so its link is watched too.
        static int Wait(ulong player, ulong attachment, ulong from, float now)
        {
            var s = slots.First(x => x.Player == player);
            if (s.Connected) return 0;
            bool same = s.Attachment == attachment;
            if (!same && s.Attachment != 0 && s.LostAt == 0 && ServerAccess.Counts(s.Attachment)) return 0;   // another game of that account waits already
            s.Seen = now; s.From = from;
            if (same) return s.Number;
            s.Attachment = attachment; s.Waiting = true; s.LostAt = 0; s.JudgeFrom = 0; s.Cancelled = false;
            Follow(s);
            Count();
            return s.Number;
        }

        // P1 leads while taking part, otherwise an active P2 does (S12, S14). Follows who takes part, so a link that is
        // lost, then closed, hands over only once.
        static void Lead()
        {
            int now = slots[0].Connected ? 1 : slots[1].Connected ? 2 : 0;
            if (now == leader) return;
            ServerMode.Log(now == 0 ? $"Links: P{leader} leads no more; nobody takes part" : $"Links: P{now} leads{(leader == 0 ? "" : $" instead of P{leader}")}");
            leader = now;
        }

        // Why a connection that sent a gameplay packet does not hold a slot right now (S51, S52), and which player (1, 2 or 0) it belongs to.
        static int unknownRefused;
        static string NotTakingPart(ulong from, byte[] packet, out int who)
        {
            ulong attachment = BitConverter.ToUInt64(packet, 4);
            var byAttach = slots.FirstOrDefault(x => x.Attachment == attachment);
            if (byAttach != null)
            {
                who = byAttach.Number;
                return byAttach.LostAt > 0 ? "link lost" : byAttach.Waiting ? "waiting" : "not taking part";
            }
            if (Closed(attachment))
            {
                who = packet.Length > 16 && packet[16] is 1 or 2 ? packet[16] : 0;
                return "link closed";
            }
            if (ServerAccess.Current(from, attachment, out ulong player, out _) != JoinCode.None)
            {
                var byPlayer = slots.FirstOrDefault(x => x.Player == player);
                who = byPlayer?.Number ?? (packet.Length > 16 && packet[16] is 1 or 2 ? packet[16] : 0);
                return byPlayer != null ? (byPlayer.LostAt > 0 ? "link lost" : byPlayer.Waiting ? "waiting" : "not taking part") : "not in world";
            }
            who = packet.Length > 16 && packet[16] is 1 or 2 ? packet[16] : 0;
            return "not taking part";
        }

        static void RefuseOutOfPlay(int who, string kind, string area, string about, string why, int logLimit = 5)
        {
            if (who is 1 or 2)
            {
                var m = Of(slots[who - 1]);
                string key = kind + " " + why;
                m.Refused.TryGetValue(key, out int n);
                m.Refused[key] = n + 1;
                if (n < logLimit) ServerMode.Log($"{area}: refused {about} from P{who}: {why}");
                return;
            }
            if (++unknownRefused <= logLimit) ServerMode.Log($"{area}: refused {about} from a game that takes no part: {why}");
        }

        static string Numbers(Func<Slot, bool> which) => string.Join(",", slots.Where(which).Select(s => s.Number));
        static string LinkLines => $"leader={leader}\nlost={Numbers(s => s.LostAt > 0)}\nwaiting={Numbers(s => s.Waiting)}";
        static string toldLinks, toldSession;
        // Step 15 (S11, S51): who is connected, who takes part and whose place is reserved are three different things.
        static void SaySession()
        {
            static string N(string n) => n.Length == 0 ? "0" : $"{n.Split(',').Length} (P{n.Replace(",", " P")})";
            string text = $"{ServerMode.SessionKind(slots.Count(s => s.Connected))}; connected {N(Numbers(s => s.Connected || s.Waiting))}, taking part {N(Numbers(s => s.Connected))}, places reserved {N(Numbers(s => s.Player != 0))}";
            if (text != toldSession) { toldSession = text; ServerMode.Log("Session: " + text); }
        }
        static void SayLinks()
        {
            static string P(string n) => n.Length == 0 ? "none" : "P" + n.Replace(",", " P");
            string text = $"taking part {P(Numbers(s => s.Connected))}, waiting {P(Numbers(s => s.Waiting))}, link lost {P(Numbers(s => s.LostAt > 0))}, places kept {P(Numbers(s => s.Player != 0))}, leader {(leader == 0 ? "none" : "P" + leader)}";
            if (text != toldLinks) { toldLinks = text; ServerMode.Log("Links: " + text); }
        }
    }
}
