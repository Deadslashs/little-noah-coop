using System;
using System.IO;
using Game;
using Game.Core;
using GR;
using HarmonyLib;
using UnityEngine;

namespace NoahCoop
{
    //   LittleNoah.exe -batchmode -nographics -noah-server <profile folder> [-noah-seed <P1 save file>]
    //                  [-noah-template <slot SHA256> -noah-system-template <system SHA256>]
    //                  [-noah-dungeon <id>] [-noah-port <game port, default 27035>]
    // from its own game copy (SpacewarTest\New-ServerCopy.ps1), which has Unity audio disabled.
    // It keeps its saves only in <profile folder>, never in either player's save folder, and quits
    // if it cannot. With -noah-seed, the first load copies only P1's world progress (story phase,
    // world flags, difficulty) into the fresh profile; P1's personal stats, inventory,
    // unlocks, currency and achievements are not copied. Later starts load the server's own save.
    // Then it plays on with nobody at the controls: through the title, load and notice menus to
    // town, and into a dungeon that the world progress has opened (ChooseRoute). Its own Noah takes no
    // part in play (ServerNoah). Steam: an anonymous game server login in this process (ServerSteam).
    // Story scenes are pressed through as a player would (StoryScenes), and a world report of what this
    // world opens is logged once per fresh start (ServerWorld).
    internal static partial class ServerMode
    {
        internal static bool Active { get; private set; }
        internal static string Profile => profile;
        // The current map, for the server's answer to a player's hello (ServerSteam).
        internal static string Where { get; private set; } = "title";
        static string profile, seedFile, marker;
        static IntKey128 dungeon;
        static string askedDungeon;
        static bool profileVerified, startedTitle, choseSlot, entered, refreshingHeader;
        static float next, townSince, titleNext, loadSince, reportNext;

        static int slotIndex = -1;
        static IntKey128 savedRoom, savedStage; static bool haveSavedRoom;   // a room key can be 0, so "none yet" is kept apart
        // Room keys are numbered within a stage: the first room of the next stage can have the same key as the
        // last room saved in this one (found 2026-12-14 crossing stage ends), so a room is its stage and its key.
        static float roomSince;
        static readonly string trace = Path.Combine(BepInEx.Paths.BepInExRootPath, "NoahCoop-server.log");

        // Server lines also go straight to their own file: the BepInEx log loses its last lines when the game crashes.
        static void Say(string line)
        {
            Plugin.L.LogInfo("[server] " + line);
            try { File.AppendAllText(trace, $"{DateTime.UtcNow:O} {line}{Environment.NewLine}"); } catch { }
        }
        internal static void Log(string line) => Say(line);
        static ushort steamPort;

        static string Arg(string[] args, string name)
        {
            int i = Array.IndexOf(args, name);
            return i >= 0 && i + 1 < args.Length ? args[i + 1] : null;
        }

        internal static void Init(Harmony h)
        {
            var args = Environment.GetCommandLineArgs();
            foreach (var flag in new[] { "-noah-server", "-noah-sessions" })
                if (Array.IndexOf(args, flag) >= 0 &&
                    (string.IsNullOrWhiteSpace(Arg(args, flag)) || Arg(args, flag).StartsWith("-")))
                    throw new InvalidOperationException($"Missing directory for {flag}.");
            profile = Arg(args, "-noah-server");
            // Step 06 (S23): one server per PC, checked before anything reads or writes a profile.
            if (profile != null || Arg(args, "-noah-sessions") != null) AcquireHostLock();
            if (Arg(args, "-noah-sessions") != null)
            {
                // Step 05: the profile comes from P1's slot session, never from a direct path.
                if (profile != null) throw new InvalidOperationException("Use either -noah-server or -noah-sessions, not both.");
                profile = ResolveSession(args);
            }
            if (profile == null) return;
            Active = true;
            profile = Path.TrimEndingDirectorySeparator(Path.GetFullPath(profile));
            CheckProfileFolder(profile);
            marker = Path.Combine(profile, "NoahServer.txt");
            seedFile = Arg(args, "-noah-seed");
            askedDungeon = Arg(args, "-noah-dungeon");
            devAutostart = Array.IndexOf(args, "-noah-dev-autostart") >= 0;
            ConfigureTemplate(args);
            ConfigureEmpty(args);
            ConfigureWorld(args);
            ConfigureHeartbeat(args);
            awaitingRoom = expectExisting && RecordedRunRoom();
            if (SessionSlotDir != null) WriteLockRecord();
            Say($"Server mode. Profile {profile}; batch={Application.isBatchMode}; " +
                             (File.Exists(marker) ? "loading its own save" : seedFile != null ? "seeding from P1's world data" : "no seed supplied") +
                             $"; dungeon {askedDungeon ?? "chosen from the unlocked routes"}; " +
                             (devAutostart ? "developer test: runs start automatically (S10)" : "runs start only on P1's start command (S02)"));
            DiscardStaleStart();
            if (profile != null) DiscardStaleStop();
            steamPort = ushort.TryParse(Arg(args, "-noah-port"), out var port) ? port : (ushort)27035;
            h.PatchAll(typeof(ServerMode));
            h.PatchAll(typeof(ServerNoah));
            h.PatchAll(typeof(ServerSlots.EnemyAiPatches));
            Redirect();
            Application.quitting += (Action)ServerSteam.Stop;
        }

        static void CheckProfileFolder(string folder)
        {
            var personal = Path.TrimEndingDirectorySeparator(Path.GetFullPath(Application.persistentDataPath));
            if (folder.Equals(personal, StringComparison.OrdinalIgnoreCase) ||
                folder.StartsWith(personal + Path.DirectorySeparatorChar, StringComparison.OrdinalIgnoreCase))
                throw new InvalidOperationException("The server cannot use a personal save directory.");
            for (var dir = new DirectoryInfo(folder); dir != null; dir = dir.Parent)
                if (dir.Exists && (dir.Attributes & FileAttributes.ReparsePoint) != 0)
                    throw new InvalidOperationException("The server profile must not be redirected through a link.");
            Directory.CreateDirectory(folder);
            foreach (var file in new DirectoryInfo(folder).EnumerateFiles("*.sav"))
                if ((file.Attributes & FileAttributes.ReparsePoint) != 0)
                    throw new InvalidOperationException("A server save must not link to another profile.");
        }

        // Called from the first Update, once Unity's audio settings are readable.
        static bool checkedAudio;
        static void CheckAudio()
        {
            checkedAudio = true;
            bool off = AudioSettings.unityAudioDisabled;
            Say($"Unity audio disabled: {off}");
            if (!off)
            {
                Plugin.L.LogError("[server] This game copy has audio on. Run the server from its own copy (SpacewarTest\\New-ServerCopy.ps1). Quitting.");
                Application.Quit();
            }
            if (Application.isBatchMode)
            {
                // Headless -batchmode -nographics disables VSync, which otherwise spins Update at ~450 FPS (~7x FixedUpdate)
                // and breaks CharacterBehaviour ground/Blow-reaction physics timing. Restore the game's native 60 FPS cadence.
                QualitySettings.vSyncCount = 0;
                Application.targetFrameRate = 60;
                Say($"Batch frame rate set to native {Application.targetFrameRate} FPS (vSync={QualitySettings.vSyncCount})");
            }
        }

        [HarmonyPrefix, HarmonyPatch(typeof(SaveSystemWindows), nameof(SaveSystemWindows.Awake))]
        static void Redirect() => SaveSystemWindows.PersistentDataPath = profile;

        [HarmonyPostfix, HarmonyPatch(typeof(SaveSystemWindows), nameof(SaveSystemWindows.Awake))]
        static void CheckProfile()
        {
            Redirect();
            var probe = new SaveDescriptor("NoahServerProbe.sav", 0, false);
            string path = Path.GetFullPath(SaveSystemWindows.GetSaveDataPath(ref probe));
            profileVerified = path.StartsWith(profile + Path.DirectorySeparatorChar, StringComparison.OrdinalIgnoreCase);
            Say($"Save path verified={profileVerified}: {path}");
            if (!profileVerified) { Plugin.L.LogError("[server] Saves would leave the server profile. Quitting."); Application.Quit(); }
        }

        // The server has no Steam achievements of its own; never report any.
        [HarmonyPrefix, HarmonyPatch(typeof(SteamAchievementsService), nameof(SteamAchievementsService.OnAchievementUpdate))]
        static bool NoAchievement(ref bool __result) { __result = true; return false; }
        [HarmonyPrefix, HarmonyPatch(typeof(SteamAchievementsService), nameof(SteamAchievementsService.ResetAchievements))]
        static bool NoAchievementReset(ref bool __result) { __result = true; return false; }

        static T OpenMenu<T>() where T : BaseMenu
        {
            // There can be more than one instance of a menu; take the open one.
            foreach (var menu in UnityEngine.Object.FindObjectsOfType<T>())
                if (menu != null && menu.state == BaseMenu.State.Opened) return menu;
            return null;
        }

        internal static bool CombatHeld =>
            pauseOurs || SharedStands || savePaused || saveRetrying || pausedMenu != null ||
            holdReason != null || suspendHold != null || blocked ||
            (ProbeBehaviour.Manager is { } gm && !gm.WasCollected && gm.mState.state == GameStateType.Menu);

        static bool UrgentPause(GameManager gm, float now) =>
            SharedPause == PauseStep.Agreed || votePausing || voteLifting ||
            (savePaused && (!pauseOurs || !pauseSeen)) || (saveHeld && !savePaused) ||
            (pausedMenu != null && gm.mState.state != GameStateType.Menu) ||
            ((pausedMenu != null || savePaused || saveRetrying) != (menuClocks is not null)) ||
            (emptySince != 0 && !pauseOurs && !frozen && !emptyStopping && now >= freezeTries && NotNow(gm, false) == null && !RoomCheckpointDue(gm)) ||
            (initialized && !blocked && stopStep == StopStep.None && !quitting && !pauseOurs && pausedMenu == null &&
                gm.IsGameStarted() && gm.mState.state == GameStateType.Menu && (menuSince == 0 || (!knownPromptSeen && now - menuSince < .25f)));

        internal static void Tick()
        {
            if (!Active) return;
            if (!checkedAudio) CheckAudio();
            if (Application.isBatchMode && Application.targetFrameRate != 60) { QualitySettings.vSyncCount = 0; Application.targetFrameRate = 60; }
            if (MakingTemplate) { TemplateTick(); return; }   // Step 13: the template run does nothing else
            Heartbeat();
            if (StartupStopChoice()) return;   // Step 13 review: P1's stop before a world, decided by this server
            ServerSteam.Tick(steamPort);
            { var g0 = ProbeBehaviour.Manager; UpdateReadiness(g0 == null || g0.WasCollected ? null : g0); }
            ServerSteam.Answer();
            { var g1 = ProbeBehaviour.Manager; ScreenStartCommand(g1 == null || g1.WasCollected ? null : g1); }
            FollowVotes();
            SayWaits();
            if (profileVerified && !SavesIsolated) return;   // v0.5.1-b step 03: never act, or save, outside the isolated folder
            if (SuspendChoices()) return;   // Step 10: an unverified Save & Quit waits for P1 at the title
            if (CheckpointChoices()) return;   // Step 09: nothing loads while startup recovery waits for P1
            if (!profileVerified || !WorldAvailable()) return;
            PressStory();
            try { ServerNoah.HoldPin(); } catch (Exception e) { Plugin.L.LogWarning("[server] pin: " + e.Message); }
            float now = Time.realtimeSinceStartup;
            { var g2 = ProbeBehaviour.Manager; if (g2 != null && !g2.WasCollected && UrgentPause(g2, now)) next = 0; }
            if (now < next) return;
            next = now + .5f;
            try
            {
                if (!entered && !Ready && now >= reportNext)
                {
                    reportNext = now + 15;
                    // Looking up menus that do not exist yet (difficulty, dialog) during the title scene crashed the game, so report only the step reached.
                    var g = ProbeBehaviour.Manager;
                    Say($"Waiting at {now:F0}s: title pressed={startedTitle} slot chosen={choseSlot}, game " +
                                     (g == null || g.WasCollected ? "not started" : $"{g.mState.state} loading={g.IsLoading()} free={g.IsFreePlay()} event={g.IsEventState()}") +
                        $", story phase {GameMain.GetCurrent()?.GetGameStatus()?.PhaseStatus?.GetPhase()}");
                }
                Menus();
                if (blocked) return;
                var gm = ProbeBehaviour.Manager;
                if (gm == null || gm.WasCollected) return;
                try { var map = gm.GetStageMng()?.GetCurrentMapId().ToString(); if (!string.IsNullOrEmpty(map)) Where = map; } catch { }
                KeepNoahOut(gm);
                ServerNoah.Tick(now);

                if (quitting && stopStep == StopStep.None) return;   // Step 10: an intentional stop is under way; nothing else acts
                // S17: an unknown menu that is gone no longer holds anything, whoever acts next. The empty session below keeps play from here on.
                if (pausedMenu != null && gm.mState.state != GameStateType.Menu) { ClosePrompts(gm, now); HoldClocks(); }
                LateTick(now);   // Step 14 review: a late write of a retried checkpoint (S36), also while frozen (S11)
                if (StopChoices(gm, now)) { HoldClocks(); return; }   // Step 10: the server's own Stop Hosting flow owns the menus
                if (EmptySession(gm, now)) { HoldClocks(); FollowVotes(); SayWaits(); return; }   // Step 13 (S11): an empty session holds play frozen
                if (SharedPauseHolds(gm, now)) { HoldClocks(); FollowVotes(); SayWaits(); return; }   // v0.5.1-b step 16 (S38): so do players who paused together
                ClosePrompts(gm, now);
                HoldClocks();
                if (pausedMenu != null) { FollowVotes(); SayWaits(); return; }   // S17: nothing else acts while an unknown menu holds play
                EnterDungeon(gm, now);
                TownRecord(gm, now);
                if (!initialized) return;
                Checkpoint(gm, now);
                HoldClocks();
                FollowVotes();
                SayWaits();
                StoryScenes(gm, now);
                ReportStuck(gm, now);
            }
            catch (Exception e) { Plugin.L.LogWarning("[server] " + e.Message); next = now + 3; }
        }

        // Title -> load only the validated server slot -> notices.
        static void Menus()
        {
            if (quitting) return;   // Step 10: Save & Quit went to the title; the server stops instead of loading again
            float now = Time.realtimeSinceStartup;
            var title = OpenMenu<TitleMenu>();
            // The title screen ignores a click while it is still appearing, so keep pressing start while it stays open.
            if (title != null && !choseSlot && loadSince == 0 && now >= titleNext)
            {
                titleNext = now + 3;
                Say("Title: start" + (startedTitle ? " (again)" : ""));
                startedTitle = true; title.OnClickStart(); return;
            }
            var load = OpenMenu<LoadMenu>();
            if (load != null && !choseSlot && load.mState == LoadMenu.LoadState.None)
            {
                if (loadSince == 0) { loadSince = now; Say("Load menu open"); }
                var headers = GameMain.GetCurrent()?.GetGameStatus()?.SystemDataStatus?.Header;

                foreach (var slot in load.Slot)
                {
                    if (slot == null || slot.SlotIdx != 0) continue;
                    // The game reads headers during the logo, even while initialization is
                    // blocked. Refresh the cached error after a locked slot becomes readable.
                    var saves = SaveDataManager.GetCurrent();
                    // Step 09: the game read the slot during the logo, before a checkpoint was restored into it (or
                    // while it was locked). Read the restored slot's header again, dropping any finished request.
                    if (slotRestored && !refreshingHeader && saves != null && !saves.IsHeaderLoading())
                    {
                        slotRestored = false;
                        if (saves.mHeaderLoadRequest != null) saves.RemoveHeaderLoadRequest();
                        refreshingHeader = saves.LoadHeader(0);
                        Say(refreshingHeader ? "Refreshing native slot 1 header after the checkpoint restore" : "The native slot 1 header could not be read again after the restore");
                    }
                    if (refreshingHeader && saves != null && !saves.IsHeaderLoading())
                    {
                        refreshingHeader = false;
                        if (saves.mHeaderLoadRequest != null)
                        {
                            var result = saves.DeserializeHeaderData();
                            saves.RemoveHeaderLoadRequest();
                            Say($"Native slot 1 header refreshed: {result}");
                        }
                        slot.UpdateInfo();
                    }
                    if (headers != null && headers.Length > 0 && headers[0].bLoaded &&
                        !refreshingHeader && slot.IsExistData() && !slot.IsErrorData())
                    {
                        choseSlot = true;
                        slotIndex = 0;
                        Say("Load menu: loading slot 1");
                        load.OnClick(slot);
                        return;
                    }
                    if (!reference && !refreshingHeader && now - loadSince < 2 && saves != null &&
                        saves.mHeaderLoadRequest == null && !saves.IsHeaderLoading())
                    {
                        refreshingHeader = saves.LoadHeader(0);
                        if (refreshingHeader) Say("Refreshing native slot 1 header");
                    }
                }
                if (now - loadSince >= 20)
                    BlockWorld("Native load menu rejected slot 1. Preserve the profile and restore a valid copy");
                return;
            }
            var notice = OpenMenu<AutoSaveDialogMenu>();
            if (notice != null) { notice.OnClick(); Say("Auto-save notice closed"); }
        }

        // The server's own Noah is not a player: it cannot be hurt or defeated, and it stays where it spawned.
        static void KeepNoahOut(GameManager gm)
        {
            var me = gm.GetPlayerCtrl()?.Character;
            if (me == null) return;
            var hp = me.Parameter;
            if (hp != null && hp.GetHp() > 0 && hp.GetHp() < hp.GetMaxHp()) hp.SetHp(hp.GetMaxHp());
        }

        // In town and free to move for a few seconds: start the dungeon.
        static void EnterDungeon(GameManager gm, float now)
        {
            var stage = gm.GetStageMng();
            bool inTown = stage != null && !stage.GetDungeonId().IsValid() && gm.IsGameStarted() && !gm.IsLoading() &&
                          gm.mState.state == GameStateType.Main && gm.IsFreePlay() && !gm.GetStateTarget().IsReserve();
            if (!inTown) { townSince = 0; return; }
            if (townSince == 0) { townSince = now; Say($"In town ({stage.GetStageId()}/{stage.GetCurrentMapId()})"); }
            if (!initialized && now - townSince >= 2) { var status = GameMain.GetCurrent()?.GetGameStatus(); if (status != null) InitializeInTown(status); return; }
            if (!initialized) return;
            if (runEnding) return;   // Step 10: the run's end is recorded first (TownRecord)
            if (Starting) { Begin(now); return; }
            if (devAutostart && entered && now - townSince < 30) return;
            if (now - townSince < 4) return;
            if (awaitingRoom)
            {
                BlockWorld("Slot returned to town instead of its recorded dungeon. Preserve the session and check its save");
                return;
            }
            try { MarkTutorialsSeen(); } catch (Exception e) { Say("Marking tutorials seen failed: " + e.Message); }
            // Compare route reports after applying server-only window suppression.

            if (!worldReported) { worldReported = true; try { ServerWorld.Report(Say); } catch (Exception e) { Say("World report failed: " + e.Message); } }
            // Step 08 (S02): normal hosting waits here, ready in town, until P1's start command.
            if (!devAutostart && !TakeStartCommand()) return;
            // Routes are checked again before every run: the world can change between runs.
            if (!ChooseRoute()) { entered = true; townSince = now; return; }
            entered = true; townSince = now;
            startSeed = UnityEngine.Random.Range(1, 0x3fffffff);
            startUntil = now + 10; startNext = 0;
            Begin(now);
        }

        // Dungeons and routes. The story is one dungeon (d0001): a run is a list of stages, and at each
        // step the dungeon offers stage options (StageManager.mDungeonList), which are the routes. The
        // stage table also holds other dungeons (a developer test dungeon, boss mode, the tutorial), so
        // the server only starts a dungeon whose first stage is shown on the world map and is open in this
        // world (the game's own open conditions, over the flags copied from P1). -noah-dungeon picks one
        // of those; by default it is the first in the game's table order. Every candidate is logged.
        static bool ChooseRoute()
        {
            var rows = GameDataManager.GetCurrent()?.StageListData?.Rows;
            if (rows == null) { Say("Routes: the stage table is not loaded"); return false; }
            var open = new System.Collections.Generic.List<IntKey128>();
            var seen = new System.Collections.Generic.List<IntKey128>();
            var notes = new System.Collections.Generic.List<string>();
            foreach (var row in rows)
            {
                if (row == null || row.StageIdx != 0 || !row.DungeonId.IsValid() || seen.Contains(row.DungeonId)) continue;
                seen.Add(row.DungeonId);
                bool ok = row.OpenCondition == ValidConditionType.None ||
                          ValidCondition.CheckCondition(row.OpenCondition, row.OpenConditionTarget, row.OpenConditionParameter);
                bool eligible = ok && row.bWorldMenu && !row.bTutorial && !row.bBossMode;
                notes.Add($"{row.DungeonId} [{row.StageId}] open={ok} world map={row.bWorldMenu} area menu={row.bAreaMenu} tutorial={row.bTutorial} boss mode={row.bBossMode}");
                if (eligible) open.Add(row.DungeonId);
            }
            Say("Dungeons in the stage table: " + string.Join("; ", notes));
            Say($"Dungeons the server may start: {(open.Count > 0 ? string.Join(", ", open) : "none")}");
            if (open.Count == 0) { Say("Routes: no dungeon is open; staying in town"); return false; }
            if (askedDungeon != null)
            {
                var asked = new IntKey128(askedDungeon);
                if (!open.Contains(asked)) { Say($"Routes: {askedDungeon} is not open in this world; staying in town"); return false; }
                dungeon = asked;
            }
            else dungeon = open[0];
            Say($"Dungeon chosen: {dungeon}" + (askedDungeon != null ? " (asked for)" : " (first open on the world map)"));
            return true;
        }

        // Tutorials: every tutorial window the game shows is gated by a world flag named after it
        // (m_tutorial0240 for the stage-goal tutorial, and so on): it appears while the flag is off, and
        // showing it turns the flag on. The server copies those flags from P1 like all world flags, so
        // it showed every tutorial P1 had not seen yet. Nobody reads them on the server, so before each
        // dungeon start it turns on every flag a tutorial window checks, in its own world only; players'
        // games keep their own flags in their own saves. It also lists any other trigger that reads one
        // of these flags, so a side effect would show in the log.
        static bool markedTutorials, worldReported;
        static void MarkTutorialsSeen()
        {
            if (markedTutorials) return;
            var db = GameDataManager.GetCurrent();
            var status = GameMain.GetCurrent()?.GetGameStatus();
            if (db == null || status == null) return;
            markedTutorials = true;
            static bool Window(TriggerRunType t) => t is TriggerRunType.TutorialWindow or TriggerRunType.TutorialWindowDirect;
            var seen = new System.Collections.Generic.List<IntKey128>();
            void Gate(ValidConditionType c, IntKey128 flag) { if (c == ValidConditionType.Equal_GlobalFlag_Off && flag.IsValid() && !seen.Contains(flag)) seen.Add(flag); }
            var map = (System.Collections.Generic.IEnumerable<Game.Database.MapTriggerData>)db.MapTriggerData?.Rows ?? Array.Empty<Game.Database.MapTriggerData>();
            var common = (System.Collections.Generic.IEnumerable<Game.Database.CommonTriggerData>)db.CommonTriggerData?.Rows ?? Array.Empty<Game.Database.CommonTriggerData>();
            var phase = (System.Collections.Generic.IEnumerable<Game.Database.PhaseTriggerData>)db.PhaseTriggerData?.Rows ?? Array.Empty<Game.Database.PhaseTriggerData>();
            foreach (var r in map) if (r != null && Window(r.RunType)) { Gate(r.Condition, r.ConditionTarget); Gate(r.Condition2, r.ConditionTarget2); }
            foreach (var r in common) if (r != null && Window(r.RunType)) { Gate(r.Condition, r.ConditionTarget); Gate(r.Condition2, r.ConditionTarget2); Gate(r.Condition3, r.ConditionTarget3); }
            foreach (var r in phase) if (r != null && Window(r.RunType)) { Gate(r.Condition, r.ConditionTarget); Gate(r.Condition2, r.ConditionTarget2); }
            // Any trigger that is not a tutorial window but reads one of these flags.
            var others = new System.Collections.Generic.List<string>();
            bool Reads(IntKey128 a, IntKey128 b, IntKey128 c) => seen.Contains(a) || seen.Contains(b) || seen.Contains(c);
            foreach (var r in map) if (r != null && !Window(r.RunType) && Reads(r.ConditionTarget, r.ConditionTarget2, default)) others.Add($"{r.ID} ({r.RunType})");
            foreach (var r in common) if (r != null && !Window(r.RunType) && Reads(r.ConditionTarget, r.ConditionTarget2, r.ConditionTarget3)) others.Add($"{r.ID} ({r.RunType})");
            foreach (var r in phase) if (r != null && !Window(r.RunType) && Reads(r.ConditionTarget, r.ConditionTarget2, default)) others.Add($"{r.ID} ({r.RunType})");
            var flags = status.FlagStatus;   // a struct: change a copy, then write it back
            var turned = new System.Collections.Generic.List<string>();
            foreach (var flag in seen) if (!flags.IsGlobalBitFlag(flag)) { flags.SetGlobalBitFlag(flag, true); turned.Add(flag.ToString()); }
            status.FlagStatus = flags;
            Say($"Tutorials marked seen in the server's world: {turned.Count} turned on ({(turned.Count > 0 ? string.Join(", ", turned) : "none")}), " +
                $"{seen.Count - turned.Count} already on; other triggers reading these flags: {(others.Count > 0 ? string.Join(", ", others) : "none")}");
        }

        // The stage options the dungeon offers after the current stage (the next routes), from the
        // dungeon's own list. Logged at each room checkpoint and after a restart, so they can be compared.
        static string NextRoutes(StageManager stage)
        {
            try
            {
                var list = stage.mDungeonList;
                int at = stage.mStageIdx, next = at + 1;
                if (list == null) return "unknown (no stage list)";
                if (next >= list.Count) return $"none (stage {at + 1} of {list.Count} is the last)";
                var options = list[next]?.List;
                if (options == null || options.Count == 0) return $"none listed for stage {next + 1} of {list.Count}";
                var names = new System.Collections.Generic.List<string>();
                foreach (var o in options) names.Add(o?.Data?.StageId.ToString() ?? o?.StageListId.ToString() ?? "?");
                return $"stage {next + 1} of {list.Count}: {string.Join(" | ", names)}";
            }
            catch (Exception e) { return "unknown (" + e.Message + ")"; }
        }

        // When play in a dungeon has not been free for a while, say what the game is doing and which menus
        // are open, so a new kind of wait can be found from the log alone.
        static float notFreeSince, stuckNext;
        static void ReportStuck(GameManager gm, float now)
        {
            var stage = gm.GetStageMng();
            if (stage == null || !stage.GetDungeonId().IsValid() || gm.IsFreePlay() || gm.IsLoading()) { notFreeSince = 0; return; }
            if (notFreeSince == 0) { notFreeSince = now; stuckNext = now + 8; return; }
            if (now < stuckNext) return;
            stuckNext = now + 15;
            var open = new System.Collections.Generic.List<string>();
            foreach (var m in UnityEngine.Object.FindObjectsOfType<BaseMenu>())
                if (m != null && m.state != BaseMenu.State.Closed) open.Add($"{m.GetIl2CppType().Name}({m.state})");
            Say($"Play not free for {now - notFreeSince:F0}s in {stage.GetCurrentMapId()}: state {gm.mState.state} " +
                $"(pre {gm.mState.preState}, next {gm.mState.nextState}), started {gm.IsGameStarted()}, event {gm.IsEventState()}, " +
                $"reserve {gm.GetStateTarget().IsReserve()}; menus not closed: {(open.Count > 0 ? string.Join(", ", open) : "none")}");
        }

        // Story scenes: the game plays a scene with a dialogue box (EventDialog) and waits for "next page"
        // on every page. Nobody is at the server's controls, so when a page is shown and waiting it presses
        // "next page", as a player tapping through; the scene's own steps (flags,
        // spawns, the story) run as they would for a player. Found 2026-12-14: entering stage 2 of the
        // first dungeon (ma_0102_A_sta) opened one, and the server sat in it. Without graphics a page's
        // text never finishes appearing (the box stayed "Showing" through 41,236 presses), so the server
        // finishes the running text animations itself, whose completion tells the box the text is done
        // (speech pages alone could also take the box's character-message-end signal; narration lines
        // could not: that scene stopped at page 9 of 17). If a scene is still
        // open after 60 s, it uses the scene's own skip, as a player holding Skip. Players' own games show
        // story scenes themselves (v0.5.2-b room events), never from the server.
        static Game.Gameplay.EventDialog story;
        static float storySince;
        static int storyPresses, storyEnds, storyPage, storyRestarts;
        static string StoryId => $"{story?.mDialogData?.ID}, {story?.mDialogData?.Page?.Length ?? 0} pages";
        static string storyStep;
        static readonly System.Collections.Generic.List<string> storySteps = new System.Collections.Generic.List<string>();
        static bool storySkipped;
        static float storyMoved, storySkipAt;
        static string storyWhere;
        static void PressStory()
        {
            if (story == null) return;
            try
            {
                if (story.WasCollected || story.state != BaseMenu.State.Opened) return;
                int page = story.mCurrentPageIndex;
                if (page < storyPage) storyRestarts++;
                storyPage = page;
                string step = $"p{page}:{story.mState}/{story.mMessageState}";
                if (step != storyStep && storySteps.Count < 60) storySteps.Add(step);
                if (step != storyStep || page != storyPage) storyMoved = Time.realtimeSinceStartup;
                storyStep = step;
                if (story.mMessageState == Game.Gameplay.EventDialog.MessageState.Showing)
                {
                    // Finish whatever text animation is still running (speech balloons, narration lines);
                    // its own completion tells the box the text is done.
                    bool finished = false;
                    foreach (var a in story.GetComponentsInChildren<Game.TMP_Animator>(true))
                        if (a != null && a.mIsPlaying) { a.OnComplete(); finished = true; }
                    if (!finished) story.OnCharacterMessageEnd();
                    storyEnds++;
                }
                // Like a player: next page only once the page is shown and waiting, never while the scene runs its own steps.
                else if (story.mState == Game.Gameplay.EventDialog.EventState.ShowMessage && story.mMessageState == Game.Gameplay.EventDialog.MessageState.Idle)
                { story.OnNextPageClick(); storyPresses++; }
            }
            catch (Exception e) { Say("Story scene: pressing next page failed: " + e.Message); story = null; }
        }
        // A snapshot of the world a scene could change: every world flag and value, and the story phase.
        // Logged as a difference after each scene, to show whether a scene is only words or also story progress.
        static System.Collections.Generic.Dictionary<string, string> storyBefore;
        static System.Collections.Generic.Dictionary<string, string> WorldFlags()
        {
            var d = new System.Collections.Generic.Dictionary<string, string>();
            try
            {
                var status = GameMain.GetCurrent()?.GetGameStatus();
                if (status == null) return d;
                var save = new SaveData(); var flags = status.FlagStatus; flags.Serialize(ref save);
                if (save.GlobalBitFlag != null) foreach (var f in save.GlobalBitFlag) d[$"{f.Id}"] = f.Enable ? "on" : "off";
                if (save.GlobalByteFlag != null) foreach (var f in save.GlobalByteFlag) d[$"{f.Id}"] = $"{f.Val}";
                d["story phase"] = $"{status.PhaseStatus.GetPhase()}";
            }
            catch (Exception e) { d["snapshot failed"] = e.Message; }
            return d;
        }
        static string Changes(System.Collections.Generic.Dictionary<string, string> a, System.Collections.Generic.Dictionary<string, string> b)
        {
            if (a == null) return "unknown (no snapshot)";
            var c = new System.Collections.Generic.List<string>();
            foreach (var kv in b) { a.TryGetValue(kv.Key, out var was); if (was != kv.Value && !(was == null && (kv.Value == "off" || kv.Value == "0"))) c.Add($"{kv.Key} {was ?? "unset"} -> {kv.Value}"); }
            foreach (var kv in a) if (!b.ContainsKey(kv.Key) && kv.Value != "off" && kv.Value != "0") c.Add($"{kv.Key} {kv.Value} -> unset");
            return c.Count == 0 ? "none" : string.Join(", ", c);
        }
        static void StoryScenes(GameManager gm, float now)
        {
            if (story != null && (story.WasCollected || gm.mState.state != GameStateType.Event))
            {
                Say($"Story scene in {storyWhere} passed in {now - storySince:F1}s, {storyPresses} presses of next page, {storyEnds} text-finished signals{(storySkipped ? ", then the scene's own skip" : "")}; steps {string.Join(" > ", storySteps)}");
                Say($"Story scene in {storyWhere}: world changes while it played: {Changes(storyBefore, WorldFlags())}");
                story = null;
            }
            if (gm.mState.state != GameStateType.Event) return;
            if (story == null)
            {
                foreach (var d in UnityEngine.Object.FindObjectsOfType<Game.Gameplay.EventDialog>())
                {
                    if (d == null || d.state != BaseMenu.State.Opened) continue;
                    story = d; storySince = now; storyMoved = now; storyPresses = 0; storyEnds = 0; storySkipped = false; storyStep = null; storySteps.Clear(); storyPage = -1; storyRestarts = 0;
                    storyBefore = WorldFlags();
                    storyWhere = $"{gm.GetStageMng()?.GetStageId()}/{gm.GetStageMng()?.GetCurrentMapId()}";
                    Say($"Story scene in {storyWhere} ({StoryId}): its dialogue box waits for next page; pressing through it for nobody");
                    break;
                }
                return;
            }
            // Step 11 (S21): a scene that keeps moving is a story wait, however long. One that stands still for
            // sceneTimeout uses its own skip only where the scene allows a player to skip; otherwise, or if the skip
            // does not end it within 30 s, the server is stuck and the watchdog restarts it from its last checkpoint.
            if (!storySkipped && now - storyMoved > sceneTimeout)
            {
                storySkipped = true; storySkipAt = now;
                bool allowed = SkipAllowed(story, out string flags);
                Say($"Story scene in {storyWhere} stood still {now - storyMoved:F0}s ({StoryId}; at page {storyPage}, went back to an earlier page {storyRestarts} times; {storyPresses} presses, {storyEnds} text-finished signals, state {story.mState}, message {story.mMessageState}; {flags}; steps {string.Join(" > ", storySteps)})" +
                    (allowed ? "; using its own skip, as a player holding Skip" : "; the scene does not allow skipping"));
                if (allowed) NativeSkip(story);
                else Stuck($"story scene in {storyWhere} ({StoryId}) stood still {now - storyMoved:F0}s and does not allow skipping");
            }
            else if (storySkipped && stuck == null && now - storySkipAt > 30)
                Stuck($"story scene in {storyWhere} ({StoryId}) still open 30s after its own skip");
        }

        // Prompts that wait for a player: only verified harmless ones are answered (ServerReadiness.cs, S17).
        static float menuSince;
        static IntPtr promptMenu;
        static int promptTries;

        // The game saves a dungeon only as "at the start of this stage", and always restarts a stage at its
        // entrance. So after every room change (once settled) the server saves its slot and writes its own room
        // checkpoint: dungeon, seed, stage, room and position. After a restart into the same stage it moves
        // itself back into that room, the way the guest follows the host.
        static bool resumeChecked;
        static bool awaitingRoom;
        static IntKey128 deferredStage;
        static IntKey128 deferredRoom = new IntKey128 { Value0 = ulong.MaxValue, Value1 = ulong.MaxValue };
        static string RoomFile => Path.Combine(profile, "NoahServer-room.txt");
        static string Key(IntKey128 k) => $"{k.Value0} {k.Value1}";
        static IntKey128 Key(string[] p, int i) => new IntKey128 { Value0 = ulong.Parse(p[i]), Value1 = ulong.Parse(p[i + 1]) };

        static void Checkpoint(GameManager gm, float now)
        {
            var stage = gm.GetStageMng();
            bool settled = stage != null && stage.GetDungeonId().IsValid() && gm.IsGameStarted() && !gm.IsLoading() &&
                           gm.mState.state == GameStateType.Main && gm.IsFreePlay() && !gm.GetStateTarget().IsReserve();
            if (!settled || slotIndex < 0) { roomSince = 0; return; }
            var key = stage.GetCurrentMapKey();
            if (haveSavedRoom && key == savedRoom && stage.GetStageId() == savedStage)
            {
                awaitingRoom = saveRetrying = false;
                return;
            }
            if (awaitingRoom && haveSavedRoom) return; // native jump to the saved room is still pending
            if (roomSince == 0) { roomSince = now; return; }
            if (now - roomSince < 2) return;
            var me = gm.GetPlayerCtrl()?.Character;
            if (me == null) return;
            var inv = System.Globalization.CultureInfo.InvariantCulture;
            if (!resumeChecked)
            {
                resumeChecked = true;
                Say($"Next routes at this start: {NextRoutes(stage)}");
                if (File.Exists(RoomFile))
                {
                    var p = File.ReadAllText(RoomFile).Split(' ');
                    var to = Key(p, 5);
                    bool sameDungeon = Key(p, 0) == stage.GetDungeonId(), sameStage = Key(p, 3) == stage.GetStageId();
                    // A stage loaded from a save is rebuilt with the same rooms (same room keys), but its dungeon
                    // seed reads 0, in the save as well. Put the checkpoint's seed back: players follow the server's seed.
                    if (stage.GetDungeonSeed() == 0 && sameDungeon && sameStage && int.Parse(p[2]) != 0)
                    {
                        stage.mDungeonSeed = int.Parse(p[2]);
                        Say($"Dungeon seed restored from the room checkpoint: {p[2]}");
                    }
                    bool sameSeed = int.Parse(p[2]) == stage.GetDungeonSeed();
                    // The room must be the same room, not just a key that exists: compare its map as well.
                    bool known = p.Length > 12 && stage.GetMapData(to)?.mapId == Key(p, 11);
                    if (awaitingRoom && !(sameDungeon && sameSeed && sameStage && known))
                    {
                        BlockWorld("The loaded dungeon does not match the slot's recorded room. Preserve the session");
                        return;
                    }
                    if (!(sameDungeon && sameSeed && sameStage && known) || to == key)
                        Say($"Room checkpoint not used: same dungeon {sameDungeon}, seed {sameSeed} ({p[2]} vs {stage.GetDungeonSeed()}), " +
                            $"stage {sameStage}, same room {known}, already there {to == key}");
                    if (sameDungeon && sameSeed && sameStage && known && to != key)
                    {
                        var pos = new Vector3(float.Parse(p[7], inv), float.Parse(p[8], inv), float.Parse(p[9], inv));
                        // On reload, native save parameters can still point at town (SaveType Free) in later stages
                        // such as stg_0102_n. Refresh them while still in the cleared stage entrance before jumping
                        // to the checkpoint room, so later room saves in this stage stay resumable (Step 15).
                        if (runsStarted == 0 && stage.IsClearContent())
                        {
                            gm.UpdateSaveParam(SaveType.Any, false);
                            Say("Refreshed native save parameters on reload before resuming the checkpoint room");
                        }
                        Say($"Resuming in the checkpoint room {stage.GetStageId()}/{stage.GetMapData(to).mapId} (restart began at the stage entrance)");
                        savedRoom = to; savedStage = stage.GetStageId(); haveSavedRoom = true; roomSince = 0;
                        ServerNoah.RunAuthorized(() => GameUtility.ReserveStageMapJump(to, pos, (ActionWay)int.Parse(p[10]), default));
                        return;
                    }
                    awaitingRoom = false;
                }
            }
            if (awaitingRoom) return;
            // Step 14: a new stage whose first room is an uncleared fight (a boss stage is its boss room alone) is not
            // saved yet. The game saves no uncleared fight room (its Save & Quit is disabled there): the save it writes
            // still records the previous stage, so verification would fail and pause the server mid-fight (found
            // 2026-12-20, Test-StageRun). The checkpoint waits for the game to clear the room; until then the last
            // valid checkpoint (the previous stage's goal room) stays the one to resume from.
            if (haveSavedRoom && stage.GetStageId() != savedStage && stage.IsNotClearContent())
            {
                var stageId = stage.GetStageId();
                if (stageId != deferredStage || key != deferredRoom)
                {
                    deferredStage = stageId;
                    deferredRoom = key;
                    Say($"Room checkpoint in {stageId}/{stage.GetCurrentMapId()} waits until the room is cleared: the game saves no uncleared fight room, and the last valid checkpoint stays in the previous stage");
                    Say($"Next routes: {NextRoutes(stage)}");
                }
                return;
            }
            // Step 09: the room record advances only after the save is verified (ServerCheckpoints.cs).
            RoomSave(gm, stage, key, me.transform.position, (int)me.Character.GetCharaWay(), now);
        }
    }
}
