using System;
using System.Collections.Generic;
using System.IO;
using Game;
using Game.Gameplay;
using HarmonyLib;

// Isolated comparison only. Both arms take the same route with a fixed dungeon seed.
internal static class StoryAudit
{
    internal static readonly bool Enabled = Environment.GetEnvironmentVariable("NOAH_STORY_AUDIT") == "1"
        && Array.IndexOf(Environment.GetCommandLineArgs(), "-noah-server") >= 0;
    static string last;
    static bool failed;
    static float next;
    static GameStateType lastState;

    [HarmonyPrefix, HarmonyPatch(typeof(GameUtility), nameof(GameUtility.ReserveDungeon), typeof(GR.IntKey128), typeof(int))]
    static void FixDungeonSeed(ref int __1)
    {
        __1 = 874996794;
        DriverLoop.Log($"AUDIT dungeonSeed={__1}");
    }

    internal static void Sample(GameManager gm)
    {
        if (failed || gm == null || gm.WasCollected) return;
        try
        {
            float now = UnityEngine.Time.realtimeSinceStartup;
            if (now < next && lastState == gm.mState.state) return;
            next = now + .05f;
            lastState = gm.mState.state;
            var status = GameMain.GetCurrent()?.GetGameStatus();
            var stage = gm.GetStageMng();
            if (status == null || stage == null || !gm.IsGameStarted() || gm.IsLoading()) return;
            var phase = status.PhaseStatus;
            var row = phase.mCurrentPhaseData;
            if (row == null) return;
            var triggers = gm.GetTrigger()?.phaseTriggerData;
            var ids = new List<string>();
            if (triggers != null)
                for (int i = 0; i < triggers.Count; i++)
                {
                    var t = triggers[i];
                    ids.Add($"{t.ID}:{t.targetId}:{t.runId}");
                }
            string dialog = "-", active = "-";
            if (gm.mState.state == GameStateType.Event)
            {
                active = gm.mState.GetState(GameStateType.Event)?.TryCast<EventState>()?.eventId.ToString() ?? "?";
                foreach (var d in UnityEngine.Object.FindObjectsOfType<EventDialog>())
                    if (d != null && d.state == BaseMenu.State.Opened && d.mDialogData != null)
                        dialog = $"{d.mDialogData.Page?.Length}pages";
            }
            var flags = status.FlagStatus;
            string key = $"room={stage.GetStageId()}/{stage.GetCurrentMapId()} phase={phase.mPhase}/{phase.mNextPhase} row={row.ID}:{row.Phase} flag={row.Flg}:{flags.IsGlobalBitFlag(row.Flg)} triggers=[{string.Join(",", ids)}] event={active} dialog={dialog} state={gm.mState.state}";
            if (last == key) return;
            last = key;
            var save = new SaveData();
            flags.Serialize(ref save);
            var counts = new List<string>();
            if (save.GlobalByteFlag != null)
                foreach (var f in save.GlobalByteFlag)
                    if (f.Id.ToString().StartsWith("Clear_", StringComparison.OrdinalIgnoreCase))
                        counts.Add($"{f.Id}:{f.Val}");
            counts.Sort(StringComparer.Ordinal);
            DriverLoop.Log($"AUDIT {key} clears=[{string.Join(",",counts)}]");
        }
        catch (Exception e)
        {
            failed = true;
            DriverLoop.Log("AUDIT ERROR " + e);
        }

    }

    // S48: boss HP and death, room clearance, loot in the room and boss-clear counters, logged in
    // time order whenever any of them changes, so the native order from the killing hit to the
    // first mandatory scene can be read from the trace.
    static string lastBoss;
    internal static bool BossEnabled { get; private set; }

    internal static void EnableBossAudit()
    {
        if (!Enabled || Environment.GetEnvironmentVariable("NOAH_BOSS_AUDIT") != "1") return;
        var args = Environment.GetCommandLineArgs();
        int index = Array.IndexOf(args, "-noah-server");
        if (index < 0 || index + 1 >= args.Length || Array.IndexOf(args, "-noah-boss-audit") < 0) return;
        var root = Path.TrimEndingDirectorySeparator(Path.GetFullPath(BepInEx.Paths.GameRootPath));
        var profile = new DirectoryInfo(args[index + 1]);
        if (!root.EndsWith(Path.DirectorySeparatorChar + Path.Combine("SpacewarTest", "Dual", "Server"), StringComparison.OrdinalIgnoreCase)
            || profile.Name != "p1" || profile.Parent == null
            || !profile.Parent.Name.StartsWith("boss-", StringComparison.Ordinal)
            || !string.Equals(profile.Parent.Parent?.FullName, Path.Combine(root, "Profiles"), StringComparison.OrdinalIgnoreCase))
            return;

        var server = Type.GetType("NoahCoop.ServerNoah, NoahCoop", true);
        AccessTools.Property(server, "BossAuditActive").SetValue(null, true);
        BossEnabled = true;
        DriverLoop.Log("AUDIT isolated boss controls enabled");
    }
    // Step 14: the stage audit (already gated to its own isolated profile) samples the boss the same way.
    internal static void EnableBossSampling() => BossEnabled = true;
    internal static void SampleBoss(GameManager gm)
    {
        if (failed) return;
        try
        {
            var status = GameMain.GetCurrent()?.GetGameStatus();
            var stage = gm.GetStageMng();
            if (status == null || stage == null || !gm.IsGameStarted() || gm.IsLoading()) return;
            var bosses = new List<string>();
            foreach (var ch in UnityEngine.Object.FindObjectsOfType<BattleCharaData>())
            {
                if (ch == null || ch.BuildCharaType != BattleCharaData.CharaType.Boss) continue;
                var hp = ch.Parameter;
                bosses.Add($"{ch.name}:{hp?.GetHp()}/{hp?.GetMaxHp()}:dead={ch.IsDeath()}:active={ch.gameObject.activeInHierarchy}:anim={ch.Character?.AnimState?.mCurrentAnimData?.AnimData?.AnimName}");
            }
            bosses.Sort(StringComparer.Ordinal);
            var loot = new List<string>();
            var objs = gm.GetPlacementObjMng()?.mCurrentMapData?.ObjList;
            if (objs != null)
                foreach (var entry in objs)
                {
                    var d = entry.Value;
                    if (d == null) continue;
                    var cat = d.Category.ToString();
                    if (!cat.StartsWith("Tresure") && cat is not ("Ally" or "Accessory" or "Item")) continue;
                    loot.Add($"{cat}:get={d.bGet}:act={d.bActivated}:items={d.Item?.Count}");
                }
            loot.Sort(StringComparer.Ordinal);
            var save = new SaveData();
            var flags = status.FlagStatus;
            flags.Serialize(ref save);
            var counts = new List<string>();
            if (save.GlobalByteFlag != null)
                foreach (var f in save.GlobalByteFlag)
                    if (f.Id.ToString().StartsWith("Clear_", StringComparison.OrdinalIgnoreCase)) counts.Add($"{f.Id}:{f.Val}");
            counts.Sort(StringComparer.Ordinal);
            string active = "-";
            if (gm.mState.state == GameStateType.Event)
                active = gm.mState.GetState(GameStateType.Event)?.TryCast<EventState>()?.eventId.ToString() ?? "?";
            var map = stage.mCurrentMapData;
            string key = $"room={stage.GetStageId()}/{stage.GetCurrentMapId()} state={gm.mState.state} event={active} free={gm.IsFreePlay()} " +
                         $"phase={status.PhaseStatus.mPhase}/{status.PhaseStatus.mNextPhase} clear={stage.IsClearContent()} mission={map?.MissionId}:{map?.bClearMission} " +
                         $"bosses=[{string.Join(",", bosses)}] loot=[{string.Join(",", loot)}] clears=[{string.Join(",", counts)}]";
            if (key == lastBoss) return;
            lastBoss = key;
            DriverLoop.Log("AUDIT boss " + key);
        }
        catch (Exception e)
        {
            failed = true;
            DriverLoop.Log("AUDIT ERROR " + e);
        }
    }
}
