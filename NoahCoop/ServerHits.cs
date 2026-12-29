using System;
using System.Collections.Generic;
using System.Runtime.CompilerServices;
using System.Runtime.InteropServices;
using Game;
using Game.Core;
using Game.Database;
using GR;
using HarmonyLib;
using Il2CppInterop.Runtime;
using UnityEngine;

namespace NoahCoop
{
    // v0.5.2-b step 06: the server takes damage only as hits of attacks a player's game has told it of.
    // v0.5.2-b step 11 (D9): hit reactions and stun are decided natively by the server via CharacterBehaviour.OnReaction /
    // OnGuardReaction in PreUpdateCharacter and broadcast reliably to both players (packet 31), while clients suppress
    // unauthorized local enemy reactions/stuns.
    //   game -> server   N S 1 28 + attachment (8) + counter (4) + player number (1) + room visit (4) + attack number (4)
    //                    + actor (1: 1 Noah, 2 Lilliput) + Lilliput ID (16) + skill data ID (16) + skill's attack index (4)
    //                    + x, y (8) + facing (1) + room (92)
    //   game -> server   N S 1 25 + attachment (8) + counter (4) + player number (1) + room visit (4) + attack number (4)
    //                    + impact: the game's hit handle (8) + record ID (16) + damage (4) + element (1) + flags (1: 1 critical, 2 held)
    //                    + step 11 reaction/stun payload (59): reaction ID (16) + way x, y (8) + pullPos x, y (8)
    //                    + actionPower (1) + skillWeightType (1) + reactFlags (1: 1 noKB, 2 impGuard, 4 guardBreak, 8 backAtk,
    //                    16 forceReaction, 32 deadDelay, 64 combatHit) + actionWeightPower (4) + breakValue (4) + statusSetId (16)
    //   server -> game   N S 1 31 (EnemyPuppet.ReactionSize = 88): attachment (8) + counter (4) + room visit (4) + record ID (16)
    //                    + kind (1: 1 OnReaction, 2 OnGuardReaction) + reaction ID (16) + way x, y (8) + pullPos x, y (8)
    //                    + actionWeightPower (4) + weightPower (4) + enemy x, y (8) + flags (1) + attacker slot (1) + enemy way (1)
    // Both go reliably and in order, so an attack is there before its hits. A hit is resolved where it was seen: the
    // damage is what the game of the player who made it took off its own copy, after guard, invulnerability, critical and
    // defence. Attack number 0 is damage of this player's that no attack of its own carries: an accessory's own hit, or a
    // tick of a status effect. A tick has no impact number either (handle 0.0), so the "repeat" rule cannot catch it: only
    // the packet counter ("late") stops it being taken twice, which is enough on a reliable ordered channel.
    // Flag 2: the sender's game held its copy alive through the hit (the game's own survive-with-1-HP), so the server does too.
    // Traps, falls and enemies' own damage are never told: the server's own world has them.
    // There is no age limit: a lingering attack's hit counts once whenever its enemy still lives.
    internal static partial class ServerEnemies
    {
        internal const int AttackSize = 71 + RoomAddress.Size, HitSize = 114;

        struct Impact
        {
            internal bool Ours;
            internal uint Attack;
            internal int Index, Version, Value;
            internal byte Element, Flags;
            // Step 11: native hit-reaction & stun metadata captured before suppressing local reaction on client copies.
            internal IntKey128 ReactionId, StatusSetId;
            internal Vector2 Way, PullPos;
            internal byte ActionPower, SkillWeightType, ReactFlags;
            internal float ActionWeightPower, BreakValue;
        }
        sealed class Batch { internal BattleCharaData Who; internal IntKey128 Id; internal int Hp; internal readonly List<Impact> Hits = new(); internal readonly List<int> Taken = new(); }
        static Batch batch;   // the hits one copy is taking right now
        static readonly Dictionary<long, uint> attacks = new();   // the game's skill handle -> attack number, told in this room visit
        static uint attacksVisit, attackNumber;

        static bool IsStunOrFreeze(StatusEffectSetData set)
        {
            if (set == null || !set.StatusEffectId.IsValid()) return false;
            var row = GameDataManager.GetCurrent()?.BattleStatusEffectData?.Find(set.StatusEffectId);
            return row != null && row.Type is StatusEffectType.Stun or StatusEffectType.Freeze;
        }

        // HitInfo.HitData is a large Il2Cpp ValueType; List<HitData>.set_Item crashes in Il2CppInterop.
        // Mutate ReactionData / bDisableKnockBack / BreakValue / StatusEffectSetData in place inside
        // List<HitData>._items after verifying both Value and ReactionData match the read element.
        static int hitElemSize, hitValueOff, hitReactOff, hitNoKbOff, hitBreakOff, hitStatusOff;
        static bool hitLayoutReady;
        static void EnsureHitLayout()
        {
            if (hitLayoutReady) return;
            var cls = Il2CppClassPointerStore<BattleCharaData.HitInfo.HitData>.NativeClassPtr;
            int header = 2 * IntPtr.Size;
            int Off(string name)
            {
                var f = IL2CPP.il2cpp_class_get_field_from_name(cls, name);
                if (f == IntPtr.Zero) throw new InvalidOperationException($"HitInfo.HitData.{name} not found");
                return (int)IL2CPP.il2cpp_field_get_offset(f) - header;
            }
            hitElemSize = IL2CPP.il2cpp_class_array_element_size(cls);
            hitValueOff = Off("Value");
            hitReactOff = Off("ReactionData");
            hitNoKbOff = Off("bDisableKnockBack");
            hitBreakOff = Off("BreakValue");
            hitStatusOff = Off("StatusEffectSetData");
            hitLayoutReady = true;
        }

        static void SuppressLocalReaction(Il2CppSystem.Collections.Generic.List<BattleCharaData.HitInfo.HitData> hits, int index, BattleCharaData.HitInfo.HitData hit, bool stripStatus)
        {
            EnsureHitLayout();
            var items = hits._items;
            if (items == null || index < 0 || index >= items.Length) return;
            IntPtr arrPtr = items.Pointer;
            IntPtr elem = arrPtr + (4 * IntPtr.Size) + (index * hitElemSize);
            IntPtr wantReact = hit.ReactionData != null ? hit.ReactionData.Pointer : IntPtr.Zero;
            int wantValue = BitConverter.SingleToInt32Bits(hit.Value);
            if (Marshal.ReadIntPtr(elem + hitReactOff) != wantReact || Marshal.ReadInt32(elem + hitValueOff) != wantValue)
            {
                Once($"HitInfo.HitData in-place layout mismatch (stride={hitElemSize}, reactOff={hitReactOff}, valueOff={hitValueOff})");
                return;
            }
            if (wantReact != IntPtr.Zero) IL2CPP.il2cpp_gc_wbarrier_set_field(arrPtr, elem + hitReactOff, IntPtr.Zero);
            Marshal.WriteByte(elem + hitNoKbOff, 1);
            Marshal.WriteInt32(elem + hitBreakOff, 0);
            if (stripStatus && hit.StatusEffectSetData != null)
                IL2CPP.il2cpp_gc_wbarrier_set_field(arrPtr, elem + hitStatusOff, IntPtr.Zero);
        }

        static long Key(Handle<SkillTag> h) => h is null ? 0 : ((long)h.index << 32) | (uint)h.version;

        // Every frame: each new skill of this player's Noah and Lilliputs is told, with where it began.
        static void Attacks(GameManager gm)
        {
            if (visit == 0 || copies.Count == 0) return;
            if (gm.GetPlayerCtrl()?.Character is { } noah) Watch(noah, default);
            if (gm.mAllyCharaMng?.charaList is { } list)
                foreach (var e in list) if (e?.Chara != null) Watch(e.Chara, e.GetSmnId());
        }

        static void Watch(BattleCharaData c, IntKey128 smn)
        {
            var run = c.BtlSkill?.mRunSkillData;
            if (run?.SkillData != null && Key(run.SkillHdl) is var key && key != 0) Attack(key, c, smn);
        }

        // The number of the attack with this skill handle. One not told yet is told first.
        static uint Attack(long key, BattleCharaData actor, IntKey128 smn)
        {
            if (attacksVisit != visit) { attacksVisit = visit; attacks.Clear(); }
            if (attacks.TryGetValue(key, out uint number)) return number;
            number = (uint)RouteLink.Slot << 28 | (++attackNumber & 0x0fffffff);
            var run = actor?.BtlSkill?.mRunSkillData;
            bool current = run?.SkillData != null && Key(run.SkillHdl) == key;
            var at = actor != null ? actor.transform.position : new Vector3(float.NaN, float.NaN);   // a zone has no actor, so no place
            var b = new byte[AttackSize];
            RouteLink.Sign(b, 28);
            b[16] = (byte)RouteLink.Slot;
            BitConverter.GetBytes(visit).CopyTo(b, 17);
            BitConverter.GetBytes(number).CopyTo(b, 21);
            b[25] = (byte)(smn.IsValid() ? 2 : 1);
            Put(b, 26, smn);
            if (current) { Put(b, 42, run.SkillData.ID); BitConverter.GetBytes(run.SkillAtkIdx).CopyTo(b, 58); }
            BitConverter.GetBytes(at.x).CopyTo(b, 62);
            BitConverter.GetBytes(at.y).CopyTo(b, 66);
            b[70] = (byte)(actor?.Character?.GetCharaWay() ?? default);
            mine.Write(b.AsSpan(71));
            Send(b);
            attacks[key] = number;
            return number;
        }

        static uint Send(byte[] b)
        {
            BitConverter.GetBytes(++sent).CopyTo(b, 12);
            Post(b);
            return sent;
        }
        // Its own method so the test driver can record, repeat and forge what is sent.
        [MethodImpl(MethodImplOptions.NoInlining)]
        static void Post(byte[] b) => RouteLink.Post(b, true);

        static bool Foe(BattleCharaData.CharaType t) => t is BattleCharaData.CharaType.Enemy or BattleCharaData.CharaType.Boss;

        // After the partner's mirrored hits have been taken out of the list (RemoteSummons).
        [HarmonyPrefix, HarmonyPriority(Priority.Low), HarmonyPatch(typeof(BattleCharaData), nameof(BattleCharaData.UpdateHit))]
        static void Hitting(BattleCharaData __instance, out Batch __state)
        {
            __state = batch;   // one UpdateHit can run inside another (a death that hits a neighbour at once)
            batch = null;
            if (copies.Count == 0 || visit == 0 || __instance == null || !PlayerLink.Active || RouteLink.Cut) return;
            try
            {
                var hits = __instance.mHitInfo?.Data;
                if (hits == null || hits.Count == 0) return;
                long hdl = Key(__instance.Hdl);
                foreach (var kv in copies)
                {
                    var copy = kv.Value;
                    // A copy that left or was replaced is not this one: the game may give a later enemy its handle and its
                    // object. Nor is one that died here, when the character being hit is alive.
                    if (copy.Ended || copy.Replaced || copy.LeftAt != 0 || copy.Hdl != hdl || copy.Chara.Pointer != __instance.Pointer) continue;
                    if (copy.Died && !__instance.IsDeath() && __instance.Parameter.GetHp() > 0) continue;
                    var made = new Batch { Who = __instance, Id = kv.Key, Hp = __instance.Parameter.GetHp() };
                    int estHp = made.Hp;
                    var me = Manager?.GetPlayerCtrl()?.Character;
                    bool playerForce = me?.Parameter?.GetPassive()?.IsExist(BattlePassiveType.ForceReaction) == true;
                    for (int i = 0; i < hits.Count; i++)
                    {
                        var hit = hits[i];
                        if (hit == null || hit.bHealEffect || hit.DamageType == Game.Database.SkillDamageType.Heal) continue;   // takes no HP
                        var from = hit.AttackChara;
                        bool ours = !hit.bStageGimmick && !CompanionBag.Owns(from) && !(from != null && Foe(from.BuildCharaType)) &&
                            !Foe(hit.AttackCharaType) && hit.AttackCharaType is not (BattleCharaData.CharaType.Gimmick or BattleCharaData.CharaType.GimmickNoInterval);
                        // Ticks carry nothing of who set the status off. A copy that only a trap or an enemy gave one has
                        // none of this player's to tell.
                        if (hit.StatusEffectSetData is { } set && set.StatusEffectId.IsValid()) copy.Status |= (byte)(ours ? 1 : 2);
                        if (hit.AttackCharaType == BattleCharaData.CharaType.StatusEffect && copy.Status == 2) ours = false;
                        var impact = new Impact { Ours = ours, Value = (int)hit.Value };
                        if (ours)
                        {
                            long key = Key(hit.SkillHdl);
                            if (key != 0) impact.Attack = Attack(key, from, hit.SmnId);
                            if (hit.HitHdl is { } h) { impact.Index = h.index; impact.Version = h.version; }
                            impact.Element = (byte)hit.AtkElement;
                            impact.Flags = (byte)(hit.bCritical ? 1 : 0);
                            bool isDot = hit.AttackCharaType == BattleCharaData.CharaType.StatusEffect;
                            if (!isDot)
                            {
                                impact.ReactionId = hit.ReactionData != null ? hit.ReactionData.ID : default;
                                impact.Way = hit.Way;
                                impact.PullPos = hit.PullPos;
                                impact.ActionPower = (byte)hit.ActionPower;
                                impact.SkillWeightType = (byte)hit.SkillWeightType;
                                impact.ActionWeightPower = hit.ActionWeightPower;
                                impact.BreakValue = hit.BreakValue;
                                bool force = hit.bBackAttack && (playerForce || from?.Parameter?.GetPassive()?.IsExist(BattlePassiveType.ForceReaction) == true);
                                impact.ReactFlags = (byte)(
                                    (hit.bDisableKnockBack ? 1 : 0) |
                                    (hit.bImpossibleGuard ? 2 : 0) |
                                    (hit.bGuardBreak ? 4 : 0) |
                                    (hit.bBackAttack ? 8 : 0) |
                                    (force ? 16 : 0) |
                                    (hit.bDeadDelay ? 32 : 0) |
                                    64);
                                if (IsStunOrFreeze(hit.StatusEffectSetData)) impact.StatusSetId = hit.StatusEffectSetData.ID;
                                // Step 11 (D9): HitData is a large ValueType in mHitInfo.Data; mutate in place inside
                                // hits._items so the client never plays an unauthorized local reaction or stun on a
                                // surviving enemy. Leave local killing blows untouched so native UpdateHit runs OnDead cleanly;
                                // Little Noah truncates hit.Value to int in UpdateHit, so compare against (int)hit.Value.
                                if (estHp > (int)hit.Value)
                                    SuppressLocalReaction(hits, i, hit, impact.StatusSetId.IsValid());
                            }
                        }
                        estHp -= Mathf.Max(1, (int)hit.Value);
                        made.Hits.Add(impact);
                    }
                    batch = made;
                    return;
                }
            }
            catch (Exception e) { Fault(e); }
        }

        // What the game itself takes off, one call for each hit that takes HP: the only amounts that are told.
        [HarmonyPrefix, HarmonyPatch(typeof(BattleCharaParameter), nameof(BattleCharaParameter.DamageHp))]
        static void Taking(BattleCharaParameter __instance, int __0)
        {
            if (batch != null && batch.Who.Parameter?.Pointer == __instance.Pointer) batch.Taken.Add(__0);
        }

        [HarmonyFinalizer, HarmonyPatch(typeof(BattleCharaData), nameof(BattleCharaData.UpdateHit))]
        static void Hitted(BattleCharaData __instance, Batch __state)
        {
            var done = batch;
            batch = __state;
            if (done == null || __instance == null || done.Who.Pointer != __instance.Pointer) return;
            try
            {
                var (hits, taken) = (done.Hits, done.Taken);
                int ours = 0; foreach (var h in hits) if (h.Ours) ours++;
                if (ours == 0 || taken.Count == 0) return;
                // One call a hit, in order. If the game called otherwise, which hit took what is not certain: a call goes to
                // the hit whose own value it is (or one less, by rounding), then in order; none is made up.
                var call = new int[hits.Count];
                Array.Fill(call, -1);
                var used = new bool[taken.Count];
                if (taken.Count == hits.Count) for (int i = 0; i < call.Length; i++) call[i] = i;
                else
                {
                    Once($"{done.Id}: {hits.Count} hits and {taken.Count} damage calls; told by value and order (room={Room})");
                    for (int i = 0; i < call.Length; i++)
                        for (int k = 0; k < taken.Count; k++)
                            if (!used[k] && (taken[k] == hits[i].Value || taken[k] == hits[i].Value - 1)) { call[i] = k; used[k] = true; break; }
                    for (int i = 0, k = 0; i < call.Length; i++)
                    {
                        if (call[i] >= 0) continue;
                        while (k < taken.Count && used[k]) k++;
                        if (k < taken.Count) { call[i] = k; used[k] = true; }
                    }
                }
                int sum = 0; foreach (int n in taken) sum += n;
                bool held = sum >= done.Hp && (__instance.Parameter?.GetHp() ?? 0) > 0;   // a kill may have taken the parameter
                for (int i = 0, n = 0; i < hits.Count; i++)
                {
                    if (!hits[i].Ours) continue;
                    n++;
                    int amount = call[i] < 0 ? 0 : taken[call[i]];
                    if (n == ours && ours == hits.Count) for (int k = hits.Count; k < taken.Count; k++) if (!used[k]) amount += taken[k];
                    var hit = hits[i];
                    if (held) hit.Flags |= 2;
                    if (amount >= 1) Report(done.Id, hit, amount);
                }
            }
            catch (Exception e) { Fault(e); }
        }

        [HarmonyPostfix, HarmonyPatch(typeof(BattleCharaData), nameof(BattleCharaData.PreUpdateCharacter))]
        static void AfterPreUpdate(BattleCharaData __instance)
        {
            if (__instance == null) return;
            try
            {
                // Step 11 (D9): if an extra Update runs before the first FixedUpdate lifts a Blow reaction off the
                // ground (60 FPS frame jitter or high-refresh displays), CharacterBehaviour.PreUpdateCharacter sets
                // mRequestGround when !mGroundChara && !mPhysicsAir. Clear that pre-launch false landing.
                var body = __instance.Character;
                if (body != null && body.mRequestGround && body.IsReaction() &&
                    body.PlayActInfo.Type == CharacterBehaviour.PlayActionInfo.ReactType.Blow &&
                    !body.mPhysicsAir && body.mGroundPhysics && body.PlayActInfo.ActTime < 0.04f)
                    body.mRequestGround = false;
                if (ServerMode.Active) ServerSlots.DrainReactions(__instance);
                else EnemyPuppet.DrainReactions(__instance);
            }
            catch (Exception e) { Fault(e); }
        }

        static void Report(IntKey128 id, Impact hit, int damage)
        {
            var b = new byte[HitSize];
            RouteLink.Sign(b, 25);
            b[16] = (byte)RouteLink.Slot;
            BitConverter.GetBytes(visit).CopyTo(b, 17);
            BitConverter.GetBytes(hit.Attack).CopyTo(b, 21);
            BitConverter.GetBytes(hit.Index).CopyTo(b, 25);
            BitConverter.GetBytes(hit.Version).CopyTo(b, 29);
            Put(b, 33, id);
            BitConverter.GetBytes(damage).CopyTo(b, 49);
            b[53] = hit.Element;
            b[54] = hit.Flags;
            // Step 11: native reaction & stun payload (59 bytes at 55..113)
            Put(b, 55, hit.ReactionId);
            BitConverter.GetBytes(float.IsFinite(hit.Way.x) ? hit.Way.x : 0f).CopyTo(b, 71);
            BitConverter.GetBytes(float.IsFinite(hit.Way.y) ? hit.Way.y : 0f).CopyTo(b, 75);
            BitConverter.GetBytes(float.IsFinite(hit.PullPos.x) ? hit.PullPos.x : 0f).CopyTo(b, 79);
            BitConverter.GetBytes(float.IsFinite(hit.PullPos.y) ? hit.PullPos.y : 0f).CopyTo(b, 83);
            b[87] = hit.ActionPower;
            b[88] = hit.SkillWeightType;
            b[89] = hit.ReactFlags;
            BitConverter.GetBytes(float.IsFinite(hit.ActionWeightPower) ? hit.ActionWeightPower : 0f).CopyTo(b, 90);
            BitConverter.GetBytes(float.IsFinite(hit.BreakValue) ? hit.BreakValue : 0f).CopyTo(b, 94);
            Put(b, 98, hit.StatusSetId);
            pending.Add((Send(b), id, damage, Time.realtimeSinceStartup));
        }
    }

    internal static partial class ServerSlots
    {
        sealed class Announced { internal float At, X, Y; }

        // One line for each reason and player is enough in the log; every refusal is counted.
        static void RefuseHit(Slot s, string about, string why)
        {
            var m = Of(s);
            string k = "damage " + why;
            m.Refused.TryGetValue(k, out int n);
            m.Refused[k] = n + 1;
            if (n < 5) ServerMode.Log($"Enemies: refused {about} from {Name(s)}: {why}");
        }

        // What an attack and a hit have to be before anything of theirs counts: the sender's own, newer than the last,
        // and of this visit of this room. Only a hit also needs the player in the room: telling of an attack does nothing,
        // and one refused would make every hit of it unknown. Null when it is not.
        static Reports Accept(Slot s, byte[] packet, float now, bool hit, out string why)
        {
            why = null;
            if (packet[16] != s.Number) { why = packet[16] is 1 or 2 ? $"for P{packet[16]}'s character" : "for no player's character"; return null; }
            var r = ReportsOf(s, s.Attachment);
            uint counter = BitConverter.ToUInt32(packet, 12);
            if (r.Last != 0 && unchecked((int)(counter - r.Last)) <= 0) { why = "late"; return null; }
            r.Last = counter;   // dealt with, taken or refused: the player's game stops counting it as on its way
            var data = haveRoom ? Manager?.GetEnemyGenerator()?.mCurrentMapData?.ConfigData : null;
            if (data == null) why = "not in a run room";
            else if (hit && !InRoom(s, now)) why = "player not in room";
            // The visit goes up only when the enemies are next looked at: until then the room may already be another one.
            else if (BitConverter.ToUInt32(packet, 17) != enemyVisit || data.Pointer != enemyConfig || !room.SameRoom(enemyRoom)) why = "from another room";
            if (why != null) return null;
            if (r.Visit != enemyVisit) { r.Visit = enemyVisit; r.Attacks.Clear(); r.Applied.Clear(); }
            return r;
        }

        internal static void EnemyAttack(ulong from, byte[] packet)
        {
            var s = Holder(from, packet);
            uint number = BitConverter.ToUInt32(packet, 21);
            if (s == null)
            {
                string off = NotTakingPart(from, packet, out int who);
                RefuseOutOfPlay(who, "damage", "Enemies", $"attack {number}", off);
                Judged(who, packet, off, default, default);
                return;
            }
            float now = Time.realtimeSinceStartup;
            var r = Accept(s, packet, now, false, out string why);
            if (r != null && !RoomAddress.Read(packet.AsSpan(71)).SameRoom(room)) why = "from another room";
            if (why != null) RefuseHit(s, $"attack {number}", why);
            else r.Attacks[number] = new Announced { At = now, X = BitConverter.ToSingle(packet, 62), Y = BitConverter.ToSingle(packet, 66) };
            Judged(s.Number, packet, why, default, default);
        }

        internal static void EnemyDamage(ulong from, byte[] packet)
        {
            var s = Holder(from, packet);
            uint number = BitConverter.ToUInt32(packet, 21);
            var id = ServerEnemies.Read(packet, 33);
            if (s == null)
            {
                string off = NotTakingPart(from, packet, out int who);
                RefuseOutOfPlay(who, "damage", "Enemies", $"damage to {id} by attack {number}", off);
                Judged(who, packet, off, default, default);
                return;
            }
            float now = Time.realtimeSinceStartup;
            void Refuse(string why)
            {
                RefuseHit(s, $"damage to {id} by attack {number}", why);
                Judged(s.Number, packet, why, default, default);
            }
            var r = Accept(s, packet, now, true, out string reason);
            if (r != null) r.Hit = r.Last;
            if (r == null) { Refuse(reason); return; }
            if (ServerMode.CombatHeld) { Refuse("world is paused"); return; }
            Announced attack = null;
            if (number != 0 && !r.Attacks.TryGetValue(number, out attack)) { Refuse("unknown attack"); return; }
            var gm = Manager;
            var list = gm.GetEnemyGenerator()?.mCurrentMapData?.ConfigData?.GenerateList;
            if (list == null || !list.ContainsKey(id)) { Refuse("unknown enemy"); return; }
            // The game's hit handle is what it counts an impact by (HitManager): once for each enemy it reaches.
            var impact = (number, BitConverter.ToInt32(packet, 25), BitConverter.ToInt32(packet, 29), id);
            bool named = impact.Item2 != 0 || impact.Item3 != 0;
            if (named && r.Applied.Contains(impact)) { Refuse("repeat"); return; }
            var d = list[id];
            var c = ActorOf(gm, d);
            if (c == null || c.Parameter == null || c.IsDeath() || c.Parameter.GetHp() <= 0 || enemies.TryGetValue(id, out var t) && t.Died) { Refuse("enemy not alive"); return; }
            int damage = BitConverter.ToInt32(packet, 49), most = GameDefinition.DamageMax > 0 ? GameDefinition.DamageMax : 100000;
            if (damage < 1 || damage > most) { Refuse("no real damage"); return; }
            int before = c.Parameter.GetHp(), hp = Math.Max((packet[54] & 2) != 0 ? 1 : 0, before - damage);
            var seen = new Verdict { Before = before, After = hp, Age = attack == null ? -1 : now - attack.At, Guard = c.BtlSkill.IsGuard(), Invulnerable = c.BtlSkill.IsInvulnerable() || c.IsNoHit() };
            var at = (Vector2)c.transform.position;
            seen.FromPlayer = s.Chara == null ? -1 : Vector2.Distance(at, s.Chara.transform.position);
            seen.FromAttack = attack == null ? -1 : Vector2.Distance(at, new Vector2(attack.X, attack.Y));

            // Step 11 (D9): check native invulnerability on the server first; resolve guard, armor/super-armor,
            // light-attack no-reaction, Treacherous Gloves back attacks, knockback, attack interruption and stun
            // directly via the game's own CharacterBehaviour.OnReaction / OnGuardReaction / NativeSkill.Cancel /
            // BattleStatusEffect.AccumulateStatusEffect, and broadcast reliably to both players (packet 31).
            byte reactFlags = packet[89];
            bool combatHit = (reactFlags & 64) != 0;
            if (combatHit && EnemyInvulnerable(c)) { Refuse("enemy is invulnerable"); return; }

            c.Parameter.SetHp(hp);
            if (combatHit && hp > 0 && c.Character != null)
            {
                if (!pendingReactions.TryGetValue(c.Pointer, out var q)) pendingReactions[c.Pointer] = q = new Queue<QueuedReaction>();
                while (q.Count >= 8) q.Dequeue();
                q.Enqueue(new QueuedReaction
                {
                    Visit = enemyVisit,
                    Player = s.Number,
                    Id = id,
                    ReactionId = ServerEnemies.Read(packet, 55),
                    StatusSetId = ServerEnemies.Read(packet, 98),
                    Way = new Vector2(BitConverter.ToSingle(packet, 71), BitConverter.ToSingle(packet, 75)),
                    Pull = new Vector2(BitConverter.ToSingle(packet, 79), BitConverter.ToSingle(packet, 83)),
                    ActionPower = packet[87],
                    SkillWeight = packet[88],
                    ReactFlags = reactFlags,
                    ActionWeight = BitConverter.ToSingle(packet, 90),
                    BreakValue = BitConverter.ToSingle(packet, 94),
                });
            }

            if (named) r.Applied.Add(impact);
            nextEnemies = 0;
            Wake(gm, c);
            Pull(c, s, before - hp);   // D9: what was really taken off counts, a status tick's too
            Judged(s.Number, packet, null, seen, c);
            if (hp > 0) return;
            pendingReactions.Remove(c.Pointer);
            if (!enemies.TryGetValue(id, out t)) enemies[id] = t = new Tracked { Seen = true, Since = now };
            t.Reported = true;
            var wave = d.Data.WaveGroupId;
            ServerMode.Log($"Enemies: {Name(s)}'s report killed {id} chara={d.Data.CharaId} wave={wave} room={room.Stage}/{room.Map}/{room.Key} damage={damage} hp={before}");
            d.bDead = true;
            c.OnDead(null);   // no killer is named (see ServerEnemies)
            if (!c.IsDeath()) c.bDeath = true;
            c.DeadEffect();   // once: spawns 1 set of drops, increments defeat count
            gm.DeadChara(c.Hdl);   // remove at once so BattleCharaData.UpdateCharacter never runs DeadEffect a second time
            if (!enemies.TryGetValue(id, out t)) enemies[id] = t = new Tracked { Seen = true, Since = now };
            t.Died = true;
        }

        struct QueuedReaction
        {
            internal uint Visit;
            internal int Player;
            internal IntKey128 Id, ReactionId, StatusSetId;
            internal Vector2 Way, Pull;
            internal byte ActionPower, SkillWeight, ReactFlags;
            internal float ActionWeight, BreakValue;
        }
        static readonly Dictionary<IntPtr, Queue<QueuedReaction>> pendingReactions = new();

        // Step 11 (D9): run CharacterBehaviour.OnReaction in the game's own frame slot — after
        // CharacterBehaviour.PreUpdateCharacter and before CharacterBehaviour.UpdateCharacter (ActionCtrl) —
        // so Blow reactions (which clear mGroundChara) are never mistaken for a landing on frame 1.
        internal static void DrainReactions(BattleCharaData c)
        {
            if (pendingReactions.Count == 0 || ServerMode.CombatHeld) return;
            if (!pendingReactions.TryGetValue(c.Pointer, out var q) || q.Count == 0) return;
            if (c.IsDeath() || c.Parameter == null || c.Parameter.GetHp() <= 0 || c.Character is not { } body)
            {
                pendingReactions.Remove(c.Pointer);
                return;
            }
            float now = Time.realtimeSinceStartup;
            bool changed = false;
            IntKey128 lastId = default;
            while (q.Count > 0)
            {
                var qr = q.Dequeue();
                if (qr.Visit != enemyVisit) continue;
                lastId = qr.Id;
                bool disableKb = (qr.ReactFlags & 1) != 0;
                bool impossibleGuard = (qr.ReactFlags & 2) != 0;
                bool guardBreak = (qr.ReactFlags & 4) != 0;
                bool forceReaction = (qr.ReactFlags & 16) != 0;

                bool skillBefore = body.IsSkillAction();
                var posBefore = (Vector2)c.transform.position;
                byte wayBefore = (byte)body.GetCharaWay();
                bool guarded = (c.IsGuard() || c.BtlSkill.IsGuard()) && !impossibleGuard;
                if (guarded && !guardBreak)
                {
                    var grp = new CharacterBehaviour.GuardReactionParam { bSlow = false, bDisableSkillCancel = true, bFall = false, bKnockBack = !disableKb, Target = null };
                    bool played = body.OnGuardReaction(ref grp);
                    if (played)
                    {
                        byte gflags = (byte)(2 | (disableKb ? 0 : 8));
                        SendReaction(now, qr.Id, 2, default, qr.Way, qr.Pull, qr.ActionWeight, c.Parameter.GetWeightPower(), posBefore, gflags, (byte)qr.Player, wayBefore);
                        Reacted(qr.Player, qr.Id, 2, default, false, c);
                        changed = true;
                    }
                    else
                    {
                        Reacted(qr.Player, qr.Id, 0, qr.ReactionId, false, c);
                    }
                }
                else
                {
                    var rdata = qr.ReactionId.IsValid() ? GameDataManager.GetCurrent()?.BtlReactionData?.Find(qr.ReactionId) : null;
                    var enemyArmor = c.Parameter.GetArmor();
                    var atkPower = (BattleCharaData.ArmorPower)qr.ActionPower;
                    bool superArmor = c.BtlSkill.IsSuperArmor();
                    bool lightNoReact = (SkillWeightType)qr.SkillWeight == SkillWeightType.Light && c.IsLightAtkNoReaction();
                    bool isBoss = c.BuildCharaType == BattleCharaData.CharaType.Boss;
                    bool allowed = rdata != null && (forceReaction ? !isBoss : (!isBoss && !superArmor && !lightNoReact && atkPower >= enemyArmor) || guardBreak);
                    if (allowed)
                    {
                        float enemyWeight = c.Parameter.GetWeightPower();
                        var rp = new CharacterBehaviour.ReactionParam
                        {
                            ReactionData = rdata,
                            Way = qr.Way,
                            PullPos = qr.Pull,
                            ActionWeightPower = qr.ActionWeight,
                            WeightPower = enemyWeight,
                            bGuard = false,
                            bDisableAction = false,
                            bRotate = false,
                            bLoopReaction = false,
                            bNoHit = false,
                            bFreezeHit = false,
                            bDead = false,
                            bPlayerDeadBlow = false,
                            AttachChara = null,
                            bBoss = isBoss,
                        };
                        bool played = body.OnReaction(ref rp);
                        if (played)
                        {
                            NativeSkill.OnReaction(c);
                            c.StatusEffect?.OnReaction();
                            byte rflags = (byte)((isBoss ? 64 : 0) | (skillBefore ? 128 : 0));
                            SendReaction(now, qr.Id, 1, qr.ReactionId, qr.Way, qr.Pull, qr.ActionWeight, enemyWeight, posBefore, rflags, (byte)qr.Player, wayBefore);
                            Reacted(qr.Player, qr.Id, 1, qr.ReactionId, skillBefore, c);
                            changed = true;
                        }
                        else
                        {
                            Reacted(qr.Player, qr.Id, 0, qr.ReactionId, false, c);
                        }
                    }
                    else
                    {
                        Reacted(qr.Player, qr.Id, 0, qr.ReactionId, false, c);
                    }
                }

                // Native Stun / Break accumulation runs after OnReaction so a newly triggered stun is not cured by the same hit.
                if (c.StatusEffect != null)
                {
                    if (qr.StatusSetId.IsValid())
                    {
                        try { c.StatusEffect.AccumulateStatusEffect(qr.StatusSetId, new CharaStatus(), 0f, false); }
                        catch (Exception e) { ServerMode.Log($"Enemies: AccumulateStatusEffect({qr.StatusSetId}) failed on {qr.Id}: {e.Message}"); }
                    }
                    if (qr.BreakValue > 0f && c.BuildCharaType == BattleCharaData.CharaType.Enemy)
                    {
                        try { c.StatusEffect.AccumulateStatusEffect(BreakSetId, new CharaStatus(), qr.BreakValue * 100f, false); }
                        catch (Exception e) { ServerMode.Log($"Enemies: AccumulateStatusEffect(seset_break) failed on {qr.Id}: {e.Message}"); }
                    }
                }
            }
            if (q.Count == 0) pendingReactions.Remove(c.Pointer);
            if (lastId.IsValid() && (changed || c.StatusEffect?.IsStatusEffect(StatusEffectType.Stun) == true))
            {
                Watch(lastId, c, CombatTime());
                nextActions = 0;
            }
        }

        static readonly IntKey128 BreakSetId = new IntKey128("seset_break");
        static uint reactionsSent = unchecked((uint)(DateTimeOffset.UtcNow.ToUnixTimeMilliseconds() / 10));

        static bool EnemyInvulnerable(BattleCharaData c) =>
            c.IsNoHit() || c.mNoHitInterval > 0f || c.BtlSkill.IsInvulnerable();

        static void SendReaction(
            float now, IntKey128 id, byte kind, IntKey128 reactionId, Vector2 way, Vector2 pull,
            float actionWeight, float weightPower, Vector2 enemyPos, byte flags, byte attacker, byte enemyWay)
        {
            uint seq = ++reactionsSent;
            foreach (var o in slots)
            {
                if (!o.Connected || o.From == 0 || !InRoom(o, now)) continue;
                var b = new byte[EnemyPuppet.ReactionSize];
                b[0] = 78; b[1] = 83; b[2] = 1; b[3] = 31;
                BitConverter.GetBytes(o.Attachment).CopyTo(b, 4);
                BitConverter.GetBytes(seq).CopyTo(b, 12);
                BitConverter.GetBytes(enemyVisit).CopyTo(b, 16);
                ServerEnemies.Put(b, 20, id);
                b[36] = kind;
                ServerEnemies.Put(b, 37, reactionId);
                BitConverter.GetBytes(way.x).CopyTo(b, 53);
                BitConverter.GetBytes(way.y).CopyTo(b, 57);
                BitConverter.GetBytes(pull.x).CopyTo(b, 61);
                BitConverter.GetBytes(pull.y).CopyTo(b, 65);
                BitConverter.GetBytes(actionWeight).CopyTo(b, 69);
                BitConverter.GetBytes(weightPower).CopyTo(b, 73);
                BitConverter.GetBytes(enemyPos.x).CopyTo(b, 77);
                BitConverter.GetBytes(enemyPos.y).CopyTo(b, 81);
                b[85] = flags;
                b[86] = attacker;
                b[87] = enemyWay;
                ServerSteam.Send(o.From, b, true);
            }
        }

        // Every server reaction decision passes here (kind: 0 none, 1 OnReaction, 2 OnGuardReaction). For the test driver.
        [MethodImpl(MethodImplOptions.NoInlining)]
        static void Reacted(int player, IntKey128 id, byte kind, IntKey128 reactionId, bool interrupted, BattleCharaData enemy) { }

        // What the server's own enemy looked like when a hit was taken. Recorded, never a reason to refuse one.
        internal struct Verdict { internal int Before, After; internal float Age, FromPlayer, FromAttack; internal bool Guard, Invulnerable; }

        // Every attack and hit passes here with what was made of it. Nothing happens here: the test driver records it.
        [MethodImpl(MethodImplOptions.NoInlining)]
        static void Judged(int player, byte[] packet, string refused, Verdict seen, BattleCharaData enemy) { }
    }
}
