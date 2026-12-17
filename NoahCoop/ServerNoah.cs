using System;
using Game;
using Game.Core;
using GR;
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

        // Doorways (the game's door placements, target ids door_N, and door objects) send the player character to
        // the next room by position alone, with every collider off (found 2026-12-17, Test-ServerStartup: the
        // server Noah moved onto door_0 reserved a room jump in the same frame). The room's entry point is next to
        // a doorway. So once play is free in a room, the Noah is pinned in the middle of the room, between its
        // walls and at least DoorGap from every doorway, and put back there whenever anything moves it.
        const float DoorGap = 3f;
        static IntPtr pinnedFor; static IntKey128 pinnedRoom; static Vector3 pin; static bool havePin;
        internal static Vector3? Pin => havePin ? pin : (Vector3?)null;
        static int pinReturns, pinSettle;
        static IntKey128 unpinnedRoom;

        static void Move(GameManager gm, BattleCharaData me, Vector3 to)
        {
            var pc = gm.GetPlayerCtrl();
            if (pc != null) pc.Warp(to, false); else me.transform.position = to;
        }

        static System.Collections.Generic.List<Vector3> Doorways()
        {
            var list = new System.Collections.Generic.List<Vector3>();
            foreach (var p in UnityEngine.Object.FindObjectsOfType<PlacementObjectBehavior>())
                if (p != null && p.gameObject.activeInHierarchy && p.GetTargetId().ToString().StartsWith("door")) list.Add(p.transform.position);
            foreach (var d in UnityEngine.Object.FindObjectsOfType<DoorObjectBehavior>())
                if (d != null && d.gameObject.activeInHierarchy) list.Add(d.transform.position);
            return list;
        }

        static bool ChoosePin(BattleCharaData me, out Vector3 at, out string how)
        {
            at = me.transform.position; how = "";
            Game.MapSceneData scene = null, any = null;
            foreach (var s in UnityEngine.Object.FindObjectsOfType<Game.MapSceneData>())
            {
                if (s == null || !s.gameObject.activeInHierarchy) continue;
                any ??= s;
                if (s.LeftWall != null && s.RightWall != null) { scene = s; break; }
            }
            float left, right; string source;
            if (scene != null) { left = scene.LeftWall.transform.position.x; right = scene.RightWall.transform.position.x; source = "walls"; }
            else
            {
                // Some rooms (the dungeon start room) have no wall objects: use the extent of the room's static
                // collision (colliders without a physics body, other than characters and placed objects).
                left = float.MaxValue; right = float.MinValue; int n = 0;
                foreach (var c in UnityEngine.Object.FindObjectsOfType<Collider2D>())
                {
                    if (c == null || !c.enabled || c.attachedRigidbody != null || !c.gameObject.activeInHierarchy) continue;
                    if (c.GetComponentInParent<BattleCharaData>() != null || c.GetComponentInParent<BattleObjectBehaviour>() != null) continue;
                    var b = c.bounds; left = Math.Min(left, b.min.x); right = Math.Max(right, b.max.x); n++;
                }
                if (n == 0 || right - left < 2) { how = $"no walls and no static collision ({(any != null ? "room scene present" : "no room scene")})"; return false; }
                source = $"static collision ({n} colliders)";
            }
            float mid = (left + right) / 2;
            var doors = Doorways();
            float y = at.y;
            float Clear(float x) { float m = float.MaxValue; foreach (var d in doors) m = Math.Min(m, Vector2.Distance(new Vector2(x, y), d)); return m; }
            float best = mid;
            for (float off = 0; off <= Math.Abs(right - left) / 2; off += 1f)
            {
                if (Clear(mid + off) >= DoorGap) { best = mid + off; break; }
                if (Clear(mid - off) >= DoorGap) { best = mid - off; break; }
            }
            at = new Vector3(best, at.y, at.z);
            how = $"{source} {left:F1}..{right:F1}, middle {mid:F1}, {doors.Count} doorways, nearest {(doors.Count > 0 ? Clear(best).ToString("F1") : "none")}";
            return true;
        }

        // Every frame, so nothing can leave the Noah off its pin for even one frame of the game's doorway checks.
        internal static void HoldPin()
        {
            var me = Native;
            if (me != null && !me.WasCollected) KeepPinned(me);
        }

        static void KeepPinned(BattleCharaData me)
        {
            var gm = ProbeBehaviour.Manager;
            if (gm == null || gm.WasCollected) return;
            var stage = gm.GetStageMng();
            bool free = stage != null && stage.GetDungeonId().IsValid() && gm.IsGameStarted() && !gm.IsLoading() &&
                        gm.mState.state == GameStateType.Main && gm.IsFreePlay() && !gm.GetStateTarget().IsReserve();
            if (!free) return;   // room entry, scenes and menus place the Noah natively
            var room = stage.GetCurrentMapKey();
            if (!havePin || pinnedFor != me.Pointer || room != pinnedRoom)
            {
                if (!ChoosePin(me, out var at, out var how))
                {
                    if (room != unpinnedRoom) { unpinnedRoom = room; ServerMode.Log($"Server Noah not pinned in {stage.GetCurrentMapId()}: {how}; it stays where the game placed it"); }
                    return;
                }
                pin = at; havePin = true; pinnedFor = me.Pointer; pinnedRoom = room; pinSettle = 0;
                ServerMode.Log($"Server Noah pinned in the middle of {stage.GetCurrentMapId()} at {at.x:F1},{at.y:F1} (entered at {me.transform.position.x:F1},{me.transform.position.y:F1}; {how})");
                Move(gm, me, pin);
                return;
            }
            // The game settles a moved character for a few frames (its own ground and gravity); the pin then takes
            // the settled height. After that, anything that moves the Noah is undone through the game's own warp.
            if (pinSettle < 10) { pinSettle++; if (pinSettle == 10) { pin = me.transform.position; ServerMode.Log($"Server Noah settled at its pin {pin.x:F1},{pin.y:F1}"); } return; }
            var off = me.transform.position - pin;
            if (Math.Abs(off.x) > 0.05f || Math.Abs(off.y) > 0.05f)
            {
                if (++pinReturns <= 5 || pinReturns % 50 == 0) ServerMode.Log($"Server Noah put back at its pin from {me.transform.position.x:F2},{me.transform.position.y:F2} ({pinReturns} times)");
                Move(gm, me, pin);
            }
        }

        // True while the current Noah has every collider and physics body switched off (readiness, S09).
        internal static bool KeptOut { get; private set; }

        internal static void Tick(float now)
        {
            var me = Native;
            if (me == null || me.WasCollected) { KeptOut = false; return; }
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
            KeptOut = total > 0;   // every collider and body was switched off just above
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

        internal static string Summary => $"hits ignored {hitsIgnored}, enemy turns skipped {thinksSkipped}, gold refused {goldRefused}, pickups refused {pickupsRefused}, put back at pin {pinReturns}, coin and mana gathering refused {gathersRefused}";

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

        // Coins and mana are particles that fly to a gatherer, the player character (PlayerCharaData), and call
        // its pickup. Refusing only the gold afterwards still removed the coins and left the game in its item-get
        // state for good (found 2026-12-17, Test-ServerStartup: state Get, play never free again). So the server
        // Noah reports no gathering position: coins and mana stay where they are, for players to collect.
        static int gathersRefused;
        [HarmonyPrefix, HarmonyPatch(typeof(PlayerCharaData), nameof(PlayerCharaData.Game_Gameplay_ItemParticleManager_Game_Gameplay_CoinParticleManager__IGatherer_GetPosition))]
        static bool NoCoinGathering(ref bool __result)
        {
            if (!ServerMode.Active) return true;
            gathersRefused++; __result = false; return false;
        }
        [HarmonyPrefix, HarmonyPatch(typeof(PlayerCharaData), nameof(PlayerCharaData.Game_Gameplay_ItemParticleManager_Game_Gameplay_ManaParticleManager__IGatherer_GetPosition))]
        static bool NoManaGathering(ref bool __result)
        {
            if (!ServerMode.Active) return true;
            gathersRefused++; __result = false; return false;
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
