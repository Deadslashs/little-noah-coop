using System;
using System.Collections.Generic;
using System.Linq;
using Game;
using GR;

namespace NoahCoop
{
    // v0.5.0-b saves test (SpacewarTest/Scenarios/Test-ServerSaves.ps1): what this world opens, by the
    // game's own tables and conditions. Logged once per fresh start in town, after the tutorials are
    // marked seen (P1's seen tutorials are not in the save slot the seed reads; see ServerMode). A server seeded from a save and one loaded from the whole save must report the same
    // answer for every condition decided by world flags, world values, story phase and difficulty.
    // Conditions that read a player's own data (items, perks, skins, crystals, dungeon count, DLC) are
    // listed apart: the server never copies that data, so its answer there can differ from P1's.
    // Conditions that need a room or a fight (shops, monster houses, battle flags, chance) are not decided
    // here.
    internal static class ServerWorld
    {
        static readonly HashSet<string> WorldTypes = new HashSet<string> {
            "Equal_GlobalFlag_On", "Equal_GlobalFlag_Off", "Equal_GlobalByteFlag", "More_GlobalByteFlag", "Less_GlobalByteFlag",
            "Equal_Phase", "More_Phase", "Less_Phase", "IsHellMode", "IsNotHellMode" };
        static readonly HashSet<string> PersonalTypes = new HashSet<string> {
            "Is_Have_Item", "IsNot_Have_Item", "Is_Park", "IsNot_Perk", "More_Perk", "More_Skin", "More_Crystal", "IsDearnessItem",
            "Equal_EnterDungeonNum", "More_EnterDungeonNum", "Equal_RespawnEventNum", "More_RespawnEventNum", "HaveDLC",
            "IsEnableNumManaAlchemy", "IsEnableCostManaAlchemy", "IsReRotteryAcc", "IsGet_Park", "IsNotGet_Perk",
            "More_PerkProgress", "Less_PerkProgress", "Equip_Skin", "IsRestrict_Perk", "IsNotRestrict_Perk" };

        struct Cond { public ValidConditionType Type; public IntKey128 Target; public int Param; }
        static Cond C(ValidConditionType t, IntKey128 k, int p) => new Cond { Type = t, Target = k, Param = p };
        static string Text(Cond c) => $"{c.Type}{(c.Target.IsValid() ? " " + c.Target : "")}{(c.Param != 0 ? " " + c.Param : "")}";

        // true/false when every condition of the row is a world condition (or none); null otherwise.
        // personal: the player's-own-data conditions the row has, if any.
        static bool? Decide(Cond[] conds, out string personal)
        {
            personal = null; bool all = true, decidable = true;
            foreach (var c in conds)
            {
                if (c.Type == ValidConditionType.None) continue;
                string n = c.Type.ToString();
                if (WorldTypes.Contains(n)) { all &= ValidCondition.CheckCondition(c.Type, c.Target, c.Param); continue; }
                decidable = false;
                if (PersonalTypes.Contains(n)) personal = personal == null ? Text(c) : personal + " + " + Text(c);
            }
            return decidable ? all : (bool?)null;
        }

        internal static void Report(Action<string> say)
        {
            var db = GameDataManager.GetCurrent();
            var status = GameMain.GetCurrent()?.GetGameStatus();
            if (db == null || status == null) { say("World report: game data not loaded"); return; }

            // Story phase: where this world is among the phases the game's phase table defines.
            int phase = status.PhaseStatus?.GetPhase() ?? -1;
            var phaseRows = ((IEnumerable<Game.Database.PhaseData>)db.PhaseData?.Rows ?? Array.Empty<Game.Database.PhaseData>()).Where(r => r != null).ToList();
            var phases = phaseRows.Select(r => r.Phase).Distinct().OrderBy(p => p).ToList();
            say($"World report: story phase {phase}, step {phases.Count(p => p <= phase)} of {phases.Count} in the phase table " +
                $"({(phases.Count > 0 ? phases[0] + " to " + phases[^1] : "empty")}); hell mode {ValidCondition.CheckCondition(ValidConditionType.IsHellMode, default, 0)}");

            // Stages: for every dungeon on the world map, which stage options each step offers in this world.
            var rows = ((IEnumerable<Game.Database.StageListData>)db.StageListData?.Rows ?? Array.Empty<Game.Database.StageListData>()).Where(r => r != null).ToList();
            var dungeons = db.StageSetDataList?.DungeonList;
            if (dungeons == null) say("World report: no dungeon list");
            else foreach (var kv in dungeons)
            {
                string id = kv.Key.ToString();
                var first = rows.FirstOrDefault(r => r.DungeonId.ToString() == id && r.StageIdx == 0);
                if (first == null || !first.bWorldMenu || first.bTutorial || first.bBossMode) continue;
                var open = Decide(new[] { C(first.OpenCondition, first.OpenConditionTarget, first.OpenConditionParameter) }, out var openPersonal);
                say($"World report: dungeon {id} on the world map: {(open == null ? "depends on " + openPersonal : open.Value ? "open" : "locked (needs " + Text(C(first.OpenCondition, first.OpenConditionTarget, first.OpenConditionParameter)) + ")")}");
                var steps = kv.Value?.StageList;
                if (steps == null) continue;
                for (int i = 0; i < steps.Count; i++)
                {
                    var step = steps[i]; if (step?.GroupList == null) continue;
                    var offered = new List<string>(); var locked = new List<string>(); var personal = new List<string>(); var context = new List<string>();
                    for (int g = 0; g < step.GroupList.Count; g++)
                    {
                        var list = step.GroupList[g]?.DataList; if (list == null) continue;
                        for (int k = 0; k < list.Count; k++)
                        {
                            var r = list[k]; if (r == null) continue;
                            var cond = C(r.Condition, r.ConditionTarget, r.ConditionParameter);
                            var ok = Decide(new[] { cond }, out var why);
                            string name = r.StageId.ToString();
                            if (ok == true) offered.Add(name);
                            else if (ok == false) locked.Add($"{name} (needs {Text(cond)})");
                            else if (why != null) personal.Add($"{name} ({why})");
                            else context.Add($"{name} ({Text(cond)})");
                        }
                    }
                    say($"World report: {id} step {step.StageIdx + 1}: offers {Join(offered)}; locked {Join(locked)}" +
                        (personal.Count > 0 ? $"; depends on the player's own data {Join(personal)}" : "") +
                        (context.Count > 0 ? $"; decided in the run {Join(context)}" : ""));
                }
            }

            // Triggers: story events, bosses, room events and the rest, from the game's three trigger tables.
            Triggers(say, "map", ((IEnumerable<Game.Database.MapTriggerData>)db.MapTriggerData?.Rows ?? Array.Empty<Game.Database.MapTriggerData>())
                .Where(r => r != null).Select(r => (r.ID.ToString(), r.RunType.ToString(), new[] { C(r.Condition, r.ConditionTarget, r.ConditionParameter), C(r.Condition2, r.ConditionTarget2, r.ConditionParameter2) })));
            Triggers(say, "common", ((IEnumerable<Game.Database.CommonTriggerData>)db.CommonTriggerData?.Rows ?? Array.Empty<Game.Database.CommonTriggerData>())
                .Where(r => r != null).Select(r => (r.ID.ToString(), r.RunType.ToString(), new[] { C(r.Condition, r.ConditionTarget, r.ConditionParameter), C(r.Condition2, r.ConditionTarget2, r.ConditionParameter2), C(r.Condition3, r.ConditionTarget3, r.ConditionParameter3) })));
            Triggers(say, "phase", ((IEnumerable<Game.Database.PhaseTriggerData>)db.PhaseTriggerData?.Rows ?? Array.Empty<Game.Database.PhaseTriggerData>())
                .Where(r => r != null).Select(r => (r.ID.ToString(), r.RunType.ToString(), new[] { C(r.Condition, r.ConditionTarget, r.ConditionParameter), C(r.Condition2, r.ConditionTarget2, r.ConditionParameter2) })));
        }

        static void Triggers(Action<string> say, string table, IEnumerable<(string id, string run, Cond[] conds)> rows)
        {
            var on = new List<string>(); var personal = new List<string>(); int total = 0, off = 0, context = 0;
            foreach (var (id, run, conds) in rows)
            {
                total++;
                var ok = Decide(conds, out var why);
                if (ok == true) on.Add(id);
                else if (ok == false) off++;
                else if (why != null) personal.Add($"{id} ({run}: {why})");
                else context++;
            }
            say($"World report: {table} triggers: {total} in all; {on.Count} allowed by this world, {off} held back by it, " +
                $"{context} decided in the room, {personal.Count} depend on the player's own data");
            say($"World report: {table} triggers allowed by this world: {Join(on)}");
            if (personal.Count > 0) say($"World report: {table} triggers that depend on the player's own data: {Join(personal)}");
        }

        static string Join(List<string> l) => l.Count == 0 ? "none" : string.Join(", ", l);
    }
}
