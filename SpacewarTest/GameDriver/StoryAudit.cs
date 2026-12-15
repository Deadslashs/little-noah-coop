using System;
using System.Collections.Generic;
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
                    if (f.Id.ToString().StartsWith("Clear_Bos", StringComparison.OrdinalIgnoreCase))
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
}
