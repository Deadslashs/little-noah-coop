using System;
using System.IO;
using System.Linq;
using System.Security.Cryptography;
using Game;
using HarmonyLib;
using Game.Core;
using UnityEngine;

namespace NoahCoop
{
    // Step 13 (S37): the isolated template a new server world is made from, created on P1's PC the game's own way.
    //   LittleNoah.exe -batchmode -nographics -noah-server <empty profile> -noah-make-template <output folder>
    // from the server's game copy. A new file in slot 1 of the empty profile, at Normal difficulty: the opening
    // scenes are pressed through as a player would, and in the tutorial dungeon's first room the server asks the
    // game to end the tutorial (EndDungeonTarget(Tutorial), the call the tutorial's own last trigger makes; the
    // test fresh save SpacewarTest\FreshSave was made the same way). The town arrival scene then plays and the
    // game writes the slot's first save at phase 10020 (step 07's finding). Once that save is stable and the
    // game's own decoder reads it past the introduction, the slot and system saves are copied to the output folder
    // with their SHA-256 hashes (template.txt), and the server ends deliberately. Nothing here touches either
    // player's saves or eligibility: the template is the server's own world, and P1's campaign is copied into a
    // copy of it at each new session (ServerInitialization). No Steam login, no heartbeat.
    internal static partial class ServerMode
    {
        static string templateOut;
        internal static bool MakingTemplate => templateOut != null;
        static bool tChoseSlot, tChoseDifficulty, tAskedEnd, tDone;
        static float tTitleNext, tReportNext, tSaveStableSince, tStarted;
        static long tSaveLength = -1; static DateTime tSaveTime;
        static string tLastStep;

        static void ConfigureTemplate(string[] args)
        {
            templateOut = Arg(args, "-noah-make-template");
            if (templateOut == null) return;
            if (seedFile != null || Arg(args, "-noah-sessions") != null) throw new InvalidOperationException("-noah-make-template takes an empty -noah-server profile and no seed.");
            templateOut = Path.TrimEndingDirectorySeparator(Path.GetFullPath(templateOut));
            if (Directory.EnumerateFileSystemEntries(profile).Any()) throw new InvalidOperationException("The template profile must be empty: " + profile);
            if (Directory.Exists(templateOut) || File.Exists(templateOut)) throw new InvalidOperationException("The template folder already exists: " + templateOut);
            if (templateOut.StartsWith(profile + Path.DirectorySeparatorChar, StringComparison.OrdinalIgnoreCase) || templateOut.Equals(profile, StringComparison.OrdinalIgnoreCase))
                throw new InvalidOperationException("The template folder must be outside the profile.");
            Say($"Template mode: a new file in {profile}, kept in {templateOut} once its first save is written");
        }

        static void TemplateStep(string step)
        {
            if (step == tLastStep) return;
            tLastStep = step;
            Say("Template: " + step);
        }

        // The game's Give Up switch is saved with the slot. Logged while a template is made: when the game sets it,
        // and every change seen, with the story phase, game state and map.
        static string giveupSeen;
        [HarmonyPostfix, HarmonyPatch(typeof(PlayDataStatus), nameof(PlayDataStatus.SetDisbleGiveup))]
        static void GiveupSwitchSet(bool __0)
        {
            if (MakingTemplate) Say($"Template: the game set its Give Up switch to disabled={__0} ({GiveupWhere()})");
        }
        static string GiveupWhere()
        {
            try
            {
                var gm = ProbeBehaviour.Manager;
                var st = gm != null && !gm.WasCollected ? gm.GetStageMng() : null;
                return $"story phase {GameMain.GetCurrent()?.GetGameStatus()?.PhaseStatus?.GetPhase()}, open menus: {OpenMenuNames()}, " +
                       $"map {(st == null ? "-" : st.GetCurrentMapId().ToString())}";
            }
            catch (Exception e) { return "where unknown: " + e.Message; }
        }
        static void WatchGiveup()
        {
            try
            {
                var v = GameMain.GetCurrent()?.GetGameStatus()?.PlaydataStatus?.IsDisbleGiveup().ToString();
                if (v != null && v != giveupSeen) { Say($"Template: Give Up disabled {v} ({GiveupWhere()})"); giveupSeen = v; }
            }
            catch { }
        }

        static void TemplateTick()
        {
            if (tDone || !profileVerified) return;
            WatchGiveup();
            float now = Time.realtimeSinceStartup;
            if (tStarted == 0) tStarted = now;
            if (now - tStarted > 900) { TemplateFail("no first save after 15 minutes"); return; }
            PressStory();
            var gm = ProbeBehaviour.Manager;
            if (now >= tReportNext)
            {
                tReportNext = now + 10;
                Say($"Template at {now - tStarted:F0}s: game " + (gm == null || gm.WasCollected ? "not started" :
                    $"{gm.mState.state} loading={gm.IsLoading()} free={gm.IsFreePlay()} map {gm.GetStageMng()?.GetCurrentMapId()}") +
                    $", story phase {GameMain.GetCurrent()?.GetGameStatus()?.PhaseStatus?.GetPhase()}, open menus: {OpenMenuNames()}");
            }
            if (gm == null || gm.WasCollected || !gm.IsGameStarted())
            {
                var title = OpenMenu<TitleMenu>();
                if (title != null && !tChoseSlot && now >= tTitleNext) { tTitleNext = now + 3; TemplateStep("title: start"); title.OnClickStart(); return; }
                var load = OpenMenu<LoadMenu>();
                // The load menu asks before it starts a new file in an empty slot, in its own one-button dialog (Yes).
                if (load != null && tChoseSlot && !tChoseDifficulty)
                    foreach (var d in UnityEngine.Object.FindObjectsOfType<DialogMenu>())
                        if (d != null && d.state == BaseMenu.State.Opened && d.mHandler != null && d.mHandler.Pointer == load.Pointer && now >= tTitleNext)
                        {
                            tTitleNext = now + 2;
                            TemplateStep($"load menu asks \"{Text(d.TitleText)}\": \"{Text(d.MessageText)}\"; pressing Yes");
                            d.OnClick();
                            return;
                        }
                if (load != null && !tChoseSlot && load.mState == LoadMenu.LoadState.None)
                {
                    var system = GameMain.GetCurrent()?.GetGameStatus()?.SystemDataStatus;
                    if (system?.Header == null) return;
                    foreach (var slot in load.Slot)
                    {
                        if (slot == null || slot.SlotIdx != 0) continue;
                        if (!system.Header[0].bLoaded) return;
                        if (slot.IsExistData() || slot.IsErrorData() || !system.IsNoFileHeader(0)) { TemplateFail("slot 1 of the template profile is not empty"); return; }
                        tChoseSlot = true; TemplateStep("load menu: new file in slot 1"); load.OnClick(slot); return;
                    }
                    return;
                }
                if (tChoseSlot && !tChoseDifficulty)
                {
                    var difficulty = OpenMenu<DifficultyMenu>();
                    if (difficulty != null)
                        foreach (var choice in difficulty.DifficultyMenuElements)
                            if (choice != null && choice.GetDifficulty() == Difficulty.Normal)
                            { tChoseDifficulty = true; TemplateStep("difficulty: Normal"); difficulty.OnClick(choice); return; }
                }
                return;
            }
            StoryScenes(gm, now);
            var stage = gm.GetStageMng();
            string map = stage?.GetCurrentMapId().ToString() ?? "";
            // The tutorial dungeon, free to play: end it the way its own last trigger does.
            if (!tAskedEnd && stage != null && stage.GetDungeonId().IsValid() && map.StartsWith("ma_tutorial", StringComparison.Ordinal) &&
                gm.mState.state == GameStateType.Main && gm.IsFreePlay() && !gm.IsLoading() && !gm.GetStateTarget().IsReserve())
            {
                tAskedEnd = true;
                TemplateStep($"free play in {map}: asking the game to end the tutorial (EndDungeonTarget(Tutorial))");
                gm.GetStateTarget().Reserve(new EndDungeonTarget(EndDungeonType.Tutorial));
                return;
            }
            var notice = OpenMenu<AutoSaveDialogMenu>();
            if (notice != null) { notice.OnClick(); TemplateStep("auto-save notice closed"); }
            // The first slot save: written once the town scene ends. Wait until it has stopped changing.
            string slotFile = Path.Combine(profile, "SaveData00.sav");
            if (!File.Exists(slotFile)) return;
            var info = new FileInfo(slotFile);
            if (info.Length != tSaveLength || info.LastWriteTimeUtc != tSaveTime) { tSaveLength = info.Length; tSaveTime = info.LastWriteTimeUtc; tSaveStableSince = now; TemplateStep($"first slot save written ({info.Length} bytes)"); return; }
            bool inTown = stage != null && !stage.GetDungeonId().IsValid() && gm.mState.state == GameStateType.Main && gm.IsFreePlay() && !gm.IsLoading();
            if (!inTown || now - tSaveStableSince < 5) return;
            FinishTemplate(slotFile);
        }

        static string OpenMenuNames()
        {
            try { return string.Join(", ", UnityEngine.Object.FindObjectsOfType<BaseMenu>().Where(m => m != null && m.state == BaseMenu.State.Opened).Select(m => m.GetIl2CppType().Name).Distinct()); }
            catch (Exception e) { return "unknown (" + e.Message + ")"; }
        }

        static void FinishTemplate(string slotFile)
        {
            tDone = true;
            try
            {
                byte[] slot = File.ReadAllBytes(slotFile), system = File.ReadAllBytes(Path.Combine(profile, "SystemSave.sav"));
                // The game's own decoder and phase table: the save must be past the introduction.
                var stream = new Il2CppSystem.IO.MemoryStream(slot);
                var save = new SaveData();
                save.Serialize(new Il2CppSystem.IO.BinaryReader(stream));
                if (stream.Position != slot.Length) throw new InvalidDataException("the first save could not be read completely");
                string unfinished = IntroductionUnfinished(save);
                if (unfinished != null) throw new InvalidDataException("the first save is still in the introduction: " + unfinished);
                // Written into a staging folder beside the output, checked, then moved into place in one step.
                string staging = templateOut + ".partial-" + Guid.NewGuid().ToString("N");
                Directory.CreateDirectory(staging);
                string slotHash = Hash(slot), systemHash = Hash(system);
                WriteDurable(Path.Combine(staging, "SaveData00.sav"), slot);
                WriteDurable(Path.Combine(staging, "SystemSave.sav"), system);
                if (Hash(File.ReadAllBytes(Path.Combine(staging, "SaveData00.sav"))) != slotHash || Hash(File.ReadAllBytes(Path.Combine(staging, "SystemSave.sav"))) != systemHash)
                    throw new IOException("the copied template does not match the game's save");
                File.WriteAllText(Path.Combine(staging, "template.txt"),
                    $"slot={slotHash}{Environment.NewLine}system={systemHash}{Environment.NewLine}phase={save.Phase}{Environment.NewLine}" +
                    $"difficulty={save.Header.Difficulty}{Environment.NewLine}game={Application.version}{Environment.NewLine}created={DateTime.UtcNow:O}{Environment.NewLine}");
                Directory.Move(staging, templateOut);
                Say($"Template ready: story phase {save.Phase}, difficulty {save.Header.Difficulty}, slot {slot.Length} bytes {slotHash}, system {system.Length} bytes {systemHash}; " +
                    $"Give Up disabled in the save {save.bDisableGiveup}");
                EndTemplate(0);
            }
            catch (Exception e) { TemplateFail(e.Message); }
        }

        static void TemplateFail(string why)
        {
            tDone = true;
            Say("Template failed: " + why + ". The profile is kept for review; the template folder was not created.");
            EndTemplate(5);
        }

        static void EndTemplate(int code)
        {
            ReleaseHostLock();
            Environment.Exit(code);
        }
    }
}
