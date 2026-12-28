using System;
using System.Collections.Generic;
using System.Linq;
using Game;
using GR;
using HarmonyLib;
using UnityEngine;

namespace NoahCoop
{
    // v0.5.2-b step 05, a player's game in its own copy of the server's run: its enemies decide nothing. Both of the
    // controller's routines are held, from the room's first frame and whether or not anything was heard. What the server
    // says they do is carried out with the game's own calls: place (drawn 100 ms behind), facing, stand/walk/run, the
    // warning mark, and each new skill through the game's own BattleSkill.RunSkill, so that its hits, shots and sounds
    // are the game's. An action older than half a second is not started. A copy in its own flinch or freeze is left alone
    // (step 11) and then joins the server's place again. The message forms are in ServerEnemyAi.cs.
    internal static class EnemyPuppet
    {
        const float Delay = .1f, Silent = .25f, TooOld = .5f;
        struct Place { internal float Sent; internal Vector2 At; internal byte Way, Move; }
        sealed class Puppet
        {
            internal readonly List<Place> Places = new();
            internal float Heard, Age, AgeAt;
            internal ushort Number, Done, StartedNumber; internal bool Known, Has, Running, LocalPaused, Follows, Own, Aim, Mark, Marked, Held;
            internal IntKey128 Skill; internal byte Target; internal byte Way; internal readonly float[] At = new float[9];
        }
        static readonly Dictionary<IntKey128, Puppet> puppets = new();
        static uint visit, heard, sent;
        static float offset, nextView, fault;

        static void Say(string what) => Plugin.L.LogInfo("[enemies] " + what);
        internal static void Forget() { puppets.Clear(); visit = 0; }

        // This controller is this game's copy of the server's run. Never in solo play, the two-game mode or on the server.
        static bool Theirs(EnemyController controller)
        {
            if (ServerMode.Active || SteamLobby.PlayingOnline) return false;
            var gm = ProbeBehaviour.Manager;
            if (gm == null || gm.WasCollected) return false;
            var stage = gm.GetStageMng();
            return stage != null && gm.GetEnemyCtrl()?.Pointer == controller.Pointer && PlayerLink.InRunCopy(stage);
        }
        [HarmonyPrefix, HarmonyPatch(typeof(EnemyController), nameof(EnemyController.UpdateEnemyThink))]
        static bool Think(EnemyController __instance) => !Theirs(__instance);
        [HarmonyPrefix, HarmonyPatch(typeof(EnemyController), nameof(EnemyController.UpdateEnemyAct))]
        static bool Act(EnemyController __instance) => !Theirs(__instance);

        internal static void Receive(byte[] b, int size)
        {
            if (size < 26) return;
            uint counter = BitConverter.ToUInt32(b, 12);
            if (heard != 0 && unchecked((int)(counter - heard)) <= 0) return;
            heard = counter;
            uint seen = BitConverter.ToUInt32(b, 16);
            float time = BitConverter.ToSingle(b, 20), now = Time.realtimeSinceStartup;
            int count = BitConverter.ToUInt16(b, 24), at = 26;
            if (!float.IsFinite(time) || count > 64) return;
            if (seen != visit) { puppets.Clear(); visit = seen; offset = now - time; }
            offset = Math.Min(offset + .001f, now - time);
            for (int i = 0; i < count; i++)
            {
                if (at + 29 > size) return;
                var id = ServerEnemies.Read(b, at);
                var place = new Place { Sent = time, At = new Vector2(BitConverter.ToSingle(b, at + 16), BitConverter.ToSingle(b, at + 20)), Way = b[at + 24], Move = b[at + 25] };
                byte flags = b[at + 26];
                ushort number = BitConverter.ToUInt16(b, at + 27);
                at += 29;
                if (!float.IsFinite(place.At.x) || !float.IsFinite(place.At.y) || (flags & 1) != 0 && at + ServerSlots.ActionExtra > size) return;
                if (!puppets.TryGetValue(id, out var p)) puppets[id] = p = new Puppet();
                p.Heard = now; p.Mark = (flags & 2) != 0;
                if (p.Places.Count > 0 && time <= p.Places[^1].Sent) p.Places.Clear();
                p.Places.Add(place);
                while (p.Places.Count > 8) p.Places.RemoveAt(0);
                if (!p.Known) { p.Known = true; p.Done = (flags & 1) != 0 ? (ushort)(number - 1) : number; }
                if (p.Has && p.Number != p.Done && p.Number != number) Say($"left out {p.Skill} of {id}: the next action came before it could start");
                p.Number = number;
                p.Has = (flags & 1) != 0;
                p.Running = (flags & 16) != 0;
                if (!p.Has) continue;
                p.Follows = (flags & 4) != 0; p.Own = (flags & 8) != 0;
                p.Skill = ServerEnemies.Read(b, at); p.Target = b[at + 16]; p.Way = b[at + 17];
                p.Age = BitConverter.ToSingle(b, at + 18); p.AgeAt = now;
                p.Aim = b[at + 22] != 0;
                for (int k = 0; k < 9; k++) p.At[k] = BitConverter.ToSingle(b, at + 23 + 4 * k);
                at += ServerSlots.ActionExtra;
            }
        }

        // Every frame, after the game has moved everything.
        internal static void Render()
        {
            if (ServerMode.Active || puppets.Count == 0 && !PlayerLink.Active) return;
            try { Carry(); }
            catch (Exception e)
            {
                if (Time.realtimeSinceStartup < fault) return;
                fault = Time.realtimeSinceStartup + 3;
                Plugin.L.LogWarning("[enemies] " + e);
            }
        }
        static void Carry()
        {
            var gm = ProbeBehaviour.Manager;
            if (gm == null || gm.WasCollected || gm.GetEnemyCtrl() is not { } controller || !Theirs(controller) || controller.Enemies == null) return;
            float now = Time.realtimeSinceStartup;
            var data = gm.GetEnemyGenerator()?.mCurrentMapData?.ConfigData;
            if (data?.GenerateList == null) return;
            var records = new Dictionary<long, IntKey128>();
            foreach (var row in data.GenerateList)
                if (row.Value?.CharaHdl is { } h && h.IsValid()) records[ServerEnemies.Key(h)] = row.Key;
            var view = new List<IntKey128>();
            var gauges = EnemyHpGaugeManager.GetInstance();
            float battleDt = TimeManager.GetCurrent()?.UpdateTimeData?.GetDeltaTime(TimeCategory.Battle) ?? 0f;
            bool serverHold = PauseVote.Stands || HostDecision.Holds || LinkHold.Holding || LinkHold.Paused;
            bool localMenu = !serverHold && gm.mState.state == GameStateType.Menu && battleDt <= 0f;
            bool frozen = battleDt <= 0f || serverHold;
            foreach (var row in controller.Enemies)
            {
                var ai = row.Value?.TryCast<AiCompornent>();
                var c = row.Value?.GetCharaData();
                if (c?.Character == null || c.Parameter == null || c.IsDeath() || !records.TryGetValue(ServerEnemies.Key(c.Hdl), out var id)) continue;
                if (ai != null && ai.IsInCamera())
                {
                    view.Add(id);
                    gauges?.ShowHpGauge(c);
                }
                if (puppets.TryGetValue(id, out var p))
                {
                    if (localMenu) { p.LocalPaused = true; ClearStale(c, id, p, now); }
                    else if (!frozen) Drive(c, ai, id, p, now);
                }
            }
            if (now >= nextView && PlayerLink.Active && !RouteLink.Cut && visit != 0)
            {
                nextView = now + .1f;
                int n = Math.Min(view.Count, ServerSlots.ViewMost);
                var b = new byte[ServerSlots.ViewHead + 16 * n];
                RouteLink.Sign(b, 27);
                BitConverter.GetBytes(++sent).CopyTo(b, 12);
                b[16] = (byte)RouteLink.Slot;
                BitConverter.GetBytes(visit).CopyTo(b, 17);
                b[21] = (byte)n;
                for (int i = 0; i < n; i++) ServerEnemies.Put(b, ServerSlots.ViewHead + 16 * i, view[i]);
                RouteLink.Post(b, false);
            }
        }

        // Step 10 (S38): a personal menu freezes only this game's battle clock while the server keeps fighting.
        // Cancel any local enemy skill that has already ended or fallen > TooOld behind on the server before
        // snapping the enemy to its new server position, so an outdated attack never resumes and deals phantom damage.
        static void ClearStale(BattleCharaData c, IntKey128 id, Puppet p, float now)
        {
            var body = c.Character;
            if (body.IsSkillAction())
            {
                var run = c.BtlSkill.mRunSkillData;
                float localElapsed = run?.ElapsedTime ?? 0f;
                string skillName = run?.SkillData?.ID.ToString() ?? "-";
                bool movedOn = !p.Running || (p.StartedNumber != 0 && p.Number != p.StartedNumber);
                bool fellBehind = p.Has && p.Running && p.Number == p.StartedNumber && (p.Age + (now - p.AgeAt) - localElapsed) > TooOld;
                if (movedOn || fellBehind)
                {
                    NativeSkill.Cancel(c);
                    body.ExitAction();
                    body.ResetRequestAction();
                    body.SetMove(CharaStateAction.Stand, body.GetCharaWay());
                    p.StartedNumber = 0;
                    Say(FormattableString.Invariant($"ended stale {skillName} of {id} after personal menu ({(movedOn ? "server moved on" : "fell behind")})"));
                }
            }
            if (p.Has && p.Number != p.Done && (!p.Running || p.Age + (now - p.AgeAt) > TooOld))
            {
                p.Done = p.Number;
                Say(FormattableString.Invariant($"left out {p.Skill} of {id}: missed during personal menu"));
            }
        }

        static void Drive(BattleCharaData c, AiCompornent ai, IntKey128 id, Puppet p, float now)
        {
            var body = c.Character;
            var player = ai?.mActionPlayer;
            if (p.LocalPaused)
            {
                p.LocalPaused = false;
                ClearStale(c, id, p, now);
            }
            if (player != null && p.Mark != p.Marked)
            {
                p.Marked = p.Mark;
                if (p.Mark) player.CreateExclamationEffect(); else player.EndExclamationEffect();
            }
            if (body.IsReaction() || c.IsFreeze()) { p.Held = true; return; }
            // A knock of this game's can leave the copy stunned, and a stunned enemy starts nothing: it is left where it
            // lies until the game's own stun ends, and an attack the server starts meanwhile is not forced on it.
            if (c.StatusEffect?.IsStatusEffect(StatusEffectType.Stun) == true)
            {
                p.Held = true;
                if (p.Has && p.Number != p.Done && p.Age + (now - p.AgeAt) > TooOld) { p.Done = p.Number; Say($"left out {p.Skill} of {id}: this game's copy is stunned"); }
                return;
            }
            if (now - p.Heard > Silent)
            {
                if (!body.IsSkillAction()) body.SetMove(CharaStateAction.Stand, body.GetCharaWay());
                return;
            }
            if (p.Places.Count == 0) return;
            float t = now - offset - Delay;
            var ps = p.Places;
            while (ps.Count > 2 && ps[1].Sent <= t) ps.RemoveAt(0);
            Place a = ps[0], b = ps.Count > 1 ? ps[1] : a;
            var at = a.At;
            if (t >= b.Sent) { a = b; at = b.At; }
            else if (t > a.Sent && (b.At - a.At).sqrMagnitude < 16) at = Vector2.Lerp(a.At, b.At, (t - a.Sent) / (b.Sent - a.Sent));
            if (p.Held)
            {
                p.Held = false;
                Say(FormattableString.Invariant($"rejoined {id} after a reaction: {Vector2.Distance(c.transform.position, at):F2} units"));
            }
            body.SetPosition(at);
            var way = (ActionWay)a.Way;
            if (way is ActionWay.Left or ActionWay.Right) body.SetWay(way);
            if (!body.IsSkillAction()) body.SetMove((CharaStateAction)a.Move, way);

            if (!p.Has || p.Number == p.Done) return;
            float age = p.Age + (now - p.AgeAt);
            var run = body.IsSkillAction() ? c.BtlSkill.mRunSkillData?.SkillData : null;
            if (age > TooOld)
            {
                p.Done = p.Number;
                Say(FormattableString.Invariant($"left out {p.Skill} of {id}: {age:F2} s old{(run != null ? ", another still running" : "")}"));
                return;
            }
            if (p.Own) ServerEnemies.Owning(id);   // also when the copy gets there by a follow-up of its own
            // A follow-up the game chains itself is this game's copy's own to do.
            if (run != null && p.Follows) { p.Done = p.Number; return; }
            // The tail of the same skill, this copy running a little behind: the new one waits for it to end.
            if (run != null && run.ID == p.Skill) return;
            p.Done = p.Number;
            p.StartedNumber = p.Number;
            Start(c, id, p.Skill, p.Target, p.Way, p.Aim ? p.At : null, age);
        }

        // The game's own start of a skill on this copy, at this game's character for that player.
        internal static void Start(BattleCharaData c, IntKey128 id, IntKey128 skill, byte player, byte way, float[] aim, float age)
        {
            var target = player == RouteLink.Slot ? ProbeBehaviour.Manager.GetPlayerCtrl()?.Character : SecondPlayer.Active ? SecondPlayer.P2Chara : null;
            target ??= ProbeBehaviour.Manager.GetPlayerCtrl()?.Character;
            var w = (ActionWay)way;
            if (w is ActionWay.Left or ActionWay.Right) c.Character.SetWay(w);
            var param = new BattleSkill.RunSkillParam { SkillId = skill, Target = target };
            if (aim != null)
            {
                param.bTargetPos = true;
                param.TargetPosParam = new BattleSkill.RunSkillTargetPosParam
                {
                    TargetPos = new Vector3(aim[0], aim[1], aim[2]),
                    TargetHeadPos = new Vector3(aim[3], aim[4], aim[5]),
                    TargetCenterPos = new Vector3(aim[6], aim[7], aim[8]),
                };
            }
            bool ran = NativeSkill.Run(c, param);
            Say(FormattableString.Invariant($"{(ran ? "runs" : "could not run")} {skill} of {id} for player {player}, {age:F2} s after the server"));
        }
    }
}
