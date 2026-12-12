using System;
using Game;
using HarmonyLib;

namespace NoahCoop
{
    internal static class DamageCheck
    {
        internal struct Snapshot
        {
            internal int Hp;
            internal string Source;
        }

        static BattleCharaData Summon(PlayerController controller)
        {
            var combo = controller?.ComboData;
            if (combo == null || combo.Character?.Pointer != controller.Character?.Pointer ||
                combo.ComboState != PlayerComboData.State.Run) return null;
            return combo.RunData?.AllyChara?.Chara;
        }

        [HarmonyPrefix, HarmonyPatch(typeof(BattleCharaData), nameof(BattleCharaData.UpdateHit))]
        static void Before(BattleCharaData __instance, out Snapshot __state)
        {
            __state = default;
            if (!SteamLobby.PlayingOnline || !SecondPlayer.Active) return;
            try
            {
                if (__instance.BuildCharaType is not (BattleCharaData.CharaType.Enemy or BattleCharaData.CharaType.Boss)) return;
                var hits = __instance.mHitInfo?.Data;
                if (hits == null || hits.Count == 0) return;
                string source = null;
                var p1 = SecondPlayer.Gm.GetPlayerCtrl();
                var p2 = SecondPlayer.P2Ctrl;
                foreach (var hit in hits)
                {
                    if (hit == null || hit.bHealEffect) continue;
                    var attacker = hit.AttackChara;
                    string label = "unattributed";
                    if (attacker != null)
                    {
                        var id = attacker.Pointer;
                        if (id == SecondPlayer.P2Chara.Pointer) label = "P2";
                        else if (id == p1.Character?.Pointer) label = "P1";
                        else if (id == Summon(p2)?.Pointer && id != Summon(p1)?.Pointer) label = "P2 summon";
                        else if (id == Summon(p1)?.Pointer && id != Summon(p2)?.Pointer) label = "P1 summon";
                    }
                    source = source == null || source == label ? label : "mixed";
                }
                if (source != null) __state = new Snapshot { Hp = __instance.Parameter.GetHp(), Source = source };
            }
            catch (Exception ex) { Warn(ex); }
        }

        static bool warned;
        static void Warn(Exception ex)
        {
            if (warned) return;
            warned = true;
            Plugin.L.LogWarning("[companion] Damage observation unavailable: " + ex.Message);
        }

        [HarmonyPostfix, HarmonyPatch(typeof(BattleCharaData), nameof(BattleCharaData.UpdateHit))]
        static void After(BattleCharaData __instance, Snapshot __state)
        {
            if (__state.Source == null) return;
            try
            {
                int current = __instance.Parameter.GetHp();
                if(current<__state.Hp && __state.Source!="P2" && __state.Source!="P2 summon") WorldSync.Hit(__instance,__state.Hp-current);
                if (current < __state.Hp)
                    Plugin.L.LogInfo($"[companion] {__state.Source} hit {__instance.gameObject.name}: HP {__state.Hp} -> {current}");
            }
            catch (Exception ex) { Warn(ex); }
        }
    }
}



