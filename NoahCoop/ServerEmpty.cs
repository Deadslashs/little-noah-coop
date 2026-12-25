using System;
using System.Globalization;
using System.IO;
using System.Linq;
using Game;
using UnityEngine;

namespace NoahCoop
{
    // Step 13 (S11): the empty session.
    //  - When the last connected player leaves an active session, or its link is lost, the server freezes play: it opens
    //    the game's own system menu, the game's pause, as soon as play is free (not during a scene or a load). It stays
    //    ready, so a returning player can connect; once a player is back, the menu is closed and play goes on.
    //  - v0.5.1-b step 15: the menu is opened through the game's menu state, as for a player. Only that stops time; the menu
    //    alone (MenuManager.Open) stood open while the world ran on. Whatever needs play free lifts the pause first.
    //  - A connected player who waits to come in keeps the session from being empty: nobody takes part, but no timer runs.
    //  - The wait is 15 minutes by default, set by -noah-empty-timeout <minutes> (the launcher's setting; "unlimited"
    //    or 0 never times out). On timeout the server keeps its recovery data and stops cleanly: Save & Quit through
    //    the game's menu where the game allows it (town, a cleared room), otherwise (an uncleared fight, S26) it stops
    //    at its last valid checkpoint, the room's entrance (S47). Either way it records a deliberate exit, so the
    //    watchdog does not restart it.
    //  - Initial waiting is exempt: before any player has connected, an empty server never times out.
    // ServerSlots calls PlayersChanged as players come in and leave (v0.5.1-b step 06). The test driver can also call it
    // (players N) to trigger inactivity directly.
    internal static partial class ServerMode
    {
        static float emptyTimeout = 15 * 60;   // seconds; 0 = unlimited
        static int playersConnected;
        static bool everConnected, frozen, emptyStopping;
        static float emptySince, freezeTries, timeoutSince, liftSince;
        // The pause of the empty session is asked for, stands, or is being lifted. The server is ready all the while.
        static bool pauseOurs, pauseSeen;
        static float pauseAsked;
        internal static string SessionKind(int takingPart) => !everConnected ? "not begun" : playersConnected == 0 ? "empty" : takingPart == 0 ? "inactive" : "active";
        static string emptyStep;

        static void ConfigureEmpty(string[] args)
        {
            string v = Arg(args, "-noah-empty-timeout");
            if (v == null) return;
            if (v.Equals("unlimited", StringComparison.OrdinalIgnoreCase)) { emptyTimeout = 0; return; }
            if (!float.TryParse(v, NumberStyles.Float, CultureInfo.InvariantCulture, out float minutes) || minutes < 0 || minutes > 100000)
                throw new InvalidOperationException("-noah-empty-timeout takes minutes (0 or unlimited for no timeout).");
            emptyTimeout = minutes * 60;
        }

        static string TimeoutText => emptyTimeout == 0 ? "unlimited" : $"{emptyTimeout / 60f:0.##} min";

        // From ServerSlots or the test driver: how many players are connected now.
        internal static void PlayersChanged(int connected)
        {
            int before = playersConnected;
            playersConnected = Math.Max(0, connected);
            if (playersConnected > 0)
            {
                if (!everConnected) Say($"S11: a player connected; the empty-session timeout ({TimeoutText}) applies from now on");
                everConnected = true;
                if (emptySince != 0) Say($"S11: a player is back after {Time.realtimeSinceStartup - emptySince:F0} s; the session is no longer empty");
                emptySince = 0;
                return;
            }
            if (before == 0 && emptySince != 0) return;
            if (!everConnected) { Say("S11: no players connected, but none has connected yet: initial waiting is exempt, no timeout"); return; }
            if (emptyStopping) return;
            emptySince = Time.realtimeSinceStartup;
            Say($"S11: the last player left; the session is empty. Freezing play; " +
                (emptyTimeout == 0 ? "no timeout (unlimited)" : $"stopping cleanly in {TimeoutText} unless a player returns"));
        }

        // The game opens its system menu itself, through its menu state, which stops time.
        static void Pause(GameManager gm, SystemMenu m, float now)
        {
            gm.GetStateTarget().Reserve(new MenuTarget(m.MenuId));
            pauseOurs = true; pauseSeen = false; pauseAsked = now;
        }

        // Lifts the pause. True once play has left the menu state (or no pause of ours was there).
        static bool Unpause(GameManager gm)
        {
            if (!pauseOurs) return true;
            float now = Time.realtimeSinceStartup;
            var m = FindSystemMenu();
            bool open = m != null && m.state == BaseMenu.State.Opened, main = gm.mState.state == GameStateType.Main && !gm.GetStateTarget().IsReserve();
            pauseSeen |= open || gm.mState.state == GameStateType.Menu;
            if (open) { GameMain.GetCurrent().GetMenuMng().Close(m.MenuId, false); return false; }
            if (!main || (!pauseSeen && now - pauseAsked < 2)) return false;   // on its way in or out
            pauseOurs = frozen = false;
            return true;
        }

        // P1's Save & Quit and Give Up need play free, also in an empty session. True while the pause is being lifted for one.
        static bool LiftForStop(GameManager gm, float now)
        {
            if (!pauseOurs || stopStep != StopStep.None || !(File.Exists(SuspendFile) || File.Exists(GiveupFile))) { liftSince = 0; return false; }
            if (liftSince == 0) { liftSince = now; emptyStep = (emptySince != 0 ? "Session empty" : saveHeld ? "Failed save" : "Shared pause") + ": P1 stops hosting"; Say(saveHeld ? "Failed save: the pause is lifted for P1, who asked to stop hosting" : emptySince != 0 ? "S11: P1 asked to stop hosting; the empty session's pause is lifted for it" : "Shared pause: lifted for P1, who asked to stop hosting"); }
            if (!Unpause(gm) && now - liftSince < 10) return true;   // after 10 s the choice itself says why it cannot run
            liftSince = 0; freezeTries = now + 2;
            return false;
        }

        // Called from Tick after the Stop Hosting choices. True while the empty session holds play.
        static bool EmptySession(GameManager gm, float now)
        {
            var m = FindSystemMenu();
            if (emptySince == 0)
            {
                emptyStep = null;
                if (timeoutSince != 0)
                {
                    // A player came back before Save & Quit began: nothing is stopped, play goes on.
                    timeoutSince = 0; emptyStopping = false;
                    Say("S11: a player is back before the timeout's Save & Quit began; hosting continues");
                }
                if (SharedStands || voteLifting) { frozen = saveHeld = false; return false; }   // the players' own pause stands: they end it (S39)
                if (savePaused || saveHeld) return SaveHolds(gm, m, now);
                if (!pauseOurs) return false;
                if (!Unpause(gm)) return true;   // nothing else looks at the menu while it closes
                Say("S11: play resumes (the game's system menu is closed)");
                return false;
            }
            saveHeld = false;   // the empty session holds play from here on, also for a failed save
            if (timeoutSince != 0)
            {
                // The freeze menu is closing: once play is free, Save & Quit runs exactly as P1's Stop Hosting does.
                if (Unpause(gm) && NotNow(gm, false) == null) { timeoutSince = 0; stopReason = "timeout"; Begin("suspend", now); return true; }
                if (now - timeoutSince > 10) { timeoutSince = 0; StopAtCheckpoint($"the empty session timed out, but play did not become free for Save & Quit ({NotNow(gm, false)})", null); }
                return true;
            }
            if (emptyStopping) return stopStep != StopStep.None;
            float left = emptyTimeout == 0 ? float.PositiveInfinity : emptyTimeout - (now - emptySince);
            // v0.5.1-b step 18: a failed save that is tried again needs play free. The freeze comes back once it is saved or has failed again.
            if (saveRetrying && left > 0)
            {
                emptyStep = "Session empty: trying the failed save again";
                bool ours = pauseOurs;
                if (!Unpause(gm)) return true;
                if (ours) Say("S11: the freeze is lifted for the failed save");
                return false;
            }
            bool stands = false;
            if (pauseOurs)
            {
                stands = m != null && m.state == BaseMenu.State.Opened && gm.mState.state == GameStateType.Menu;
                if (stands && !frozen)
                {
                    frozen = pauseSeen = true;
                    Say($"S11: play is frozen in {gm.GetStageMng()?.GetStageId()}/{gm.GetStageMng()?.GetCurrentMapId()} (the game's system menu, its own pause) after {now - emptySince:F1} s");
                }
                // Something else closed it, or it never came: play is free again, so it is asked for again.
                else if (!stands && now - pauseAsked > 2 && gm.mState.state == GameStateType.Main && !gm.GetStateTarget().IsReserve()) { pauseOurs = frozen = false; Say("S11: the pause is gone; asking for it again"); }
            }
            // "Play frozen" is said only while the pause really stands.
            emptyStep = $"Session empty: {(frozen && stands ? "play frozen" : "freezing play")}, waiting for players" +
                (emptyTimeout == 0 ? " (no timeout)" : $" (stops cleanly in {Math.Max(0, left) / 60f:0.0} min)");
            if (!pauseOurs)
            {
                bool late = left <= 0 && !savePaused && !runEnding && !awaitingRoom;
                // A failed save that waits for P1 does not keep the world running (step 18).
                if ((savePaused ? NotFree(gm) : NotNow(gm, false)) != null || m == null || RoomCheckpointDue(gm))
                {
                    // A scene or a load first, or the new room's checkpoint (Step 13 review: a few seconds). The time runs all the
                    // same: a menu the server does not know can keep play from ever being free (step 15).
                    if (!late) return false;
                }
                else if (!late)
                {
                    if (now < freezeTries) return true;
                    freezeTries = now + 2;
                    Pause(gm, m, now);
                    return true;
                }
            }
            if (left > 0 || savePaused) return true;   // a failed save is P1's to decide, not the clock's (S07, S15)
            // Timeout: keep the recovery data and stop cleanly. Save & Quit goes through the same steps as P1's
            // Stop Hosting, from a freshly opened menu, so the game's own menu decides whether it is offered here
            // (town and cleared rooms: yes; an uncleared fight: no, S26). The menu the freeze opened earlier is closed
            // first: on 19 December 2026 it still reported Save & Quit disabled in town after 30 s open, where a
            // freshly opened one offers it (step 10). Where Save & Quit is refused, AbandonStop falls back to the last
            // valid checkpoint.
            emptyStopping = true;
            Say($"S11: the empty session timed out after {TimeoutText} in {Where}: closing the freeze menu, then Save & Quit through the game's menu " +
                $"(the freeze menu reported Save & Quit disabled {m?.bDisableSuspend})");
            emptyStep = "Session empty: its time is over, stopping cleanly";
            Unpause(gm);
            timeoutSince = now;
            return true;
        }

        // S07 (v0.5.1-b step 18, correction): with players there, a failed save that waits for a decision holds play as well, through the
        // same pause of the game. It is lifted for another try, which needs play free, and stays away once the save is there. The
        // players' own games stand still the whole time (HostDecision.Holds). True while it holds play or is on its way in or out.
        static bool saveHeld;
        static float saveLift;
        static bool SaveHolds(GameManager gm, SystemMenu m, float now)
        {
            if (!savePaused)
            {
                if (saveLift == 0) saveLift = now;
                bool lifted = Unpause(gm);
                // After three seconds something else holds play: it is judged like any other menu.
                if (!lifted && (now - saveLift < 3 || (m != null && m.state == BaseMenu.State.Opened))) return true;
                pauseOurs = frozen = saveHeld = false; saveLift = 0;
                Say("Failed save: play is free again " + (saveRetrying ? "for another try" : "on the server"));
                return false;
            }
            saveLift = 0; frozen = false;
            if (pauseOurs)
            {
                saveHeld = true;   // also an empty session's freeze that a returning player finds
                if (m != null && m.state == BaseMenu.State.Opened && gm.mState.state == GameStateType.Menu)
                {
                    if (!pauseSeen) Say($"Failed save: play stands still in {gm.GetStageMng()?.GetStageId()}/{gm.GetStageMng()?.GetCurrentMapId()} (the game's system menu, its own pause)");
                    pauseSeen = true;
                }
                else if (now - pauseAsked > 2 && gm.mState.state == GameStateType.Main && !gm.GetStateTarget().IsReserve()) { pauseOurs = false; Say("Failed save: the pause is gone; asking for it again"); }
                return true;
            }
            if (now < freezeTries || m == null || NotFree(gm) != null) return false;
            Pause(gm, m, now); saveHeld = true;
            return true;
        }

        // Step 13 review: in a run, the room changed and its checkpoint is not saved yet. The freeze waits for it, so the
        // newest room is protected while the session stays empty (the checkpoint follows once the room has settled).
        static bool RoomCheckpointDue(GameManager gm)
        {
            var stage = gm.GetStageMng();
            if (stage == null || !stage.GetDungeonId().IsValid() || awaitingRoom || savePaused) return false;
            // The run's first room has no checkpoint yet: due while its save is being tried (v0.5.1-b step 18).
            if (!haveSavedRoom) return saveAttempts > 0;
            // A new stage's uncleared fight room is not checkpointed until cleared (Step 14): not due, so no wait.
            if (stage.GetStageId() != savedStage && stage.IsNotClearContent()) return false;
            return stage.GetCurrentMapKey() != savedRoom || stage.GetStageId() != savedStage;
        }

        // Stops at the last valid checkpoint, which is kept for the next start (the room's entrance in a run), and
        // writes the session summary P1's next Host Co-op shows (S08) from that checkpoint. by: "P1" for P1's Stop
        // Hosting, null for the empty session's timeout.
        static void StopAtCheckpoint(string why, string by)
        {
            emptyStopping = true;
            Say($"{(by == null ? "S11: " : "Stop Hosting: ")}{why}. Stopping at the last valid checkpoint, which the next start resumes from (the room's entrance in a run)");
            try
            {
                var newest = new[] { ReadGeneration("A", out _), ReadGeneration("B", out _) }.Where(g => g != null).OrderByDescending(g => g.Number).FirstOrDefault();
                if (newest != null) SessionFrom(newest, null);
                else if (File.Exists(Slot))
                {
                    // A new session still in town has no room checkpoint yet: its own first save is what resumes.
                    var bytes = Snapshot(Slot);
                    WriteSession("town", "0 0", Decode(bytes), "the session's first save", File.GetLastWriteTimeUtc(Slot).ToString("O"));
                }
            }
            catch (Exception e) { Say("Could not write the session summary at the timeout: " + Plain(e)); }
            if (by == null)
            {
                SetStatus("stopped", "Stopped: the empty session timed out (last valid checkpoint kept)");
                MarkExit("timeout", "the empty session timed out; stopped at the last valid checkpoint");
            }
            else
            {
                SetStatus("stopped", "Stopped by P1 (the last valid checkpoint is kept)");
                MarkExit("stopped", "Stop Hosting by P1; stopped at the last valid checkpoint");
            }
            quitting = true;
            Application.Quit();
        }
    }
}
