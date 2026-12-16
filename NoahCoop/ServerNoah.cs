using System;
using Game;
using HarmonyLib;
using UnityEngine;

namespace NoahCoop
{
    // v0.5.0-b: the server's own Noah is not a player. The game cannot run without it, so it stays in the
    // world, but it never takes part:
    //  - no colliders: it collides with nothing, opens no door, starts no wave and walks over no item
    //    (the game moves characters with its own physics and tests hits and triggers against 2D colliders);
    //  - no hits reach it, so it is never hurt or defeated;
    //  - enemies make no decisions while no player is in the room, so none ever targets or attacks it
    //    (players' stand-ins on the server, from v0.5.1-b, become the only targets);
    //  - it collects no gold and opens or picks up nothing.
    // Each of these is counted and reported in the server log.
    internal static class ServerNoah
    {
        static int bodiesOff, hitsIgnored, thinksSkipped, goldRefused, pickupsRefused;
        static IntPtr parked;
        static float nextReport;

        static BattleCharaData Native => ProbeBehaviour.Manager is { } gm && !gm.WasCollected ? gm.GetPlayerCtrl()?.Character : null;
        static bool IsNative(BattleCharaData c) => c != null && Native is { } me && c.Pointer == me.Pointer;

        // A real player in the server's world. None exist yet in v0.5.0-b; the stand-ins come with v0.5.1-b.
        internal static bool AnyPlayerPresent => false;
        // Only the isolated test driver enables this override. It grants no player presence.
        internal static bool BossAuditActive { get; set; }
        // Step 02 isolated save audit only: true for the duration of one driver call that opens a chest natively.
        internal static bool SaveAuditOpening { get; set; }

        internal static void Tick(float now)
        {
            var me = Native;
            if (me == null || me.WasCollected) return;
            // The game moves characters with its own physics; its 2D colliders are what hits, searches,
            // doors and pickups test against. Switch off every collider on the server's Noah, again
            // whenever the game turns one back on.
            int turnedOff = 0, total = 0;
            foreach (var col in me.GetComponentsInChildren<Collider2D>(true))
            {
                total++;
                if (col.enabled) { col.enabled = false; turnedOff++; }
            }
            foreach (var body in me.GetComponentsInChildren<Rigidbody2D>(true))
                if (body.simulated) { body.simulated = false; turnedOff++; }
            bodiesOff += turnedOff;
            if (parked != me.Pointer && total > 0)
            {
                parked = me.Pointer;
                ServerMode.Log($"Server Noah kept out of play: {turnedOff} of {total} colliders switched off ({me.gameObject.name})");
            }
            if (now >= nextReport && (hitsIgnored + thinksSkipped + goldRefused + pickupsRefused) > 0)
            {
                nextReport = now + 20;
                ServerMode.Log($"Server Noah: hits ignored {hitsIgnored}, enemy turns skipped {thinksSkipped}, gold refused {goldRefused}, pickups refused {pickupsRefused}, colliders switched off {bodiesOff}");
            }
        }

        internal static string Summary => $"hits ignored {hitsIgnored}, enemy turns skipped {thinksSkipped}, gold refused {goldRefused}, pickups refused {pickupsRefused}";

        [HarmonyPrefix, HarmonyPatch(typeof(BattleCharaData), nameof(BattleCharaData.UpdateHit))]
        static bool NoHits(BattleCharaData __instance)
        {
            if (!ServerMode.Active || !IsNative(__instance)) return true;
            var hits = __instance.mHitInfo?.Data;
            if (hits != null && hits.Count > 0) { hitsIgnored += hits.Count; hits.Clear(); }
            return false;
        }

        [HarmonyPrefix, HarmonyPatch(typeof(EnemyController), nameof(EnemyController.UpdateEnemyThink))]
        static bool NoTargetWithoutPlayers()
        {
            if (!ServerMode.Active || AnyPlayerPresent || BossAuditActive) return true;
            thinksSkipped++;
            return false;
        }

        [HarmonyPrefix, HarmonyPatch(typeof(BattleUtil), nameof(BattleUtil.AddGold))]
        static bool NoGold()
        {
            if (!ServerMode.Active) return true;
            goldRefused++;
            return false;
        }

        [HarmonyPrefix, HarmonyPatch(typeof(PlacementObjectBehavior), nameof(PlacementObjectBehavior.OnAction))]
        static bool NoPickups()
        {
            if (!ServerMode.Active || SaveAuditOpening) return true;
            pickupsRefused++;
            return false;
        }
    }
}
