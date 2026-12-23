using System;
using System.IO;
using Game;
using Game.Core;
using HarmonyLib;

namespace NoahCoop
{
    // Step 08 (S02, S10): runs start on command.
    //
    // Normal hosting never starts a dungeon by itself. It waits in town until P1 gives a start command: the file
    // NoahServer.start in the server's profile (the launcher writes it in step 13, as it writes NoahServer.retry).
    // A command counts only while the status file says "Ready: waiting in town for P1's start command" (AcceptingStart,
    // set by UpdateReadiness: ready, in town, free, settled for 4 seconds). In every other state (starting, loading,
    // waiting for P1's save, blocked, a menu open or being identified, Steam or networking down, in a run or on the
    // way back to town) a command is discarded with the reason, so it can never start a later run. A command that
    // cannot be discarded (locked) blocks all starts until it is. One command starts one run; after the run returns
    // to town the server waits for another.
    //
    // Unattended developer tests keep automatic entry (S10) with -noah-dev-autostart, which the launcher never passes.
    //
    // In normal hosting, any other request to enter a dungeon from town is refused at the game's own state request
    // (GameStateTarget.Reserve, the same point where the mod refuses a guest's jump). That covers the test driver
    // and anything else that would start a run. Loading a save suspended inside a dungeon also asks for EnterDungeon,
    // but from the title screen, before the game has started in town, so it is never refused.
    internal static partial class ServerMode
    {
        static bool devAutostart, ownStart, discardPending, AcceptingStart, takeWarned;
        static float townIdleSince, discardNext;
        static string StartFile => Path.Combine(profile, "NoahServer.start");
        static int runsStarted;

        // A start command left from before this server reached its profile is never used. Called at startup and when
        // the server moves from the waiting profile to the slot session; a locked command in the waiting profile stays
        // there, unread, and no longer blocks starts.
        static void DiscardStaleStart()
        {
            if (devAutostart || profile == null) return;
            if (discardPending)
            {
                Say("The locked start command stays in the waiting profile, which the server no longer reads");
                discardPending = false;
            }
            if (File.Exists(StartFile)) Discard("it was left in the profile before this server started");
        }

        // Delete a command that must not count. Until that succeeds, no command is accepted (a locked file could
        // otherwise be read as a new command later).
        static void Discard(string why)
        {
            float now = UnityEngine.Time.realtimeSinceStartup;
            if (discardPending && now < discardNext) return;   // a locked file is retried once a second
            discardNext = now + 1;
            try
            {
                File.Delete(StartFile);
                if (discardPending) Say("The start command that could not be removed is now discarded");
                else Say($"Start command ignored: {why}. Give it again once the server waits in town");
                discardPending = false;
            }
            catch (Exception e) when (e is IOException or UnauthorizedAccessException)
            {
                if (!discardPending) Say($"Start command ignored ({why}) but it cannot be removed ({e.Message.TrimEnd('.')}). No run starts until it is");
                discardPending = true;
            }
        }

        static bool InTownIdle(GameManager gm) =>
            gm != null && !gm.WasCollected && gm.GetStageMng() is { } st && !st.GetDungeonId().IsValid() && gm.IsGameStarted() &&
            !gm.IsLoading() && gm.mState.state == GameStateType.Main && gm.IsFreePlay() && !gm.GetStateTarget().IsReserve();

        // Called every frame, after UpdateReadiness: a command given while the server is not waiting in town is
        // discarded, never kept for later.
        static void ScreenStartCommand(GameManager gm)
        {
            FollowWaiting();
            if (Starting && (!Ready || Stopping || pausedMenu != null || emptySince != 0 || !InTownIdle(gm))) StartFails("the server no longer waits in town");
            if (gameStart && !AcceptingStart) { gameStart = false; Say("P1's start command came too late: the server no longer waits in town"); }
            if (devAutostart || !profileVerified || profile == null) return;
            if (!File.Exists(StartFile))
            {
                // A command the server could not remove that has since gone (removed by someone else) no longer blocks.
                if (discardPending) Say("The start command that could not be removed is gone. A new command counts once the server waits in town");
                discardPending = false;
                return;
            }
            if (AcceptingStart && !discardPending) return;   // EnterDungeon takes it this tick
            string why = discardPending ? "it is still locked"
                : blocked ? "initialization is blocked"
                : AwaitingHost ? "the server is waiting for P1's save"
                : pausedMenu != null ? "a menu the server does not know is open"
                : gm == null || !gm.IsGameStarted() || !initialized ? "the server has not reached town yet"
                : gm.GetStageMng() is { } st && st.GetDungeonId().IsValid() ? "a run is in progress"
                : Starting ? "a run is about to start"
                : !Ready ? "the server is not ready (" + (statusLine ?? "").Replace("|", ": ") + ")"
                : "the server is not waiting in town yet";
            Discard(why);
        }

        // True once when P1's start command is there; the command is used up.
        static bool TakeStartCommand()
        {
            if (!AcceptingStart || discardPending) return false;
            if (gameStart) { gameStart = false; Wait = 0; return true; }   // one command per waiting period
            try
            {
                if (!File.Exists(StartFile)) return false;
                File.Delete(StartFile);   // used up before the run starts: a second write is a new command
                takeWarned = false;
                Wait = 0;
                return true;
            }
            catch (Exception e) when (e is IOException or UnauthorizedAccessException)
            {
                // Given while waiting, so still valid: tried again next frame. If the server stops waiting first, the
                // screen discards it like any other.
                if (!takeWarned) Say("The start command is still being written or is locked; trying again: " + e.Message);
                takeWarned = true;
                return false;
            }
        }

        // A start command that is taken but not begun: the record of who plays (S16) is written first. While that fails it is
        // tried again every second. After 10 s, or as soon as the server no longer waits in town, the start is off and P1 is
        // told; the command is used up either way.
        static float startUntil, startNext;
        static int startSeed;
        internal static int FailedStarts { get; private set; }
        static bool Starting => startUntil != 0;
        static void Begin(float now)
        {
            if (now < startNext) return;
            string problem = ServerSlots.RunStarts($"{Key(dungeon)} {startSeed}");
            if (problem != null)
            {
                if (startNext == 0) Say($"Slots: who plays this run could not be recorded ({problem}). The run waits for that; trying again for 10 s");
                startNext = now + 1;
                if (now >= startUntil) StartFails("who plays it could not be saved");
                return;
            }
            startUntil = 0; townSince = now;
            runsStarted++;
            Say($"Starting dungeon {dungeon} (seed {startSeed}) " + (devAutostart ? "automatically for a developer test" : $"on P1's start command (run {runsStarted} of this server)"));
            ReserveOwnDungeon(startSeed);
            // A new run starts in the same first room as the last one, with a new seed: forget the last run's saved
            // room, so the new run's first room is checkpointed instead of skipped as already saved.
            haveSavedRoom = false; roomSince = 0;
        }
        static void ReserveOwnDungeon(int seed)
        {
            ownStart = true;
            try { GameUtility.ReserveDungeon(dungeon, seed); }
            finally { ownStart = false; }
        }
        static void StartFails(string why)
        {
            startUntil = 0; FailedStarts++;
            townSince = UnityEngine.Time.realtimeSinceStartup;
            Say($"The run did not start: {why}. The server stays in town");
            ServerSlots.TellAll();
        }

        [HarmonyPrefix, HarmonyPatch(typeof(GameStateTarget), nameof(GameStateTarget.Reserve))]
        static bool GuardEntry(BaseStateTarget __0)
        {
            // Template mode (step 13) is the game's own new file entering its tutorial, not a run: S02 does not apply.
            if (devAutostart || ownStart || MakingTemplate || __0 == null || __0.Type != StateTargetType.EnterDungeon) return true;
            var gm = ProbeBehaviour.Manager;
            // Only a request made while the game is already started outside a dungeon is a new run.
            bool fromTown = gm != null && !gm.WasCollected && gm.IsGameStarted() && gm.GetStageMng() is { } st && !st.GetDungeonId().IsValid();
            if (!fromTown) return true;
            Say("Refused a dungeon start that P1 did not command (S02). The server stays in town");
            return false;
        }
    }
}
