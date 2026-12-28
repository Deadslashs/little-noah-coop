using System;
using System.Collections.Generic;
using System.Linq;
using Game;
using Game.Core;
using GR;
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
//   dev ai params          every AI set of the game with the two settings step 08 cares about: prioritize move, search area
//   dev ai off
//   dev ai hold on|off     hold both of the controller's routines (think and act), as a player's game does
//   dev ai list            each enemy of the room, the skills of its AI, the last skill it was seen to run, its target and
//                          its AI's condition
//   dev ai near <h> [dx]   warp this game's Noah dx (default 1) beside that enemy, at the enemy's height, with the game's own
//                          warp; a point within 1.5 of a doorway is refused (the game would move him to the next room)
//   dev ai heal            give this game's Noah full HP again: the probe's attacks would otherwise kill him
//   dev ai fps <60|back>   server only: hold the server's frame rate at 60, or give it its former value back. Writes ai-fps
//                          also when nothing changes, so that it can mark the stretches of a measurement
//   dev ai swing <h> attacking|standing: presses attack three times, the first two out of the enemy's reach: the combo's third Lilliput launches, and does not kill [left|right: the side Noah stands on, so the enemy is thrown the other way]
//                          a game: within 30 s, the first moment that enemy's copy runs a skill (attacking) or has been idle
//                          for 0.8 s (standing), warp this Noah 0.9 beside it and give it one attack press, facing it. The
//                          hit is the game's own; only the warp differs from a player walking up. Writes ai-swing
//   ai-reaction a flinch or knock-back of an enemy began or ended, with dead= (a death's reaction) and the ground mark
//   ai-stun     a stun of an enemy (the status effect) began or ended, with the pose it shows and the place
//   ai-gone     an enemy that was in the room is in it no more
//   ai-say      a game: the mod said it left a server's skill out, or that the game refused to run it
//   ai-run      a game: the mod started a server's skill on a copy: whether the game accepted it, the copy's ground mark
//               and the skill's ground requirement (0 any, 1 ground, 2 air) as they were at that call. ground= on ai-enemy
//   dev ai replay <h>      start the last skill that enemy was seen to run, at this game's own Noah, through the game's
//                          BattleSkill.RunSkill (the probe of step 05: does a held enemy's replayed attack still hit)
// Lines written:
//   ai-second   once a second, also with no enemy at all: how often the enemy controller ran, how often its think and act
//               really ran (original not skipped by a prefix), how many enemies are in the room. A silent recorder writes
//               none of these, so "no think" can be told from "nothing recorded".
//               camera=1 on an enemy: the game's data lets it attack only while it is on screen
//   ai-enemy    once a second per enemy: its own think and act calls since the last one, place, HP, action, target
//   ai-first    the first time an enemy's own think or act runs
//   ai-target   the enemy's target changed; on the server with each player's distance in that frame
//   ai-aim      server, v0.5.2-b step 08: an enemy's target and, for each player, what there is to choose by: distance,
//               and whether the player takes part (conn), how long ago it was last heard here (age) and its HP. Written
//               when the target or who can be chosen changes, and ten times a second otherwise
//               A skill line of ai-action has way= (where the enemy faces) and side= (where its target stands)
//   ai-action   the enemy's action or running skill changed, with the skill it replaced; first=1: already running when first seen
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
    static string swingAt, swingMode;
    static float swingUntil, swingIdle, swingNext, swingDir;
    static int swingStep, swingSide, swingLeft;
    static bool swingAside;
    static float forced, dropUntil;
    static readonly Dictionary<byte, int> dropped = new();
    sealed class Enemy { internal int Think, Act; internal bool SaidThink, SaidAct; internal string Action = "-", Skill = "-", Target = "-"; internal bool Reaction, Stun, Gone, Looked; internal string Name, Aimed; internal float AimedAt; }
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
        if (what == "params" && w.Length == 3) { Params(); return; }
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
        if (what == "swing" && w.Length is 5 or 6 && w[4] is "attacking" or "standing" or "interrupt" && (w.Length == 5 || w[5] is "left" or "right"))
        {
            if (Server) { Say("refused: ai swing is for a game"); return; }
            Watch(); if (Enemied(w[3]) == null) { Say("refused: ai swing: no such enemy"); return; }
            swingAt = w[3]; swingMode = w[4]; swingUntil = Time.realtimeSinceStartup + 30; swingIdle = 0; swingStep = 0;
            swingLeft = w[4] == "interrupt" ? 1 : 3;
            swingSide = w.Length == 6 ? (w[5] == "left" ? -1 : 1) : 0;
            Say("done ai swing " + w[3] + " " + w[4]); return;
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
    // One attack of this game's own Noah at a chosen enemy: face it for a moment, press attack, let go.
    static void Swing()
    {
        if (swingAt == null) return;
        float now = Time.realtimeSinceStartup;
        if (swingStep > 0)
        {
            if (now < swingNext) return;
            if (swingStep == 1) { QaInput.Hold(Vector2.zero, 0); swingStep = 2; swingNext = now + .05f; }
            else if (swingStep == 2 && swingLeft == 1 && !swingAside)
            {
                // Beside the enemy and facing it, for the third press only.
                var foe = Enemied(swingAt); var mine = Gm?.GetPlayerCtrl()?.Character;
                if (foe == null || mine == null) { swingStep = 0; return; }
                var there = foe.transform.position;
                Gm.GetPlayerCtrl().Warp(new Vector3(there.x - swingDir * .9f, there.y, mine.transform.position.z), false);
                CombatAudit.Note("ai-swing", FormattableString.Invariant($"h={swingAt} gen={CombatAudit.GeneratorOf(foe)} mode={swingMode} part=press hp={foe.Parameter.GetHp()} busy={(foe.Character.IsSkillAction() ? 1 : 0)} x={there.x:F2} y={there.y:F2}"));
                swingAside = true; QaInput.Hold(new Vector2(swingDir, 0), 0); swingStep = 1; swingNext = now + .05f;
            }
            else if (swingStep == 2) { QaInput.Hold(Vector2.zero, 1L << (int)ButtonTypes.X); swingStep = 3; swingNext = now + .1f; }
            else if (--swingLeft > 0) { QaInput.Hold(Vector2.zero, 0); swingStep = 2; swingNext = now + .25f; }
            else { QaInput.Hold(Vector2.zero, 0); swingAt = null; swingStep = 0; }
            return;
        }
        var c = Enemied(swingAt);
        if (now >= swingUntil || c == null || c.Parameter.IsDead()) { CombatAudit.Note("ai-swing", $"h={swingAt} mode={swingMode} part=missed"); swingAt = null; return; }
        var body = c.Character;
        bool busy = body.IsSkillAction(), thrown = body.IsReaction() || c.IsFreeze();
        if (busy || thrown) swingIdle = 0; else if (swingIdle == 0) swingIdle = now;
        if (swingMode is "attacking" or "interrupt" ? !busy || thrown : swingIdle == 0 || now - swingIdle < .8f) return;
        var me = Gm?.GetPlayerCtrl()?.Character;
        if (me == null) return;
        var at = c.transform.position;
        swingDir = swingSide != 0 ? -swingSide : me.transform.position.x >= at.x ? -1 : 1;
        if (swingMode == "interrupt")
        {
            // Interrupt immediately while the enemy's attack is running: warp beside and strike with the fast 1st hit.
            Gm.GetPlayerCtrl().Warp(new Vector3(at.x - swingDir * .9f, at.y, me.transform.position.z), false);
            CombatAudit.Note("ai-swing", FormattableString.Invariant($"h={swingAt} gen={CombatAudit.GeneratorOf(c)} mode={swingMode} part=press hp={c.Parameter.GetHp()} busy={(busy ? 1 : 0)} x={at.x:F2} y={at.y:F2}"));
            swingAside = true; QaInput.Hold(new Vector2(swingDir, 0), 0); swingStep = 1; swingNext = now + .05f;
            return;
        }
        // Out of reach and facing away for the combo's first two presses.
        // Where the room holds no enemy near: a press that reached one would take HP the third one needs.
        var others = new List<float>();
        foreach (var a in Gm.GetActiveList()) if (a.Value?.BuildCharaType == BattleCharaData.CharaType.Enemy && a.Value.Parameter?.IsDead() == false) others.Add(a.Value.transform.position.x);
        float away = 0, best = -1;
        for (float x = -10; x <= 10; x += 1) { float near = others.Count == 0 ? 20 : others.Min(o => Mathf.Abs(o - x)); if (near > best) { best = near; away = x; } }
        Gm.GetPlayerCtrl().Warp(new Vector3(away, at.y, me.transform.position.z), false);
        swingAside = false; QaInput.Hold(new Vector2(swingDir, 0), 0); swingStep = 1; swingNext = now + .05f;
    }

    // What the game's own action start can refuse on: the state machine's current and next action, with their types and
    // priorities (SetNextAction), the freeze flags (RunAction) and the character's state. Each read on its own.
    static string State(BattleCharaData c)
    {
        var parts = new System.Text.StringBuilder();
        void Read(string name, Func<object> of)
        {
            object v; try { v = of() ?? "-"; } catch (Exception e) { v = "?" + e.GetType().Name; }
            parts.Append(' ').Append(name).Append('=').Append((v is bool b ? (b ? "1" : "0") : v.ToString()).Replace(' ', '_'));
        }
        var body = c.Character; var m = body?.ActionState;
        Read("stun", () => c.StatusEffect.IsStatusEffect(StatusEffectType.Stun));
        Read("anim", () => body.AnimState?.mCurrentAnimData?.AnimData?.AnimName);
        Read("freeze", () => body.mbFreeze); Read("reqfreeze", () => body.mbRequestFreeze); Read("charafreeze", () => c.IsFreeze());
        Read("state", () => m.mCurrentState); Read("play", () => m.mPlayState);
        foreach (var (tag, get) in new (string, Func<PlayActionData>)[] { ("cur", () => m.mCurrentData), ("next", () => m.mNextData) })
        {
            Read(tag + "type", () => get().Data.ActionType); Read(tag + "name", () => get().Data.ActionName.IsValid() ? get().Data.ActionName.ToString() : "-");
            Read(tag + "prio", () => get().Data.PriorityPlay); Read(tag + "act", () => get().Data.PriorityAction);
            Read(tag + "valid", () => get().IsValid()); Read(tag + "exit", () => get().bExit); Read(tag + "loopend", () => get().bLoopEnd);
        }
        Read("locked", () => m.mCurrentData.Data.bDisableChange);
        return parts.ToString();
    }

    // Where the running skill stands: its state, its phase's seconds, and what ends the phase (the connect's condition:
    // for an enemy 1 ends on the ground or after 5 s, 2 when its action ends, 3 after val seconds).
    static string Phase(BattleCharaData c)
    {
        try
        {
            var run = c.BtlSkill.mRunSkillData;
            if (run?.SkillData == null || c.Character?.IsSkillAction() != true) return "";
            var next = run.ConnectData;
            var vy = c.Character.GetComponent<Rigidbody2D>()?.velocity.y ?? 0;
            return FormattableString.Invariant($" phase={run.State}:{run.ElapsedTime:F1} anim={c.Character.AnimState?.mCurrentAnimData?.AnimData?.AnimName} cond={(next == null ? "-" : next.Condition.ToString())} val={(next == null ? "-" : next.Val.ToString())} vy={vy:F1}");
        }
        catch (Exception e) { return " phase=?" + e.GetType().Name; }
    }

    // The mod's own start of a server's skill on a copy, watched from outside: the copy's state at the call, then the answer.
    static void Running(BattleCharaData __0, BattleSkill.RunSkillParam __1, out string __state)
    {
        __state = null;
        try
        {
            var body = __0.Character;
            var data = GameDataManager.GetCurrent()?.BtlSkillData?.Find(__1.SkillId);
            var rb = __0.GetComponent<Rigidbody2D>();
            var at = __0.transform.position;
            __state = FormattableString.Invariant($"{Name(__0)} skill={__1.SkillId.ToString().Replace(' ', '_')} ground={(body.IsGround() ? 1 : 0)} need={(data == null ? -1 : (int)data.GroundCheckType)} air={(data != null && data.AirSkill.IsValid() ? 1 : 0)} x={at.x:F2} y={at.y:F2} vy={(rb == null ? 0 : rb.velocity.y):F2} simulated={(rb == null || rb.simulated ? 1 : 0)} busy={(body.IsSkillAction() ? 1 : 0)} reaction={(body.IsReaction() ? 1 : 0)}") + State(__0);
        }
        catch (Exception e) { DriverLoop.Log("combat tick: ai: " + e.Message); }
    }
    static void RanSkill(BattleCharaData __0, bool __result, string __state) { if (__state != null) CombatAudit.Note("ai-run", $"{__state} ran={(__result ? 1 : 0)} busyafter={(__0.Character?.IsSkillAction() == true ? 1 : 0)}"); }

    static void ServerReacted(int __0, IntKey128 __1, byte __2, IntKey128 __3, bool __4, BattleCharaData __5)
    {
        try
        {
            var p = __5 != null ? __5.transform.position : Vector3.zero;
            var body = __5?.Character;
            var rb = __5?.GetComponent<Rigidbody2D>();
            var asm = body?.ActionState;
            var rd = __3.IsValid() ? GameDataManager.GetCurrent()?.BtlReactionData?.Find(__3) : null;
            float brkAcc = 0f;
            if (__5?.StatusEffect?.mAccumulatorList is { } accs)
                foreach (var kv in accs)
                    if (kv.Key.ToString().Contains("break", StringComparison.OrdinalIgnoreCase)) brkAcc = kv.Value.Accumulator;
            string extra = "";
            if (body != null)
            {
                var mv = body.mVelocity;
                var rv = rb != null ? rb.velocity : Vector2.zero;
                var pi = body.PlayActInfo;
                float wp = __5.Parameter != null ? __5.Parameter.GetWeightPower() : -1f;
                float lt = asm != null ? asm.mCurrentData.LoopTime : -1f;
                int ex = asm != null && asm.mCurrentData.bExit ? 1 : 0;
                extra = FormattableString.Invariant($" wp={wp:F2} mv={mv.x:F2},{mv.y:F2} rv={rv.x:F2},{rv.y:F2} g={(body.IsGround() ? 1 : 0)} lt={lt:F2} ex={ex} brkacc={brkAcc:F1} pt={pi.Type} rt={pi.ReactionTime:F2} at={pi.ActTime:F2} colend={(pi.bColHitEnd ? 1 : 0)} gndend={(pi.bGoundHitEnd ? 1 : 0)} htg0={pi.HitTimeGround:F2} emx={(pi.EnableMoveX ? 1 : 0)} emy={(pi.EnableMoveY ? 1 : 0)} amsx={pi.ActionMoveSpeedX:F2} amsy={pi.ActionMoveSpeedY:F2}");
            }
            if (rd != null)
                extra += FormattableString.Invariant($" rcat={rd.Category} rmot={rd.MotionType} gx={rd.PowerGroundX:F2} gy={rd.PowerGroundY:F2} ax={rd.PowerAirX:F2} ay={rd.PowerAirY:F2} ht={rd.HitTime:F2} htg={rd.HitTimeGround:F2}");
            CombatAudit.Note("srv-react", FormattableString.Invariant($"player={__0} gen={__1.ToString().Replace(' ', '_')} kind={__2} react={(__3.IsValid() ? __3.ToString().Replace(' ', '_') : "-")} interrupted={(__4 ? 1 : 0)} x={p.x:F2} y={p.y:F2} armor={__5?.Parameter?.GetArmor()} sa={(__5 != null && __5.BtlSkill.IsSuperArmor() ? 1 : 0)} lightnr={(__5 != null && __5.IsLightAtkNoReaction() ? 1 : 0)} stun={(__5?.StatusEffect?.IsStatusEffect(StatusEffectType.Stun) == true ? 1 : 0)}{extra}"));
        }
        catch (Exception e) { DriverLoop.Log("combat tick: ai: " + e.Message); }
    }

    static void ClientReacted(IntKey128 __0, byte __1, IntKey128 __2, byte __3, bool __4)
    {
        try
        {
            CombatAudit.Note("cli-react", $"gen={__0.ToString().Replace(' ', '_')} kind={__1} react={(__2.IsValid() ? __2.ToString().Replace(' ', '_') : "-")} attacker={__3} played={(__4 ? 1 : 0)}");
        }
        catch (Exception e) { DriverLoop.Log("combat tick: ai: " + e.Message); }
    }

    internal static void Late()
    {
        try { Swing(); } catch (Exception e) { DriverLoop.Log("combat tick: ai: " + e.Message); swingAt = null; }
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
        if (Server && Mod("ServerSlots") is { } slotsR && AccessTools.Method(slotsR, "Reacted") is { } reacted)
            harmony.Patch(reacted, prefix: Mine(nameof(ServerReacted)));
        if (!Server && Mod("EnemyPuppet") is { } puppet && AccessTools.Method(puppet, "AppliedReaction") is { } applied)
            harmony.Patch(applied, prefix: Mine(nameof(ClientReacted)));
        if (!Server) { said ??= new Said(); BepInEx.Logging.Logger.Listeners.Add(said); }
        if (!Server && Mod("NativeSkill") is { } native)
            harmony.Patch(AccessTools.Method(native, "Run"), prefix: Mine(nameof(Running)), postfix: Mine(nameof(RanSkill)));
        // Crash-proof primitive-arg tracers for diagnosing early enemy reaction exits.
        harmony.Patch(AccessTools.Method(typeof(ActionStateMachine), nameof(ActionStateMachine.UpdateAction)), prefix: Mine(nameof(AsmBefore)), postfix: Mine(nameof(AsmAfterUpdate)));
        harmony.Patch(AccessTools.Method(typeof(ActionStateMachine), nameof(ActionStateMachine.CheckExitAction), new[] { typeof(float), typeof(bool), typeof(bool) }), prefix: Mine(nameof(AsmBefore)), postfix: Mine(nameof(AsmAfterCheckExit)));
        harmony.Patch(AccessTools.Method(typeof(ActionStateMachine), nameof(ActionStateMachine.ChangeStateAction), new[] { typeof(int), typeof(bool) }), prefix: Mine(nameof(AsmBefore)), postfix: Mine(nameof(AsmAfterChangeState)));
        harmony.Patch(AccessTools.Method(typeof(ActionStateMachine), nameof(ActionStateMachine.ExitAction), new[] { typeof(bool) }), prefix: Mine(nameof(AsmBefore)), postfix: Mine(nameof(AsmAfterExitBool)));
        harmony.Patch(AccessTools.Method(typeof(CharacterBehaviour), nameof(CharacterBehaviour.UpdateMoveSpeedAnim), new[] { typeof(float) }), prefix: Mine(nameof(CbBefore)), postfix: Mine(nameof(CbAfterMoveAnim)));
        updates = thinkRan = thinkSkipped = actRan = actSkipped = 0; nextSecond = 0; until = 0; enemies.Clear();
        CombatAudit.Note("ai-setup", "on");
    }

    static bool IsEnemyAsm(ActionStateMachine asm, out BattleCharaData foe)
    {
        foe = null;
        if (asm == null || Gm == null) return false;
        foreach (var e in Gm.GetActiveList())
            if (e.Value is { } c && c.BuildCharaType == BattleCharaData.CharaType.Enemy && c.Character?.ActionState?.Pointer == asm.Pointer) { foe = c; return true; }
        return false;
    }
    static void AsmBefore(ActionStateMachine __instance, out bool __state) => __state = __instance != null && __instance.IsReaction();
    static void AsmDrop(ActionStateMachine asm, bool was, string where)
    {
        if (!was || asm == null || asm.IsReaction()) return;
        if (!IsEnemyAsm(asm, out var foe)) return;
        var b = foe.Character;
        var pi = b.PlayActInfo;
        CombatAudit.Note("ai-react-drop", FormattableString.Invariant($"where={where} gen={CombatAudit.GeneratorOf(foe)} anim={b.AnimState?.mCurrentAnimData?.AnimData?.AnimName ?? "-"} ground={(b.IsGround() ? 1 : 0)} curtype={asm.mCurrentData.Data.ActionType} nexttype={asm.mNextData.Data.ActionType} ms={b.mMoveSpeed:F2} msv={b.mMoveSpeedValue:F2} mv={b.mVelocity.x:F2},{b.mVelocity.y:F2} pt={pi.Type} rt={pi.ReactionTime:F2} at={pi.ActTime:F2} colend={(pi.bColHitEnd ? 1 : 0)} gndend={(pi.bGoundHitEnd ? 1 : 0)} htg0={pi.HitTimeGround:F2} emx={(pi.EnableMoveX ? 1 : 0)} emy={(pi.EnableMoveY ? 1 : 0)} amsx={pi.ActionMoveSpeedX:F2} amsy={pi.ActionMoveSpeedY:F2}"));
    }
    static void AsmAfterUpdate(ActionStateMachine __instance, bool __state) => AsmDrop(__instance, __state, "UpdateAction");
    static void AsmAfterCheckExit(ActionStateMachine __instance, bool __state) => AsmDrop(__instance, __state, "CheckExitAction");
    static void AsmAfterChangeState(ActionStateMachine __instance, bool __state) => AsmDrop(__instance, __state, "ChangeStateAction");
    static void AsmAfterExitBool(ActionStateMachine __instance, bool __state) => AsmDrop(__instance, __state, "ExitActionBool");
    static void CbBefore(CharacterBehaviour __instance, out bool __state) => __state = __instance != null && __instance.IsReaction();
    static void CbAfterMoveAnim(CharacterBehaviour __instance, bool __state)
    {
        if (!__state || __instance == null || __instance.IsReaction()) return;
        AsmDrop(__instance.ActionState, true, "UpdateMoveSpeedAnim");
    }

    static Said said;
    sealed class Said : BepInEx.Logging.ILogListener
    {
        public BepInEx.Logging.LogLevel LogLevelFilter => BepInEx.Logging.LogLevel.All;
        public void LogEvent(object sender, BepInEx.Logging.LogEventArgs args)
        {
            var text = args.Data?.ToString() ?? "";
            var m = System.Text.RegularExpressions.Regex.Match(text, @"\[enemies\] (could not run|left out) (\S+) of ([^\s:]+)(?:.*?([\d.]+) s (?:old|after))?");
            if (m.Success) CombatAudit.Note("ai-say", $"part={(m.Groups[1].Value == "left out" ? "left" : "refused")} gen={m.Groups[3].Value} skill={m.Groups[2].Value} age={(m.Groups[4].Success ? m.Groups[4].Value : "0")} another={(text.Contains("another still running") ? 1 : 0)} stunned={(text.Contains("copy is stunned") ? 1 : 0)}");
        }
        public void Dispose() { }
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
                Say($"ai enemy{far} camera={(ai.AiParam?.bAttackableInCamera == true ? 1 : 0)} h={h} gen={CombatAudit.GeneratorOf(c)} chara={c.Parameter?.CharaId.ToString().Replace(' ', '_')} hp={c.Parameter?.GetHp()} x={c.transform.position.x:F2} y={c.transform.position.y:F2} running={(c.Character.IsSkillAction() ? 1 : 0)} skills={string.Join(",", skills)} seen={(last.TryGetValue(h, out var l) ? l.Id.ToString().Replace(' ', '_') + (l.Aim ? "+aim" : "") : "-")} target={Who(ai.Target)} condition={ai.mCurrentCondition} hp={c.Parameter?.GetHp()} way={c.Character.GetCharaWay()} reaction={(c.Character.IsReaction() ? 1 : 0)}");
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
        swingAt = null;
        EndWithhold();
        EndBlind();
        GiveFrameRateBack();
        harmony.UnpatchSelf(); harmony = null; enemies.Clear(); last.Clear();
        if (said != null) BepInEx.Logging.Logger.Listeners.Remove(said);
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

    static void Aims(List<(string Name, Enemy E, BattleCharaData C)> found, Dictionary<IntPtr, BattleCharaData> targets)
    {
        if (Mod("ServerSlots") is not { } t) return;
        float now = Time.realtimeSinceStartup;
        var motions = (Array)AccessTools.Field(t, "motions").GetValue(null);
        var players = new List<(int Number, BattleCharaData Chara, bool Conn, float Age, int Hp, int Max)>();
        foreach (var s in StandIns())
        {
            var m = motions.GetValue(s.Number - 1);
            object Of(string n) => AccessTools.Field(m.GetType(), n).GetValue(m);
            float at = (float)Of("At");
            players.Add((s.Number, s.Chara, (bool)AccessTools.Field(s.Slot.GetType(), "Connected").GetValue(s.Slot), at > 0 ? now - at : 999, (int)Of("Hp"), (int)Of("MaxHp")));
        }
        foreach (var (name, e, c) in found)
        {
            if (c.IsDeath() || c.Parameter.GetHp() <= 0 || !targets.TryGetValue(c.Pointer, out var target)) continue;
            string to = Who(target), key = to;
            var parts = new System.Text.StringBuilder();
            foreach (var p in players)
            {
                float d = Vector2.Distance(p.Chara.transform.position, c.transform.position);
                parts.Append(FormattableString.Invariant($" p{p.Number}={(p.Conn ? 1 : 0)},{p.Age:F2},{p.Hp},{p.Max} d{p.Number}={d:F3}"));
                key += $" {p.Number}{(p.Conn ? 1 : 0)}{(p.Age < 2 ? 1 : 0)}{(p.Max <= 0 || p.Hp > 0 ? 1 : 0)}";
            }
            if (key == e.Aimed && now - e.AimedAt < .1f) continue;
            e.Aimed = key; e.AimedAt = now;
            CombatAudit.Note("ai-aim", $"{name} to={to}{parts}");
        }
    }

    static void Params()
    {
        var data = GameDataManager.GetCurrent();
        if (data?.BtlAiSet?.Rows == null || data.BtlAiParam?.Rows == null) { Say("refused: the game's tables are not loaded"); return; }
        var first = new Dictionary<string, bool>();
        foreach (var p in data.BtlAiParam.Rows) if (p != null) first[p.ID.ToString()] = p.bPrioritizeMove;
        int n = 0;
        foreach (var s in data.BtlAiSet.Rows)
        {
            if (s == null) continue;
            n++;
            Say($"ai param set={s.ID.ToString().Replace(' ', '_')} param={s.ParamId.ToString().Replace(' ', '_')} movefirst={(first.TryGetValue(s.ParamId.ToString(), out var f) ? (f ? "1" : "0") : "?")} search={s.DiscoveryCollisionPath}");
        }
        Say("done ai params " + n);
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
                if (target != e.Target)
                {
                    // The distances in the frame of the choice: a moving player's next position can arrive one frame later. By
                    // handle, as the target line: a stand-in's player number is not yet known at a room's first choice.
                    var chosen = targets.TryGetValue(c.Pointer, out var to) && to != null ? CombatAudit.Ref(to) : "-";
                    CombatAudit.Note("ai-target", $"{name} from={e.Target} to={target} toh={chosen} candidates={CombatAudit.Distances(c)}"); e.Target = target;
                }
                e.Name = name; e.Gone = false;
                bool reacting = c.Character?.IsReaction() == true || c.IsFreeze();
                if (reacting != e.Reaction)
                {
                    var p = c.transform.position;
                    CombatAudit.Note("ai-reaction", FormattableString.Invariant($"{name} part={(reacting ? "begin" : "end")} dead={(c.Parameter.IsDead() || c.Parameter.GetHp() <= 0 ? 1 : 0)} ground={(c.Character?.IsGround() == true ? 1 : 0)} x={p.x:F2} y={p.y:F2}"));
                    e.Reaction = reacting;
                }
                bool stunned = c.StatusEffect?.IsStatusEffect(StatusEffectType.Stun) == true;
                if (stunned != e.Stun)
                {
                    var at = c.transform.position;
                    CombatAudit.Note("ai-stun", FormattableString.Invariant($"{name} part={(stunned ? "begin" : "end")} x={at.x:F2} y={at.y:F2} anim={c.Character?.AnimState?.mCurrentAnimData?.AnimData?.AnimName}"));
                    e.Stun = stunned;
                }
                var action = c.Character?.ActionState?.mCurrentData?.Data;
                string act = action == null || !action.ActionName.IsValid() ? "-" : $"{action.ActionType}:{action.ActionName}";
                var running = c.BtlSkill.mRunSkillData;
                string skill = running?.SkillData == null || !c.Character.IsSkillAction() ? "-" : running.SkillData.ID.ToString();
                // A skill already running at the first look at an enemy was not seen to start.
                bool first = !e.Looked; e.Looked = true;
                if (act == e.Action && skill == e.Skill) continue;
                string how = first && skill != "-" ? " first=1" : "";
                if (skill != "-")
                {
                    how += $" type={running.SkillType} idx={running.SkillAtkIdx} aim={(running.bTargetPos ? 1 : 0)} at={Who(running.Target)} base={running.BaseSkillId.ToString().Replace(' ', '_')}";
                    var aimed = running.Target;
                    how += $" way={c.Character.GetCharaWay()} side={(aimed == null ? "-" : aimed.transform.position.x < c.transform.position.x ? "Left" : "Right")}";
                    last[CombatAudit.Ref(c)] = (running.SkillData.ID, running.bTargetPos);
                }
                var mine = Gm.GetPlayerCtrl()?.Character;
                CombatAudit.Note("ai-action", $"{name} action={act.Replace(' ', '_')} skill={skill.Replace(' ', '_')} was={e.Action.Replace(' ', '_')} wasskill={e.Skill.Replace(' ', '_')}{how} noahhp={mine?.Parameter?.GetHp()} camera={(gated.Contains(c.Pointer) ? 1 : 0)}");
                e.Action = act; e.Skill = skill;
            }
            if (Server) Aims(found, targets);
            var here = new HashSet<string>(found.Select(f => f.Item1));
            foreach (var (name, e) in enemies)
                if (!e.Gone && e.Name != null && !here.Contains(name)) { CombatAudit.Note("ai-gone", name); e.Gone = true; }
            if (Time.realtimeSinceStartup < nextSecond) return;
            nextSecond = Time.realtimeSinceStartup + 1;
            CombatAudit.Note("ai-second", $"updates={updates} think={thinkRan} thinkskipped={thinkSkipped} act={actRan} actskipped={actSkipped} enemies={found.Count} physics={physics} standin={standing}");
            physics = standing = 0;
            updates = thinkRan = thinkSkipped = actRan = actSkipped = 0;
            foreach (var (name, e, c) in found)
            {
                var p = c.transform.position;
                CombatAudit.Note("ai-enemy", FormattableString.Invariant($"{name} think={e.Think} act={e.Act} x={p.x:F2} y={p.y:F2} way={c.Character?.GetCharaWay()} hp={c.Parameter.GetHp()} action={e.Action.Replace(' ', '_')} skill={e.Skill.Replace(' ', '_')} target={e.Target} camera={(gated.Contains(c.Pointer) ? 1 : 0)} reaction={(c.Character?.IsReaction() == true || c.IsFreeze() ? 1 : 0)}{Phase(c)} ground={(c.Character?.IsGround() == true ? 1 : 0)}") + State(c));
                e.Think = e.Act = 0;
            }
        }
        catch (Exception ex) { DriverLoop.Log("combat tick: ai: " + ex.Message); }
    }
}
