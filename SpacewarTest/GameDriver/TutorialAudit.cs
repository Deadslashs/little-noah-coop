using System;
using System.IO;
using System.Linq;
using Game;

// QA only (Step 07): read a native save file with the game's own decoder and log what it records,
// so a probe can compare a new file's saves before, during and after the introduction.
internal static class TutorialAudit
{
    // NOAH_NATIVE_INTRO=1: the driver leaves the opening to the game, and every native save is logged.
    internal static readonly bool NativeIntro = Environment.GetEnvironmentVariable("NOAH_NATIVE_INTRO") == "1";

    static string Where()
    {
        var gm = DriverLoop.Gm;
        string map = "?", stage = "?";
        try { map = gm?.GetStageMng()?.GetCurrentMapId().ToString() ?? "?"; stage = gm?.GetStageMng()?.GetStageId().ToString() ?? "?"; } catch { }
        string phase = "?"; try { phase = GameMain.GetCurrent()?.GetGameStatus()?.PhaseStatus.GetPhase().ToString() ?? "?"; } catch { }
        return $"phase {phase} state {gm?.mState?.state} stage {stage} map {map}";
    }
    [HarmonyLib.HarmonyPostfix, HarmonyLib.HarmonyPatch(typeof(SaveDataManager), nameof(SaveDataManager.SaveGame), new[] { typeof(int) })]
    static void Saved(int __0, bool __result) => DriverLoop.Log($"introsave: SaveGame(slot {__0}) -> {__result} at {Where()}");
    [HarmonyLib.HarmonyPostfix, HarmonyLib.HarmonyPatch(typeof(SaveDataManager), nameof(SaveDataManager.SaveGame), new[] { typeof(int), typeof(ulong) })]
    static void SavedId(int __0, ulong __1, bool __result) => DriverLoop.Log($"introsave: SaveGame(slot {__0}, id {__1}) -> {__result} at {Where()}");
    [HarmonyLib.HarmonyPrefix, HarmonyLib.HarmonyPatch(typeof(GameManager), nameof(GameManager.UpdateSaveParam), new[] { typeof(SaveType), typeof(bool) })]
    static void Param(SaveType __0, bool __1) => DriverLoop.Log($"introsave: UpdateSaveParam({__0}, {__1}) at {Where()}");
    [HarmonyLib.HarmonyPrefix, HarmonyLib.HarmonyPatch(typeof(GameStateTarget), nameof(GameStateTarget.Reserve))]
    static void Reserve(BaseStateTarget __0)
    {
        if (__0 == null) return;
        string extra = __0.TryCast<EndDungeonTarget>() is { } e ? " " + e.EndType : "";
        DriverLoop.Log($"introsave: reserve {__0.Type} {__0.Id}{extra} at {Where()}");
    }

    // "introtriggers": every map, common and phase trigger that belongs to the introduction or the first
    // phases, or that ends a dungeon, updates the phase or clears a save; plus the first phase rows.
    static void Triggers()
    {
        var db = GameDataManager.GetCurrent();
        static bool Wanted(string run) => run is "EndDungeon" or "PhaseUpdate" or "ClearSave" or "ReturnTitle";
        foreach (var m in db.MapTriggerData.Rows)
            if (m != null && (m.MapId.ToString().Contains("tutorial") || m.MapId.ToString() == "Town0001" && m.TargetType == TriggerTargetType.EnterFree || Wanted(m.RunType.ToString())))
                DriverLoop.Log($"introtriggers: map {m.ID} in {m.MapId} on {m.TargetType} {m.TargetId}/{m.TargetIdSub} once={m.bOnce} if {m.Condition} {m.ConditionTarget} {m.ConditionParameter}, {m.Condition2} {m.ConditionTarget2} {m.ConditionParameter2} run {m.RunType} {m.RunId}/{m.RunIdSub} {m.RunParameter}");
        foreach (var c in db.CommonTriggerData.Rows)
            if (c != null && (Wanted(c.RunType.ToString()) || c.TargetId.ToString().Contains("tutorial")))
                DriverLoop.Log($"introtriggers: common {c.ID} on {c.TargetType} {c.TargetId}/{c.TargetIdSub} if {c.Condition} {c.ConditionTarget} {c.ConditionParameter}, {c.Condition2} {c.ConditionTarget2} {c.ConditionParameter2} run {c.RunType} {c.RunId}/{c.RunIdSub} {c.RunParameter}");
        foreach (var p in db.PhaseTriggerData.Rows)
            if (p != null && (p.Phase <= 10040 || Wanted(p.RunType.ToString())))
                DriverLoop.Log($"introtriggers: phase {p.ID} phase {p.Phase} on {p.TargetType} {p.TargetId}/{p.TargetIdSub} if {p.Condition} {p.ConditionTarget} {p.ConditionParameter} run {p.RunType} {p.RunId}/{p.RunIdSub} {p.RunParameter}");
        int n = 0;
        foreach (var r in db.PhaseData.Rows) if (r != null && n++ < 8) DriverLoop.Log($"introtriggers: phase row {r.Phase} id {r.ID} flag {r.Flg}");
    }

    internal static bool Handle(string cmd)
    {
        if (cmd == "introquit") { DriverLoop.Log("introquit: quitting through the game's own Application.Quit"); UnityEngine.Application.Quit(); return true; }
        if (cmd == "introtriggers") { try { Triggers(); } catch (Exception e) { DriverLoop.Log("introtriggers failed: " + e); } return true; }
        if (cmd.StartsWith("introunfinished "))
        {
            // Test fixture only: "introunfinished <source>|<destination>" writes a copy of a save put back into the
            // introduction phase with its end scene unseen, a state the game itself never saves. Never a real slot.
            var parts = cmd.Substring(16).Split('|');
            try { Unfinished(parts[0].Trim(), parts[1].Trim(), parts.Length > 2 ? parts[2].Trim() : "both"); }
            catch (Exception e) { DriverLoop.Log("introunfinished failed: " + e.Message); }
            return true;
        }
        if (!cmd.StartsWith("introfields ")) return false;
        var path = cmd.Substring(12).Trim();
        try { Log(path); }
        catch (Exception e) { DriverLoop.Log("introfields: " + path + " failed: " + e.Message); }
        return true;
    }

    // mode "both": first phase and end scene unseen; "phase": first phase only (scene still seen); "flag": phase kept, scene unseen.
    static void Unfinished(string source, string destination, string mode)
    {
        if (File.Exists(destination)) throw new IOException("destination exists");
        var bytes = File.ReadAllBytes(source);
        var save = new SaveData();
        save.Serialize(new Il2CppSystem.IO.BinaryReader(new Il2CppSystem.IO.MemoryStream(bytes)));
        var first = GameDataManager.GetCurrent().PhaseData.Rows.First(r => r != null);
        if (mode is not ("both" or "phase" or "flag")) throw new ArgumentException("mode " + mode);
        if (mode != "flag") save.Phase = first.Phase;
        var bits = save.GlobalBitFlag.Cast<Il2CppSystem.Array>();
        int cleared = 0;
        for (int i = 0; i < bits.Length; i++)
        {
            var f = bits.GetValue(i).Unbox<BitFlagData.Flag>();
            if (mode == "phase" || f.Id != first.Flg || !f.Enable) continue;
            f.Enable = false; bits.SetValue(f.BoxIl2CppObject(), i); cleared++;
        }
        var stream = new Il2CppSystem.IO.MemoryStream();
        var writer = new Il2CppSystem.IO.BinaryWriter(stream);
        save.Serialize(writer); writer.Flush();
        File.WriteAllBytes(destination, stream.ToArray());
        DriverLoop.Log($"introunfinished: wrote {Path.GetFileName(destination)} at phase {save.Phase} ({mode}) with {first.Flg} cleared ({cleared}) from {Path.GetFileName(source)}");
    }

    static void Log(string path)
    {
        var bytes = File.ReadAllBytes(path);
        var stream = new Il2CppSystem.IO.MemoryStream(bytes);
        var save = new SaveData();
        save.Serialize(new Il2CppSystem.IO.BinaryReader(stream));
        var h = save.Header; var p = save.Pos; var st = save.StageStatus;
        string name = Path.GetFileName(path);
        DriverLoop.Log($"introfields: {name} bytes {bytes.Length} read {stream.Position} format {h.Format} id {h.SaveID} time {h.SaveTime} " +
            $"clear {h.bGameClear} header stage {h.StageId} map {h.MapId} | saveType {(SaveType)save.SaveType} phase {save.Phase} " +
            $"difficulty {save.Difficulty} playTime {save.PlayTime:F1} pos {p.StageId}/{p.MapId} ({p.X:F1},{p.Y:F1}) door {p.DoorId} " +
            $"dungeon {st.DungeonId} stage {st.StageId} gold {save.Gold} mana {save.Mana} deaths {save.DeadNum}");
        var bits = save.GlobalBitFlag.Cast<Il2CppSystem.Array>();
        var on = Enumerable.Range(0, bits.Length).Select(i => bits.GetValue(i).Unbox<BitFlagData.Flag>())
            .Where(f => f.Enable).Select(f => f.Id.ToString()).ToList();
        DriverLoop.Log($"introfields: {name} bits on {on.Count}/{bits.Length}: {string.Join(",", on)}");
        var values = save.GlobalByteFlag.Cast<Il2CppSystem.Array>();
        var set = Enumerable.Range(0, values.Length).Select(i => values.GetValue(i).Unbox<ByteFlagData.Flag>())
            .Where(f => f.Val != 0).Select(f => f.Id + "=" + f.Val).ToList();
        DriverLoop.Log($"introfields: {name} counters set {set.Count}/{values.Length}: {string.Join(",", set)}");
    }
}
