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
    // v0.5.2-b step 07 (D9): damage and healing of a player are resolved natively in that player's own game, as ever. That
    // game tells what happened to its Noah so that the other game can show it and the server can record a lethal hit.
    //   game -> server   N S 1 29 + attachment (8) + counter (4) + player number (1) + what (1: 1 heal, 2 critical, 4 lethal,
    //                    8 revived, 16 the game showed no number) + room visit (4) + amount (4) + HP after (4) + most HP (4)
    //                    + cause (1: the game's attacker type, +128 a stage gimmick) + the enemy's record ID (16)
    //                    + place from Noah x, y (8) + the sender's clock in ms (4) + room (92)
    //   server -> game   N S 1 30, the same for the other player, with the receiver's attachment and the server's own counter
    // The visit is 0 when the game has made none of its copies in this room yet, so it has none to name; the room must
    // still be the server's. The visit only tells a room from itself entered again, and without it the worst an old
    // message can do is put a number on the other screen (the sender's own counter still refuses a repeat).
    // Both are reliable and in order, so a lethal hit is not lost. It shows and records, and nothing more: no HP is set from
    // it anywhere (the other game has the HP from PlayerLook's Look alone).
    internal static class Hurts
    {
        internal const int Size = 63 + RoomAddress.Size;
        internal const byte Heal = 1, Critical = 2, Lethal = 4, Revived = 8, NoNumber = 16, Struck = 32;   // Struck: the hit showed the game's "damage" picture on the Noah
    }

    internal static partial class ServerEnemies
    {
        struct Blow { internal bool Heal, Critical, Quiet, Used; internal float Value; internal byte Cause; internal IntKey128 Enemy; internal Vector2 From; }
        sealed class Struck
        {
            internal BattleCharaData Who; internal int Hp;
            internal readonly List<Blow> Hits = new();
            internal readonly List<(bool Heal, int Amount)> Calls = new();
        }
        static Struck struck;   // the hits this player's own Noah is taking right now
        static uint hurtSent;
        static bool down;       // a lethal hit is told and no revival since

        // This player's own Noah, in its own copy of the server's run. Never in solo play, in the two-game mode or on the server.
        static bool OwnNoah(BattleCharaData c)
        {
            if (ServerMode.Active || SteamLobby.PlayingOnline || !PlayerLink.Active || RouteLink.Cut || c == null) return false;
            var gm = Manager;
            var stage = gm?.GetStageMng();
            return stage != null && PlayerLink.InRunCopy(stage) && gm.GetPlayerCtrl()?.Character?.Pointer == c.Pointer;
        }

        [HarmonyPrefix, HarmonyPriority(Priority.Low), HarmonyPatch(typeof(BattleCharaData), nameof(BattleCharaData.UpdateHit))]
        static void Striking(BattleCharaData __instance, out Struck __state)
        {
            __state = struck;
            struck = null;
            try
            {
                var hits = __instance?.mHitInfo?.Data;
                if (hits == null || hits.Count == 0 || !OwnNoah(__instance) || __instance.Parameter == null) return;
                var made = new Struck { Who = __instance, Hp = __instance.Parameter.GetHp() };
                foreach (var hit in hits)
                {
                    if (hit == null) continue;
                    var blow = new Blow
                    {
                        Heal = hit.bHealEffect || hit.DamageType == Game.Database.SkillDamageType.Heal, Critical = hit.bCritical,
                        Quiet = hit.bDisableView, Value = hit.Value, Cause = (byte)((int)hit.AttackCharaType | (hit.bStageGimmick ? 128 : 0)),
                    };
                    var from = hit.AttackChara;
                    if (from != null)
                        foreach (var kv in copies)
                            if (!kv.Value.Replaced && kv.Value.Chara.Pointer == from.Pointer) { blow.Enemy = kv.Key; break; }
                    var offset = (Vector2)hit.Point - (Vector2)__instance.transform.position;
                    blow.From = offset.sqrMagnitude < 9 ? offset : new Vector2(0, 1);
                    made.Hits.Add(blow);
                }
                struck = made;
            }
            catch (Exception e) { Fault(e); }
        }

        // What the game itself takes off and gives back, call by call.
        [HarmonyPrefix, HarmonyPatch(typeof(BattleCharaParameter), nameof(BattleCharaParameter.DamageHp))]
        static void Hurting(BattleCharaParameter __instance, int __0)
        {
            if (struck != null && struck.Who.Parameter?.Pointer == __instance.Pointer) struck.Calls.Add((false, __0));
        }
        [HarmonyPrefix, HarmonyPatch(typeof(BattleCharaParameter), nameof(BattleCharaParameter.HealHp))]
        static void Healing(BattleCharaParameter __instance, int __0)
        {
            if (struck != null && struck.Who.Parameter?.Pointer == __instance.Pointer) struck.Calls.Add((true, __0));
        }

        [HarmonyFinalizer, HarmonyPatch(typeof(BattleCharaData), nameof(BattleCharaData.UpdateHit))]
        static void Stricken(BattleCharaData __instance, Struck __state)
        {
            var done = struck;
            struck = __state;
            if (done == null || __instance == null || done.Who.Pointer != __instance.Pointer || done.Calls.Count == 0) return;
            try
            {
                int hp = Math.Max(0, __instance.Parameter.GetHp());
                if (done.Hp > 0) down = false;
                // Read from what the game did, not worked out: it was alive before these hits and has no HP after them.
                bool died = done.Hp > 0 && hp == 0 && !down;
                int last = -1;
                for (int i = 0; i < done.Calls.Count; i++) if (!done.Calls[i].Heal && done.Calls[i].Amount > 0) last = i;
                for (int i = 0; i < done.Calls.Count; i++)
                {
                    var (heal, amount) = done.Calls[i];
                    if (amount <= 0) continue;
                    // The hit this call was for: the one whose own value it is (the game cuts the fraction off), else the next.
                    int k = done.Hits.FindIndex(h => !h.Used && h.Heal == heal && Math.Abs(h.Value - amount) < 1);
                    if (k < 0) k = done.Hits.FindIndex(h => !h.Used && h.Heal == heal);
                    Blow blow = default;
                    if (k >= 0) { blow = done.Hits[k]; var used = blow; used.Used = true; done.Hits[k] = used; }
                    byte what = (byte)((heal ? Hurts.Heal : 0) | (blow.Critical ? Hurts.Critical : 0) | (blow.Quiet ? Hurts.NoNumber : 0) | (died && i == last ? Hurts.Lethal : 0));
                    TellHurt(what, amount, hp, __instance.Parameter.GetMaxHp(), blow);
                }
                if (died) down = true;
            }
            catch (Exception e) { Fault(e); }
        }

        // The game's own revival, by an extra life. It also fills Noah up on the way home, which is no revival.
        [HarmonyPostfix, HarmonyPatch(typeof(PlayerController), nameof(PlayerController.Revive))]
        static void Revived(PlayerController __instance)
        {
            try
            {
                var c = __instance?.Character;
                if (!down || !OwnNoah(c) || Manager.mState.state == GameStateType.EndDungeon || c.Parameter == null) return;
                down = false;
                TellHurt(Hurts.Revived, 0, c.Parameter.GetHp(), c.Parameter.GetMaxHp(), default);
            }
            catch (Exception e) { Fault(e); }
        }

        static void TellHurt(byte what, int amount, int hp, int max, Blow blow)
        {
            if ((what & Hurts.Heal) == 0 && Manager.GetPlayerCtrl()?.Character is { } me && NoahPictures.Has(me, "damage")) what |= Hurts.Struck;
            var here = RoomAddress.Get(Manager.GetStageMng());
            var b = new byte[Hurts.Size];
            RouteLink.Sign(b, 29);
            BitConverter.GetBytes(++hurtSent).CopyTo(b, 12);
            b[16] = (byte)RouteLink.Slot;
            b[17] = what;
            BitConverter.GetBytes(here.SameRoom(mine) ? visit : 0u).CopyTo(b, 18);
            BitConverter.GetBytes(amount).CopyTo(b, 22);
            BitConverter.GetBytes(hp).CopyTo(b, 26);
            BitConverter.GetBytes(max).CopyTo(b, 30);
            b[34] = blow.Cause;
            Put(b, 35, blow.Enemy);
            BitConverter.GetBytes(blow.From.x).CopyTo(b, 51);
            BitConverter.GetBytes(blow.From.y).CopyTo(b, 55);
            BitConverter.GetBytes((uint)(Time.realtimeSinceStartup * 1000)).CopyTo(b, 59);
            here.Write(b.AsSpan(63));
            PostHurt(b);
        }
        // Its own method so the test driver can record, repeat and forge what is sent.
        [MethodImpl(MethodImplOptions.NoInlining)]
        static void PostHurt(byte[] b) => RouteLink.Post(b, true);
    }

    // The pictures the game keeps on a Noah for as long as something holds: the blinking while it cannot be hit ("nohit")
    // and those of the statuses in the game's own table. Each game says in its movement command which of them its Noah shows
    // now; the other game puts the same ones on its copy. Pictures only: no protection, status, flag or reaction is set there.
    internal static class NoahPictures
    {
        static List<(string Name, IntKey128 Id)> list;   // the same in every game: made from the game's tables
        static BattleCharaData dressed;
        static int on;

        static List<(string Name, IntKey128 Id)> List()
        {
            if (list != null) return list;
            var rows = GameDataManager.GetCurrent()?.BattleStatusEffectData?.Rows;
            if (rows == null) return null;
            var names = new SortedSet<string>(StringComparer.Ordinal);
            foreach (var row in rows)
                if (row != null && row.EffectId.IsValid()) names.Add(row.EffectId.ToString());
            names.Remove("nohit");
            var made = new List<(string, IntKey128)> { ("nohit", new IntKey128("nohit")) };
            foreach (var name in names)
                if (made.Count < 24) made.Add((name, new IntKey128(name)));   // 24 bits are free in the command
            return list = made;
        }

        internal static bool Has(BattleCharaData chara, string name)
        {
            var effects = chara.Character?.mCharacterEffect?.mEffects;
            if (effects == null) return false;
            for (int i = 0; i < effects.mCount; i++)
                if (effects.mData[i].ID.ToString() == name) return true;
            return false;
        }

        // Which of them this game's own Noah shows.
        internal static int Own(BattleCharaData me)
        {
            var all = List();
            var effects = me.Character?.mCharacterEffect?.mEffects;
            if (all == null || effects == null) return 0;
            int mask = 0;
            for (int i = 0; i < effects.mCount; i++)
            {
                var effect = effects.mData[i];
                // One that has run its time is only fading out. The other game fades its own when it is stopped there, so
                // the two end together.
                if (effect.TimeMax > 0 && effect.Time >= effect.TimeMax) continue;
                string name = effect.ID.ToString();
                for (int bit = 0; bit < all.Count; bit++)
                    if (all[bit].Name == name) mask |= 1 << bit;
            }
            return mask;
        }

        // Every frame on the copy that is shown. The game keeps such a picture a moment after it was last asked for, so one
        // that ended in the other game is stopped here.
        internal static void Show(BattleCharaData copy, int mask)
        {
            var all = List();
            if (all == null || copy.Character == null) return;
            if (dressed == null || dressed.WasCollected || dressed.Pointer != copy.Pointer) { dressed = copy; on = 0; }
            for (int bit = 0; bit < all.Count; bit++)
                if ((mask & 1 << bit) != 0) copy.Character.RegistCharacterEffect(all[bit].Id, .05f, -1f);   // as the game does while it holds
                else if ((on & 1 << bit) != 0) copy.Character.mCharacterEffect?.StopEffect(all[bit].Id);
            on = mask;
        }

        // The copy is hidden, goes to another room or its player has left.
        internal static void Clear()
        {
            if (on != 0 && list != null && dressed != null && !dressed.WasCollected && dressed.Character != null)
                for (int bit = 0; bit < list.Count; bit++)
                    if ((on & 1 << bit) != 0) dressed.Character.mCharacterEffect?.StopEffect(list[bit].Id);
            dressed = null; on = 0;
        }
    }

    // The other player's game: from PlayerLink, which has checked that it is for this connection and from the player it shows.
    internal static class HurtShow
    {
        static uint seen;
        static ulong link;

        internal static void Receive(byte[] b, ulong to, RoomAddress here)
        {
            uint counter = BitConverter.ToUInt32(b, 12);
            if (to == link && unchecked((int)(counter - seen)) <= 0) return;
            link = to; seen = counter;
            byte what = b[17];
            int amount = BitConverter.ToInt32(b, 22);
            var shown = PlayerLink.Shown;
            float late = PlayerLink.Late(BitConverter.ToUInt32(b, 59) / 1000f);
            string why = !here.Map.IsValid() || !RoomAddress.Read(b.AsSpan(63)).SameRoom(here) ? "another room" : shown?.Character == null ? "the player is not shown" : late > 1 ? "late" : null;
            if (why == null && (what & Hurts.Revived) == 0)
                try { Show(shown, what, amount, new Vector2(BitConverter.ToSingle(b, 51), BitConverter.ToSingle(b, 55))); }
                catch (Exception e) { why = e.Message; Plugin.L.LogWarning("[players] showing the other player's hit: " + e); }
            Showed(b, why);
        }

        // The game's own feedback for a hit on Noah and nothing else of it: its number, its flash and its sound.
        static void Show(BattleCharaData shown, byte what, int amount, Vector2 from)
        {
            bool heal = (what & Hurts.Heal) != 0;
            if ((what & Hurts.NoNumber) == 0)
            {
                var type = heal ? DamageView.DamageViewType.Heal : (what & Hurts.Critical) != 0 ? DamageView.DamageViewType.DamagePlayerCritical : DamageView.DamageViewType.DamagePlayer;
                if (!float.IsFinite(from.x) || !float.IsFinite(from.y) || from.sqrMagnitude >= 9) from = new Vector2(0, 1);
                SecondPlayer.Gm.GetUI()?.PlayDamagePopup(amount, type, (Vector2)shown.transform.position + from, default, 1f);
            }
            if (heal) return;
            if ((what & Hurts.Struck) != 0) shown.Character.RegistCharacterEffect(new IntKey128("damage"), 0f, -1f);
            shown.Character.RegistCharacterEffect(BattleCharaData.DamagePlayerID, .6f, -1f);   // as the game does on a hit (UpdateHit)
            SoundUtil.PlaySE(GameDefinition.SE_DamagePlayer, 0, false);
        }

        // Every one passes here, shown or not and why. Nothing happens here: the test driver records it.
        [MethodImpl(MethodImplOptions.NoInlining)]
        static void Showed(byte[] packet, string dropped) { }
    }

    internal static partial class ServerSlots
    {
        sealed class HurtState { internal ulong For; internal uint Last; }
        static readonly HurtState[] hurts = { new(), new() };

        internal static void Hurt(ulong from, byte[] packet)
        {
            var s = Holder(from, packet);
            if (s == null)
            {
                string off = NotTakingPart(from, packet, out int who);
                RefuseOutOfPlay(who, "hurt", "Players", "what its Noah took", off);
                HurtJudged(who, packet, off);
                return;
            }
            var state = hurts[s.Number - 1];
            if (state.For != s.Attachment) { state.For = s.Attachment; state.Last = 0; }
            byte what = packet[17];
            uint counter = BitConverter.ToUInt32(packet, 12), seen = BitConverter.ToUInt32(packet, 18);
            int amount = BitConverter.ToInt32(packet, 22), hp = BitConverter.ToInt32(packet, 26), max = BitConverter.ToInt32(packet, 30);
            var to = RoomAddress.Read(packet.AsSpan(63));
            bool here = haveRoom && to.SameRoom(room) && (seen == 0 || seen == enemyVisit);
            bool ofRun = haveRoom && to.Seed == room.Seed && to.Dungeon == room.Dungeon;
            bool heal = (what & Hurts.Heal) != 0, lethal = (what & Hurts.Lethal) != 0, revived = (what & Hurts.Revived) != 0;
            int most = GameDefinition.DamageMax > 0 ? GameDefinition.DamageMax : 100000;
            string why = null;
            if (packet[16] != s.Number) why = packet[16] is 1 or 2 ? $"for P{packet[16]}'s character" : "for no player's character";
            else if (state.Last != 0 && unchecked((int)(counter - state.Last)) <= 0) why = "late";
            else
            {
                state.Last = counter;
                // A lethal hit and a revival are a record: one that arrives after its room was left still counts.
                if (!(lethal || revived ? ofRun : here)) why = "from another room";
                else if (what > 63 || max < 1 || max > 1000000 || hp < 0 || hp > max || amount < (revived ? 0 : 1) || amount > most ||
                         lethal && (heal || hp != 0) || revived && (lethal || hp < 1)) why = "no real values";
            }
            if (why != null)
            {
                string k = "hurt " + why;
                Of(s).Refused.TryGetValue(k, out int n);
                Of(s).Refused[k] = n + 1;
                if (n < 5) ServerMode.Log($"Players: refused what {Name(s)} says happened to its Noah: {why}");
                HurtJudged(s.Number, packet, why);
                return;
            }
            HurtJudged(s.Number, packet, null);
            string at = $"room={to.Stage}/{to.Map}/{to.Key}{(here ? "" : " (the server has left it)")}";
            // Its own line, apart from any run outcome: nothing of the run depends on it.
            if (lethal) ServerMode.Log($"Players: lethal hit on {Name(s)} by {Cause(packet, here)} amount={amount} hp=0/{max} {at}");
            if (revived) ServerMode.Log($"Players: {Name(s)} revived by its own game, hp={hp}/{max} {at}");
            foreach (var o in slots)
            {
                if (o == s || !o.Connected || o.From == 0) continue;
                var copy = new byte[Hurts.Size];   // the packet given here is the whole receive buffer
                Array.Copy(packet, copy, Hurts.Size);
                copy[3] = 30; BitConverter.GetBytes(o.Attachment).CopyTo(copy, 4); BitConverter.GetBytes(++relayed).CopyTo(copy, 12);
                ServerSteam.Send(o.From, copy, true);
            }
        }

        // What dealt it, named by the attacker type the struck game had on the hit.
        static string Cause(byte[] packet, bool here)
        {
            var type = (BattleCharaData.CharaType)(packet[34] & 127);
            if ((packet[34] & 128) != 0 || type is BattleCharaData.CharaType.Gimmick or BattleCharaData.CharaType.GimmickNoInterval) return "a trap";
            if (type == BattleCharaData.CharaType.StatusEffect) return "a status effect";
            if (type is not (BattleCharaData.CharaType.Enemy or BattleCharaData.CharaType.Boss)) return $"the game itself (attacker type {type})";
            var id = ServerEnemies.Read(packet, 35);
            if (!id.IsValid()) return "an enemy with no record";
            var list = here ? Manager?.GetEnemyGenerator()?.mCurrentMapData?.ConfigData?.GenerateList : null;
            return $"enemy {id}{(list != null && list.ContainsKey(id) ? $" ({list[id].Data.CharaId})" : "")}";
        }

        // Every message passes here with what was made of it. Nothing happens here: the test driver records it.
        [MethodImpl(MethodImplOptions.NoInlining)]
        static void HurtJudged(int player, byte[] packet, string refused) { }
    }
}
