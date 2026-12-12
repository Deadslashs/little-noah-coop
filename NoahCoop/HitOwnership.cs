using System;
using System.Collections.Generic;
using Game;
using HarmonyLib;
using UnityEngine;

namespace NoahCoop
{
    internal static class HitOwnership
    {
        internal sealed class Batch
        {
            internal readonly List<int> owners = new();
            internal int damage, popup;
            internal int Next(ref int index) => owners.Count == 0 ? 0 : owners[Math.Min(index++, owners.Count-1)];
        }
        [ThreadStatic] static Batch current;
        internal static bool LocalHit => current?.owners.Contains(1) == true;
        static int chain, total;
        static float last;
        static bool warned;

        internal static void Reset() { current = null; chain = total = 0; last = 0; }

        [HarmonyPrefix, HarmonyPatch(typeof(BattleCharaData), nameof(BattleCharaData.UpdateHit))]
        static void Begin(BattleCharaData __instance, out Batch __state)
        {
            __state = current;
            current = null;
            if (!SteamLobby.PlayingOnline || !SecondPlayer.Active ||
                __instance.BuildCharaType is not (BattleCharaData.CharaType.Enemy or BattleCharaData.CharaType.Boss)) return;
            try
            {
                var hits = __instance.mHitInfo?.Data;
                if (hits == null || hits.Count == 0) return;
                var batch = new Batch();
                foreach (var hit in hits)
                {
                    if (hit == null || hit.bHealEffect) continue;
                    var attacker = hit.AttackChara;
                    int owner = CompanionBag.Owns(attacker) ? 2 :
                        attacker != null && (attacker.Pointer == SecondPlayer.Gm.GetPlayerCtrl()?.Character?.Pointer ||
                        attacker.BuildCharaType == BattleCharaData.CharaType.Ally) ? 1 : 0;
                    batch.owners.Add(owner);
                }
                current = batch;
            }
            catch (Exception e) { Warn(e); }
        }

        static void Warn(Exception e)
        {
            if (!warned) Plugin.L.LogWarning("[party] Hit attribution: " + e);
            warned = true;
        }

        [HarmonyFinalizer, HarmonyPatch(typeof(BattleCharaData), nameof(BattleCharaData.UpdateHit))]
        static void End(Batch __state) { current = __state; }

        [HarmonyPrefix, HarmonyPatch(typeof(PlayerController), nameof(PlayerController.CountDamage))]
        static bool Count(PlayerController __instance, float __0)
        {
            var batch = current;
            if (batch == null) return true;
            int owner = batch.Next(ref batch.damage);
            if (owner != 2 || !TestPeer.Active) return true;
            if (Time.time - last > 2f) chain = total = 0;
            last = Time.time;
            chain++;
            total += Mathf.RoundToInt(__0);
            Plugin.L.LogInfo($"[party] P2 combo {chain} total={total}, P1 combo={SecondPlayer.Gm.GetPlayerCtrl().GetComboNum()}");
            return false;
        }

        // Restore the original styling before the game reuses a teammate popup.
        static readonly Dictionary<int,(Color[] text, Color[] gradient)> previous = new();
        [HarmonyPrefix, HarmonyPatch(typeof(DamageView), nameof(DamageView.SetValue))]
        static void Restore(DamageView __instance)
        {
            if (!previous.Remove(__instance.GetInstanceID(), out var original)) return;
            try
            {
                var labels = __instance.Text;
                var gradients = __instance.mGradients;
                for (int i=0; i<original.text.Length && i<labels.Length; i++)
                    if (labels[i] != null) labels[i].color = original.text[i];
                for (int i=0; i<original.gradient.Length && i<gradients.Length; i++)
                    if (gradients[i] != null) gradients[i].BottomColor = original.gradient[i];
            }
            catch (Exception e) { Warn(e); }
        }

        [HarmonyPostfix, HarmonyPatch(typeof(DamageView), nameof(DamageView.SetValue))]
        static void Tint(DamageView __instance, DamageView.DamageViewType __1)
        {
            var batch = current;
            if (__1 is DamageView.DamageViewType.Heal or DamageView.DamageViewType.DamagePlayer or DamageView.DamageViewType.DamagePlayerCritical) return;
            if (!DamageRelay.Showing && (batch == null || batch.Next(ref batch.popup) != 2)) return;
            try
            {
                var color = SteamLobby.Hosting ? PlayerLabels.Sky : PlayerLabels.Gold;
                var labels = __instance.Text;
                var gradients = __instance.mGradients;
                var text = new Color[labels.Length];
                var bottom = new Color[gradients?.Length ?? 0];
                previous[__instance.GetInstanceID()] = (text, bottom);
                for (int i=0; i<labels.Length; i++)
                    if (labels[i] != null) { text[i] = labels[i].color; labels[i].color = color; }
                for (int i=0; i<bottom.Length; i++)
                    if (gradients[i] != null) { bottom[i] = gradients[i].BottomColor; gradients[i].BottomColor = color; }
            }
            catch (Exception e) { Warn(e); }
        }

        internal static void Draw()
        {
            if (!TestPeer.Active || chain == 0 || Time.time - last > 2f || !SecondPlayer.Active || Event.current.type != EventType.Repaint) return;
            var old = GUI.contentColor;
            GUI.contentColor = PlayerLabels.Sky;
            try { GUI.Box(new Rect(Screen.width - 197, Screen.height * .44f, 184, 27), $"P2    {chain} Hit    {total} Damage"); }
            finally { GUI.contentColor = old; }
        }
    }
}

