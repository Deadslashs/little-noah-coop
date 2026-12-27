using System;
using System.Collections.Generic;
using System.Linq;
using Game;
using HarmonyLib;
using Il2CppInterop.Runtime;
using UnityEngine;

// v0.5.2-b step 05, QA only, off until a command asks for it: who decides what the enemies do, in every process. It reads
// only; the one thing it can change is to hold back the server's enemy messages for a while.
//   dev ai on              record into combat.log (needs combat track on)
//   dev ai withhold <s>    server: drop the enemy messages (NoahCoop's types 24 and 26) for <s> seconds; all else goes on
//   dev ai blind <s>       server: drop both games' on-screen reports (type 27) for <s> seconds; the camera is not touched
//   dev ai sight force       server: for one second switch a collider of each player's stand-in on, to show that the count of
//                            physics steps seeing one can count
//   dev ai drop <slot>       server: within 20 s, the first moment an enemy's running skill is aimed at that player's
//                            stand-in, take the stand-in away as a lost player's is (NoahCoop's RemoveCharacter)
//   dev ai off
//   dev ai hold on|off     hold both of the controller's routines (think and act), as a player's game does
//   dev ai list            each enemy of the room, the skills of its AI, the last skill it was seen to run, its target and
//                          its AI's condition
//   dev ai near <h> [dx]   warp this game's Noah dx (default 1) beside that enemy, at the enemy's height, with the game's own
//                          warp; a point within 1.5 of a doorway is refused (the game would move him to the next room)
//   dev ai heal            give this game's Noah full HP again: the probe's attacks would otherwise kill him
//   dev ai fps <60|back>   server only: hold the server's frame rate at 60, or give it its former value back. Writes ai-fps
//                          also when nothing changes, so that it can mark the stretches of a measurement
//   dev ai replay <h>      start the last skill that enemy was seen to run, at this game's own Noah, through the game's
//                          BattleSkill.RunSkill (the probe of step 05: does a held enemy's replayed attack still hit)
// Lines written:
//   ai-second   once a second, also with no enemy at all: how often the enemy controller ran, how often its think and act
//               really ran (original not skipped by a prefix), how many enemies are in the room. A silent recorder writes
//               none of these, so "no think" can be told from "nothing recorded".
//               camera=1 on an enemy: the game's data lets it attack only while it is on screen
//   ai-enemy    once a second per enemy: its own think and act calls since the last one, place, HP, action, target
//   ai-first    the first time an enemy's own think or act runs
//   ai-target   the enemy's target changed
//   ai-action   the enemy's action or running skill changed, with the skill it replaced
//   ai-withhold begin and end, with the messages dropped by type
//   ai-blind    begin and end, with the reports dropped
//   ai-second   also: physics = physics steps since the last line, standin = how many of them saw a stand-in's collider on
//   ai-sight / ai-drop  what the two commands above did
public partial class DriverLoop
{
    void FixedUpdate() { try { AiAudit.Physics(); } catch (Exception e) { Log("combat tick: ai: " + e.Message); } }
    void LateUpdate() { try { AiAudit.Late(); } catch (Exception e) { Log("combat tick: ai: " + e.Message); } }
}

internal static class AiAudit
{
    static Harmony harmony;
    static int updates, thinkRan, thinkSkipped, actRan, actSkipped;
    static float nextSecond, until, blindUntil;
    static int unseen, physics, standing, dropSlot;
    static int? frameRate;
    static float forced, dropUntil;
    static readonly Dictionary<byte, int> dropped = new();
    sealed class Enemy { internal int Think, Act; internal bool SaidThink, SaidAct; internal string Action = "-", Skill = "-", Target = "-"; }
    static readonly Dictionary<string, Enemy> enemies = new();

    static void Say(string s) => DriverLoop.Log("dev: " + s);
    static GameManager Gm => DriverLoop.Gm is { } g && !g.WasCollected ? g : null;
    static Type Mod(string name) => Type.GetType("NoahCoop." + name + ", NoahCoop", false);
    static bool Server => Mod("ServerMode") is { } t && (bool)AccessTools.Property(t, "Active").GetValue(null);

    internal static void Command(string[] w, string cmd)
    {
        string what = w.Length > 2 ? w[2] : "";
        if (what == "on" && w.Length == 3) { Watch(); Say("done ai on"); return; }
        if (what == "off" && w.Length == 3) { Off(); Say("done ai off"); return; }
        if (what == "hold" && w.Length == 4 && w[3] is "on" or "off") { Watch(); Hold(w[3] == "on"); Say("done ai hold " + w[3]); return; }
        if (what == "list" && w.Length == 3) { Watch(); List(); return; }
        if (what == "heal" && w.Length == 3)
        {
            var me = Gm?.GetPlayerCtrl()?.Character;
            if (me?.Parameter == null) { Say("refused: ai heal: no Noah"); return; }
            me.Parameter.SetHp(me.Parameter.GetMaxHp());
            CombatAudit.Note("ai-heal", $"hp={me.Parameter.GetHp()}");
            Say($"done ai heal hp={me.Parameter.GetHp()}"); return;
        }
        float dx = 1f;
        if (what == "near" && (w.Length == 4 || w.Length == 5 && float.TryParse(w[4], System.Globalization.NumberStyles.Float, System.Globalization.CultureInfo.InvariantCulture, out dx))) { Watch(); Near(w[3], dx); return; }
        if (what == "fps" && w.Length == 4 && w[3] is "60" or "back")
        {
            if (!Server) { Say("refused: ai fps is for the server"); return; }
            Watch();
            if (w[3] == "60") { frameRate ??= Application.targetFrameRate; Application.targetFrameRate = 60; }
            else GiveFrameRateBack();
            CombatAudit.Note("ai-fps", $"asked={w[3]} target={Application.targetFrameRate} vsync={QualitySettings.vSyncCount}");
            Say($"done ai fps {w[3]} target={Application.targetFrameRate}"); return;
        }
        if (what == "replay" && w.Length == 4) { Watch(); Replay(w[3]); return; }
        if (what == "withhold" && w.Length == 4 && float.TryParse(w[3], System.Globalization.NumberStyles.Float, System.Globalization.CultureInfo.InvariantCulture, out var seconds) && seconds > 0 && seconds <= 30)
        {
            if (!Server) { Say("refused: ai withhold is for the server"); return; }
            Watch(); dropped.Clear(); until = Time.realtimeSinceStartup + seconds;
            CombatAudit.Note("ai-withhold", "part=begin seconds=" + w[3]);
            Say("done ai withhold " + w[3]); return;
        }
        if (what == "blind" && w.Length == 4 && float.TryParse(w[3], System.Globalization.NumberStyles.Float, System.Globalization.CultureInfo.InvariantCulture, out var blind) && blind > 0 && blind <= 30)
        {
            if (!Server) { Say("refused: ai blind is for the server"); return; }
            Watch(); unseen = 0; blindUntil = Time.realtimeSinceStartup + blind;
            CombatAudit.Note("ai-blind", "part=begin seconds=" + w[3]);
            Say("done ai blind " + w[3]); return;
        }
        if (what == "sight" && w.Length == 4 && w[3] == "force")
        {
            if (!Server) { Say("refused: ai sight is for the server"); return; }
            Watch(); forced = Time.realtimeSinceStartup + 1;
            CombatAudit.Note("ai-sight", "part=force");
            Say("done ai sight force"); return;
        }
        if (what == "drop" && w.Length == 4 && w[3] is "1" or "2")
        {
            if (!Server) { Say("refused: ai drop is for the server"); return; }
            Watch(); dropSlot = int.Parse(w[3]); dropUntil = Time.realtimeSinceStartup + 20;
            CombatAudit.Note("ai-drop", "part=armed slot=" + w[3]);
            Say("done ai drop " + w[3]); return;
        }
        Say("refused: unknown command " + cmd);
    }
    static IEnumerable<(int Number, BattleCharaData Chara, object Slot)> StandIns()
    {
        if (!Server || Mod("ServerSlots") is not { } t) yield break;
        foreach (var slot in (System.Collections.IEnumerable)AccessTools.Field(t, "slots").GetValue(null))
            if (AccessTools.Field(slot.GetType(), "Chara").GetValue(slot) is BattleCharaData c && !c.WasCollected)
                yield return ((int)AccessTools.Field(slot.GetType(), "Number").GetValue(slot), c, slot);
    }
    internal static void Physics()
    {
        if (harmony == null || !Server) return;
        physics++;
        foreach (var s in StandIns())
            foreach (var col in s.Chara.GetComponentsInChildren<Collider2D>(true))
                if (col.enabled) { standing++; return; }
    }
    internal static void Late()
    {
        if (Time.realtimeSinceStartup >= forced) return;
        foreach (var s in StandIns())
            foreach (var col in s.Chara.GetComponentsInChildren<Collider2D>(true)) { col.enabled = true; break; }
    }
    static void Drop()
    {
        if (dropSlot == 0) return;
        if (Time.realtimeSinceStartup >= dropUntil) { CombatAudit.Note("ai-drop", "part=missed"); dropSlot = 0; return; }
        foreach (var s in StandIns())
        {
            if (s.Number != dropSlot) continue;
            foreach (var a in Gm.GetActiveList())
            {
                var c = a.Value;
                if (c?.Character == null || c.BuildCharaType != BattleCharaData.CharaType.Enemy || !c.Character.IsSkillAction()) continue;
                var run = c.BtlSkill.mRunSkillData;
                if (run?.Target == null || run.Target.Pointer != s.Chara.Pointer) continue;
                CombatAudit.Note("ai-drop", $"part=done h={CombatAudit.Ref(c)} skill={run.SkillData?.ID.ToString().Replace(' ', '_')}");
                dropSlot = 0;
                AccessTools.Method(Mod("ServerSlots"), "RemoveCharacter").Invoke(null, new[] { s.Slot, "driver test" });
                return;
            }
        }
    }
    static bool Seeing()
    {
        if (blindUntil == 0) return true;
        if (Time.realtimeSinceStartup >= blindUntil) { EndBlind(); return true; }
        unseen++;
        return false;
    }
    static void EndBlind()
    {
        if (blindUntil == 0) return;
        blindUntil = 0;
        CombatAudit.Note("ai-blind", "part=end dropped=" + unseen);
    }

    static void Watch()
    {
        if (harmony != null) return;
        harmony = new Harmony("local.noah.testdriver.ai");
        HarmonyMethod Mine(string name) => new(typeof(AiAudit), name);
        harmony.Patch(AccessTools.Method(typeof(EnemyController), nameof(EnemyController.Update), new[] { typeof(float) }), postfix: Mine(nameof(Updated)));
        harmony.Patch(AccessTools.Method(typeof(EnemyController), nameof(EnemyController.UpdateEnemyThink)), postfix: Mine(nameof(Thought)));
        harmony.Patch(AccessTools.Method(typeof(EnemyController), nameof(EnemyController.UpdateEnemyAct)), postfix: Mine(nameof(Acted)));
        harmony.Patch(AccessTools.Method(typeof(AiCompornent), nameof(AiCompornent.UpdateAi)), postfix: Mine(nameof(OneThink)));
        harmony.Patch(AccessTools.Method(typeof(AiCompornent), nameof(AiCompornent.UpdateActAi)), postfix: Mine(nameof(OneAct)));
        harmony.Patch(AccessTools.Method(typeof(BossAiCompornent), nameof(BossAiCompornent.UpdateAi)), postfix: Mine(nameof(BossThink)));
        harmony.Patch(AccessTools.Method(typeof(BossAiCompornent), nameof(BossAiCompornent.UpdateActAi)), postfix: Mine(nameof(BossAct)));
        if (Server && Mod("ServerSteam") is { } steam)
            harmony.Patch(AccessTools.Method(steam, "Send"), prefix: Mine(nameof(Sending)));
        if (Server && Mod("ServerSlots") is { } slots && AccessTools.Method(slots, "EnemyScreen") is { } screen)
            harmony.Patch(screen, prefix: Mine(nameof(Seeing)));
        updates = thinkRan = thinkSkipped = actRan = actSkipped = 0; nextSecond = 0; until = 0; enemies.Clear();
        CombatAudit.Note("ai-setup", "on");
    }

    static Harmony holding;
    static void Hold(bool on)
    {
        if (on == (holding != null)) return;
        if (on)
        {
            holding = new Harmony("local.noah.testdriver.ai.hold");
            var skip = new HarmonyMethod(typeof(AiAudit), nameof(Skip));
            holding.Patch(AccessTools.Method(typeof(EnemyController), nameof(EnemyController.UpdateEnemyThink)), prefix: skip);
            holding.Patch(AccessTools.Method(typeof(EnemyController), nameof(EnemyController.UpdateEnemyAct)), prefix: skip);
        }
        else { holding.UnpatchSelf(); holding = null; }
        CombatAudit.Note("ai-hold", on ? "on" : "off");
    }
    static bool Skip() => false;

    // What a skill request of the AI carries: the skill, the target, and for some an aim point.
    static readonly Dictionary<string, (GR.IntKey128 Id, bool Aim)> last = new();

    static void List()
    {
        var ais = Gm?.GetEnemyCtrl()?.Enemies;
        int n = 0;
        if (ais != null)
            foreach (var row in ais)
            {
                var ai = row.Value?.TryCast<AiCompornent>(); if (ai == null || ai.CharaData == null) continue;
                var skills = new List<string>();
                if (ai.mAiSkillInfos != null)
                    foreach (var i in ai.mAiSkillInfos) skills.Add($"{i.mBattleAiSkill?.SkillType}:{i.mBattleAiSkill?.SkillId.ToString().Replace(' ', '_')}");
                var c = ai.CharaData; var h = CombatAudit.Ref(c);
                // On the server, how far each player's stand-in is, at this same moment.
                var far = string.Join("", StandIns().Select(s => FormattableString.Invariant($" d{s.Number}={Vector2.Distance(s.Chara.transform.position, c.transform.position):F2}")));
                Say($"ai enemy{far} camera={(ai.AiParam?.bAttackableInCamera == true ? 1 : 0)} h={h} gen={CombatAudit.GeneratorOf(c)} chara={c.Parameter?.CharaId.ToString().Replace(' ', '_')} x={c.transform.position.x:F2} y={c.transform.position.y:F2} running={(c.Character.IsSkillAction() ? 1 : 0)} skills={string.Join(",", skills)} seen={(last.TryGetValue(h, out var l) ? l.Id.ToString().Replace(' ', '_') + (l.Aim ? "+aim" : "") : "-")} target={Who(ai.Target)} condition={ai.mCurrentCondition} hp={c.Parameter?.GetHp()} way={c.Character.GetCharaWay()} reaction={(c.Character.IsReaction() ? 1 : 0)}");
                n++;
            }
        Say("done ai list " + n);
    }

    static BattleCharaData Enemied(string h)
    {
        if (Gm != null) foreach (var a in Gm.GetActiveList()) if (a.Value != null && a.Value.Parameter != null && CombatAudit.Ref(a.Value) == h) return a.Value;
        return null;
    }

    static void Near(string h, float dx)
    {
        var me = Gm?.GetPlayerCtrl()?.Character;
        var c = Enemied(h);
        if (c == null || me == null) { Say("refused: ai near: no such enemy"); return; }
        var at = c.transform.position;
        var to = new Vector3(at.x + dx, at.y, me.transform.position.z);
        float door = float.MaxValue;
        foreach (var p in UnityEngine.Object.FindObjectsOfType<FunctionPointBehavior>()) if (p != null && p.GetTargetId().ToString().StartsWith("door")) door = Math.Min(door, Math.Abs(to.x - p.transform.position.x));
        foreach (var p in UnityEngine.Object.FindObjectsOfType<MapFunctionPointBehavior>()) if (p != null && p.GetTargetId().ToString().StartsWith("door")) door = Math.Min(door, Math.Abs(to.x - p.transform.position.x));
        if (door < 1.5f) { Say(FormattableString.Invariant($"refused: ai near: a doorway is {door:F1} from x={to.x:F2}")); return; }
        Gm.GetPlayerCtrl().Warp(to, false);
        var now = me.transform.position;
        Say(FormattableString.Invariant($"done ai near {h} enemyx={at.x:F2} enemyy={at.y:F2} noahx={now.x:F2} noahy={now.y:F2}"));
    }

    static void Replay(string h)
    {
        var noah = Gm?.GetPlayerCtrl()?.Character;
        var c = Enemied(h);
        if (c == null || noah == null) { Say("refused: ai replay: no such enemy"); return; }
        if (!last.TryGetValue(h, out var skill)) { Say("refused: ai replay: no skill seen from " + h); return; }
        c.Character.SetWay(noah.transform.position.x < c.transform.position.x ? ActionWay.Left : ActionWay.Right);
        var p = new BattleSkill.RunSkillParam { SkillId = skill.Id, Target = noah };
        if (skill.Aim)
        {
            var aim = new BattleSkill.RunSkillTargetPosParam();
            aim.SetChara(noah.Character);
            p.bTargetPos = true; p.TargetPosParam = aim;
        }
        c.Character.SetMove(CharaStateAction.Stand, c.Character.GetCharaWay());   // a held enemy would walk on
        bool ran = RunSkill(c, p);
        var from = c.transform.position; var to = noah.transform.position;
        CombatAudit.Note("ai-replay", FormattableString.Invariant($"h={h} skill={skill.Id.ToString().Replace(' ', '_')} aim={(skill.Aim ? 1 : 0)} ran={(ran ? 1 : 0)} dx={to.x - from.x:F2} dy={to.y - from.y:F2} noahhp={noah.Parameter.GetHp()}"));
        Say($"done ai replay {h} ran={(ran ? 1 : 0)}");
    }

    // BattleSkill is a value inside the character: the wrapper's own getter would hand out a copy, so the game's method is
    // called on the field itself.
    static unsafe bool RunSkill(BattleCharaData c, BattleSkill.RunSkillParam p)
    {
        var field = IL2CPP.il2cpp_class_get_field_from_name(Il2CppClassPointerStore<BattleCharaData>.NativeClassPtr, "BtlSkill");
        var method = IL2CPP.il2cpp_class_get_method_from_name(Il2CppClassPointerStore<BattleSkill>.NativeClassPtr, "RunSkill", 1);
        if (field == IntPtr.Zero || method == IntPtr.Zero) throw new InvalidOperationException("BtlSkill or RunSkill not found");
        IntPtr self = c.Pointer + (int)IL2CPP.il2cpp_field_get_offset(field);
        void** args = stackalloc void*[1];
        args[0] = (void*)IL2CPP.il2cpp_object_unbox(p.Pointer);
        IntPtr error = IntPtr.Zero;
        IntPtr result = IL2CPP.il2cpp_runtime_invoke(method, self, args, ref error);
        Il2CppInterop.Runtime.Il2CppException.RaiseExceptionIfNecessary(error);
        return *(bool*)IL2CPP.il2cpp_object_unbox(result);
    }

    static void GiveFrameRateBack() { if (frameRate is { } before) { Application.targetFrameRate = before; frameRate = null; } }
    static void Off()
    {
        if (harmony == null) return;
        Hold(false);
        EndWithhold();
        EndBlind();
        GiveFrameRateBack();
        harmony.UnpatchSelf(); harmony = null; enemies.Clear(); last.Clear();
        CombatAudit.Note("ai-setup", "off");
    }

    static bool Sending(byte[] data)
    {
        if (until == 0 || data.Length < 4 || data[0] != 78 || data[1] != 83 || data[3] is not (24 or 26)) return true;
        if (Time.realtimeSinceStartup >= until) { EndWithhold(); return true; }
        dropped[data[3]] = dropped.GetValueOrDefault(data[3]) + 1;
        return false;
    }
    static void EndWithhold()
    {
        if (until == 0) return;
        until = 0;
        CombatAudit.Note("ai-withhold", "part=end dropped=" + (dropped.Count == 0 ? "0" : string.Join(",", dropped.OrderBy(d => d.Key).Select(d => d.Key + ":" + d.Value))));
    }

    static void Thought(bool __runOriginal) { if (__runOriginal) thinkRan++; else thinkSkipped++; }
    static void Acted(bool __runOriginal) { if (__runOriginal) actRan++; else actSkipped++; }
    static void OneThink(AiCompornent __instance, bool __runOriginal) { if (__runOriginal) Ran(__instance.CharaData, true); }
    static void OneAct(AiCompornent __instance, bool __runOriginal) { if (__runOriginal) Ran(__instance.CharaData, false); }
    static void BossThink(BossAiCompornent __instance, bool __runOriginal) { if (__runOriginal) Ran(__instance.GetCharaData(), true); }
    static void BossAct(BossAiCompornent __instance, bool __runOriginal) { if (__runOriginal) Ran(__instance.GetCharaData(), false); }

    static Enemy Of(string name)
    {
        if (!enemies.TryGetValue(name, out var e)) enemies[name] = e = new Enemy();
        return e;
    }
    static string Name(BattleCharaData c) => $"h={CombatAudit.Ref(c)} gen={CombatAudit.GeneratorOf(c)}";

    static void Ran(BattleCharaData c, bool think)
    {
        try
        {
            if (c == null) return;
            var name = Name(c); var e = Of(name);
            if (think) e.Think++; else e.Act++;
            if (think ? e.SaidThink : e.SaidAct) return;
            if (think) e.SaidThink = true; else e.SaidAct = true;
            CombatAudit.Note("ai-first", $"{name} part={(think ? "think" : "act")}");
        }
        catch (Exception ex) { DriverLoop.Log("combat tick: ai: " + ex.Message); }
    }

    // Who an enemy's target is, in words that mean the same in every process where they can: on the server the player
    // numbers, in a player's game its own Noah or the partner's.
    static string Who(BattleCharaData c)
    {
        if (c == null) return "-";
        if (Gm?.GetPlayerCtrl()?.Character is { } own && own.Pointer == c.Pointer) return Server ? "noah" : "self";
        if (Server && Mod("ServerSlots") is { } t)
            foreach (var slot in (System.Collections.IEnumerable)AccessTools.Field(t, "slots").GetValue(null))
                if (AccessTools.Field(slot.GetType(), "Chara").GetValue(slot) is BattleCharaData s && !s.WasCollected && s.Pointer == c.Pointer)
                    return "P" + AccessTools.Field(slot.GetType(), "Number").GetValue(slot);
        if (!Server && Mod("SecondPlayer") is { } second && AccessTools.Field(second, "P2Chara")?.GetValue(null) is BattleCharaData p && p.Pointer == c.Pointer) return "partner";
        return "other";
    }

    // Once a frame, whether or not the think and act were skipped.
    static void Updated()
    {
        try
        {
            updates++;
            if (until != 0 && Time.realtimeSinceStartup >= until) EndWithhold();
            if (blindUntil != 0 && Time.realtimeSinceStartup >= blindUntil) EndBlind();
            var gm = Gm; if (gm == null) return;
            Drop();
            var found = new List<(string Name, Enemy E, BattleCharaData C)>();
            foreach (var a in gm.GetActiveList())
            {
                var c = a.Value;
                if (c == null || c.Parameter == null || c.BuildCharaType is not (BattleCharaData.CharaType.Enemy or BattleCharaData.CharaType.Boss)) continue;
                var name = Name(c); found.Add((name, Of(name), c));
            }
            var ais = gm.GetEnemyCtrl()?.Enemies;
            var targets = new Dictionary<IntPtr, BattleCharaData>();
            var gated = new HashSet<IntPtr>();
            if (ais != null)
                foreach (var row in ais)
                    if (row.Value?.TryCast<AiCompornent>() is { } ai && ai.CharaData != null) { targets[ai.CharaData.Pointer] = ai.Target; if (ai.AiParam?.bAttackableInCamera == true) gated.Add(ai.CharaData.Pointer); }
            foreach (var (name, e, c) in found)
            {
                var target = targets.TryGetValue(c.Pointer, out var t) ? Who(t) : "-";
                if (target != e.Target) { CombatAudit.Note("ai-target", $"{name} from={e.Target} to={target}"); e.Target = target; }
                var action = c.Character?.ActionState?.mCurrentData?.Data;
                string act = action == null || !action.ActionName.IsValid() ? "-" : $"{action.ActionType}:{action.ActionName}";
                var running = c.BtlSkill.mRunSkillData;
                string skill = running?.SkillData == null || !c.Character.IsSkillAction() ? "-" : running.SkillData.ID.ToString();
                if (act == e.Action && skill == e.Skill) continue;
                string how = "";
                if (skill != "-")
                {
                    how = $" type={running.SkillType} idx={running.SkillAtkIdx} aim={(running.bTargetPos ? 1 : 0)} at={Who(running.Target)} base={running.BaseSkillId.ToString().Replace(' ', '_')}";
                    last[CombatAudit.Ref(c)] = (running.SkillData.ID, running.bTargetPos);
                }
                var mine = Gm.GetPlayerCtrl()?.Character;
                CombatAudit.Note("ai-action", $"{name} action={act.Replace(' ', '_')} skill={skill.Replace(' ', '_')} was={e.Action.Replace(' ', '_')} wasskill={e.Skill.Replace(' ', '_')}{how} noahhp={mine?.Parameter?.GetHp()} camera={(gated.Contains(c.Pointer) ? 1 : 0)}");
                e.Action = act; e.Skill = skill;
            }
            if (Time.realtimeSinceStartup < nextSecond) return;
            nextSecond = Time.realtimeSinceStartup + 1;
            CombatAudit.Note("ai-second", $"updates={updates} think={thinkRan} thinkskipped={thinkSkipped} act={actRan} actskipped={actSkipped} enemies={found.Count} physics={physics} standin={standing}");
            physics = standing = 0;
            updates = thinkRan = thinkSkipped = actRan = actSkipped = 0;
            foreach (var (name, e, c) in found)
            {
                var p = c.transform.position;
                CombatAudit.Note("ai-enemy", FormattableString.Invariant($"{name} think={e.Think} act={e.Act} x={p.x:F2} y={p.y:F2} way={c.Character?.GetCharaWay()} hp={c.Parameter.GetHp()} action={e.Action.Replace(' ', '_')} skill={e.Skill.Replace(' ', '_')} target={e.Target} camera={(gated.Contains(c.Pointer) ? 1 : 0)} reaction={(c.Character?.IsReaction() == true || c.IsFreeze() ? 1 : 0)}"));
                e.Think = e.Act = 0;
            }
        }
        catch (Exception ex) { DriverLoop.Log("combat tick: ai: " + ex.Message); }
    }
}
