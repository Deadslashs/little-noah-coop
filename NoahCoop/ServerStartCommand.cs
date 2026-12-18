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
    // A command counts only while the ready server waits in town; one given before that, during a run or while the
    // server waits or is blocked is discarded with a note, so it can never start the next run. One command starts
    // one run; after the run returns to town the server waits for another.
    //
    // Unattended developer tests keep automatic entry (S10) with -noah-dev-autostart, which the launcher never passes.
    //
    // In normal hosting, any other request to enter a dungeon from town is refused at the game's own state request
    // (GameStateTarget.Reserve, the same point where the mod refuses a guest's jump). That covers the test driver
    // and anything else that would start a run. Loading a save suspended inside a dungeon also asks for EnterDungeon,
    // but from the title screen, before the game has started in town, so it is never refused.
    internal static partial class ServerMode
    {
        static bool devAutostart, ownStart;
        static string StartFile => Path.Combine(profile, "NoahServer.start");
        static int runsStarted;

        // A start command left from before this server reached its profile is never used.
        static void DiscardStaleStart()
        {
            if (devAutostart || profile == null) return;
            try
            {
                if (!File.Exists(StartFile)) return;
                File.Delete(StartFile);
                Say("Discarded a start command left in the profile before this server started. Give it again once the server waits in town");
            }
            catch (Exception e) when (e is IOException or UnauthorizedAccessException) { Say("Could not discard an old start command: " + e.Message); }
        }

        static bool InTownIdle(GameManager gm) =>
            gm != null && !gm.WasCollected && gm.GetStageMng() is { } st && !st.GetDungeonId().IsValid() && gm.IsGameStarted() &&
            !gm.IsLoading() && gm.mState.state == GameStateType.Main && gm.IsFreePlay() && !gm.GetStateTarget().IsReserve();

        // Called every tick: a command given while the server cannot start a run is discarded, never kept for later.
        static void ScreenStartCommand(GameManager gm)
        {
            if (devAutostart || !profileVerified) return;
            try
            {
                if (!File.Exists(StartFile)) return;
                string why = blocked ? "initialization is blocked"
                    : AwaitingHost ? "the server is waiting for P1's save"
                    : pausedMenu != null ? "a menu the server does not know is open"
                    : gm == null || gm.WasCollected || !gm.IsGameStarted() || !initialized ? "the server has not reached town yet"
                    : gm.GetStageMng() is { } st && st.GetDungeonId().IsValid() ? "a run is in progress"
                    : null;
                if (why == null) return;   // in town: EnterDungeon takes it once the server is ready and settled
                File.Delete(StartFile);
                Say($"Start command ignored: {why}. Give it again once the server waits in town");
            }
            catch (Exception e) when (e is IOException or UnauthorizedAccessException) { Say("Could not read the start command: " + e.Message); }
        }

        // True once when P1's start command is there; the command is used up.
        static bool TakeStartCommand()
        {
            try
            {
                if (!File.Exists(StartFile)) return false;
                File.Delete(StartFile);
                return true;
            }
            catch (Exception e) when (e is IOException or UnauthorizedAccessException) { Say("Could not take the start command: " + e.Message); return false; }
        }

        static void ReserveOwnDungeon(int seed)
        {
            ownStart = true;
            try { GameUtility.ReserveDungeon(dungeon, seed); }
            finally { ownStart = false; }
        }

        [HarmonyPrefix, HarmonyPatch(typeof(GameStateTarget), nameof(GameStateTarget.Reserve))]
        static bool GuardEntry(BaseStateTarget __0)
        {
            if (devAutostart || ownStart || __0 == null || __0.Type != StateTargetType.EnterDungeon) return true;
            var gm = ProbeBehaviour.Manager;
            // Only a request made while the game is already started outside a dungeon is a new run.
            bool fromTown = gm != null && !gm.WasCollected && gm.IsGameStarted() && gm.GetStageMng() is { } st && !st.GetDungeonId().IsValid();
            if (!fromTown) return true;
            Say("Refused a dungeon start that P1 did not command (S02). The server stays in town");
            return false;
        }
    }
}
