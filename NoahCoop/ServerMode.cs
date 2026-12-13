using System;
using System.IO;
using Game;
using Game.Core;
using GR;
using HarmonyLib;
using UnityEngine;

namespace NoahCoop
{
    // v0.5.0-b: the headless server (the third copy on P1's PC). Started with
    //   LittleNoah.exe -batchmode -nographics -noah-server <profile folder> [-noah-seed <P1 save file>] [-noah-dungeon <id>]
    // from its own game copy (SpacewarTest\New-ServerCopy.ps1), which has Unity audio disabled.
    // It keeps its saves only in <profile folder>, never in either player's save folder, and quits
    // if it cannot. With -noah-seed, the first load copies only P1's world progress (story phase,
    // town spawn, world flags, difficulty) into the fresh profile; P1's personal stats, inventory,
    // unlocks, currency and achievements are not copied. Later starts load the server's own save.
    // Then it plays on with nobody at the controls: through the title, load and notice menus to
    // town, and into an eligible dungeon. Its own Noah cannot be hurt or defeated and stays put.
    internal static class ServerMode
    {
        internal static bool Active { get; private set; }
        static string profile, seedFile, marker;
        static IntKey128 dungeon;
        static bool seeded, profileVerified, startedTitle, choseSlot, choseDifficulty, entered, markedSeeded, newFile;
        static float next, townSince, titleNext, loadSince, reportNext;
        static readonly DateTime boot = DateTime.UtcNow;
        static int slotIndex = -1;
        static IntKey128 savedRoom; static bool haveSavedRoom;   // a room key can be 0, so "none yet" is kept apart
        static float roomSince;
        static readonly string trace = Path.Combine(BepInEx.Paths.BepInExRootPath, "NoahCoop-server.log");

        // Server lines also go straight to their own file: the BepInEx log loses its last lines when the game crashes.
        static void Say(string line)
        {
            Plugin.L.LogInfo("[server] " + line);
            try { File.AppendAllText(trace, $"{DateTime.UtcNow:O} {line}{Environment.NewLine}"); } catch { }
        }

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
            dungeon = new IntKey128(Arg(args, "-noah-dungeon") ?? "d0001");
            seeded = File.Exists(marker) || seedFile == null;
            Say($"Server mode. Profile {profile}; batch={Application.isBatchMode}; " +
                             (File.Exists(marker) ? "loading its own save" : seedFile != null ? "seeding from P1's world data" : "fresh profile, no seed") +
                             $"; dungeon {dungeon}");
            h.PatchAll(typeof(ServerMode));
            Redirect();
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
                var phase = status.PhaseStatus;
                phase.mPhase = p1.Phase; phase.mNextPhase = p1.Phase;
                status.PhaseStatus = phase;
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
            var menu = UnityEngine.Object.FindObjectOfType<T>();
            return menu != null && menu.state == BaseMenu.State.Opened ? menu : null;
        }

        internal static void Tick()
        {
            if (!Active) return;
            if (!checkedAudio) CheckAudio();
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
                KeepNoahOut(gm);
                MarkSeeded();
                EnterDungeon(gm, now);
                ClosePrompts(gm, now);
                Checkpoint(gm, now);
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
            entered = true; townSince = now;
            int seed = UnityEngine.Random.Range(1, 0x3fffffff);
            Say($"Starting dungeon {dungeon} (seed {seed})");
            GameUtility.ReserveDungeon(dungeon, seed);
        }

        // Prompts that wait for a player (tutorial pages on first entering some rooms, notices, dialogs):
        // the server never opens a menu itself, so when play has sat in a menu for a second, close it.
        // Menus are looked up only then: looking up some menu types during the title scene crashed the game.
        static float menuSince;
        static string unknownMenuLogged;
        static void ClosePrompts(GameManager gm, float now)
        {
            if (!gm.IsGameStarted() || gm.mState.state != GameStateType.Menu) { menuSince = 0; return; }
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
            Say($"Closing a prompt nobody is there to answer: {name} ({gm.GetStageMng()?.GetCurrentMapId()})");
            if (open.TryCast<TutorialMenu>() is { } tutorial) tutorial.Game_IDialogHandler_OnExitDialog();
            else if (open.TryCast<AutoSaveDialogMenu>() is { } notice) notice.OnClick();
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
            if (haveSavedRoom && key == savedRoom) return;
            if (roomSince == 0) { roomSince = now; return; }
            if (now - roomSince < 2) return;
            var me = gm.GetPlayerCtrl()?.Character;
            if (me == null) return;
            var inv = System.Globalization.CultureInfo.InvariantCulture;
            if (!resumeChecked)
            {
                resumeChecked = true;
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
                        savedRoom = to; haveSavedRoom = true; roomSince = 0;
                        GameUtility.ReserveStageMapJump(to, pos, (ActionWay)int.Parse(p[10]), default);
                        return;
                    }
                }
            }
            var saves = SaveDataManager.GetCurrent();
            if (saves == null || saves.IsSaving()) return;
            savedRoom = key; haveSavedRoom = true;
            bool ok = saves.SaveGame(slotIndex);
            var at = me.transform.position;
            string line = $"{Key(stage.GetDungeonId())} {stage.GetDungeonSeed()} {Key(stage.GetStageId())} {Key(key)} " +
                          string.Format(inv, "{0} {1} {2} {3}", at.x, at.y, at.z, (int)me.Character.GetCharaWay()) + $" {Key(stage.GetCurrentMapId())}";
            File.WriteAllText(RoomFile + ".tmp", line);
            File.Move(RoomFile + ".tmp", RoomFile, true);   // replaced whole, so a crash never leaves half a checkpoint
            Say($"Room checkpoint: {stage.GetStageId()}/{stage.GetCurrentMapId()} saved to slot {slotIndex + 1}: {ok}");
        }
    }
}
