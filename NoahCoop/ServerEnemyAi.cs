using System;
using System.Collections.Generic;
using System.Linq;
using Game;
using Game.Core;
using Game.Database;
using GR;
using HarmonyLib;
using UnityEngine;

namespace NoahCoop
{
    // v0.5.2-b step 05, the server: the game's own enemy AI decides, for the players' characters.
    //   who counts    a player whose slot takes part (S51), who is heard in this room, and whose HP is above 0
    //   target        the nearest of them (Choose: step 08 changes it there); never the server's Noah, never none
    //   nobody        neither routine runs and the enemies stand; an action already running finishes
    //   gone          before the game acts, an enemy (or its running skill) still holding a character that may no longer
    //                 be targeted is given the chosen one
    //   sight         an enemy notices and measures ranges against a stand-in's colliders, which are on only from before
    //                 the act routine until after the think routine: no physics step sees them, so nothing hits a
    //                 stand-in and it sets nothing off
    //   bosses        are given the same target (unproven until step 13). Their own "is a player near" test belongs to a
    //                 value type that is not patched here, and still measures to the server's Noah
    //   attacking     the game attacks only what its camera shows: here, only what the target's own screen shows, as that
    //                 game reported it within the last half second
    //   server -> game   N S 1 26 + attachment (8) + counter (4) + room visit (4) + server time (4) + enemies (2)
    //                    + per living enemy: record ID (16) + x, y + facing (1) + stand/walk/run/fall (1) + flags (1) + action number (2)
    //                      with flag 1: skill ID (16) + target player (1) + facing (1) + seconds since it started (4)
    //                      + aimed (1) + aim point (36)
    //                    flags: 1 an action follows, 2 the warning mark is up, 4 it followed the action before it by itself,
    //                    8 the action is the enemy's own end. 20 a second, unreliable, in packets of at most 1100 bytes;
    //                    the last action is repeated for a second after it ended
    //   game -> server   N S 1 27 + attachment (8) + counter (4) + player number (1) + room visit (4) + count (1)
    //                    + per enemy on that game's screen: record ID (16); 10 a second, at most 48
    internal static partial class ServerSlots
    {
        internal const int ViewHead = 22, ViewMost = 48, ActionExtra = 59, ActionsPacket = 1100;
        const float ViewFresh = .5f, ActionKept = 1f;

        sealed class Seen { internal uint Counter; internal float At; internal readonly HashSet<IntKey128> Ids = new(); internal ulong For; }
        static readonly Seen[] screens = { new(), new() };
        sealed class Act
        {
            internal ushort Number; internal IntKey128 Skill; internal long Handle; internal float Started, Ended;
            internal bool Running, Follows, Own, Aim; internal byte Target, Way; internal readonly float[] At = new float[9];
        }
        static readonly Dictionary<IntKey128, Act> acts = new();
        static readonly Dictionary<IntPtr, IntKey128> recordOf = new();   // an enemy's character -> its record
        static readonly Dictionary<IntPtr, AiCompornent> aiOf = new();
        static readonly HashSet<IntKey128> escaped = new();
        static readonly (IntPtr Chara, Collider2D[] Cols, Rigidbody2D[] Bodies)[] standIns = new (IntPtr, Collider2D[], Rigidbody2D[])[2];
        static readonly HashSet<IntPtr> stood = new();   // every character a player has had in this room
        static bool colliding, standing;
        static float nextActions;
        static uint actionsSent = unchecked((uint)(DateTimeOffset.UtcNow.ToUnixTimeMilliseconds() / 10));

        static bool Deciding => ServerMode.Active && !ServerNoah.BossAuditActive && !ServerNoah.StageAuditActive;
        static bool Eligible(Slot s, float now)
        {
            if (!s.Connected || !InRoom(s, now)) return false;
            var m = Of(s);
            if (m.MaxHp > 0 && m.Hp <= 0) return false;
            return s.Chara != null && !s.Chara.WasCollected && s.Chara.Character != null;
        }
        internal static bool AnyEligible()
        {
            float now = Time.realtimeSinceStartup;
            return Eligible(slots[0], now) || Eligible(slots[1], now);
        }

        // Whom an enemy at this place goes for. Step 08 (pull on hit, ties) changes this function.
        static Slot Choose(Vector3 from)
        {
            float now = Time.realtimeSinceStartup, best = float.MaxValue;
            Slot chosen = null;
            foreach (var s in slots)
            {
                if (!Eligible(s, now)) continue;
                float d = ((Vector2)(s.Chara.transform.position - from)).sqrMagnitude;
                if (d < best) { best = d; chosen = s; }
            }
            return chosen;
        }

        // The stand-ins' colliders lie on a layer no enemy searches (step 03): each takes the layer of the server Noah's
        // collider of the same name, once.
        static void Sight(bool on)
        {
            if (on == colliding) return;
            colliding = on;
            var me = ProbeBehaviour.Manager?.GetPlayerCtrl()?.Character;
            foreach (var s in slots)
            {
                var c = s.Chara;
                if (c == null || c.WasCollected) continue;
                var parts = standIns[s.Number - 1];
                if (parts.Chara != c.Pointer || parts.Cols.Any(x => x == null) || parts.Bodies.Any(x => x == null))
                {
                    if (!on || me == null) continue;
                    var like = me.GetComponentsInChildren<Collider2D>(true);
                    var cols = c.GetComponentsInChildren<Collider2D>(true);
                    foreach (var col in cols)
                        foreach (var other in like)
                            if (other.gameObject.name == col.gameObject.name) { col.gameObject.layer = other.gameObject.layer; break; }
                    standIns[s.Number - 1] = parts = (c.Pointer, cols.ToArray(), c.GetComponentsInChildren<Rigidbody2D>(true).ToArray());
                }
                bool there = on && Eligible(s, Time.realtimeSinceStartup);
                foreach (var body in parts.Bodies) if (body != null) body.simulated = there;
                foreach (var col in parts.Cols) if (col != null) col.enabled = there;
            }
        }

        // A player who left, died or came back leaves enemies holding a character they may no longer go for, and the act
        // routine runs before the think that would replace it. So it is replaced here, before the game touches it.
        static void Retarget(EnemyController controller)
        {
            var ais = controller.Enemies;
            if (ais == null) return;
            float now = Time.realtimeSinceStartup;
            foreach (var s in slots) if (s.Chara != null) stood.Add(s.Chara.Pointer);
            // One enemy's fault is its own: the others are still looked after, and both routines still run.
            foreach (var row in ais)
                try
                {
                var ai = row.Value?.TryCast<AiCompornent>();
                var boss = ai == null ? row.Value?.TryCast<BossAiCompornent>() : null;
                var c = row.Value?.GetCharaData();
                if (c?.Character == null) continue;
                var chosen = Choose(c.transform.position)?.Chara;
                var target = ai != null ? ai.Target : boss?.target;
                if (chosen != null && !(target is not null && slots.Any(s => Eligible(s, now) && s.Chara.Pointer == target.Pointer)))
                {
                    if (ai != null) ai.SetTarget(chosen); else if (boss != null) boss.target = chosen;
                }
                if (!c.Character.IsSkillAction()) continue;
                var aimed = c.BtlSkill.mRunSkillData?.Target;
                // Only a stand-in that no longer exists is taken out of a running skill; one that died is still there.
                if (aimed is null || !stood.Contains(aimed.Pointer) || slots.Any(s => s.Chara != null && s.Chara.Pointer == aimed.Pointer)) continue;
                NativeSkill.Retarget(c, aimed, chosen ?? slots.Select(s => s.Chara).FirstOrDefault(x => x != null));
                ServerMode.Log($"Enemies: the running skill of enemy {c.Hdl.index}.{c.Hdl.version} was aimed at a character that is gone; it was given another");
                }
                catch (Exception e)
                {
                    if (faulted.Add(e.Message)) ServerMode.Log("Enemies: a target could not be replaced: " + e);
                }
        }
        static readonly HashSet<string> faulted = new();

        static bool Routine(EnemyController controller)
        {
            if (!Deciding) return true;
            Retarget(controller);
            if (!AnyEligible()) { Stand(controller); return false; }
            standing = false;
            Sight(true);
            return true;
        }
        static void Stand(EnemyController controller)
        {
            var ais = controller.Enemies;
            if (ais == null) return;
            foreach (var row in ais)
            {
                var c = row.Value?.GetCharaData();
                if (c?.Character == null || c.Character.IsSkillAction() || c.Character.IsReaction()) continue;
                c.Character.SetMove(CharaStateAction.Stand, c.Character.GetCharaWay());
            }
            if (!standing) { standing = true; ServerMode.Log("Enemies: no player to go for in this room; they stand"); }
        }

        internal static class EnemyAiPatches
        {
            [HarmonyPrefix, HarmonyPatch(typeof(EnemyController), nameof(EnemyController.UpdateEnemyThink))]
            static bool ThinkBefore(EnemyController __instance) => Routine(__instance);
            [HarmonyPrefix, HarmonyPatch(typeof(EnemyController), nameof(EnemyController.UpdateEnemyAct))]
            static bool ActBefore(EnemyController __instance) => Routine(__instance);
            // The controller acts, then thinks: sight goes on before the one and off after the other, and off at once if
            // either throws.
            [HarmonyFinalizer, HarmonyPatch(typeof(EnemyController), nameof(EnemyController.UpdateEnemyThink))]
            static void ThinkAfter() => Sight(false);
            [HarmonyFinalizer, HarmonyPatch(typeof(EnemyController), nameof(EnemyController.UpdateEnemyAct))]
            static void ActAfter(Exception __exception) { if (__exception != null) Sight(false); }

            // A boss's setter is code it shares with other classes, so its target is put right where it is used.
            [HarmonyPrefix, HarmonyPatch(typeof(BossAiCompornent), nameof(BossAiCompornent.UpdateAi))]
            static void BossThinking(BossAiCompornent __instance) => BossTarget(__instance);
            [HarmonyPrefix, HarmonyPatch(typeof(BossAiCompornent), nameof(BossAiCompornent.UpdateActAi))]
            static void BossActing(BossAiCompornent __instance) => BossTarget(__instance);
            static void BossTarget(BossAiCompornent boss)
            {
                if (Deciding && boss.charaData != null && Choose(boss.charaData.transform.position) is { } s) boss.target = s.Chara;
            }

            // The game gives every enemy this machine's own Noah at every think; here it gets the chosen player's character.
            [HarmonyPrefix, HarmonyPatch(typeof(AiCompornent), nameof(AiCompornent.SetTarget))]
            static void Targeting(AiCompornent __instance, ref BattleCharaData __0)
            {
                if (!Deciding || __instance.CharaData == null) return;
                if (Choose(__instance.CharaData.transform.position) is { } s) __0 = s.Chara;
            }

            // The game's own test is its camera. Here it is the screen of the player the enemy is after.
            [HarmonyPrefix, HarmonyPatch(typeof(AiCompornent), nameof(AiCompornent.IsInCamera))]
            static bool OnScreen(AiCompornent __instance, ref bool __result)
            {
                if (!Deciding) return true;
                __result = false;
                var target = __instance.Target;
                if (target == null || __instance.CharaData == null || !recordOf.TryGetValue(__instance.CharaData.Pointer, out var id)) return false;
                foreach (var s in slots)
                {
                    if (s.Chara == null || s.Chara.Pointer != target.Pointer) continue;
                    var v = screens[s.Number - 1];
                    __result = v.For == s.Attachment && Time.realtimeSinceStartup - v.At <= ViewFresh && v.Ids.Contains(id);
                }
                return false;
            }

            // The end of a skill is noted before the next can start in the same call, which would pass for its follow-up.
            [HarmonyPrefix, HarmonyPatch(typeof(AiCompornent), nameof(AiCompornent.UpdateActAi))]
            static void Acting(AiCompornent __instance)
            {
                var c = __instance.CharaData;
                if (!Deciding || c?.Character == null || !recordOf.TryGetValue(c.Pointer, out var id)) return;
                if (acts.TryGetValue(id, out var act) && act.Running && !c.Character.IsSkillAction()) { act.Running = false; act.Ended = Time.realtimeSinceStartup; }
            }

            // The new skill is seen at once; and an enemy that fled is noted before the controller removes it.
            [HarmonyPostfix, HarmonyPatch(typeof(AiCompornent), nameof(AiCompornent.UpdateActAi))]
            static void Acted(AiCompornent __instance)
            {
                var c = __instance.CharaData;
                if (!Deciding || c?.Character == null || !recordOf.TryGetValue(c.Pointer, out var id)) return;
                aiOf[c.Pointer] = __instance;
                Watch(id, c, Time.realtimeSinceStartup);
                if (__instance.IsEscape() && escaped.Add(id)) ServerMode.Log($"Enemies: {id} fled");
            }
        }

        // A hit that a player reported wakes the enemy, as the game's own hit would (it does not ask who the target is).
        static void Wake(GameManager gm, BattleCharaData c)
        {
            var ais = gm.GetEnemyCtrl()?.Enemies;
            if (ais == null) return;
            foreach (var row in ais)
                if (row.Value?.TryCast<AiCompornent>() is { } ai && ai.CharaData != null && ai.CharaData.Pointer == c.Pointer) ai.bAttackedByTarget = true;
        }

        // Whether the enemy of this record ended by its own last action (it blew itself up), so each game's copy must run it.
        static Act OwnEnd(IntKey128 id, float now) =>
            acts.TryGetValue(id, out var act) && act.Own && (act.Running || now - act.Ended < ActionKept) ? act : null;

        internal static void EnemyScreen(ulong from, byte[] packet, int size)
        {
            var s = Holder(from, packet);
            if (s == null || size < ViewHead || !s.Connected) return;
            if (packet[16] != s.Number) return;
            var v = screens[s.Number - 1];
            if (v.For != s.Attachment) { v.For = s.Attachment; v.Counter = 0; v.At = 0; v.Ids.Clear(); }
            uint counter = BitConverter.ToUInt32(packet, 12);
            int count = packet[21];
            if (count > ViewMost || size != ViewHead + 16 * count || v.Counter != 0 && unchecked((int)(counter - v.Counter)) <= 0) return;
            v.Counter = counter;
            if (BitConverter.ToUInt32(packet, 17) != enemyVisit) return;
            v.At = Time.realtimeSinceStartup;
            v.Ids.Clear();
            for (int i = 0; i < count; i++) v.Ids.Add(ServerEnemies.Read(packet, ViewHead + 16 * i));
        }

        // A new skill on this enemy, seen after the game's own update; also the end of the one before.
        static void Watch(IntKey128 id, BattleCharaData c, float now)
        {
            acts.TryGetValue(id, out var act);
            bool skill = c.Character.IsSkillAction();
            var run = skill ? c.BtlSkill.mRunSkillData : null;
            if (run?.SkillData == null)
            {
                if (act != null && act.Running) { act.Running = false; act.Ended = now; }
                return;
            }
            long handle = ((long)run.ActionHdl.index << 32) | (uint)run.ActionHdl.version;
            var skillId = run.SkillData.ID;
            if (act != null && act.Running && act.Handle == handle && act.Skill == skillId) return;
            if (act == null) acts[id] = act = new Act();
            act.Follows = act.Running;
            bool own = act.Follows && act.Own;
            if (aiOf.TryGetValue(c.Pointer, out var ai) && ai.mAiSkillInfos != null)
                foreach (var info in ai.mAiSkillInfos)
                    if (info.mBattleAiSkill is { } k && k.SkillType == BattleAiSkill.AiSkillType.Suicide && k.SkillId == skillId) own = true;
            act.Own = own;
            act.Number++; act.Skill = skillId; act.Handle = handle; act.Started = now; act.Running = true;
            act.Way = (byte)c.Character.GetCharaWay();
            act.Target = 0;
            if (run.Target != null) foreach (var s in slots) if (s.Chara != null && s.Chara.Pointer == run.Target.Pointer) act.Target = (byte)s.Number;
            act.Aim = run.bTargetPos;
            if (act.Aim)
            {
                var p = run.TargetPosParam;
                Vector3[] points = { p.TargetPos, p.TargetHeadPos, p.TargetCenterPos };
                for (int i = 0; i < 3; i++) { act.At[3 * i] = points[i].x; act.At[3 * i + 1] = points[i].y; act.At[3 * i + 2] = points[i].z; }
            }
        }

        // Twenty times a second, from EnemyState: what each living enemy is doing and where it is.
        static void Actions(GameManager gm, float now, EnemyGenerator.ConfigData data, Dictionary<long, BattleCharaData> active)
        {
            var alive = new List<(IntKey128 Id, BattleCharaData C)>();
            recordOf.Clear(); aiOf.Clear();
            if (gm.GetEnemyCtrl()?.Enemies is { } ais)
                foreach (var row in ais)
                    if (row.Value?.TryCast<AiCompornent>() is { } ai && ai.CharaData != null) aiOf[ai.CharaData.Pointer] = ai;
            foreach (var row in data.GenerateList)
            {
                var d = row.Value;
                if (d?.CharaHdl is not { } h || !h.IsValid() || !active.TryGetValue(ServerEnemies.Key(h), out var c) || c.Parameter == null || c.Character == null) continue;
                recordOf[c.Pointer] = row.Key;
                if (c.IsDeath() || c.Parameter.GetHp() <= 0) continue;
                alive.Add((row.Key, c));
                Watch(row.Key, c, now);
            }
            nextActions += .05f;   // kept in step, so that the rate holds whatever the frame times are
            if (nextActions < now) nextActions = now + .05f;
            var body = new List<byte[]>();
            var key = new byte[16];
            foreach (var (id, c) in alive)
            {
                var e = new List<byte>(96);
                ServerEnemies.Put(key, 0, id); e.AddRange(key);
                var p = c.transform.position;
                e.AddRange(BitConverter.GetBytes(p.x)); e.AddRange(BitConverter.GetBytes(p.y));
                e.Add((byte)c.Character.GetCharaWay()); e.Add((byte)c.Character.GetCmnState());
                acts.TryGetValue(id, out var act);
                bool say = act != null && (act.Running || now - act.Ended < ActionKept);
                bool mark = Mark(c);
                e.Add((byte)((say ? 1 : 0) | (mark ? 2 : 0) | (say && act.Follows ? 4 : 0) | (say && act.Own ? 8 : 0)));
                e.AddRange(BitConverter.GetBytes(act?.Number ?? 0));
                if (say)
                {
                    ServerEnemies.Put(key, 0, act.Skill); e.AddRange(key);
                    e.Add(act.Target); e.Add(act.Way);
                    e.AddRange(BitConverter.GetBytes(now - act.Started));
                    e.Add((byte)(act.Aim ? 1 : 0));
                    foreach (var v in act.At) e.AddRange(BitConverter.GetBytes(v));
                }
                body.Add(e.ToArray());
            }
            foreach (var s in slots)
            {
                if (!s.Connected || s.From == 0 || !InRoom(s, now)) continue;
                for (int i = 0; i < body.Count;)
                {
                    int length = 26, n = 0;
                    while (i + n < body.Count && length + body[i + n].Length <= ActionsPacket) length += body[i + n++].Length;
                    var b = new byte[length];
                    b[0] = 78; b[1] = 83; b[2] = 1; b[3] = 26;
                    BitConverter.GetBytes(s.Attachment).CopyTo(b, 4);
                    BitConverter.GetBytes(++actionsSent).CopyTo(b, 12);
                    BitConverter.GetBytes(enemyVisit).CopyTo(b, 16);
                    BitConverter.GetBytes(now).CopyTo(b, 20);
                    BitConverter.GetBytes((ushort)n).CopyTo(b, 24);
                    for (int at = 26; n > 0; n--, i++) { body[i].CopyTo(b, at); at += body[i].Length; }
                    ServerSteam.Send(s.From, b, false);
                }
            }
        }
        static bool Mark(BattleCharaData c) => aiOf.TryGetValue(c.Pointer, out var ai) && ai.mActionPlayer?.mExclamationEffect != null;
        static void ClearActions() { acts.Clear(); recordOf.Clear(); aiOf.Clear(); escaped.Clear(); stood.Clear(); foreach (var v in screens) v.Ids.Clear(); }
    }
}
