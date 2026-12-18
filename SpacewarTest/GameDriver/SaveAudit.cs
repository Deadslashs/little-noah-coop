using System;
using System.Collections;
using System.Collections.Generic;
using System.IO;
using System.Reflection;
using Game;
using Game.Core;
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
        // Step 10 review: a slot session (the way P1 hosts) has a sessions root instead: Profiles\save-<stamp>\sessions.
        int sessions = Array.IndexOf(args, "-noah-sessions");
        bool slotSession = index < 0 && sessions >= 0;
        if (slotSession) index = sessions;
        if (index < 0 || index + 1 >= args.Length || Array.IndexOf(args, "-noah-save-audit") < 0) return false;
        var root = Path.TrimEndingDirectorySeparator(Path.GetFullPath(BepInEx.Paths.GameRootPath));
        var profile = new DirectoryInfo(Path.GetFullPath(args[index + 1]));
        if (!root.EndsWith(Path.DirectorySeparatorChar + Path.Combine("SpacewarTest", "Dual", "Server"), StringComparison.OrdinalIgnoreCase)
            || profile.Name != (slotSession ? "sessions" : "p1") || profile.Parent == null
            || !profile.Parent.Name.StartsWith("save-", StringComparison.Ordinal)
            || !string.Equals(profile.Parent.Parent?.FullName, Path.Combine(root, "Profiles"), StringComparison.OrdinalIgnoreCase))
            return false;
        Enabled = true;
        DriverLoop.Log("SAVE audit enabled");
        return true;
    }

    // The server refills its own Noah whenever HP is below the maximum. Log the HP it is about to refill, so a
    // restored HP below the maximum is seen before the server changes it.
    internal static void PatchServer(Harmony h)
    {
        Type server = null;
        foreach (var a in AppDomain.CurrentDomain.GetAssemblies()) if (a.GetName().Name == "NoahCoop") server = a.GetType("NoahCoop.ServerMode");
        var m = server == null ? null : AccessTools.Method(server, "KeepNoahOut");
        if (m == null) { DriverLoop.Log("SAVE audit: server refill not found"); return; }
        h.Patch(m, prefix: new HarmonyMethod(typeof(SaveAudit), nameof(BeforeRefill)));
    }

    static string lastHp;
    static int hpLogs;
    static void BeforeRefill(GameManager gm)
    {
        var hp = gm?.GetPlayerCtrl()?.Character?.Parameter;
        if (hp == null || hpLogs >= 40) return;
        var b = GameMain.GetCurrent()?.GetGameStatus()?.BtlDataStatus;
        var now = $"hp {hp.GetHp()}/{hp.GetMaxHp()} potions {b?.PotionNum}/{b?.PotionNumMax}";
        if (now == lastHp) return;
        lastHp = now; hpLogs++;
        DriverLoop.Log($"SAVE noah {now}{(hp.GetHp() > 0 && hp.GetHp() < hp.GetMaxHp() ? " (server refills it now)" : "")} {Where()}");
    }

    static string Potions()
    {
        var b = GameMain.GetCurrent()?.GetGameStatus()?.BtlDataStatus;
        var hp = DriverLoop.Gm?.GetPlayerCtrl()?.Character?.Parameter;
        return $"hp {hp?.GetHp()}/{hp?.GetMaxHp()} potions {b?.PotionNum}/{b?.PotionNumMax}";
    }

    static bool Treasure(Game.Database.PlecementCategory c) => c is >= Game.Database.PlecementCategory.Tresure_Nornal and <= Game.Database.PlecementCategory.Tresure_Supply
        or Game.Database.PlecementCategory.Tresure_SBig_Key;

    static void Objects(string label)
    {
        var pm = DriverLoop.Gm?.GetPlacementObjMng();
        var list = pm?.mCurrentMapData?.ObjList;
        int n = 0;
        if (list != null)
            foreach (var e in list)
            {
                var d = e.Value;
                var b = pm.GetObjectBehavior(e.Key);
                DriverLoop.Log($"saveobjects {label}: {d.Category} id={e.Key} get={d.bGet} activated={d.bActivated}/{d.bActivatedEnd} actions={d.ActionNum} items={d.Item?.Count} " +
                    $"live={(b == null ? "none" : $"{b.gameObject.activeInHierarchy}/enable={b.IsEnable()}/delete={b.bDelete}")}");
                n++;
            }
        int pops = 0;
        if (pm?.mPopList != null) foreach (var p in pm.mPopList) pops++;
        int floor = 0;
        foreach (var b in UnityEngine.Object.FindObjectsOfType<PlacementObjectBehavior>())
            if (b != null && b.gameObject.activeInHierarchy && !Treasure(b.Category) && b.Category is Game.Database.PlecementCategory.Item or Game.Database.PlecementCategory.Ally or Game.Database.PlecementCategory.Accessory)
            { floor++; DriverLoop.Log($"saveobjects {label}: on the floor {b.Category} {b.name} item={b.GetItem()} enable={b.IsEnable()} id={b.PlacementId}"); }
        int enemies = 0;
        foreach (var ch in UnityEngine.Object.FindObjectsOfType<BattleCharaData>())
            if (ch != null && ch.gameObject.activeInHierarchy && ch.BuildCharaType is BattleCharaData.CharaType.Enemy or BattleCharaData.CharaType.Boss && !ch.IsDeath()) enemies++;
        DriverLoop.Log($"saveobjects {label}: {n} placements, {pops} pops, {floor} on the floor, {enemies} living enemies; {Potions()} {Where()}");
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
    static void SaveGame1(SaveDataManager __instance, int __0) => DriverLoop.Log($"SAVE call SaveGame(slot {__0 + 1}) counter={__instance.mSaveID} {Where()}");

    // Step 05: the native counter and slot headers around loads (S31 SaveID stability).
    [HarmonyPrefix, HarmonyPatch(typeof(SaveDataManager), nameof(SaveDataManager.LoadGame))]
    static void LoadGame(SaveDataManager __instance, int __0) => DriverLoop.Log($"SAVE call LoadGame(slot {__0 + 1}) counter={__instance.mSaveID} {Headers()} {Where()}");

    static string Headers()
    {
        try
        {
            var headers = GameMain.GetCurrent()?.GetGameStatus()?.SystemDataStatus?.Header;
            if (headers == null) return "headers=none";
            var parts = new List<string>();
            for (int i = 0; i < headers.Length; i++)
            {
                var h = headers[i];
                if (!h.bLoaded) { parts.Add($"{i + 1}:unread"); continue; }
                var d = h.Header;
                parts.Add($"{i + 1}:id={d.SaveID} time={d.SaveTime} format={d.Format} challenges={d.ChallengeNum} stage={d.StageId}");
            }
            return "headers=[" + string.Join("; ", parts) + "]";
        }
        catch (Exception e) { return "headers=" + e.GetType().Name; }
    }

    [HarmonyPrefix, HarmonyPatch(typeof(SaveDataManager), nameof(SaveDataManager.SaveGame), new[] { typeof(int), typeof(ulong) })]
    static void SaveGame2(int __0, ulong __1) => DriverLoop.Log($"SAVE call SaveGame(slot {__0 + 1}, {__1}) {Where()}");

    // Refuse only the native request initiated by the isolated ID test command.
    static bool refuseSaveIdentity, refuseDeleteIdentity;

    [HarmonyPrefix, HarmonyPriority(Priority.Last), HarmonyPatch(typeof(SaveDataManager), nameof(SaveDataManager.SaveGame), new[] { typeof(int), typeof(ulong) })]
    static bool RefuseIdentitySave(ref bool __result)
    {
        if (!refuseSaveIdentity) return true;
        __result = false;
        return false;
    }

    [HarmonyPrefix, HarmonyPriority(Priority.Last), HarmonyPatch(typeof(SaveDataManager), nameof(SaveDataManager.DeleteSaveData))]
    static bool RefuseIdentityDelete(ref bool __result)
    {
        if (!refuseDeleteIdentity) return true;
        __result = false;
        return false;
    }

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
            else if (cmd == "savesuspend")
            {
                var m = Menu();
                if (m == null || m.state != BaseMenu.State.Opened) { DriverLoop.Log("savesuspend: system menu not open"); return true; }
                if (m.bDisableSuspend || m.Suspend == null || m.Suspend.bDisableSubmit || m.Suspend.DisableObject?.activeInHierarchy == true)
                { DriverLoop.Log("savesuspend: refused, the game has disabled Save & Quit here; " + Describe(m)); return true; }
                m.OnClickSuspend();
                DriverLoop.Log("savesuspend: pressed; " + Describe(m));
            }
            else if (cmd == "savegiveup")
            {
                var m = Menu();
                if (m == null || m.state != BaseMenu.State.Opened) { DriverLoop.Log("savegiveup: system menu not open"); return true; }
                if (m.DisableGiveup || m.Giveup?.bDisableSubmit == true || m.Giveup?.DisableObject?.activeInHierarchy == true) { DriverLoop.Log("savegiveup: refused, the game has disabled Give Up here; " + Describe(m)); return true; }
                m.OnClickGiveup();
                DriverLoop.Log("savegiveup: pressed; " + Describe(m));
            }
            else if (cmd.StartsWith("saveobjects"))
            {
                Objects(cmd.Length > 12 ? cmd.Substring(12) : "now");
            }
            else if (cmd == "savechest" || cmd == "savechest activate" || cmd == "savechest near" || cmd == "savechest event")
            {
                // Opens one closed chest in this room through the native interaction handler, with this Noah.
                var me = DriverLoop.Gm?.GetPlayerCtrl()?.Character;
                foreach (var b in UnityEngine.Object.FindObjectsOfType<PlacementObjectBehavior>())
                {
                    if (b == null || !b.gameObject.activeInHierarchy || !Treasure(b.Category) || !b.IsEnable() || b.bDisableIntractAction) continue;
                    if (cmd == "savechest event")
                    {
                        // The opening animation normally fires these events; with no viewer the server may not play it.
                        bool play = b.OnAnimEvPlayAnimAction(), evTarget = b.OnAnimEvTargetAction();
                        var r = DriverLoop.Gm.GetPlacementObjMng().mCurrentMapData.ObjList[b.PlacementId];
                        DriverLoop.Log($"savechest: {b.Category} {b.name} id={b.PlacementId} anim events play={play} target={evTarget}; record get={r.bGet} activated={r.bActivated}/{r.bActivatedEnd}");
                        return true;
                    }
                    if (cmd == "savechest near")
                    {
                        // Test only: stand the server Noah at the chest, as a player walks up to it.
                        var at = b.GetTransform().position;
                        me.transform.position = new Vector3(at.x, at.y, me.transform.position.z);
                        DriverLoop.Log($"savechest: moved to {b.Category} {b.name} id={b.PlacementId} at {at}");
                        return true;
                    }
                    var param = new TargetActionParam();
                    string flags = $"enableAction={b.IsEnableAction()} enableTarget={b.IsEnableTarget()}";
                    bool target = b.OnTarget(me);
                    // The server refuses every interaction by its own Noah; let this one call through (save audit only).
                    var opening = AccessTools.Property(Type.GetType("NoahCoop.ServerNoah, NoahCoop", true), "SaveAuditOpening");
                    bool ok;
                    try { opening?.SetValue(null, true); ok = b.OnAction(me, ref param); }
                    finally { opening?.SetValue(null, false); }
                    string how = "OnAction";
                    if (!ok && cmd == "savechest activate")
                    {
                        // The player opens a chest through an animation event that ends in Activate; call it directly.
                        b.Activate(); how = "Activate"; ok = true;
                    }
                    var rec = DriverLoop.Gm.GetPlacementObjMng().mCurrentMapData.ObjList[b.PlacementId];
                    DriverLoop.Log($"savechest: {b.Category} {b.name} id={b.PlacementId} {flags} OnTarget -> {target}, {how} -> {ok}; record get={rec.bGet} activated={rec.bActivated}/{rec.bActivatedEnd}");
                    return true;
                }
                DriverLoop.Log("savechest: no closed chest here");
            }
            else if (cmd.StartsWith("savekill"))
            {
                // "savekill boss" or "savekill all": the native death handler with this Noah as the killer (as bosshit dead).
                bool all = cmd.EndsWith("all");
                var me = DriverLoop.Gm?.GetPlayerCtrl()?.Character;
                int n = 0;
                foreach (var ch in UnityEngine.Object.FindObjectsOfType<BattleCharaData>())
                {
                    if (ch == null || ch.IsDeath() || !ch.gameObject.activeInHierarchy) continue;
                    if (!(ch.BuildCharaType == BattleCharaData.CharaType.Boss || all && ch.BuildCharaType == BattleCharaData.CharaType.Enemy)) continue;
                    ch.Parameter.SetHp(0); ch.OnDead(me); n++;
                    DriverLoop.Log($"savekill: {ch.BuildCharaType} {ch.name} OnDead(player) -> dead={ch.IsDeath()}");
                }
                DriverLoop.Log($"savekill: {n} defeated; {Where()}");
            }
            else if (cmd == "savedialog yes" || cmd == "savedialog no")
            {
                // The open confirmation dialog's own controls: its one button (Yes) or Back (No).
                DialogMenu d = null;
                foreach (var x in UnityEngine.Object.FindObjectsOfType<DialogMenu>()) if (x != null && x.state == BaseMenu.State.Opened) d = x;
                if (d == null) { DriverLoop.Log("savedialog: no open dialog"); return true; }
                string what = $"title \"{d.TitleText?.text}\" message \"{d.MessageText?.text?.Replace('\n', ' ')}\"";
                string how = cmd.EndsWith("yes") ? "Yes" : "Back";
                if (cmd.EndsWith("yes")) d.OnClick();
                else
                {
                    try { d.OnCancel(new UnityEngine.EventSystems.BaseEventData(UnityEngine.EventSystems.EventSystem.current)); }
                    catch (Exception e)
                    {
                        // Back with no event system: close the dialog and tell its handler, as Back does.
                        how = "Back (fallback: close and cancel, " + e.Message.Split('\n')[0] + ")";
                        var h = d.mHandler; d.Close(); h?.OnCancelDialog();
                    }
                }
                DriverLoop.Log($"savedialog: pressed {how} on {what}; dialog now {d.state}");
            }
            else if (cmd == "savecancel")
            {
                // The confirmation dialog's own No (Give Up or Save & Quit), as a player declines it.
                var m = Menu();
                if (m == null) { DriverLoop.Log("savecancel: no system menu"); return true; }
                m.Game_IDialogHandler_OnCancelDialog();
                DriverLoop.Log("savecancel: declined; " + Describe(m));
            }
            else if (cmd == "saveclose")
            {
                // Close the system menu as the back button does.
                var m = Menu();
                if (m == null || m.state != BaseMenu.State.Opened) { DriverLoop.Log("saveclose: system menu not open"); return true; }
                GameMain.GetCurrent().GetMenuMng().Close(m.MenuId, false);
                DriverLoop.Log("saveclose: closed; " + Describe(m));
            }
            else if (cmd == "saveconfirm" || cmd.StartsWith("saveconfirm hurt "))
            {
                var m = Menu();
                if (m == null) { DriverLoop.Log("saveconfirm: no system menu"); return true; }
                if (cmd.StartsWith("saveconfirm hurt "))
                {
                    // Test only: the server refills its Noah within half a second, so lower HP and use one potion
                    // count in the same frame as the confirmation, before the native save reads them.
                    var hp = DriverLoop.Gm.GetPlayerCtrl().Character.Parameter;
                    var before = Potions();
                    hp.SetHp(int.Parse(cmd.Substring(17)));
                    // The status-level UsePotion, AddPotion(-1) and a direct count change all left the count unchanged,
                    // so drink one the way the player character does (request, then use), after the HP drop.
                    var pcd = DriverLoop.Gm.GetPlayerCharaData();
                    bool can = pcd.IsUsePotion(), asked = pcd.RequestPotion(), used = pcd.UsePotion();
                    DriverLoop.Log($"saveconfirm: potion can={can} request={asked} use={used} -> {Potions()}");
                    DriverLoop.Log($"saveconfirm: {before} -> {Potions()} just before the confirmation");
                }
                m.Game_IDialogHandler_OnDecideDialog();
                DriverLoop.Log("saveconfirm: confirmed; " + Describe(m));
            }
            else if (cmd == "savefixture")
            {
                // Change the isolated battle inventory only, without awarding a pickup or personal credit.
                var gear = GameMain.GetCurrent().GetGameStatus().BtlDataStatus.AccessoryList;
                var body = DriverLoop.Gm.GetPlayerCtrl().Character.Character;
                foreach (var row in GameDataManager.GetCurrent().ItemData.Rows)
                {
                    if (row == null || row.Type != Game.Database.EnchantmentType.Accessory ||
                        !row.ID.IsValid() || gear.Contains(row.ID)) continue;
                    gear.Add(row.ID);
                    // Stay on the entrance side of the starting room's automatic summon trigger.
                    body.SetPosition(new Vector2(-1.25f, 0.05f));
                    body.SetWay(ActionWay.Left);
                    DriverLoop.Log($"savefixture: added {row.ID} count={gear.Count}");
                    return true;
                }
                DriverLoop.Log("savefixture: no unused accessory");
            }
            else if (cmd == "saveslotdelete")
            {
                // Step 05: the game's own slot deletion on the isolated profile (retires the playthrough ID).
                bool ok = SaveDataManager.GetCurrent().DeleteSaveData(0);
                DriverLoop.Log($"saveslotdelete: DeleteSaveData(slot 1) -> {ok}");
            }
            else if (cmd is "saveidrefuse save" or "saveidrefuse delete")
            {
                bool delete = cmd.EndsWith("delete", StringComparison.Ordinal);
                var saves = SaveDataManager.GetCurrent();
                refuseSaveIdentity = !delete;
                refuseDeleteIdentity = delete;
                try
                {
                    bool accepted = delete ? saves.DeleteSaveData(0) : saves.SaveGame(1);
                    DriverLoop.Log($"saveidrefuse: {(delete ? "delete slot 1" : "save slot 2")} -> {accepted}");
                }
                finally { refuseSaveIdentity = refuseDeleteIdentity = false; }
            }
            else if (cmd == "saveidsave")
            {
                bool accepted = SaveDataManager.GetCurrent().SaveGame(1);
                DriverLoop.Log($"saveidsave: SaveGame(slot 2) -> {accepted}");
            }
            else if (cmd == "saveidstatus")
            {
                const string storeName = "NoahCoop-playthroughs.txt";
                var store = Path.Combine(BepInEx.Paths.ConfigPath, storeName);
                var dir = Path.TrimEndingDirectorySeparator(Path.GetFullPath(SaveSystemWindows.PersistentDataPath));
                var records = File.Exists(store) ? File.ReadAllLines(store) : Array.Empty<string>();
                for (int slot = 1; slot <= 2; slot++)
                {
                    string key = dir.ToUpperInvariant() + "|" + slot;
                    string id = "none";
                    foreach (var line in records)
                    {
                        var fields = line.Split('\t');
                        if (fields.Length == 3 && fields[0] == key) { id = fields[1]; break; }
                    }
                    var descriptor = new SaveDescriptor(SaveDataManager.GetCurrent().GetSlotName(slot - 1), slot - 1, false);
                    bool exists = File.Exists(SaveSystemWindows.GetSaveDataPath(ref descriptor));
                    DriverLoop.Log($"saveidstatus: slot {slot} ID {id} file={exists}");
                }
            }
            else if (cmd == "savewhere")
            {
                // Where the restored game put Noah, and what it carries.
                var gm = DriverLoop.Gm;
                var c = gm?.GetPlayerCtrl()?.Character;
                var hp = c?.Parameter;
                var gear = GameMain.GetCurrent()?.GetGameStatus()?.BtlDataStatus?.AccessoryList;
                if (gear != null && gm?.GetStageMng() != null)
                {
                    var ids = new List<string>();
                    foreach (var id in gear) ids.Add(id.ToString());
                    DriverLoop.Log(FormattableString.Invariant($"SAVE snapshot x={c?.transform.position.x:R} y={c?.transform.position.y:R} facing={c?.Character?.GetCharaWay()} seed={gm.GetStageMng().GetDungeonSeed()} gear=[{string.Join(",", ids)}]"));
                }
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
        // StageList elements reach the depth limit before their generator components.
        if (t.IsPrimitive || t.IsEnum || o is string || o is GR.IntKey128 || (depth >= 6 && o is not GR.Xor96))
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
