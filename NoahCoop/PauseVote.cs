using System.Collections.Generic;
using System.Linq;
using UnityEngine;
using UnityEngine.InputSystem;

namespace NoahCoop
{
    // v0.5.1-b step 16 (S38, S39), a player's game: the shared pause. It has its own button (F2, L1 + R1 + D-pad Right, or
    // Pause in the co-op panel). The game's normal menu stays this player's own: only this game stands still for it.
    // The same button asks for the pause, agrees to it, takes either back, says "ready to go on" and stops the countdown.
    //   game -> server   N S 1 21 + attachment + counter + the number of the vote (4 bytes) + 1 or 0
    // The server decides (ServerPause) and tells every player with its other lines: pause (the step), turn (the number of
    // the vote), votes (who has said yes) and hold (a safety pause that comes first). While the pause stands, LinkHold keeps
    // this game's copy still.
    internal static class PauseVote
    {
        static string step = "play", votes = "", hold = "", said;
        static int turn, wantTurn, tries, counted;
        static bool? want;
        static bool wasCut;   // the link failed while a request was open
        static float next, stepAt, nextSay;
        internal static bool Stands => step is "paused" or "going";
        internal static string Status => $"{step} votes={votes} turn={turn}";
        static bool Mine => votes.Split(',').Contains(RouteLink.Slot.ToString());
        // While the pause has something to say, the co-op world's general line waits (step 17): both share one place on screen.
        static float sayUntil;
        internal static bool Speaks => (step != "play" && Possible) || Time.realtimeSinceStartup < sayUntil;
        internal static bool Asking => step != "play";
        internal static bool Possible => RouteLink.Admission == JoinCode.Admitted && !RouteLink.Cut;
        internal static string Label => HostDecision.CanRetry ? "Try again" : step == "going" ? "Stop" : Stands ? (Mine ? "Not ready" : "Go on") : Mine ? "Take back" : "Pause";
        static string Button => Gamepad.current != null ? "L1 + R1 + D-pad Right" : "F2";

        internal static void Press()
        {
            if (RouteLink.Target == 0) return;   // no co-op world on a server
            if (HostDecision.CanRetry) { HostDecision.Retry(); return; }   // step 18
            if (!Possible) { SteamLobby.Report("Only players who take part can pause the co-op world."); return; }
            if (want != null) return;   // the last press is still unanswered
            if (Stands && hold.Length > 0) { SteamLobby.Report($"Play cannot go on yet: {hold}."); return; }
            want = !Mine; wantTurn = turn; tries = 0; next = 0;
        }

        // What is still to be sent: repeated until the server's lines show it, never beyond the vote it was meant for.
        internal static bool Due(float now, out bool vote, out int forTurn)
        {
            vote = want == true; forTurn = wantTurn;
            if (want == null) return false;
            if (wantTurn != turn || Mine == want) { want = null; return false; }
            if (now < next) return false;
            if (tries++ == 4) { want = null; SteamLobby.Report("The co-op server did not answer. Try again."); return false; }
            next = now + 2;
            return true;
        }
        internal static void Drop() { want = null; wasCut |= step is "asked" or "agreed"; }
        internal static void Forget() { want = null; wasCut = false; step = "play"; votes = hold = ""; said = null; }

        internal static void Told(Dictionary<string, string> told)
        {
            string now = JoinTerms.Get(told, "pause"), was = step;
            if (now.Length == 0) now = "play";
            votes = JoinTerms.Get(told, "votes"); hold = JoinTerms.Get(told, "hold");
            int.TryParse(JoinTerms.Get(told, "turn"), out turn);
            bool cut = wasCut; wasCut = false;
            if (now == was) return;
            step = now; stepAt = Time.realtimeSinceStartup; counted = 0;
            Plugin.L.LogInfo($"[pause] {was} -> {now}; said yes: {(votes.Length > 0 ? "P" + votes.Replace(",", " P") : "nobody")}");
            if (now != "play") return;
            said = null; sayUntil = Time.realtimeSinceStartup + 6;
            SteamLobby.Report(was is "paused" or "going" ? "Play goes on."
                : cut ? "The pause request ended while your connection was lost."
                : RouteLink.HostAway ? "The host is away. Pause request cancelled. You lead for now."   // S43
                : "The pause request was taken back.");
        }

        static string Line(float now)
        {
            string other = RouteLink.Slot == 1 ? "Your friend" : "The host", they = other == "The host" ? "the host" : "your friend";
            bool alone = !RouteLink.Party.Contains(','), theirs = votes.Length > 0 && !Mine;
            string first = hold.Length > 0 ? $" First: {hold}." : "";
            return step switch
            {
                "asked" => Mine ? $"You asked to pause. {Button} takes it back." : $"{other} asks to pause. {Button} pauses for both.",
                "agreed" => hold.Length > 0 || now - stepAt > 1.5f ? "Play pauses as soon as it can." + first : null,
                "paused" => hold.Length > 0 ? "Paused." + first
                    : Mine ? $"You are ready. Waiting for {they}. {Button} takes it back."
                    : theirs ? $"{other} is ready. Press {Button} when you are too."
                    : $"Paused{(alone ? "" : " for both")}. Press {Button} when you are ready.",
                _ => null,
            };
        }

        // Every frame: what the player is told, again every ten seconds while it matters.
        internal static void Tick()
        {
            if (step == "play" || !Possible || HostDecision.CanRetry) return;
            float now = Time.realtimeSinceStartup;
            if (step == "going")
            {
                int left = Mathf.Max(1, Mathf.CeilToInt(3 - (now - stepAt)));
                if (left == counted) return;
                string text = $"Play goes on in {left}... {Button} stops it.";
                if (counted == 0) SteamLobby.Report(text); else SteamLobby.Remind(text);
                counted = left; said = null;
                return;
            }
            if (Line(now) is not { } line) return;
            if (line != said) { said = line; SteamLobby.Report(line); }
            else if (now < nextSay) return;
            else SteamLobby.Remind(line);
            nextSay = now + 10;
        }
    }
}
