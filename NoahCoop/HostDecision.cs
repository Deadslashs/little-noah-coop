using System;
using System.Collections.Generic;
using System.Linq;
using UnityEngine;
using UnityEngine.InputSystem;

namespace NoahCoop
{
    // v0.5.1-b step 18 (S15, S44): the server cannot go on by itself and waits for a decision. P1 decides, in the launcher: only
    // files on P1's PC end hosting, approve the stage backup or start a new session. No packet can do any of that.
    // P2 is told what the server waits for and can wait or leave. One thing P2 may do itself, while P1 takes no part: have a
    // failed room save tried again. The co-op button (F2, L1 + R1 + D-pad Right) does it then, because no pause can begin or
    // end while a save waits anyway.
    //   server -> game   lines waits (save, saving, menu, rollback, recovery, loading) and fault (the number of the failure)
    //                    N S 1 23 + the attachment + the same word: the answer to a hello while the server is not ready
    //   game -> server   N S 1 22 + attachment + counter + the number of the failure: try the save again
    internal static class HostDecision
    {
        static string waits = "", said;
        static int fault, wantFault, tries;
        static bool want, byLines;
        static float heldAt, nextSay, next;

        // The server is not ready, but it answers and says why.
        internal static bool Held(float now) => heldAt > 0 && now - heldAt <= 15;
        internal static string Status => waits.Length > 0 ? waits : "nothing";
        static bool HostHere => RouteLink.Party.Split(',').Contains("1");
        internal static bool CanRetry => waits == "save" && !SteamLobby.LeadsHost && RouteLink.Place == 2 && RouteLink.Alive && !HostHere;
        internal static bool Speaks => Line != null;
        // S07: play stands still for those who take part, from the failure until the save is there, also while it is tried again.
        // S17 (step 20): and while a menu the server does not know is open there.
        internal static bool Holds => waits is ("save" or "saving" or "menu") && PauseVote.Possible;

        static string Line
        {
            get
            {
                if (waits.Length == 0 || RouteLink.Cut || PauseVote.Asking && !CanRetry) return null;
                bool pad = Gamepad.current != null, host = SteamLobby.LeadsHost;
                string leave = pad ? "L1 + R1 + D-pad Left leaves." : "F5 leaves.";
                return waits switch
                {
                    "save" when host => "The server could not save. Choose in the launcher: Retry, or End at checkpoint.",
                    "save" when CanRetry => pad ? "The server could not save. L1 + R1 + D-pad: Right tries again, Left leaves." : "The server could not save. F2 tries again, F5 leaves.",
                    "save" => "The server could not save. The host decides what to do.",
                    "saving" => "The server is trying to save again...",
                    "rollback" when host => "The last room saves are damaged. Choose in the launcher how to go on.",
                    "rollback" => "The last room saves are damaged. The host decides. " + leave,
                    "loading" => host ? "The co-op world is loading again..." : "The host has decided. The co-op world is loading again...",
                    _ => host ? "The co-op server needs your decision. Look in the launcher." : "The co-op server waits for the host's decision. " + leave,
                };
            }
        }

        static void Set(string now)
        {
            if (now == waits) return;
            Plugin.L.LogInfo($"[host] the server waits for: {(now.Length > 0 ? now : "nothing")}");
            bool saved = waits == "saving" && now.Length == 0;
            waits = now; said = null;
            if (now != "save") want = false;
            if (saved) SteamLobby.Report("The server has saved again.");
        }
        internal static void Told(Dictionary<string, string> told) { int.TryParse(JoinTerms.Get(told, "fault"), out fault); byLines = true; Set(JoinTerms.Get(told, "waits")); }
        internal static void Heard(string word, float now) { heldAt = now; byLines = false; Set(word); }
        // The server answered as a ready one.
        internal static void Answered() { heldAt = 0; if (!byLines) Set(""); }
        internal static void Forget() { heldAt = 0; byLines = false; want = false; Set(""); }

        internal static void Retry() { if (want) return; want = true; wantFault = fault; tries = 0; next = 0; }
        internal static bool Due(float now, out int forFault)
        {
            forFault = wantFault;
            if (!want) return false;
            if (!CanRetry || fault != wantFault) { want = false; return false; }
            if (now < next) return false;
            if (tries++ == 4) { want = false; SteamLobby.Report("The co-op server did not answer. Try again."); return false; }
            next = now + 2;
            return true;
        }

        // Every frame: said once, then shown again every ten seconds for as long as the server waits.
        internal static void Tick()
        {
            if (waits.Length == 0) return;
            float now = Time.realtimeSinceStartup;
            if (!byLines && !Held(now)) { Set(""); return; }
            if (Line is not { } line) return;
            if (line != said) { said = line; SteamLobby.Report(line); }
            else if (now < nextSay) return;
            else SteamLobby.Remind(line);
            nextSay = now + 10;
        }
    }

    // The server's side.
    internal static partial class ServerMode
    {
        static bool saveRetrying, hostDecided;
        internal static int SaveFault { get; private set; }
        internal static bool SaveWaits => savePaused;
        internal static string Waits =>
            blocked || suspendHold != null ? "recovery"
            : holdReason != null ? stageBackupWaiting != null ? "rollback" : "recovery"
            : savePaused ? "save" : pausedMenu != null ? "menu"
            : saveRetrying ? "saving" : hostDecided && !everReady ? "loading" : "";
        static string toldWaits = "";
        static void SayWaits()
        {
            string now = Waits;
            if (now == toldWaits) return;
            toldWaits = now;
            ServerSlots.TellAll();
        }

        // P1's word from the launcher, or P2's while P1 takes no part (S15). Nothing is discarded: it is the same save, tried again.
        internal static void RetrySave(string who)
        {
            savePaused = false; saveRetrying = true;
            saveAttempts = 0;
            saveRetryAt = 0;
            if (emptySince != 0) emptySince = Time.realtimeSinceStartup;   // the empty session's time stood still for the decision (S11)
            Say($"{who} asked to retry the room checkpoint");
        }
    }

    internal static partial class ServerSlots
    {
        internal static void RetrySave(ulong from, byte[] packet)
        {
            ulong attachment = BitConverter.ToUInt64(packet, 4);
            bool known = ServerAccess.Current(from, attachment, out _, out _) != JoinCode.None && ServerAccess.Counts(attachment);
            var s = known ? slots.FirstOrDefault(x => x.Attachment == attachment && (x.Connected || x.Waiting)) : null;
            string why = s == null ? "it comes from a game without a place"
                : !ServerMode.SaveWaits ? "no failed save waits for a decision"
                : BitConverter.ToInt32(packet, 20) != ServerMode.SaveFault ? "it is late"
                : s.Number != 1 && slots[0].Connected ? "P1 takes part and decides" : null;
            if (why != null) ServerMode.Log($"Failed save: a request{(s == null ? "" : " of " + Name(s))} to try again does nothing: {why}");
            else ServerMode.RetrySave(Name(s));
        }
    }
}
