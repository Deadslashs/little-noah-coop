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

    // Step 06 diagnostic: every state change the game reserves (room jumps, item gets, events), with where the
    // server Noah stands, so a change caused by its position shows in the trace.
    [HarmonyPrefix, HarmonyPatch(typeof(GameStateTarget), nameof(GameStateTarget.Reserve))]
    static void LogReserve(BaseStateTarget __0)
    {
        try
        {
            var me = DriverLoop.Gm?.GetPlayerCtrl()?.Character;
            DriverLoop.Log($"failreserve: {__0?.GetIl2CppType().Name} noah at {me?.transform.position.ToString("F1")} {Where()}");
        }
        catch { }
    }

    [HarmonyPrefix, HarmonyPatch(typeof(GameUtility), nameof(GameUtility.ReserveItemGet))]
    static void LogItemGet(GR.IntKey128 __0, GR.IntKey128 __1, bool __2, bool __3)
    {
        try
        {
            var me = DriverLoop.Gm?.GetPlayerCtrl()?.Character;
            DriverLoop.Log($"failreserve: ItemGet item {__0} from {__1} ({__2}/{__3}) noah at {me?.transform.position.ToString("F1")} {Where()}");
            DriverLoop.Log("failreserve: ItemGet stack " + Environment.StackTrace.Replace(Environment.NewLine, " | "));
        }
        catch { }
    }

    [HarmonyPrefix, HarmonyPatch(typeof(GameUtility), nameof(GameUtility.ReserveSmnGet), new[] { typeof(GR.IntKey128), typeof(GR.IntKey128), typeof(bool), typeof(bool) })]
    static void LogSmnGet(GR.IntKey128 __0, GR.IntKey128 __1)
    {
        try { DriverLoop.Log($"failreserve: SmnGet {__0} from {__1} noah at {DriverLoop.Gm?.GetPlayerCtrl()?.Character?.transform.position.ToString("F1")} {Where()}"); } catch { }
    }
    [HarmonyPrefix, HarmonyPatch(typeof(GetState), nameof(GetState.Enter))]
    static void LogGetEnter()
    {
        try
        {
            var gm = DriverLoop.Gm;
            DriverLoop.Log($"failreserve: GetState entered {Where()}");
            foreach (var m in UnityEngine.Object.FindObjectsOfType<BaseMenu>()) if (m != null && m.state != BaseMenu.State.Closed) DriverLoop.Log($"failreserve:   open menu {m.GetIl2CppType().Name} {m.state}");
        }
        catch (Exception e) { DriverLoop.Log("failreserve: GetState log failed " + e.Message); }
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

    // Step 06 (S09): the server's own Noah must not affect play. These commands aim the game's own paths at
    // it: a hit through its public hit entry, gold dropped on it through the game's spawner, and the Noah
    // moved onto every item, chest, door and enemy in the room. "status" reports what changed.
    static readonly System.Collections.Generic.List<(string what, Vector3 at)> noahTargets = new();
    static Vector3 noahHome; static bool haveHome;

    static void NoahAudit(string sub)
    {
        var gm = DriverLoop.Gm;
        var me = gm?.GetPlayerCtrl()?.Character;
        if (me == null) { DriverLoop.Log("failnoah: no server Noah"); return; }
        var parts = sub.Split(' ');
        switch (parts[0])
        {
            case "status":
            {
                int cols = 0, colsOn = 0, bodies = 0, bodiesOn = 0;
                foreach (var c in me.GetComponentsInChildren<Collider2D>(true)) { cols++; if (c.enabled) colsOn++; }
                foreach (var b in me.GetComponentsInChildren<Rigidbody2D>(true)) { bodies++; if (b.simulated) bodiesOn++; }
                int items = 0, itemsActive = 0, doors = 0, enemies = 0;
                foreach (var p in UnityEngine.Object.FindObjectsOfType<PlacementObjectBehavior>()) { items++; if (p.gameObject.activeInHierarchy) itemsActive++; }
                foreach (var d in UnityEngine.Object.FindObjectsOfType<DoorObjectBehavior>()) doors++;
                foreach (var e in UnityEngine.Object.FindObjectsOfType<BattleCharaData>())
                    if (e != null && e.Pointer != me.Pointer && !e.IsDeath() && e.gameObject.activeInHierarchy) enemies++;
                float nearestDoor = float.MaxValue; int doorways = 0;
                foreach (var p in UnityEngine.Object.FindObjectsOfType<PlacementObjectBehavior>())
                    if (p != null && p.gameObject.activeInHierarchy && p.GetTargetId().ToString().StartsWith("door")) { doorways++; nearestDoor = Math.Min(nearestDoor, Vector2.Distance(me.transform.position, p.transform.position)); }
                foreach (var d in UnityEngine.Object.FindObjectsOfType<DoorObjectBehavior>())
                    if (d != null && d.gameObject.activeInHierarchy) { doorways++; nearestDoor = Math.Min(nearestDoor, Vector2.Distance(me.transform.position, d.transform.position)); }
                var hp = me.Parameter; var st = GameMain.GetCurrent()?.GetGameStatus();
                var sn = Type.GetType("NoahCoop.ServerNoah, NoahCoop"); var sm = Type.GetType("NoahCoop.ServerMode, NoahCoop");
                const System.Reflection.BindingFlags F = System.Reflection.BindingFlags.Static | System.Reflection.BindingFlags.Public | System.Reflection.BindingFlags.NonPublic;
                DriverLoop.Log($"failnoah: status colliders on {colsOn}/{cols} bodies simulated {bodiesOn}/{bodies} hp {hp?.GetHp()}/{hp?.GetMaxHp()} " +
                    $"dead={me.IsDeath()} gold={st?.BtlDataStatus?.Gold} pos={me.transform.position.ToString("F1")} items {itemsActive}/{items} active doors {doors} others alive {enemies} " +
                    $"doorways {doorways} nearest door {(doorways > 0 ? nearestDoor.ToString("F1") : "none")} pin={(sn?.GetProperty("Pin", F)?.GetValue(null) is Vector3 pv ? pv.ToString("F1") : "none")} " +
                    $"clear={gm.GetStageMng()?.IsClearContent()} keptOut={sn?.GetProperty("KeptOut", F)?.GetValue(null)} ready={sm?.GetProperty("Ready", F)?.GetValue(null)} " +
                    $"counters [{sn?.GetProperty("Summary", F)?.GetValue(null)}] {Where()}");
                break;
            }
            case "hit":
            {
                var hit = new BattleCharaData.HitData();
                hit.Value = float.Parse(parts.Length > 1 ? parts[1] : "50", System.Globalization.CultureInfo.InvariantCulture);
                hit.AttackCharaType = BattleCharaData.CharaType.Enemy;
                var before = me.Parameter?.GetHp();
                me.OnHit(hit);
                DriverLoop.Log($"failnoah: hit {hit.Value} sent through the public hit entry at hp {before} {Where()}");
                break;
            }
            case "gold":
            {
                int amount = parts.Length > 1 ? int.Parse(parts[1]) : 50;
                BattleUtil.SpawnGold(me.transform.position, amount, true);
                DriverLoop.Log($"failnoah: {amount} gold dropped on the server Noah at {me.transform.position.ToString("F1")} {Where()}");
                break;
            }
            case "targets":
            {
                noahTargets.Clear();
                if (!haveHome) { noahHome = me.transform.position; haveHome = true; }
                foreach (var p in UnityEngine.Object.FindObjectsOfType<PlacementObjectBehavior>())
                    if (p != null && p.gameObject.activeInHierarchy && !p.GetTargetId().ToString().StartsWith("door")) noahTargets.Add(($"item {p.name} [{p.GetObjectType()}/{p.GetTargetType()}/{p.GetTargetId()}]", p.transform.position));
                foreach (var e in UnityEngine.Object.FindObjectsOfType<BattleCharaData>())
                    if (e != null && e.Pointer != me.Pointer && !e.IsDeath() && e.gameObject.activeInHierarchy) noahTargets.Add(("chara " + e.name, e.transform.position));
                var mapId = gm.GetStageMng()?.GetCurrentMapId();
                var trig = GameDataManager.GetCurrent()?.MapTriggerData?.Rows;
                if (trig != null && mapId != null) foreach (var r in trig)
                    if (r != null && r.MapId == mapId.Value)
                        DriverLoop.Log($"failnoah: map trigger {r.ID} target {r.TargetType} {r.TargetId}/{r.TargetIdSub} once={r.bOnce} cond {r.Condition} {r.ConditionTarget} run {r.RunType} {r.RunId}/{r.RunIdSub} {r.RunParameter}");
                foreach (var o in UnityEngine.Object.FindObjectsOfType<MapObjectBehavior>())
                    if (o != null && o.gameObject.activeInHierarchy)
                        DriverLoop.Log($"failnoah: map object {o.name} id {o.GetTargetId()} type {o.GetTargetType()}/{o.GetObjectType()} at {o.transform.position.ToString("F1")} size {o.GetWidth():F1}x{o.GetHeight():F1}");
                foreach (var o in UnityEngine.Object.FindObjectsOfType<BattleObjectBehaviour>())
                    if (o != null && o.gameObject.activeInHierarchy && o.TryCast<PlacementObjectBehavior>() == null && o.TryCast<DoorObjectBehavior>() == null)
                        DriverLoop.Log($"failnoah: other object {o.GetIl2CppType().Name} {o.name} at {o.transform.position.ToString("F1")}");
                DriverLoop.Log($"failnoah: targets {noahTargets.Count}: {string.Join("; ", noahTargets.ConvertAll(x => x.what + " " + x.at.ToString("F1")))} {Where()}");
                break;
            }
            case "goto":
            {
                int i = int.Parse(parts[1]);
                if (i < 0 || i >= noahTargets.Count) { DriverLoop.Log($"failnoah: no target {i}"); break; }
                me.transform.position = noahTargets[i].at;
                DriverLoop.Log($"failnoah: moved onto target {i} ({noahTargets[i].what}) at {noahTargets[i].at.ToString("F1")} {Where()}");
                break;
            }
            case "nudge":
            {
                var from = me.transform.position;
                // Through the game's own warp, so the game itself holds the new position.
                gm.GetPlayerCtrl().Warp(from + new Vector3(float.Parse(parts.Length > 1 ? parts[1] : "1.5", System.Globalization.CultureInfo.InvariantCulture), 0, 0), false);
                DriverLoop.Log($"failnoah: warped from {from.ToString("F1")} to {me.transform.position.ToString("F1")} {Where()}");
                break;
            }
            case "home":
                if (haveHome) me.transform.position = noahHome;
                DriverLoop.Log($"failnoah: moved home to {noahHome.ToString("F1")} {Where()}");
                break;
            default:
                DriverLoop.Log("failnoah: unknown " + sub);
                break;
        }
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
            else if (cmd.StartsWith("faildialog close", StringComparison.Ordinal) || cmd == "failmenu close")
            {
                // Stands in for P1 resolving a paused menu: closes it through the game's own menu manager.
                BaseMenu m = cmd == "failmenu close" ? FindSystemMenu() : FindDialogMenu();
                if (m == null) { DriverLoop.Log(cmd + ": no menu loaded"); return true; }
                GameMain.GetCurrent().GetMenuMng().Close(m.MenuId, false);
                DriverLoop.Log($"{cmd}: closed {m.GetIl2CppType().Name} id={m.MenuId} -> state={m.state} {Where()}");
            }
            else if (cmd.StartsWith("failnoah ", StringComparison.Ordinal))
            {
                NoahAudit(cmd.Substring(9).Trim());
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
