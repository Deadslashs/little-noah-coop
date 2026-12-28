using System;
using System.Diagnostics;
using System.IO;
using System.Threading;
using Game;
using Game.Core;
using GR;
using UnityEngine;

namespace NoahCoop
{
    // Step 06 (S09, S17, S23, S37): one server per host, startup progress, readiness and prompt identity.
    internal static partial class ServerMode
    {
        // ---- One server per host (S23) ----
        // A named system mutex: Windows releases it when the owning process ends, however it ends, so a crash
        // can never leave a lock that blocks the next start. The lock file beside it only says who holds it.
        const string LockName = @"Global\NoahCoopServer";
        static Mutex hostLock;
        static string LockFile => Path.Combine(BepInEx.Paths.BepInExRootPath, "NoahCoop-server.lock");

        static void AcquireHostLock()
        {
            string previous = null;
            try { if (File.Exists(LockFile)) previous = File.ReadAllText(LockFile).Trim(); } catch { }
            hostLock = new Mutex(false, LockName);
            bool owned, abandoned = false;
            try { owned = hostLock.WaitOne(0); }
            catch (AbandonedMutexException) { owned = true; abandoned = true; }
            if (!owned)
            {
                hostLock.Dispose(); hostLock = null;
                string who = previous != null && HolderAlive(previous) ? previous : "another process (no matching lock record)";
                Say($"Another co-op server is already running on this PC: {who}. This start was refused and changed nothing. Stop that server first.");
                throw new InvalidOperationException("A co-op server is already running on this PC.");
            }
            if (abandoned) Say($"Cleared a stale server lock: the previous server ({previous ?? "no lock record"}) ended without releasing it");
            else if (previous != null) Say($"Cleared a stale lock record ({previous}): its server is no longer running");
            WriteLockRecord();
            Application.quitting += (Action)ReleaseHostLock;
        }

        static bool HolderAlive(string record)
        {
            // record: pid=<n> started=<utc> profile=<path>
            foreach (var part in record.Split(' '))
                if (part.StartsWith("pid=") && int.TryParse(part.Substring(4), out int pid))
                    try { using var p = Process.GetProcessById(pid); return !p.HasExited; } catch { return false; }
            return false;
        }

        static void WriteLockRecord()
        {
            try
            {
                using var me = Process.GetCurrentProcess();
                string record = $"pid={me.Id} started={DateTime.UtcNow:O} profile={profile ?? "(session)"}";
                File.WriteAllText(LockFile + ".tmp", record + Environment.NewLine);
                File.Move(LockFile + ".tmp", LockFile, true);
            }
            catch (Exception e) { Say("Could not write the server lock record: " + e.Message); }
        }

        internal static void ReleaseHostLock()
        {
            if (hostLock == null) return;
            Ready = false;
            // Startup can fail with profile still pointing at a rejected directory.
            // Finish writing the verified profile before another server can own it.
            // An intentional stop (Save & Quit, Give Up, P1's end) already published its reason: keep it for the launcher.
            if (profileVerified && statusLine?.StartsWith("stopped|") != true) SetStatus("stopped", "Server stopped");
            try { File.Delete(LockFile); } catch { }
            try { hostLock.ReleaseMutex(); } catch { }
            hostLock.Dispose(); hostLock = null;
        }

        // ---- Startup progress and readiness (S09) ----
        // The server is ready to admit players only when every check holds at once: its saves stay in the
        // isolated profile, the world is initialized and validated, it is in town with play free, its Noah is
        // kept out of play, no menu blocks play and Steam's anonymous login is up. A Steam ID alone is not
        // enough: players' hellos are declined until then. Progress goes to the log and to
        // NoahServer-status.txt in the profile (state, step, time), for the launcher.
        internal static bool Ready { get; private set; }
        // v0.5.1-b step 13 (S32): every other check holds and only the server's Steam login (or its published ID) is missing.
        // Nobody new comes in then, but whoever Steam had confirmed before plays on while the link works.
        internal static bool SteamAway { get; private set; }
        static bool everReady, reachedTown;
        // v0.5.1-b step 03 (S09): checked live, not only at startup. If the game's save path ever leaves the isolated
        // profile, the server stops admitting players and does nothing further (Tick) until it points back.
        static bool SavesIsolated => string.Equals(SaveSystemWindows.PersistentDataPath, profile, StringComparison.OrdinalIgnoreCase);
        static string statusLine;
        internal static string StatusStep => statusLine?.Replace("|", ": ") ?? "starting";
        static string StatusFile => Path.Combine(profile, "NoahServer-status.txt");

        static string statusParty, statusSince;
        static void SetStatus(string state, string step)
        {
            string line = $"{state}|{step}";
            string party = ServerSlots.Published;   // step 07: the launcher shows P1 who is here and whether P2 is ready
            if (profile == null || (line == statusLine && party == statusParty)) return;
            if (line != statusLine) { statusLine = line; statusSince = DateTime.UtcNow.ToString("O"); Say(state == "starting" ? $"Startup: {step}" : $"Status {state}: {step}"); }
            statusParty = party;
            if (!profileVerified) return;
            try
            {
                string text = $"state={state}{Environment.NewLine}step={step}{Environment.NewLine}{party}since={statusSince}{Environment.NewLine}";
                var temp = StatusFile + "." + Guid.NewGuid().ToString("N") + ".tmp";
                File.WriteAllText(temp, text);
                File.Move(temp, StatusFile, true);
            }
            catch (Exception e) { Say("Could not publish server status: " + e.Message); }
        }

        // Called every frame from Tick, before anything can return early.
        static void UpdateReadiness(GameManager gm)
        {
            Ready = SteamAway = false;
            AcceptingStart = false;
            // Any state other than ready and idle in town restarts the 4-second settling period (step 08).
            float idleBefore = townIdleSince;
            townIdleSince = 0;
            bool inGame = gm != null && !gm.WasCollected;
            bool inTown = inGame && gm.GetStageMng() is { } st && !st.GetDungeonId().IsValid() && gm.IsGameStarted() &&
                          !gm.IsLoading() && gm.mState.state == GameStateType.Main && gm.IsFreePlay();
            bool settled = inGame && gm.IsGameStarted() && !gm.IsLoading() && gm.mState.state == GameStateType.Main;
            // A fresh world starts in town; a resumed one starts in its saved stage and room (S09, S05).
            if (initialized && !awaitingRoom && (inTown || (settled && haveSavedRoom))) reachedTown = true;
            string step;
            if (blocked) { Ready = false; SetStatus("blocked", "World initialization blocked; see the server log"); return; }
            if (profileVerified && !SavesIsolated) { SetStatus(everReady ? "unavailable" : "starting", "Saves do not point to the isolated folder"); return; }
            // Waiting is published only once the save folder is verified; until then the status file cannot be written.
            if (AwaitingHost && profileVerified) { Ready = false; SetStatus("waiting", awaitReason); return; }
            if (holdReason != null && profileVerified) { Ready = false; SetStatus("blocked", holdReason); return; }
            if (suspendHold != null) { Ready = false; SetStatus("blocked", suspendHold); return; }
            if (savePaused) { Ready = false; SetStatus("paused", "Waiting for P1: saving failed; retry or end at the last valid checkpoint"); return; }
            if (pausedMenu != null) { Ready = false; SetStatus("paused", $"Waiting for P1: a menu the server does not know is open ({pausedMenu})"); return; }
            if (!profileVerified) step = "Checking the isolated save folder";
            else if (!inGame || !gm.IsGameStarted()) step = choseSlot ? "Loading the server's world" : startedTitle ? "Opening the server's save slot" : "Starting the game";
            else if (!initialized) step = "Validating the world";
            else if (awaitingRoom || !reachedTown) step = "Going to town or the saved room";
            // Do not wait for ClosePrompts' grace period or its first identity check.
            else if (gm.mState.state == GameStateType.Menu && !pauseOurs) step = "Checking a blocking menu";
            else if (!ServerNoah.KeptOut && !ServerNoah.StageAuditActive) step = "Keeping the server's Noah out of play";
            else if (!ServerSteam.LoggedOn) { step = everReady ? ServerSteam.LossStep : "Logging in to Steam"; SteamAway = everReady && ServerSteam.NetworkAvailable; }
            else if (!ServerSteam.NetworkAvailable) step = "Waiting for Steam networking";
            else if (!ServerSteam.IdPublished) { step = "Publishing the server's Steam ID for the lobby"; SteamAway = everReady; }
            else step = null;
            if (step != null)
            {
                Ready = false;
                SetStatus(everReady ? "unavailable" : "starting", step);
                return;
            }
            // Once ready in town, the server stays ready through its own room changes and loading screens.
            if (!everReady && !settled) return;
            if (!everReady) Say("Server ready: isolated saves, validated world, town, Noah out of play, no blocking menu and Steam login all verified");
            everReady = true;
            Ready = true;
            // Step 08 (S02): commands count only in this state; the status says so.
            float now = UnityEngine.Time.realtimeSinceStartup;
            bool idle = !devAutostart && initialized && !awaitingRoom && !runEnding && pausedMenu == null && emptySince == 0 && InTownIdle(gm);
            townIdleSince = !idle ? 0 : idleBefore == 0 ? now : idleBefore;
            AcceptingStart = idle && now - townIdleSince >= 4 && !discardPending && !Starting;
            if (emptyStep != null) { SetStatus("ready", emptyStep); return; }   // Step 13 (S11): ready for players to return
            if (SharedStands) { SetStatus("ready", PauseText); return; }   // v0.5.1-b step 16
            if (runEnding) { SetStatus("ready", "Ending the run: results and the way back to town"); return; }
            if (giveupToken != null) { SetStatus("ready", "Waiting for P1 to confirm Give Up (NoahServer-giveup.txt)"); return; }
            if (Starting) { SetStatus("ready", "Starting the run: saving who plays it"); return; }
            SetStatus("ready", AcceptingStart ? "Ready: waiting in town for P1's start command" : "Ready for players");
        }

        // ---- Prompts (S17) ----
        // Only prompts verified as harmless notices are answered automatically:
        //  - TutorialMenu, when the content the game opened it with is one of its own tutorials. The game opens
        //    tutorial windows through its menu state with a content ID from its tutorial-window table
        //    (m_tutorialNNNN, triggers TutorialWindow and TutorialWindowDirect) or tutorial table
        //    (tutorialNNNN, TutorialOpen); the window's own TutorialId stays empty (2026-12-17, GetProbe:
        //    m_tutorial0140 opened as its town trigger does paused a server that checked TutorialId only).
        //    18 were closed on servers from 2026-12-14 to 2026-12-16;
        //  - AutoSaveDialogMenu, the game's own auto-save notice (one button, no choice).
        // Every other menu that holds play, including DialogMenu (the game also uses it to confirm Give Up)
        // and menus that were once closed blindly but never seen on a server (TutorialAllMenu, UnlockAttrMenu,
        // SummonGetMulti, CommonWindow, MonsterHouseMenu), pauses the server: it logs the menu's identity,
        // marks itself unavailable and presses nothing until the menu closes. In 250 logged server reports of
        // play held in a dungeon, no other menu was open during ordinary play, so every open menu counts.
        static string pausedMenu;
        static bool knownPromptSeen;

        static string Text(TMPro.TMP_Text t)
        {
            try { var s = t?.text; return string.IsNullOrEmpty(s) ? "" : s.Replace('\n', ' ').Replace('\r', ' ').Trim(); } catch { return "?"; }
        }

        static string Identity(BaseMenu m)
        {
            string name = m.GetIl2CppType().Name;
            string id = $"{name} id {m.MenuId} state {m.state}";
            try
            {
                if (m.TryCast<DialogMenu>() is { } d)
                {
                    string handler = "none";
                    try { if (d.mHandler != null) handler = new Il2CppSystem.Object(d.mHandler.Pointer).GetIl2CppType().Name; } catch { }
                    id += $", title \"{Text(d.TitleText)}\", message \"{Text(d.MessageText)}\", handler {handler}";
                }
                else if (m.TryCast<TutorialMenu>() is { } t) id += $", tutorial {TutorialContent(t)}";
                else if (m.TryCast<CommonWindow>() is { } c) id += $", content {c.CurrentMenuId}";
            }
            catch { }
            return id;
        }

        // The menu and content of the game's current menu state, as the game entered it.
        static IntKey128 stateMenu, stateContent;
        [HarmonyLib.HarmonyPostfix, HarmonyLib.HarmonyPatch(typeof(MenuState), nameof(MenuState.Enter))]
        static void RecordMenuState(MenuState __instance)
        {
            try { stateMenu = __instance.menuId; stateContent = __instance.contentId; } catch { }
        }

        static IntKey128 TutorialContent(TutorialMenu t)
        {
            if (t.TutorialId.IsValid()) return t.TutorialId;
            return stateMenu == t.MenuId ? stateContent : default;
        }

        static bool KnownTutorial(TutorialMenu t)
        {
            var id = TutorialContent(t);
            if (!id.IsValid()) return false;
            var db = GameDataManager.GetCurrent();
            var windows = db?.TutorialWindowData?.Rows;
            if (windows != null) foreach (var r in windows) if (r != null && r.ID == id) return true;
            var rows = db?.TutorialData?.Rows;
            if (rows != null) foreach (var r in rows) if (r != null && r.ID == id) return true;
            return false;
        }

        // S17 (v0.5.1-b step 20) & S07 (v0.5.2-b step 10): whether a menu stops time is a setting of that menu in the game's data (MenuData.bDisableTimeStop); under
        // the tutorial window the server's world ran on, and during a failed-save retry SystemMenu must lift so Checkpoint can save.
        // Stop the game's clocks directly with the call MenuState uses; windows' own clocks go on so menus and saves still finish.
        static Game.Core.Handle<TimeTag> menuClocks;   // compared with "is null" only: the game's own == reads both sides
        static string clockHoldWhy;
        static void HoldClocks()
        {
            string want = pausedMenu != null ? "Unknown menu" : (savePaused || saveRetrying) ? "Failed save" : null;
            if ((want != null) == (menuClocks is not null) || TimeManager.GetCurrent() is not { } clocks)
            {
                if (want != null && menuClocks is not null) clockHoldWhy = want;
                return;
            }
            if (menuClocks is null)
            {
                menuClocks = clocks.Stop(TimeGroup.Window, 0);
                clockHoldWhy = want;
                Say($"{want}: the world's clocks stand still");
            }
            else
            {
                clocks.SlowEnd(menuClocks, true);
                menuClocks = null;
                Say($"{clockHoldWhy ?? "Unknown menu"}: the world's clocks go on");
                clockHoldWhy = null;
            }
        }

        static void ClosePrompts(GameManager gm, float now)
        {
            if (!gm.IsGameStarted() || gm.mState.state != GameStateType.Menu)
            {
                if (pausedMenu != null) Say($"The unknown menu closed; resuming ({pausedMenu})");
                pausedMenu = null; knownPromptSeen = false; menuSince = 0; promptMenu = IntPtr.Zero; return;
            }
            if (menuSince == 0) menuSince = now;
            var open = new System.Collections.Generic.List<BaseMenu>();
            foreach (var m in UnityEngine.Object.FindObjectsOfType<BaseMenu>())
                if (m != null && m.state != BaseMenu.State.Closed) open.Add(m);

            // A verified prompt is answered only when nothing unverified is open with it.
            TutorialMenu tutorial = null; AutoSaveDialogMenu notice = null;
            var unknown = new System.Collections.Generic.List<string>();
            bool runEnd = false;
            foreach (var m in open)
            {
                if (m.TryCast<TutorialMenu>() is { } t && KnownTutorial(t)) { if (t.state == BaseMenu.State.Opened) tutorial = t; continue; }
                if (m.TryCast<AutoSaveDialogMenu>() is { } a) { if (a.state == BaseMenu.State.Opened) notice = a; continue; }
                if (RunEndMenu(m)) { runEnd = true; continue; }
                if (m.TryCast<MonsterHouseMenu>() is { } mh && ServerEncounters.HasPendingMenu) { ServerEncounters.HandleMenu(mh); continue; }
                unknown.Add(Identity(m));
            }
            if (unknown.Count > 0)
            {
                string ids = string.Join("; ", unknown);
                knownPromptSeen = false;
                if (pausedMenu != ids)
                {
                    pausedMenu = ids;
                    Say($"Play is waiting in a menu the server does not know ({gm.GetStageMng()?.GetStageId()}/{gm.GetStageMng()?.GetCurrentMapId()}): {ids}. " +
                        "Paused: nothing is pressed until P1 resolves it or the server is shut down.");
                }
                return;
            }
            if (pausedMenu != null) { Say($"The unknown menu closed; resuming ({pausedMenu})"); pausedMenu = null; }
            if (tutorial != null || notice != null || runEnd) knownPromptSeen = true;
            if (now - menuSince < 1) return;
            // Step 10: the results screen after any run end, and the menu Give Up leaves open, are pressed through.
            if (runEnd) { PressRunEnd(open, now); return; }
            if (tutorial == null && notice == null)
            {
                // Menu state with nothing open yet (a menu opening or closing): look again shortly.
                return;
            }
            BaseMenu prompt = (BaseMenu)tutorial ?? notice;
            if (prompt.Pointer != promptMenu) { promptMenu = prompt.Pointer; promptTries = 0; }
            promptTries++;
            if (tutorial != null)
            {
                // Without graphics a tutorial page never finishes loading (2026-12-14: it stayed "loading"
                // for minutes, its loading flag cleared or not), and its exit handler alone left it open.
                // So give it 3 s, then alternate between turning a page (while pages remain) and setting
                // its exit flag. Closing it outright (Close) shut the menu but left the game waiting in its
                // menu state with nothing open (2026-12-14), so that is never done. The game reuses one
                // tutorial menu, so the try count restarts whenever play leaves the menu state.
                bool loading = tutorial.IsLoading();
                if (loading && promptTries <= 6) { menuSince = now - .5f; return; }
                string state = $"page {tutorial.CurrentPage + 1}/{tutorial.PageNum}, loading {loading}, exit flag {tutorial.bExit}, menu {tutorial.state}";
                string step = tutorial.CurrentPage < tutorial.PageNum - 1 && promptTries % 2 == 0 ? "next page" : "exit flag";
                if (promptTries <= 14 || promptTries % 20 == 0)
                    Say($"Closing a verified prompt nobody is there to answer: {Identity(tutorial)} ({gm.GetStageMng()?.GetCurrentMapId()}), try {promptTries}, {state}: {step}");
                if (step == "next page") tutorial.NextPage();
                else { tutorial.bExit = true; tutorial.Game_IDialogHandler_OnExitDialog(); }
                menuSince = now + .5f;
                return;
            }
            Say($"Closing a verified prompt nobody is there to answer: {Identity(notice)} ({gm.GetStageMng()?.GetCurrentMapId()}), try {promptTries}");
            notice.OnClick();
            menuSince = now + 1;   // give it a moment to close before looking again
        }
    }
}
