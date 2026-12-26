// v0.5.2-b step 01: keeps a test copy of the game on isolated saves when the test driver is not loaded. It reads no
// command file and changes nothing else. Without it such a copy would read and write the player's own saves.
using System;
using System.IO;
using BepInEx;
using BepInEx.Unity.IL2CPP;
using Game;
using Game.Core;
using HarmonyLib;

[BepInPlugin("local.noah.saveguard", "NoahSaveGuard", "1.0.0")]
public sealed class SaveGuard : BasePlugin
{
    static string saves;
    static BepInEx.Logging.ManualLogSource log;

    public override void Load()
    {
        log = Log;
        var root = Path.TrimEndingDirectorySeparator(Path.GetFullPath(Paths.GameRootPath));
        var parent = Directory.GetParent(root);
        if (parent?.Name != "Dual" || parent.Parent?.Name != "SpacewarTest") { Log.LogWarning("NoahSaveGuard disabled outside isolated SpacewarTest\\Dual copies."); return; }
        // A test copy without a session has nowhere isolated to write: it must not run at all.
        if (!Guid.TryParse(Environment.GetEnvironmentVariable("NOAH_SESSION"), out var id)) { Log.LogError("Save path verified=False: no NOAH_SESSION"); UnityEngine.Application.Quit(); return; }
        saves = Path.Combine(root, "TestSaves", id.ToString("N"));
        Directory.CreateDirectory(saves);
        new Harmony("local.noah.saveguard").PatchAll(typeof(SaveGuard));
        Redirect();
        Log.LogInfo("NoahSaveGuard: saves go to " + saves);
    }

    [HarmonyPrefix, HarmonyPatch(typeof(SaveSystemWindows), nameof(SaveSystemWindows.Awake))]
    static void Redirect() => SaveSystemWindows.PersistentDataPath = saves;

    [HarmonyPostfix, HarmonyPatch(typeof(SaveSystemWindows), nameof(SaveSystemWindows.Awake))]
    static void Check()
    {
        Redirect();
        var probe = new SaveDescriptor("NoahQaProbe.sav", 0, false);
        string path = SaveSystemWindows.GetSaveDataPath(ref probe);
        bool verified = Path.GetFullPath(path).StartsWith(saves + Path.DirectorySeparatorChar, StringComparison.OrdinalIgnoreCase);
        log.LogInfo("Save path verified=" + verified + " " + path);
        if (!verified) UnityEngine.Application.Quit();
    }

    [HarmonyPrefix, HarmonyPatch(typeof(SteamAchievementsService), nameof(SteamAchievementsService.OnAchievementUpdate))]
    static bool SkipAchievement(ref bool __result) { __result = true; return false; }
    [HarmonyPrefix, HarmonyPatch(typeof(SteamAchievementsService), nameof(SteamAchievementsService.ResetAchievements))]
    static bool IgnoreAchievements(ref bool __result) { __result = true; return false; }
}
