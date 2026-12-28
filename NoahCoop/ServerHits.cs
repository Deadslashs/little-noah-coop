using System;
using System.Collections.Generic;
using System.Runtime.CompilerServices;
using Game;
using Game.Core;
using GR;
using HarmonyLib;
using UnityEngine;

namespace NoahCoop
{
    // v0.5.2-b step 06: the server takes damage only as hits of attacks a player's game has told it of.
    //   game -> server   N S 1 28 + attachment (8) + counter (4) + player number (1) + room visit (4) + attack number (4)
    //                    + actor (1: 1 Noah, 2 Lilliput) + Lilliput ID (16) + skill data ID (16) + skill's attack index (4)
    //                    + x, y (8) + facing (1) + room (92)
    //   game -> server   N S 1 25 + attachment (8) + counter (4) + player number (1) + room visit (4) + attack number (4)
    //                    + impact: the game's hit handle (8) + record ID (16) + damage (4) + element (1) + flags (1: 1 critical, 2 held)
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
        internal const int AttackSize = 71 + RoomAddress.Size, HitSize = 55;

        struct Impact { internal bool Ours; internal uint Attack; internal int Index, Version, Value; internal byte Element, Flags; }
        sealed class Batch { internal BattleCharaData Who; internal IntKey128 Id; internal int Hp; internal readonly List<Impact> Hits = new(); internal readonly List<int> Taken = new(); }
        static Batch batch;   // the hits one copy is taking right now
        static readonly Dictionary<long, uint> attacks = new();   // the game's skill handle -> attack number, told in this room visit
        static uint attacksVisit, attackNumber;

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
                    foreach (var hit in hits)
                    {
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
                        }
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
            if (named) r.Applied.Add(impact);
            int before = c.Parameter.GetHp(), hp = Math.Max((packet[54] & 2) != 0 ? 1 : 0, before - damage);
            var seen = new Verdict { Before = before, After = hp, Age = attack == null ? -1 : now - attack.At, Guard = c.BtlSkill.IsGuard(), Invulnerable = c.BtlSkill.IsInvulnerable() };
            var at = (Vector2)c.transform.position;
            seen.FromPlayer = s.Chara == null ? -1 : Vector2.Distance(at, s.Chara.transform.position);
            seen.FromAttack = attack == null ? -1 : Vector2.Distance(at, new Vector2(attack.X, attack.Y));
            c.Parameter.SetHp(hp);
            nextEnemies = 0;
            Wake(gm, c);
            Pull(c, s, before - hp);   // D9: what was really taken off counts, a status tick's too
            Judged(s.Number, packet, null, seen, c);
            if (hp > 0) return;
            if (!enemies.TryGetValue(id, out t)) enemies[id] = t = new Tracked { Seen = true, Since = now };
            t.Reported = true;
            var wave = d.Data.WaveGroupId;
            ServerMode.Log($"Enemies: {Name(s)}'s report killed {id} chara={d.Data.CharaId} wave={wave} room={room.Stage}/{room.Map}/{room.Key} damage={damage} hp={before}");
            c.OnDead(null);   // no killer is named (see ServerEnemies)
            if (!c.IsDeath()) c.bDeath = true;
            c.DeadEffect();   // at once, as in a player's game
            if (!enemies.TryGetValue(id, out t)) enemies[id] = t = new Tracked { Seen = true, Since = now };
            t.Died = true;
        }

        // What the server's own enemy looked like when a hit was taken. Recorded, never a reason to refuse one.
        internal struct Verdict { internal int Before, After; internal float Age, FromPlayer, FromAttack; internal bool Guard, Invulnerable; }

        // Every attack and hit passes here with what was made of it. Nothing happens here: the test driver records it.
        [MethodImpl(MethodImplOptions.NoInlining)]
        static void Judged(int player, byte[] packet, string refused, Verdict seen, BattleCharaData enemy) { }
    }
}
