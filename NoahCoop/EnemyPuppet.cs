using System;
using System.Collections.Generic;
using System.Linq;
using Game;
using Game.Database;
using GR;
using HarmonyLib;
using UnityEngine;

namespace NoahCoop
{
    // v0.5.2-b step 05, a player's game in its own copy of the server's run: its enemies decide nothing. Both of the
    // controller's routines are held, from the room's first frame and whether or not anything was heard. What the server
    // says they do is carried out with the game's own calls: place (drawn 100 ms behind), facing, stand/walk/run, the
    // warning mark, and each new skill through the game's own BattleSkill.RunSkill, so that its hits, shots and sounds
    // are the game's. An action older than half a second is not started.
    // v0.5.2-b step 11 (D9): hit reactions, attack interruptions, knockback and stun are decided natively by the server
    // and sent reliably (packet 31) and in packet 26 (bit 32 stun, bit 64 reacting, bit 128 invulnerable); both clients
    // replay the exact server-chosen ReactionParam / GuardReactionParam and mirror stun and invulnerability natively.
    // The message forms are in ServerEnemyAi.cs and ServerHits.cs.
    internal static class EnemyPuppet
    {
        internal const int ReactionSize = 88;
        const float Delay = .1f, Silent = .25f, TooOld = .5f;
        struct Place { internal float Sent; internal Vector2 At; internal byte Way, Move; internal bool Reacting; }
        struct PendingReaction
        {
            internal float Received;
            internal byte Kind, Flags, Attacker, EnemyWay;
            internal IntKey128 ReactionId;
            internal Vector2 Way, PullPos;
            internal float ActionWeightPower, WeightPower, EnemyX, EnemyY;
        }
        sealed class Puppet
        {
            internal readonly List<Place> Places = new();
            internal readonly Queue<PendingReaction> Reactions = new();
            internal float Heard, Age, AgeAt, ReactEndedAt;
            internal ushort Number, Done, StartedNumber; internal bool Known, Has, Running, Stunned, ServerReacting, Invulnerable, InvulApplied, LocalPaused, Follows, Own, Aim, Mark, Marked, Held;
            internal IntKey128 Skill; internal byte Target; internal byte Way; internal readonly float[] At = new float[9];
        }
        static readonly Dictionary<IntKey128, Puppet> puppets = new();
        static readonly Dictionary<IntPtr, IntKey128> ptrToId = new();
        static uint visit, heard, reactHeard, sent;
        static float offset, nextView, fault;
        static IntKey128 cachedStunId;
        static bool stunLookedUp;

        static void Say(string what) => Plugin.L.LogInfo("[enemies] " + what);
        internal static void Forget() { puppets.Clear(); ptrToId.Clear(); visit = 0; }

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
            if (seen != visit) { puppets.Clear(); ptrToId.Clear(); visit = seen; offset = now - time; }
            offset = Math.Min(offset + .001f, now - time);
            for (int i = 0; i < count; i++)
            {
                if (at + 29 > size) return;
                var id = ServerEnemies.Read(b, at);
                var place = new Place { Sent = time, At = new Vector2(BitConverter.ToSingle(b, at + 16), BitConverter.ToSingle(b, at + 20)), Way = b[at + 24], Move = b[at + 25] };
                byte flags = b[at + 26];
                place.Reacting = (flags & 64) != 0;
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
                p.Stunned = (flags & 32) != 0;
                p.ServerReacting = (flags & 64) != 0;
                p.Invulnerable = (flags & 128) != 0;
                if (!p.Has) continue;
                p.Follows = (flags & 4) != 0; p.Own = (flags & 8) != 0;
                p.Skill = ServerEnemies.Read(b, at); p.Target = b[at + 16]; p.Way = b[at + 17];
                p.Age = BitConverter.ToSingle(b, at + 18); p.AgeAt = now;
                p.Aim = b[at + 22] != 0;
                for (int k = 0; k < 9; k++) p.At[k] = BitConverter.ToSingle(b, at + 23 + 4 * k);
                at += ServerSlots.ActionExtra;
            }
        }

        // v0.5.2-b step 11 (D9): server-chosen hit reaction or guard reaction (reliable packet 31).
        internal static void ReceiveReaction(byte[] b, int size)
        {
            if (size != ReactionSize) return;
            uint counter = BitConverter.ToUInt32(b, 12);
            if (reactHeard != 0 && unchecked((int)(counter - reactHeard)) <= 0) return;
            reactHeard = counter;
            uint seen = BitConverter.ToUInt32(b, 16);
            if (visit != 0 && seen != visit) return;
            if (visit == 0) visit = seen;
            var id = ServerEnemies.Read(b, 20);
            var r = new PendingReaction
            {
                Received = Time.realtimeSinceStartup,
                Kind = b[36],
                ReactionId = ServerEnemies.Read(b, 37),
                Way = new Vector2(BitConverter.ToSingle(b, 53), BitConverter.ToSingle(b, 57)),
                PullPos = new Vector2(BitConverter.ToSingle(b, 61), BitConverter.ToSingle(b, 65)),
                ActionWeightPower = BitConverter.ToSingle(b, 69),
                WeightPower = BitConverter.ToSingle(b, 73),
                EnemyX = BitConverter.ToSingle(b, 77),
                EnemyY = BitConverter.ToSingle(b, 81),
                Flags = b[85],
                Attacker = b[86],
                EnemyWay = b[87],
            };
            if (!float.IsFinite(r.EnemyX) || !float.IsFinite(r.EnemyY) || !float.IsFinite(r.Way.x) || !float.IsFinite(r.Way.y) ||
                !float.IsFinite(r.PullPos.x) || !float.IsFinite(r.PullPos.y) || !float.IsFinite(r.ActionWeightPower) || !float.IsFinite(r.WeightPower)) return;
            if (!puppets.TryGetValue(id, out var p)) puppets[id] = p = new Puppet();
            while (p.Reactions.Count >= 8) p.Reactions.Dequeue();
            p.Reactions.Enqueue(r);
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
            ptrToId.Clear();
            foreach (var row in controller.Enemies)
            {
                var ai = row.Value?.TryCast<AiCompornent>();
                var c = row.Value?.GetCharaData();
                if (c?.Character == null || c.Parameter == null || c.IsDeath() || !records.TryGetValue(ServerEnemies.Key(c.Hdl), out var id)) continue;
                ptrToId[c.Pointer] = id;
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
            while (p.Reactions.Count > 0 && now - p.Reactions.Peek().Received > TooOld)
            {
                var dropped = p.Reactions.Dequeue();
                Say(FormattableString.Invariant($"left out reaction {dropped.ReactionId} of {id}: missed during personal menu"));
            }
        }

        static IntKey128 StunId()
        {
            if (stunLookedUp) return cachedStunId;
            var rows = GameDataManager.GetCurrent()?.BattleStatusEffectData?.Rows;
            if (rows == null) return default;
            foreach (var r in rows)
                if (r != null && r.Type == StatusEffectType.Stun && r.StatusId.IsValid()) { cachedStunId = r.StatusId; break; }
            stunLookedUp = true;
            return cachedStunId;
        }

        static void SyncStun(BattleCharaData c, IntKey128 id, Puppet p)
        {
            var se = c.StatusEffect;
            if (se == null) return;
            bool localStun = se.IsStatusEffect(StatusEffectType.Stun);
            if (p.Stunned && !localStun)
            {
                var sid = StunId();
                if (sid.IsValid())
                {
                    var zero = new CharaStatus();
                    se.AddStatusEffect(sid, ref zero);
                }
            }
            else if (!p.Stunned && localStun)
            {
                var list = se.mStatusList;
                if (list != null)
                {
                    var remove = new List<IntKey128>();
                    foreach (var item in list)
                        if (item.Value?.Data != null && item.Value.Data.Type == StatusEffectType.Stun) remove.Add(item.Key);
                    foreach (var sid in remove) se.RemoveStatusEffect(sid);
                }
                else
                {
                    var sid = StunId();
                    if (sid.IsValid()) se.RemoveStatusEffect(sid);
                }
            }
        }

        static void SyncInvulnerable(BattleCharaData c, Puppet p)
        {
            if (p.Invulnerable == p.InvulApplied) return;
            p.InvulApplied = p.Invulnerable;
            c.SetNoHit(p.Invulnerable);
        }

        static void ApplyReaction(BattleCharaData c, IntKey128 id, Puppet p, PendingReaction r)
        {
            var body = c.Character;
            if (body == null) return;
            bool played = false;
            if (r.Kind == 1)
            {
                var rdata = r.ReactionId.IsValid() ? GameDataManager.GetCurrent()?.BtlReactionData?.Find(r.ReactionId) : null;
                if (rdata == null) { AppliedReaction(id, r.Kind, r.ReactionId, r.Attacker, false); return; }
                if (body.IsSkillAction() || (r.Flags & 128) != 0)
                {
                    NativeSkill.OnReaction(c);
                    p.StartedNumber = 0;
                }
                body.SetPosition(new Vector2(r.EnemyX, r.EnemyY));
                var eway = (ActionWay)r.EnemyWay;
                if (eway is ActionWay.Left or ActionWay.Right) body.SetWay(eway);
                var rp = new CharacterBehaviour.ReactionParam
                {
                    ReactionData = rdata,
                    Way = r.Way,
                    PullPos = r.PullPos,
                    ActionWeightPower = r.ActionWeightPower,
                    WeightPower = r.WeightPower,
                    bGuard = (r.Flags & 1) != 0,
                    bDisableAction = (r.Flags & 2) != 0,
                    bRotate = (r.Flags & 4) != 0,
                    bLoopReaction = (r.Flags & 8) != 0,
                    bNoHit = (r.Flags & 16) != 0,
                    bFreezeHit = (r.Flags & 32) != 0,
                    bBoss = (r.Flags & 64) != 0,
                    bDead = false,
                    bPlayerDeadBlow = false,
                    AttachChara = null,
                };
                played = body.OnReaction(ref rp);
                if (played)
                {
                    NativeSkill.OnReaction(c);
                    c.StatusEffect?.OnReaction();
                }
                p.Held = true;
            }
            else if (r.Kind == 2)
            {
                var grp = new CharacterBehaviour.GuardReactionParam
                {
                    bSlow = (r.Flags & 1) != 0,
                    bDisableSkillCancel = (r.Flags & 2) != 0,
                    bFall = (r.Flags & 4) != 0,
                    bKnockBack = (r.Flags & 8) != 0,
                    Target = null,
                };
                played = body.OnGuardReaction(ref grp);
                p.Held = true;
            }
            AppliedReaction(id, r.Kind, r.ReactionId, r.Attacker, played);
        }

        // For the test driver: every server-chosen reaction applied on a puppet.
        [System.Runtime.CompilerServices.MethodImpl(System.Runtime.CompilerServices.MethodImplOptions.NoInlining)]
        static void AppliedReaction(IntKey128 id, byte kind, IntKey128 reactionId, byte attacker, bool played) { }

        // Step 11 (D9): replay server-chosen reactions in the game's own frame slot — after
        // CharacterBehaviour.PreUpdateCharacter and before CharacterBehaviour.UpdateCharacter (ActionCtrl) —
        // so Blow reactions launch identically to native solo play instead of triggering a frame-1 landing.
        internal static void DrainReactions(BattleCharaData c)
        {
            if (ServerMode.Active || puppets.Count == 0 || c == null || c.IsDeath() || c.Character == null) return;
            var gm = ProbeBehaviour.Manager;
            if (gm == null || gm.WasCollected) return;
            float battleDt = TimeManager.GetCurrent()?.UpdateTimeData?.GetDeltaTime(TimeCategory.Battle) ?? 0f;
            bool serverHold = PauseVote.Stands || HostDecision.Holds || LinkHold.Holding || LinkHold.Paused;
            if (battleDt <= 0f || serverHold || gm.mState.state == GameStateType.Menu) return;
            if (!ptrToId.TryGetValue(c.Pointer, out var id))
            {
                var data = gm.GetEnemyGenerator()?.mCurrentMapData?.ConfigData;
                if (data?.GenerateList == null) return;
                long hdl = ServerEnemies.Key(c.Hdl);
                bool found = false;
                foreach (var row in data.GenerateList)
                    if (row.Value?.CharaHdl is { } h && h.IsValid() && ServerEnemies.Key(h) == hdl) { id = row.Key; ptrToId[c.Pointer] = id; found = true; break; }
                if (!found) return;
            }
            if (!puppets.TryGetValue(id, out var p) || p.Reactions.Count == 0) return;
            float now = Time.realtimeSinceStartup;
            while (p.Reactions.Count > 0)
            {
                var r = p.Reactions.Dequeue();
                if (now - r.Received > TooOld)
                {
                    Say(FormattableString.Invariant($"left out reaction {r.ReactionId} of {id}: {now - r.Received:F2} s old"));
                    continue;
                }
                ApplyReaction(c, id, p, r);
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
            SyncStun(c, id, p);
            SyncInvulnerable(c, p);
            if (p.Reactions.Count > 0 || body.IsReaction() || c.IsFreeze()) { p.Held = true; p.ReactEndedAt = 0f; return; }
            if (c.StatusEffect?.IsStatusEffect(StatusEffectType.Stun) == true)
            {
                p.Held = true; p.ReactEndedAt = 0f;
                if (p.Has && p.Number != p.Done && p.Age + (now - p.AgeAt) > TooOld) { p.Done = p.Number; Say($"left out {p.Skill} of {id}: this game's copy is stunned"); }
                return;
            }
            if (now - p.Heard > Silent)
            {
                if (p.InvulApplied) { p.InvulApplied = false; c.SetNoHit(false); }
                if (!body.IsSkillAction()) body.SetMove(CharaStateAction.Stand, body.GetCharaWay());
                return;
            }
            if (p.Places.Count == 0) return;
            float t = now - offset - Delay;
            var ps = p.Places;
            if (p.Held)
            {
                // Discard stale mid-reaction buffered samples (e.g., 100 ms-delayed airborne Blow frames) and wait
                // briefly for the server's post-reaction grounded sample so a landed copy never snaps back into mid-air.
                while (ps.Count > 1 && ps[0].Reacting) ps.RemoveAt(0);
                if (p.ServerReacting || ps[0].Reacting)
                {
                    if (p.ReactEndedAt == 0f) p.ReactEndedAt = now;
                    if (now - p.ReactEndedAt < .25f) return;
                }
            }
            while (ps.Count > 2 && ps[1].Sent <= t) ps.RemoveAt(0);
            Place a = ps[0], b = ps.Count > 1 ? ps[1] : a;
            var at = a.At;
            if (t >= b.Sent) { a = b; at = b.At; }
            else if (t > a.Sent && (b.At - a.At).sqrMagnitude < 16) at = Vector2.Lerp(a.At, b.At, (t - a.Sent) / (b.Sent - a.Sent));
            if (p.Held)
            {
                p.Held = false; p.ReactEndedAt = 0f;
                var cur = (Vector2)c.transform.position;
                Say(FormattableString.Invariant($"rejoined {id} after a reaction: {Vector2.Distance(cur, at):F2} units (dx={Mathf.Abs(cur.x - at.x):F2}, dy={Mathf.Abs(cur.y - at.y):F2})"));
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
