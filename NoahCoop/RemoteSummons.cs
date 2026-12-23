using Game;
using HarmonyLib;

namespace NoahCoop
{
    // Mirrored summons play native animations. Only the originating peer contributes damage.
    internal static class RemoteSummons
    {
        [HarmonyPrefix, HarmonyPriority(Priority.First)]
        [HarmonyPatch(typeof(BattleCharaData), nameof(BattleCharaData.UpdateHit))]
        static void RemoveMirroredHits(BattleCharaData __instance)
        {
            if (TestPeer.Active || !(SteamLobby.PlayingOnline || PlayerLink.Active) || !SecondPlayer.Active) return;
            var hits = __instance.mHitInfo?.Data;
            if (hits == null) return;
            for (int i = hits.Count - 1; i >= 0; i--)
            {
                var hit = hits[i];
                if (hit != null && CompanionBag.Owns(hit.AttackChara)) hits.RemoveAt(i);
            }
        }
    }
}
