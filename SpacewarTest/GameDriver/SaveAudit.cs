using System;
using System.Collections;
using System.Collections.Generic;
using System.IO;
using System.Reflection;
using Game;
using HarmonyLib;
using UnityEngine;

// Step 02 (S25–27), isolated test only: the game's own Save & Quit next to the server's direct save.
// Enabled only for an isolated server profile <server copy>\Profiles\save-*\p1 started with
// -noah-save-audit and NOAH_SAVE_AUDIT=1. Logs every native save call in order, drives the system
// menu's own Save & Quit, and dumps any save file field by field so two saves can be compared.
internal static class SaveAudit
{
    internal static bool Enabled { get; private set; }

    internal static bool Enable()
    {
        if (Environment.GetEnvironmentVariable("NOAH_SAVE_AUDIT") != "1") return false;
        var args = Environment.GetCommandLineArgs();
        int index = Array.IndexOf(args, "-noah-server");
        if (index < 0 || index + 1 >= args.Length || Array.IndexOf(args, "-noah-save-audit") < 0) return false;
        var root = Path.TrimEndingDirectorySeparator(Path.GetFullPath(BepInEx.Paths.GameRootPath));
        var profile = new DirectoryInfo(args[index + 1]);
        if (!root.EndsWith(Path.DirectorySeparatorChar + Path.Combine("SpacewarTest", "Dual", "Server"), StringComparison.OrdinalIgnoreCase)
            || profile.Name != "p1" || profile.Parent == null
            || !profile.Parent.Name.StartsWith("save-", StringComparison.Ordinal)
            || !string.Equals(profile.Parent.Parent?.FullName, Path.Combine(root, "Profiles"), StringComparison.OrdinalIgnoreCase))
            return false;
        Enabled = true;
        DriverLoop.Log("SAVE audit enabled");
        return true;
    }

    static string Where()
    {
        try
        {
            var gm = DriverLoop.Gm;
            var st = gm?.GetStageMng();
            return $"state={gm?.mState?.state} room={st?.GetStageId()}/{st?.GetCurrentMapId()} clear={st?.IsClearContent()} free={gm?.IsFreePlay()}";
        }
        catch { return "state=?"; }
    }

    // The native calls, in the order the game makes them.
    [HarmonyPrefix, HarmonyPatch(typeof(GameManager), nameof(GameManager.UpdateSaveParam), new[] { typeof(SaveType), typeof(bool) })]
    static void UpdateSaveParam2(SaveType __0, bool __1) => DriverLoop.Log($"SAVE call UpdateSaveParam({__0}, {__1}) {Where()}");

    [HarmonyPrefix, HarmonyPatch(typeof(GameManager), nameof(GameManager.UpdateSaveParam), new[] { typeof(SaveType), typeof(GR.IntKey128), typeof(GR.IntKey128), typeof(GR.IntKey128) })]
    static void UpdateSaveParam4(SaveType __0, GR.IntKey128 __1, GR.IntKey128 __2, GR.IntKey128 __3) => DriverLoop.Log($"SAVE call UpdateSaveParam({__0}, {__1}, {__2}, {__3}) {Where()}");

    [HarmonyPrefix, HarmonyPatch(typeof(SaveDataManager), nameof(SaveDataManager.SaveGame), new[] { typeof(int) })]
    static void SaveGame1(int __0) => DriverLoop.Log($"SAVE call SaveGame(slot {__0 + 1}) {Where()}");

    [HarmonyPrefix, HarmonyPatch(typeof(SaveDataManager), nameof(SaveDataManager.SaveGame), new[] { typeof(int), typeof(ulong) })]
    static void SaveGame2(int __0, ulong __1) => DriverLoop.Log($"SAVE call SaveGame(slot {__0 + 1}, {__1}) {Where()}");

    [HarmonyPrefix, HarmonyPatch(typeof(GameManager), nameof(GameManager.ReturnTitle))]
    static void ReturnTitle() => DriverLoop.Log($"SAVE call ReturnTitle {Where()}");

    [HarmonyPrefix, HarmonyPatch(typeof(GameUtility), nameof(GameUtility.ReserveReturnTitle))]
    static void ReserveReturnTitle() => DriverLoop.Log($"SAVE call ReserveReturnTitle {Where()}");

    [HarmonyPrefix, HarmonyPatch(typeof(SystemMenu), nameof(SystemMenu.OnClickSuspend))]
    static void ClickSuspend(SystemMenu __instance) => DriverLoop.Log($"SAVE call SystemMenu.OnClickSuspend disableSuspend={__instance.bDisableSuspend} state={__instance.mState} {Where()}");

    [HarmonyPrefix, HarmonyPatch(typeof(SystemMenu), nameof(SystemMenu.Game_IDialogHandler_OnDecideDialog))]
    static void Decide(SystemMenu __instance) => DriverLoop.Log($"SAVE call SystemMenu.OnDecideDialog type={__instance.mType} state={__instance.mState} {Where()}");

    static SystemMenu Menu()
    {
        foreach (var m in Resources.FindObjectsOfTypeAll<SystemMenu>()) if (m != null) return m;
        return null;
    }

    static string Describe(SystemMenu m) =>
        $"id={m.MenuId} state={m.state} sys={m.mState} type={m.mType} disableSuspend={m.bDisableSuspend} disableGiveup={m.DisableGiveup} " +
        $"suspendButton={m.Suspend?.interactable}/{m.Suspend?.gameObject?.activeInHierarchy}/submitDisabled={m.Suspend?.bDisableSubmit}/disabledView={m.Suspend?.DisableObject?.activeInHierarchy} " +
        $"giveupButton={m.Giveup?.interactable}/{m.Giveup?.gameObject?.activeInHierarchy}/submitDisabled={m.Giveup?.bDisableSubmit}/disabledView={m.Giveup?.DisableObject?.activeInHierarchy} " +
        $"playDisableGiveup={GameMain.GetCurrent()?.GetGameStatus()?.PlaydataStatus.IsDisbleGiveup()} {Where()}";

    // Returns true when the command belongs to this audit.
    internal static bool Handle(string cmd)
    {
        if (!cmd.StartsWith("save")) return false;
        if (!Enabled) { DriverLoop.Log("save commands refused outside the isolated save audit"); return true; }
        try
        {
            if (cmd == "savemenu")
            {
                var m = Menu();
                if (m == null) { DriverLoop.Log("savemenu: no system menu loaded"); return true; }
                bool opened = GameMain.GetCurrent().GetMenuMng().Open(m.MenuId);
                DriverLoop.Log($"savemenu: open -> {opened}; {Describe(m)}");
            }
            else if (cmd == "savestate")
            {
                var m = Menu();
                DriverLoop.Log(m == null ? "savestate: no system menu" : "savestate: " + Describe(m));
                foreach (var b in UnityEngine.Object.FindObjectsOfType<BaseMenu>()) if (b.state == BaseMenu.State.Opened) DriverLoop.Log("savestate: open menu " + b.GetIl2CppType().FullName);
            }
            else if (cmd == "savesuspend" || cmd == "savesuspend force")
            {
                var m = Menu();
                if (m == null || m.state != BaseMenu.State.Opened) { DriverLoop.Log("savesuspend: system menu not open"); return true; }
                // A player cannot press a Save & Quit the game has disabled; only a forced press goes past it.
                if ((m.bDisableSuspend || m.Suspend?.bDisableSubmit == true) && cmd != "savesuspend force") { DriverLoop.Log("savesuspend: refused, the game has disabled Save & Quit here; " + Describe(m)); return true; }
                m.OnClickSuspend();
                DriverLoop.Log("savesuspend: pressed; " + Describe(m));
            }
            else if (cmd == "saveconfirm")
            {
                var m = Menu();
                if (m == null) { DriverLoop.Log("saveconfirm: no system menu"); return true; }
                m.Game_IDialogHandler_OnDecideDialog();
                DriverLoop.Log("saveconfirm: confirmed; " + Describe(m));
            }
            else if (cmd == "savewhere")
            {
                // Where the restored game put Noah, and what it carries.
                var gm = DriverLoop.Gm;
                var c = gm?.GetPlayerCtrl()?.Character;
                var hp = c?.Parameter;
                var ps = GameMain.GetCurrent()?.GetGameStatus()?.PlaydataStatus;
                DriverLoop.Log($"savewhere: {Where()} pos={c?.transform?.position} hp={hp?.GetHp()}/{hp?.GetMaxHp()} " +
                    $"way={c?.Character?.GetCharaWay()}");
            }
            else if (cmd.StartsWith("savedump "))
            {
                // savedump <label> <file>
                var parts = cmd.Split(' ', 3);
                var bytes = File.ReadAllBytes(parts[2]);
                var data = new SaveData();
                data.Serialize(new Il2CppSystem.IO.BinaryReader(new Il2CppSystem.IO.MemoryStream(bytes)));
                var lines = new List<string>();
                Dump(data, "", 0, lines);
                foreach (var l in lines) DriverLoop.Log($"SAVEDUMP {parts[1]} {l}");
                DriverLoop.Log($"savedump: {parts[1]} {lines.Count} fields");
            }
            else DriverLoop.Log("save: unknown command " + cmd);
        }
        catch (Exception e) { DriverLoop.Log($"{cmd}: failed {e.GetType().Name}: {e.Message}"); }
        return true;
    }

    static readonly HashSet<string> Skip = new() { "Pointer", "ObjectClass", "WasCollected", "isWrapped", "pooledPtr", "Length", "Count", "SyncRoot", "IsReadOnly", "IsFixedSize", "IsSynchronized", "Rank", "LongLength" };

    // Every public property, to a fixed depth; arrays give their length and elements.
    static void Dump(object o, string path, int depth, List<string> lines)
    {
        if (lines.Count > 20000) return;
        if (o == null) { lines.Add($"{path}=null"); return; }
        var t = o.GetType();
        if (t.IsPrimitive || t.IsEnum || o is string || o is GR.IntKey128 || depth >= 6)
        { lines.Add($"{path}={o}"); return; }
        if (o is IEnumerable seq && !(o is string))
        {
            int i = 0;
            foreach (var e in seq) { if (i >= 400) { lines.Add($"{path}[...]=more"); break; } Dump(e, $"{path}[{i}]", depth + 1, lines); i++; }
            lines.Add($"{path}.count={i}");
            return;
        }
        int n = 0;
        foreach (var p in t.GetProperties(BindingFlags.Public | BindingFlags.Instance))
        {
            if (Skip.Contains(p.Name) || p.GetIndexParameters().Length > 0) continue;
            object v;
            try { v = p.GetValue(o); } catch { continue; }
            Dump(v, path.Length == 0 ? p.Name : $"{path}.{p.Name}", depth + 1, lines);
            n++;
        }
        // Il2Cpp value types keep their data in public fields.
        foreach (var fi in t.GetFields(BindingFlags.Public | BindingFlags.Instance))
        {
            object v;
            try { v = fi.GetValue(o); } catch { continue; }
            Dump(v, path.Length == 0 ? fi.Name : $"{path}.{fi.Name}", depth + 1, lines);
            n++;
        }
        if (n == 0) lines.Add($"{path}={o}");
    }
}
