using System;
using System.Diagnostics;
using System.IO;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading;
using Game;
using Game.Core;
using HarmonyLib;
using UnityEngine;

// Step 03 (S10), isolated failure-injection controls for v0.5.0-b server acceptance checks.
// Enabled ONLY inside SpacewarTest\Dual\Server for a profile under Profiles\failure-*\...
// started with both -noah-failure-audit and NOAH_FAILURE_AUDIT=1. Disabled in normal play.
internal static class FailureAudit
{
    const string SteamDll = "steam_api64";
    [DllImport(SteamDll)] static extern IntPtr SteamAPI_SteamGameServer_v013();
    [DllImport(SteamDll)] [return: MarshalAs(UnmanagedType.I1)] static extern bool SteamAPI_ISteamGameServer_BLoggedOn(IntPtr s);
    [DllImport(SteamDll)] static extern ulong SteamAPI_ISteamGameServer_GetSteamID(IntPtr s);
    [DllImport(SteamDll)] static extern void SteamAPI_ISteamGameServer_LogOff(IntPtr s);

    internal static bool Enabled { get; private set; }
    static int refuseRemaining;
    static bool crashBetween;
    static int totalSaveCalls;
    static int refusedSaveCalls;

    static string MaskSteamId(ulong id) => id == 0 ? "0" : $"type {(id >> 52) & 0xF}, ...{id % 10000:D4}";

    internal static bool Enable()
    {
        if (Environment.GetEnvironmentVariable("NOAH_FAILURE_AUDIT") != "1") return false;
        var args = Environment.GetCommandLineArgs();
        int index = Array.IndexOf(args, "-noah-server");
        if (index < 0 || index + 1 >= args.Length || Array.IndexOf(args, "-noah-failure-audit") < 0) return false;
        var root = Path.TrimEndingDirectorySeparator(Path.GetFullPath(BepInEx.Paths.GameRootPath));
        var profile = new DirectoryInfo(Path.GetFullPath(args[index + 1]));
        var expectedProfilesRoot = Path.Combine(root, "Profiles");
        if (!root.EndsWith(Path.DirectorySeparatorChar + Path.Combine("SpacewarTest", "Dual", "Server"), StringComparison.OrdinalIgnoreCase))
            return false;

        // Accept either Profiles\failure-<stamp> directly or Profiles\failure-<stamp>\<subprofile>.
        DirectoryInfo cursor = profile;
        bool validProfile = false;
        while (cursor != null && cursor.Parent != null)
        {
            if (cursor.Name.StartsWith("failure-", StringComparison.Ordinal) &&
                string.Equals(cursor.Parent.FullName, expectedProfilesRoot, StringComparison.OrdinalIgnoreCase))
            {
                validProfile = true;
                break;
            }
            cursor = cursor.Parent;
        }
        if (!validProfile) return false;

        Enabled = true;
        DriverLoop.Log("FAILAUDIT enabled");
        return true;
    }

    static string Where()
    {
        try
        {
            var gm = DriverLoop.Gm;
            var st = gm?.GetStageMng();
            return $"state={gm?.mState?.state} room={st?.GetStageId()}/{st?.GetCurrentMapId()} free={gm?.IsFreePlay()}";
        }
        catch { return "state=?"; }
    }

    static bool InterceptSavePrefix(int slot, ref bool __result)
    {
        totalSaveCalls++;
        if (refuseRemaining > 0)
        {
            refuseRemaining--;
            refusedSaveCalls++;
            __result = false;
            DriverLoop.Log($"FAILAUDIT SaveGame(slot {slot + 1}) refused (remaining={refuseRemaining}, totalRefused={refusedSaveCalls}) {Where()}");
            return false;
        }
        DriverLoop.Log($"FAILAUDIT SaveGame(slot {slot + 1}) allowed (call={totalSaveCalls}, crashBetween={crashBetween}) {Where()}");
        return true;
    }

    static void InterceptSavePostfix(int slot, bool __result)
    {
        if (crashBetween)
        {
            crashBetween = false;
            DriverLoop.Log($"FAILAUDIT terminating after SaveGame(slot {slot + 1}) before room metadata replacement (nativeResult={__result}) {Where()}");
            Process.GetCurrentProcess().Kill();
        }
    }

    [HarmonyPrefix, HarmonyPatch(typeof(SaveDataManager), nameof(SaveDataManager.SaveGame), new[] { typeof(int) })]
    static bool SaveGame1Prefix(int __0, ref bool __result) => InterceptSavePrefix(__0, ref __result);

    [HarmonyPostfix, HarmonyPatch(typeof(SaveDataManager), nameof(SaveDataManager.SaveGame), new[] { typeof(int) })]
    static void SaveGame1Postfix(int __0, bool __result) => InterceptSavePostfix(__0, __result);

    [HarmonyPrefix, HarmonyPatch(typeof(SaveDataManager), nameof(SaveDataManager.SaveGame), new[] { typeof(int), typeof(ulong) })]
    static bool SaveGame2Prefix(int __0, ref bool __result) => InterceptSavePrefix(__0, ref __result);

    [HarmonyPostfix, HarmonyPatch(typeof(SaveDataManager), nameof(SaveDataManager.SaveGame), new[] { typeof(int), typeof(ulong) })]
    static void SaveGame2Postfix(int __0, bool __result) => InterceptSavePostfix(__0, __result);

    static SystemMenu FindSystemMenu()
    {
        foreach (var m in Resources.FindObjectsOfTypeAll<SystemMenu>())
            if (m != null) return m;
        return null;
    }

    static DialogMenu FindDialogMenu()
    {
        foreach (var m in Resources.FindObjectsOfTypeAll<DialogMenu>())
            if (m != null) return m;
        return null;
    }

    internal static bool Handle(string cmd)
    {
        if (!cmd.StartsWith("fail", StringComparison.Ordinal)) return false;
        if (!Enabled)
        {
            DriverLoop.Log("fail commands refused outside the isolated failure audit");
            return true;
        }

        try
        {
            if (cmd == "failsave status")
            {
                DriverLoop.Log($"failsave: calls={totalSaveCalls} refused={refusedSaveCalls} refuseRemaining={refuseRemaining} crashBetween={crashBetween} {Where()}");
            }
            else if (cmd == "failsave off")
            {
                refuseRemaining = 0;
                crashBetween = false;
                DriverLoop.Log($"failsave: cleared all save fault injections; {Where()}");
            }
            else if (cmd.StartsWith("failsave refuse ", StringComparison.Ordinal))
            {
                string arg = cmd.Substring(16).Trim();
                refuseRemaining = string.Equals(arg, "always", StringComparison.OrdinalIgnoreCase) ? 9999 : Math.Max(0, int.Parse(arg));
                DriverLoop.Log($"failsave: armed refuse count={refuseRemaining}; {Where()}");
            }
            else if (cmd == "failsave crash-between")
            {
                crashBetween = true;
                DriverLoop.Log($"failsave: armed termination right after SaveGame before metadata write; {Where()}");
            }
            else if (cmd == "failmenu unknown")
            {
                var m = FindSystemMenu();
                if (m == null) { DriverLoop.Log("failmenu: no SystemMenu loaded"); return true; }
                // Opening the view directly leaves gameplay in Main and never exercises ClosePrompts.
                GameUtility.ReserveMenu(m.MenuId, default, false);
                DriverLoop.Log($"failmenu: reserved SystemMenu id={m.MenuId} {Where()}");
            }
            else if (cmd == "failmenu status")
            {
                var m = FindSystemMenu();
                if (m == null) { DriverLoop.Log("failmenu: no SystemMenu loaded"); return true; }
                DriverLoop.Log($"failmenu: SystemMenu view={m.state} {Where()}");
            }
            else if (cmd.StartsWith("faildialog open", StringComparison.Ordinal))
            {
                string prompt = cmd.Length > 16 ? cmd.Substring(16).Trim() : "UNVERIFIED DESTRUCTIVE TEST PROMPT";
                var d = FindDialogMenu();
                if (d == null) { DriverLoop.Log("faildialog: no DialogMenu loaded"); return true; }
                bool opened = GameMain.GetCurrent().GetMenuMng().Open(d.MenuId);
                if (d.MessageText != null) d.MessageText.text = prompt;
                DriverLoop.Log($"faildialog: opened DialogMenu id={d.MenuId} -> {opened} state={d.state} text='{prompt}' {Where()}");
            }
            else if (cmd.StartsWith("failstall ", StringComparison.Ordinal))
            {
                int ms = Math.Clamp(int.Parse(cmd.Substring(10).Trim()), 100, 15000);
                DriverLoop.Log($"failstall: blocking main thread for {ms}ms {Where()}");
                Thread.Sleep(ms);
                DriverLoop.Log($"failstall: resumed after {ms}ms {Where()}");
            }
            else if (cmd == "failsteam status")
            {
                IntPtr gs = SteamAPI_SteamGameServer_v013();
                bool on = gs != IntPtr.Zero && SteamAPI_ISteamGameServer_BLoggedOn(gs);
                ulong id = gs != IntPtr.Zero ? SteamAPI_ISteamGameServer_GetSteamID(gs) : 0;
                DriverLoop.Log($"failsteam: gs={gs != IntPtr.Zero} loggedOn={on} id=({MaskSteamId(id)}) {Where()}");
            }
            else if (cmd == "failsteam logoff")
            {
                IntPtr gs = SteamAPI_SteamGameServer_v013();
                bool wasOn = gs != IntPtr.Zero && SteamAPI_ISteamGameServer_BLoggedOn(gs);
                ulong beforeId = gs != IntPtr.Zero ? SteamAPI_ISteamGameServer_GetSteamID(gs) : 0;
                if (gs != IntPtr.Zero) SteamAPI_ISteamGameServer_LogOff(gs);
                DriverLoop.Log($"failsteam: LogOff requested (wasLoggedOn={wasOn}, beforeId=({MaskSteamId(beforeId)})) {Where()}");
            }
            else
            {
                DriverLoop.Log("fail: unknown command " + cmd);
            }
        }
        catch (Exception e)
        {
            DriverLoop.Log($"{cmd}: failed {e.GetType().Name}: {e.Message}");
        }
        return true;
    }
}
