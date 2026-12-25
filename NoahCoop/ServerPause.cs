using System;
using System.Linq;
using Game;
using UnityEngine;

namespace NoahCoop
{
    // v0.5.1-b step 16 (S38, S39), the server: the shared pause (PauseVote has a player's side).
    //   Play     nobody asks. Personal menus are no concern of the server: they only hold the player's own game
    //   Asked    a player who takes part asks to pause; another has not agreed yet
    //   Agreed   everyone who takes part agrees: play pauses as soon as it is free (not in a scene, a load or a room's save)
    //   Paused   the game's own system menu holds the world, as for an empty session (ServerEmpty). Each player says "ready"
    //   Going    everyone is ready: three seconds in which any of them can stop it, then play goes on
    // Who takes part is what counts, as everywhere (S51): a player who waits or whose link is lost has no vote and holds
    // nothing up, and one player alone decides alone. Every vote names the number of the vote it was given in, which changes
    // with each step taken and each change of who takes part, so a late or repeated one does nothing.
    // Safety pauses come first: a failed save, a menu the server does not know or an unready server lets no pause begin and
    // no play go on, and stops a countdown. A server that only lost its Steam login is not one of them (S32): the links work.
    // v0.5.1-b step 17 (S43): P1 leaving, or losing its link, ends a request that has not become a pause yet, whoever asked and
    // also when both had agreed or the game is just opening its menu for it: that menu is closed again as soon as it is open.
    // A pause that stands stays; so do the safety pauses.
    internal enum PauseStep { Play, Asked, Agreed, Paused, Going }

    internal static partial class ServerSlots
    {
        // Starts elsewhere after a restart of the server, so votes for the old one mean nothing to it.
        static int turn = (int)(DateTimeOffset.UtcNow.ToUnixTimeSeconds() & 0x3fffffff);
        static string voters = "", refusedVote;
        internal static int TakingPart => slots.Count(s => s.Connected);
        internal static int PauseVotes => slots.Count(s => s.Connected && s.Vote);
        internal static string PauseVoters => Numbers(s => s.Vote) is { Length: > 0 } n ? "P" + n.Replace(",", " P") : "nobody";
        static string PauseLines => $"pause={ServerMode.SharedPause.ToString().ToLowerInvariant()}\nturn={turn}\nvotes={Numbers(s => s.Vote)}\nhold={ServerMode.PauseHold}";
        internal static void NewVote() { turn++; foreach (var s in slots) s.Vote = false; }

        // From Count: who takes part has changed. Votes of the others go; those of the remaining players stand.
        static void RecountVotes()
        {
            string now = Numbers(s => s.Connected);
            foreach (var s in slots) if (!s.Connected) s.Vote = false;
            if (now == voters) return;
            bool hostLeft = voters.Split(',').Contains("1") && !slots[0].Connected;
            voters = now; turn++;
            if (hostLeft) ServerMode.CancelPauseRequest();
        }

        internal static void Vote(ulong from, byte[] packet)
        {
            var s = Holder(from, packet);
            long id = BitConverter.ToInt64(packet, 12);
            bool yes = packet[24] == 1;
            string why = s == null ? "a game that takes no part has no vote"
                : packet[24] > 1 ? "it says neither yes nor no"
                : BitConverter.ToInt32(packet, 20) != turn || (s.VoteFor == s.Attachment && id <= s.VoteId) ? "it is late"
                : ServerMode.VoteRefused;
            if (why != null)
            {
                string text = $"Shared pause: a vote{(s == null ? "" : " of " + Name(s))} does not count: {why}";
                if (text != refusedVote) ServerMode.Log(refusedVote = text);
                return;
            }
            s.VoteFor = s.Attachment; s.VoteId = id; refusedVote = null;
            if (s.Vote == yes) return;
            s.Vote = yes;
            ServerMode.Log($"Shared pause: {Name(s)} {(ServerMode.SharedPause >= PauseStep.Paused ? yes ? "is ready to go on" : "is not ready to go on" : yes ? "wants to pause" : "no longer wants to pause")}; yes from {PauseVotes} of {TakingPart}");
            ServerMode.FollowVotes();
            TellAll();
        }
    }

    internal static partial class ServerMode
    {
        const float Countdown = 3;
        internal static PauseStep SharedPause { get; private set; }
        internal static string PauseHold { get; private set; } = "";
        static bool votePausing, voteLifting;   // the menu is on its way in, or out
        static float goingSince, voteLiftSince;
        static bool SharedStands => votePausing || SharedPause >= PauseStep.Paused;
        internal static string VoteRefused => votePausing ? "the pause is just beginning" : SharedPause >= PauseStep.Paused && PauseHold.Length > 0 ? "first " + PauseHold : null;
        static string PauseText => votePausing ? "Shared pause: pausing play" : SharedPause == PauseStep.Going ? "Shared pause: play goes on in a moment" : $"Shared pause: waiting for the players to go on (ready: {ServerSlots.PauseVoters})";

        static void ToPause(PauseStep to, string why) { SharedPause = to; Say("Shared pause: " + why); }

        // S43. The new number makes every vote under way for the old request late, also P1's own when it is back.
        internal static void CancelPauseRequest()
        {
            if (SharedPause is not (PauseStep.Asked or PauseStep.Agreed)) return;
            bool opening = votePausing;
            votePausing = false;
            // With nobody left the menu stays: it is the empty session's freeze from now on, which ends when a player is back.
            if (opening && ServerSlots.TakingPart > 0) { voteLifting = true; voteLiftSince = Time.realtimeSinceStartup; }
            ServerSlots.NewVote();
            ToPause(PauseStep.Play, $"the request is cancelled, because P1 left {(opening ? "while the pause was still opening" : "before play was paused")}{(PauseHold.Length > 0 ? $". Still to be resolved: {PauseHold}" : "")}");
        }

        // Every frame, and at once after a vote: what the votes and the safety pauses come to now.
        internal static void FollowVotes()
        {
            if (!initialized) return;
            float now = Time.realtimeSinceStartup;
            var before = SharedPause; string holdBefore = PauseHold;
            PauseHold = savePaused ? "the server could not save, and the host decides in the launcher"
                : pausedMenu != null ? "a menu on the server waits for the host"
                : stopStep != StopStep.None || liftSince != 0 ? "the host is ending the session"
                : !Ready && !SteamAway ? "the co-op server is not ready" : "";
            int all = ServerSlots.TakingPart, yes = ServerSlots.PauseVotes;
            bool agreed = all > 0 && yes == all;
            if (SharedPause == PauseStep.Going)
            {
                if (PauseHold.Length > 0) { ServerSlots.NewVote(); ToPause(PauseStep.Paused, $"the countdown stops: {PauseHold}"); }
                else if (!agreed) ToPause(PauseStep.Paused, $"the countdown stops; ready: {ServerSlots.PauseVoters}, taking part: {all}");
                else if (now - goingSince >= Countdown)
                {
                    ServerSlots.NewVote(); voteLifting = true; voteLiftSince = now;
                    ToPause(PauseStep.Play, $"play goes on {now - goingSince:F1} s after everyone was ready");
                }
            }
            else if (SharedPause == PauseStep.Paused)
            {
                if (PauseHold.Length > 0) { if (yes > 0) { ServerSlots.NewVote(); Say($"Shared pause: who was ready has to say so again: {PauseHold}"); ServerSlots.TellAll(); } }
                else if (agreed) { goingSince = now; ToPause(PauseStep.Going, $"all {all} who take part are ready; play goes on in {Countdown:F0} s"); }
            }
            else if (!votePausing)
            {
                var next = yes == 0 ? PauseStep.Play : agreed ? PauseStep.Agreed : PauseStep.Asked;
                if (next != SharedPause)
                {
                    if (next == PauseStep.Play) ServerSlots.NewVote();
                    ToPause(next, next == PauseStep.Play ? "nobody asks for it any more" : next == PauseStep.Asked ? $"asked for by {ServerSlots.PauseVoters}; {all} take part" : $"all {all} who take part want it{(PauseHold.Length > 0 ? $"; first {PauseHold}" : "")}");
                }
            }
            if (before != SharedPause || holdBefore != PauseHold && (SharedPause != PauseStep.Play || votePausing)) ServerSlots.TellAll();
            if (SharedPause == PauseStep.Agreed || voteLifting) next = Math.Min(next, now + .1f);   // act on it soon
        }

        // Called from Tick after the empty session. True while the shared pause holds play or is on its way in or out.
        static bool SharedPauseHolds(GameManager gm, float now)
        {
            if (voteLifting)
            {
                if (Unpause(gm)) { voteLifting = false; Say("Shared pause: over (the game's system menu is closed)"); return false; }
                var ours = FindSystemMenu();
                if (now - voteLiftSince < 3 || (ours != null && ours.state == BaseMenu.State.Opened)) return true;
                // The game went from our menu straight to something else, which is judged like any other menu.
                voteLifting = pauseOurs = false; Say("Shared pause: over; something else holds play now");
                return false;
            }
            if (SharedPause != PauseStep.Agreed && !SharedStands) return false;
            if (pauseOurs)
            {
                var m = FindSystemMenu();
                if (m != null && m.state == BaseMenu.State.Opened && gm.mState.state == GameStateType.Menu)
                {
                    pauseSeen = true;
                    if (!votePausing) return true;
                    votePausing = false;
                    ToPause(PauseStep.Paused, $"play stands still in {gm.GetStageMng()?.GetStageId()}/{gm.GetStageMng()?.GetCurrentMapId()} (the game's system menu, its own pause)");
                    ServerSlots.TellAll();
                }
                else if (now - pauseAsked > 2 && gm.mState.state == GameStateType.Main && !gm.GetStateTarget().IsReserve()) { pauseOurs = false; Say("Shared pause: the menu is gone; asking for it again"); }
                return true;
            }
            // Also after something else needed play free, such as P1's Give Up request.
            if (now < freezeTries || PauseHold.Length > 0 || Starting || NotNow(gm, false) != null || RoomCheckpointDue(gm) || FindSystemMenu() is not { } menu) return false;
            Pause(gm, menu, now);
            if (SharedPause == PauseStep.Agreed) { votePausing = true; ServerSlots.NewVote(); }
            return true;
        }
    }
}
