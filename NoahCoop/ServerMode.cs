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
    //                  [-noah-dungeon <id>] [-noah-port <game port, default 27035>]
    // from its own game copy (SpacewarTest\New-ServerCopy.ps1), which has Unity audio disabled.
    // It keeps its saves only in <profile folder>, never in either player's save folder, and quits
    // if it cannot. With -noah-seed, the first load copies only P1's world progress (story phase,
    // town spawn, world flags, difficulty) into the fresh profile; P1's personal stats, inventory,
    // unlocks, currency and achievements are not copied. Later starts load the server's own save.
    // Then it plays on with nobody at the controls: through the title, load and notice menus to
    // town, and into a dungeon that the world progress has opened (ChooseRoute). Its own Noah takes no
    // part in play (ServerNoah). Steam: an anonymous game server login in this process (ServerSteam).
    // Story scenes are pressed through as a player would (StoryScenes), and a world report of what this
    // world opens is logged once per fresh start (ServerWorld).
    internal static class ServerMode
    {
        internal static bool Active { get; private set; }
        internal static string Profile => profile;
        // The current map, for the server's answer to a player's hello (ServerSteam).
        internal static string Where { get; private set; } = "title";
        static string profile, seedFile, marker;
        static IntKey128 dungeon;
        static string askedDungeon;
        static bool seeded, profileVerified, startedTitle, choseSlot, choseDifficulty, entered, markedSeeded, newFile;
        static float next, townSince, titleNext, loadSince, reportNext;
        static readonly DateTime boot = DateTime.UtcNow;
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
            profile = Arg(args, "-noah-server");
            if (profile == null) return;
            Active = true;
            profile = Path.GetFullPath(profile);
            Directory.CreateDirectory(profile);
            marker = Path.Combine(profile, "NoahServer.txt");
            seedFile = Arg(args, "-noah-seed");
            askedDungeon = Arg(args, "-noah-dungeon");
            seeded = File.Exists(marker) || seedFile == null;
            Say($"Server mode. Profile {profile}; batch={Application.isBatchMode}; " +
                             (File.Exists(marker) ? "loading its own save" : seedFile != null ? "seeding from P1's world data" : "fresh profile, no seed") +
                             $"; dungeon {askedDungeon ?? "chosen from the unlocked routes"}");
            steamPort = ushort.TryParse(Arg(args, "-noah-port"), out var port) ? port : (ushort)27035;
            h.PatchAll(typeof(ServerMode));
            h.PatchAll(typeof(ServerNoah));
            Redirect();
            Application.quitting += (Action)ServerSteam.Stop;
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

        // Seeding, once, in town before the first dungeon: lay P1's world progress over the fresh profile.
        // (Doing this in a hook on GameStatus.Deserialize crashed the game, so it runs from Tick.) The game
        // writes it into the server's own save when the dungeon starts.
        static void SeedInTown(GameStatus status)
        {
            seeded = true;
            try
            {
                byte[] bytes;
                using (var f = new FileStream(seedFile, FileMode.Open, FileAccess.Read, FileShare.ReadWrite)) { bytes = new byte[f.Length]; f.Read(bytes, 0, bytes.Length); }
                var play = status.PlaydataStatus;
                var flags = status.FlagStatus;
                int before = status.PhaseStatus.GetPhase();
                int manaBefore = play.Mana;
                Say($"Seed: reading P1's save ({bytes.Length} bytes)");
                var p1 = new SaveData();
                p1.Serialize(new Il2CppSystem.IO.BinaryReader(new Il2CppSystem.IO.MemoryStream(bytes)));
                Say($"Seed: read; P1 story phase {p1.Phase}, town spawn {p1.Pos.StageId}/{p1.Pos.MapId}");
                // PhaseStatus, PlayDataStatus and FlagStatus are structs: change a copy, then write it back.
                // Changing just the numbers leaves the template's phase row and registered
                // events alive. Use the native phase loader without importing personal data.
                var phase = status.PhaseStatus;
                phase.Deserialize(ref p1);
                status.PhaseStatus = phase;
                ProbeBehaviour.Manager.GetTrigger().UpdatePhaseTrigger(phase.GetPhase());
                play.Difficulty = (Difficulty)p1.Difficulty;
                status.PlaydataStatus = play;
                int bits = 0, values = 0;
                if (p1.GlobalBitFlag != null) foreach (var flag in p1.GlobalBitFlag) { flags.SetGlobalBitFlag(flag.Id, flag.Enable); bits++; }
                if (p1.GlobalByteFlag != null) foreach (var flag in p1.GlobalByteFlag) { flags.SetGlobalByteFlag(flag.Id, flag.Val); values++; }
                status.FlagStatus = flags;
                Say($"Seeded from P1's world data: story phase {before} -> {status.PhaseStatus.GetPhase()}, difficulty {status.PlaydataStatus.Difficulty}, " +
                    $"{bits} world bit flags, {values} world value flags. P1's stats, items, unlocks and currency were not copied.");
                Say($"Personal data kept apart: P1 mana {p1.Mana}, gold {p1.Gold}, deaths {p1.DeadNum}; server mana {play.Mana} (was {manaBefore}).");
            }
            catch (Exception e) { Plugin.L.LogError("[server] Seeding from P1's world data failed: " + e); }
        }

        static T OpenMenu<T>() where T : BaseMenu
        {
            // There can be more than one instance of a menu; take the open one.
            foreach (var menu in UnityEngine.Object.FindObjectsOfType<T>())
                if (menu != null && menu.state == BaseMenu.State.Opened) return menu;
            return null;
        }

        internal static void Tick()
        {
            if (!Active) return;
            if (!checkedAudio) CheckAudio();
            ServerSteam.Tick(steamPort);
            PressStory();
            float now = Time.realtimeSinceStartup;
            if (now < next) return;
            next = now + .5f;
            try
            {
                if (!entered && now >= reportNext)
                {
                    reportNext = now + 15;
                    // Looking up menus that do not exist yet (difficulty, dialog) during the title scene crashed the game, so report only the step reached.
                    var g = ProbeBehaviour.Manager;
                    Say($"Waiting at {now:F0}s: title pressed={startedTitle} slot chosen={choseSlot} difficulty chosen={choseDifficulty}, game " +
                                     (g == null || g.WasCollected ? "not started" : $"{g.mState.state} loading={g.IsLoading()} free={g.IsFreePlay()} event={g.IsEventState()}") +
                        $", story phase {GameMain.GetCurrent()?.GetGameStatus()?.PhaseStatus?.GetPhase()}");
                }
                Menus();
                var gm = ProbeBehaviour.Manager;
                if (gm == null || gm.WasCollected) return;
                try { var map = gm.GetStageMng()?.GetCurrentMapId().ToString(); if (!string.IsNullOrEmpty(map)) Where = map; } catch { }
                KeepNoahOut(gm);
                ServerNoah.Tick(now);
                MarkSeeded();
                EnterDungeon(gm, now);
                ClosePrompts(gm, now);
                Checkpoint(gm, now);
                StoryScenes(gm, now);
                ReportStuck(gm, now);
            }
            catch (Exception e) { Plugin.L.LogWarning("[server] " + e.Message); next = now + 3; }
        }

        // Title -> load the server's slot (or start one) -> difficulty for a new file -> notices.
        static void Menus()
        {
            float now = Time.realtimeSinceStartup;
            var title = OpenMenu<TitleMenu>();
            // The title screen ignores a click while it is still appearing, so keep pressing start while it stays open.
            if (title != null && !choseSlot && now >= titleNext)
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
                LoadMenuSlot existing = null, empty = null;
                bool waiting = headers == null;
                foreach (var slot in load.Slot)
                {
                    if (slot == null || slot.SlotIdx < 0) continue;
                    if (headers != null && slot.SlotIdx < headers.Length && !headers[slot.SlotIdx].bLoaded) waiting = true;
                    if (slot.IsExistData() && !slot.IsErrorData()) existing ??= slot;
                    else if (!slot.IsExistData() && !slot.IsErrorData()) empty ??= slot;
                }
                // A save that exists is loaded as soon as it shows; an empty slot only once every header has been read.
                if (existing == null && waiting && now - loadSince < 20) return;
                var pick = existing ?? empty;
                if (pick == null) { Plugin.L.LogError("[server] No usable save slot in the server profile."); loadSince = now; return; }
                choseSlot = true; newFile = existing == null; slotIndex = pick.SlotIdx;
                Say($"Load menu: {(existing != null ? "loading" : "new file in")} slot {pick.SlotIdx + 1}");
                load.OnClick(pick);
                return;
            }
            if (choseSlot && newFile && !choseDifficulty)
            {
                var dialog = OpenMenu<DialogMenu>();
                if (dialog != null) { dialog.OnClick(); Say("Dialog: " + dialog.MessageText?.text?.Replace("\n", " ")); }
                var difficulty = OpenMenu<DifficultyMenu>();
                if (difficulty != null)
                    foreach (var choice in difficulty.DifficultyMenuElements)
                        if (choice != null && choice.GetDifficulty() == Difficulty.Normal)
                        { choseDifficulty = true; difficulty.OnClick(choice); Say("Difficulty: Normal"); break; }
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

        // Once the seeded world has been written to the server's own save, later starts load it instead.
        static void MarkSeeded()
        {
            if (markedSeeded || !seeded) return;
            foreach (var s in Directory.GetFiles(profile, "SaveData*.sav"))
                if (File.GetLastWriteTimeUtc(s) > boot)
                {
                    markedSeeded = true;
                    if (!File.Exists(marker))
                        File.WriteAllText(marker, $"Server profile created {DateTime.UtcNow:O}. Seed: {(seedFile == null ? "none" : "P1's world data")}.\n");
                    Say($"Server save written ({Path.GetFileName(s)}); later starts load it.");
                    return;
                }
        }

        // In town and free to move for a few seconds: start the dungeon.
        static void EnterDungeon(GameManager gm, float now)
        {
            var stage = gm.GetStageMng();
            bool inTown = stage != null && !stage.GetDungeonId().IsValid() && gm.IsGameStarted() && !gm.IsLoading() &&
                          gm.mState.state == GameStateType.Main && gm.IsFreePlay() && !gm.GetStateTarget().IsReserve();
            if (!inTown) { townSince = 0; return; }
            if (townSince == 0) { townSince = now; Say($"In town ({stage.GetStageId()}/{stage.GetCurrentMapId()})"); }
            if (!seeded && now - townSince >= 2) { var status = GameMain.GetCurrent()?.GetGameStatus(); if (status != null) SeedInTown(status); return; }
            if (!seeded || (entered && now - townSince < 30)) return;
            if (now - townSince < 4) return;
            try { MarkTutorialsSeen(); } catch (Exception e) { Say("Marking tutorials seen failed: " + e.Message); }
            // After the tutorials are marked: P1's seen tutorials are not in the save slot the seed reads,
            // so before marking, a seeded world and the whole save differ only in tutorial triggers.
            if (!worldReported) { worldReported = true; try { ServerWorld.Report(Say); } catch (Exception e) { Say("World report failed: " + e.Message); } }
            if (!dungeon.IsValid() && !ChooseRoute()) { entered = true; townSince = now; return; }
            entered = true; townSince = now;
            int seed = UnityEngine.Random.Range(1, 0x3fffffff);
            Say($"Starting dungeon {dungeon} (seed {seed})");
            GameUtility.ReserveDungeon(dungeon, seed);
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
                    story = d; storySince = now; storyPresses = 0; storyEnds = 0; storySkipped = false; storyStep = null; storySteps.Clear(); storyPage = -1; storyRestarts = 0;
                    storyBefore = WorldFlags();
                    storyWhere = $"{gm.GetStageMng()?.GetStageId()}/{gm.GetStageMng()?.GetCurrentMapId()}";
                    Say($"Story scene in {storyWhere} ({StoryId}): its dialogue box waits for next page; pressing through it for nobody");
                    break;
                }
                return;
            }
            if (!storySkipped && now - storySince > 60)
            {
                storySkipped = true;
                Say($"Story scene in {storyWhere} still open after 60s ({StoryId}; at page {storyPage}, went back to an earlier page {storyRestarts} times; {storyPresses} presses, {storyEnds} text-finished signals, state {story.mState}, message {story.mMessageState}, skip allowed {story.mEnableSkip && !story.bDisableSkip}; steps {string.Join(" > ", storySteps)}); using its own skip");
                story.mSkip = true;
            }
        }

        // Prompts that wait for a player (tutorial pages on first entering some rooms, notices, dialogs):
        // the server never opens a menu itself, so when play has sat in a menu for a second, close it.
        // Menus are looked up only then: looking up some menu types during the title scene crashed the game.
        static float menuSince;
        static string unknownMenuLogged;
        static IntPtr promptMenu;
        static int promptTries;
        static void ClosePrompts(GameManager gm, float now)
        {
            if (!gm.IsGameStarted() || gm.mState.state != GameStateType.Menu) { menuSince = 0; promptMenu = IntPtr.Zero; return; }
            if (menuSince == 0) { menuSince = now; return; }
            if (now - menuSince < 1) return;
            BaseMenu open = OpenMenu<TutorialMenu>() ?? OpenMenu<TutorialAllMenu>() ?? OpenMenu<AutoSaveDialogMenu>() ??
                            (BaseMenu)OpenMenu<DialogMenu>() ?? OpenMenu<UnlockAttrMenu>() ?? OpenMenu<SummonGetMulti>() ??
                            OpenMenu<CommonWindow>() ?? (BaseMenu)OpenMenu<MonsterHouseMenu>();
            if (open == null)
            {
                string where = $"{gm.GetStageMng()?.GetCurrentMapId()}";
                if (unknownMenuLogged != where) { unknownMenuLogged = where; Say($"Play is waiting in a menu the server does not know ({where})"); }
                return;
            }
            string name = open.GetIl2CppType().Name;
            if (open.Pointer != promptMenu) { promptMenu = open.Pointer; promptTries = 0; }
            promptTries++;
            if (open.TryCast<TutorialMenu>() is { } tutorial)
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
                    Say($"Closing a prompt nobody is there to answer: {name} ({gm.GetStageMng()?.GetCurrentMapId()}), try {promptTries}, {state}: {step}");
                if (step == "next page") tutorial.NextPage();
                else { tutorial.bExit = true; tutorial.Game_IDialogHandler_OnExitDialog(); }
                menuSince = now + .5f;
                return;
            }
            Say($"Closing a prompt nobody is there to answer: {name} ({gm.GetStageMng()?.GetCurrentMapId()}), try {promptTries}");
            if (open.TryCast<AutoSaveDialogMenu>() is { } notice) notice.OnClick();
            else if (open.TryCast<DialogMenu>() is { } dialog) dialog.OnClick();
            else open.Close();
            menuSince = now + 1;   // give it a moment to close before looking again
        }

        // The game saves a dungeon only as "at the start of this stage", and always restarts a stage at its
        // entrance. So after every room change (once settled) the server saves its slot and writes its own room
        // checkpoint: dungeon, seed, stage, room and position. After a restart into the same stage it moves
        // itself back into that room, the way the guest follows the host.
        static bool resumeChecked;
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
            if (haveSavedRoom && key == savedRoom && stage.GetStageId() == savedStage) return;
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
                    if (!(sameDungeon && sameSeed && sameStage && known) || to == key)
                        Say($"Room checkpoint not used: same dungeon {sameDungeon}, seed {sameSeed} ({p[2]} vs {stage.GetDungeonSeed()}), " +
                            $"stage {sameStage}, same room {known}, already there {to == key}");
                    if (sameDungeon && sameSeed && sameStage && known && to != key)
                    {
                        var pos = new Vector3(float.Parse(p[7], inv), float.Parse(p[8], inv), float.Parse(p[9], inv));
                        Say($"Resuming in the checkpoint room {stage.GetStageId()}/{stage.GetMapData(to).mapId} (restart began at the stage entrance)");
                        savedRoom = to; savedStage = stage.GetStageId(); haveSavedRoom = true; roomSince = 0;
                        GameUtility.ReserveStageMapJump(to, pos, (ActionWay)int.Parse(p[10]), default);
                        return;
                    }
                }
            }
            var saves = SaveDataManager.GetCurrent();
            if (saves == null || saves.IsSaving()) return;
            savedRoom = key; savedStage = stage.GetStageId(); haveSavedRoom = true;
            bool ok = saves.SaveGame(slotIndex);
            var at = me.transform.position;
            string line = $"{Key(stage.GetDungeonId())} {stage.GetDungeonSeed()} {Key(stage.GetStageId())} {Key(key)} " +
                          string.Format(inv, "{0} {1} {2} {3}", at.x, at.y, at.z, (int)me.Character.GetCharaWay()) + $" {Key(stage.GetCurrentMapId())}";
            File.WriteAllText(RoomFile + ".tmp", line);
            File.Move(RoomFile + ".tmp", RoomFile, true);   // replaced whole, so a crash never leaves half a checkpoint
            Say($"Room checkpoint: {stage.GetStageId()}/{stage.GetCurrentMapId()} saved to slot {slotIndex + 1}: {ok}; {ServerNoah.Summary}");
            Say($"Next routes: {NextRoutes(stage)}");
        }
    }
}
