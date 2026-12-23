using System;
using System.IO;
using Game.Core;
using Game;
using HarmonyLib;

internal static class DualSession
{
    static readonly string role = Environment.GetEnvironmentVariable("NOAH_DUAL");
    internal static bool Active => role is "Host" or "Guest";
    internal static string SaveRoot;
    internal static bool Verified, Ready;
    static int seed;
    [HarmonyPrefix,HarmonyPatch(typeof(StageManager),nameof(StageManager.SetDungeon))]
    static void CommonStart(ref int __3){
        if(Ready || Environment.GetEnvironmentVariable("NOAH_NATIVE_LOBBY")=="1")return;   // on a co-op server the run's seed is the server's
        DriverLoop.Log("Starting dungeon seed "+__3+" -> "+seed);
        __3=seed;
    }

    internal static void Initialize(Harmony h)
    {
        var id = Guid.Parse(Environment.GetEnvironmentVariable("NOAH_SESSION"));
        seed=(BitConverter.ToInt32(id.ToByteArray(),0) & 0x3fffffff)+1;
        SaveRoot = Path.Combine(BepInEx.Paths.GameRootPath,"TestSaves",id.ToString("N"));
        Directory.CreateDirectory(SaveRoot);
        Directory.CreateDirectory(DriverLoop.Dir);
        h.PatchAll(typeof(DualSession));
        Redirect();
        // NOAH_NATIVE_LOBBY=1 keeps the mod's own Steam lobby code (launcher tests); otherwise the local two-game link replaces it.
        if(Environment.GetEnvironmentVariable("NOAH_NATIVE_LOBBY")=="1") { DriverLoop.Log("Native Steam lobby kept"); RouteAudit.Install(h); }
        else DualTransport.Start(h,role=="Host",id,int.Parse(Environment.GetEnvironmentVariable("NOAH_PORT")));
    }
    [HarmonyPrefix,HarmonyPatch(typeof(SaveSystemWindows),nameof(SaveSystemWindows.Awake))]
    static void Redirect() => SaveSystemWindows.PersistentDataPath = SaveRoot;

    [HarmonyPostfix,HarmonyPatch(typeof(SaveSystemWindows),nameof(SaveSystemWindows.Awake))]
    static void Check()
    {
        Redirect();
        var test = new SaveDescriptor("NoahQaProbe.sav",0,false);
        string path = SaveSystemWindows.GetSaveDataPath(ref test);
        Verified = Path.GetFullPath(path).StartsWith(SaveRoot+Path.DirectorySeparatorChar,StringComparison.OrdinalIgnoreCase);
        DriverLoop.Log("Save path verified="+Verified+" "+path);
        if(!Verified) UnityEngine.Application.Quit();
    }
    [HarmonyPrefix,HarmonyPatch(typeof(SteamAchievementsService),nameof(SteamAchievementsService.OnAchievementUpdate))]
    static bool SkipAchievement(ref bool __result){__result=true;return false;}
    [HarmonyPrefix,HarmonyPatch(typeof(SteamAchievementsService),nameof(SteamAchievementsService.ResetAchievements))]
    static bool IgnoreAchievements(ref bool __result){__result=true;return false;}
}


