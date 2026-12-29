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
        static int bodiesOff, hitsIgnored, thinksSkipped, goldRefused, pickupsRefused, roomMovesRefused;
        internal static bool AuthorizedMove;
        internal static int RoomMovesRefused => roomMovesRefused;
        internal static void RunAuthorized(Action act)
        {
            bool prev = AuthorizedMove;
            AuthorizedMove = true;
            try { act(); }
            finally { AuthorizedMove = prev; }
        }
        static IntPtr parked;
        static float nextReport;

        static BattleCharaData Native => ProbeBehaviour.Manager is { } gm && !gm.WasCollected ? gm.GetPlayerCtrl()?.Character : null;
        static bool IsNative(BattleCharaData c) => c != null && Native is { } me && c.Pointer == me.Pointer;

        // A living player who takes part and is in the room (v0.5.2-b step 05): only then do the enemies think.
        internal static bool AnyPlayerPresent => ServerSlots.AnyEligible();
        // Only the isolated test driver enables this override. It grants no player presence.
        internal static bool BossAuditActive { get; set; }
        // Step 02 isolated save audit only: true for the duration of one driver call that opens a chest natively.
        internal static bool SaveAuditOpening { get; set; }
        // Step 14 isolated stage audit only (S03): the test driver plays the server's Noah through one stage with
        // controlled inputs, so it keeps its colliders and physics body and is not pinned (doorways, waves and the
        // run's starting supply then work natively). Hits on it stay ignored and it still collects nothing.
        // Only the test driver sets this, and only in an isolated server copy and profile.
        internal static bool StageAuditActive { get; set; }

        // Doorways (the game's door placements, target ids door_N, and door objects) send the player character to
        // the next room by position alone, with every collider off (found 2026-12-17, Test-ServerStartup: the
        // server Noah moved onto door_0 reserved a room jump in the same frame). The room's entry point is next to
        // a doorway. So once play is free in a room, the Noah is pinned in the middle of the room, between its
        // walls and clear of every doorway, and put back there whenever anything moves it.
        // The game moves the player character through a doorway when it enters the doorway's function point
        // (trigger FuncitonPointIn door_N), a zone of the point's width: door_1 of ma_0101_A_gol, at x 5.0 and
        // 1.0 wide, fired at x 4.5 and 5.5 (2026-12-17). Door placements and stage-exit doors are kept clear too,
        // as zones of half their width, at least DoorReach. The pin keeps DoorGap outside every zone.
        internal const float DoorReach = .5f, DoorGap = 1f;
        static IntPtr pinnedFor; static IntKey128 pinnedRoom; static Vector3 pin; static bool havePin;
        internal static Vector3? Pin => havePin ? pin : (Vector3?)null;
        static int pinReturns, pinSettle;
        static IntKey128 unpinnedRoom;

        static void Move(GameManager gm, BattleCharaData me, Vector3 to)
        {
            var pc = gm.GetPlayerCtrl();
            if (pc != null) pc.Warp(to, false); else me.transform.position = to;
        }

        struct Doorway { public string Name; public Vector3 At; public float Half, Side, Width; }
        static System.Collections.Generic.List<Doorway> Doorways()
        {
            var list = new System.Collections.Generic.List<Doorway>();
            foreach (var p in UnityEngine.Object.FindObjectsOfType<PlacementObjectBehavior>())
                if (p != null && p.gameObject.activeInHierarchy && p.GetTargetId().ToString().StartsWith("door"))
                    list.Add(new Doorway { Name = p.GetTargetId().ToString(), At = p.transform.position, Half = Math.Max(DoorReach, p.GetWidth() / 2), Side = p.GetOffsetSide(), Width = p.GetWidth() });
            foreach (var d in UnityEngine.Object.FindObjectsOfType<DoorObjectBehavior>())
                if (d != null && d.gameObject.activeInHierarchy)
                    list.Add(new Doorway { Name = d.GetTargetId().ToString(), At = d.transform.position, Half = Math.Max(DoorReach, d.GetWidth() / 2), Side = d.GetOffsetSide(), Width = d.GetWidth() });
            // Some doorways are function points with a door ID (door_1 of ma_0101_A_gol fired as FuncitonPointIn).
            foreach (var p in UnityEngine.Object.FindObjectsOfType<FunctionPointBehavior>())
                if (p != null && p.gameObject.activeInHierarchy && p.GetTargetId().ToString().StartsWith("door"))
                    list.Add(new Doorway { Name = "point " + p.GetTargetId(), At = p.transform.position, Half = Math.Max(DoorReach, p.GetWidth() / 2), Side = p.GetOffsetSide(), Width = p.GetWidth() });
            foreach (var p in UnityEngine.Object.FindObjectsOfType<MapFunctionPointBehavior>())
                if (p != null && p.gameObject.activeInHierarchy && p.GetTargetId().ToString().StartsWith("door"))
                    list.Add(new Doorway { Name = "map point " + p.GetTargetId(), At = p.transform.position, Half = Math.Max(DoorReach, p.GetWidth() / 2), Side = p.GetOffsetSide(), Width = p.GetWidth() });
            return list;
        }
        // Distance from x to the nearest doorway zone (0 inside one); float.MaxValue with no doorway.
        static float DoorClearance(System.Collections.Generic.List<Doorway> doors, float x)
        {
            float m = float.MaxValue;
            foreach (var d in doors) m = Math.Min(m, Math.Max(0, Math.Abs(x - d.At.x) - d.Half));
            return m;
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
            float Clear(float x) => DoorClearance(doors, x);
            float best = mid, most = Clear(mid);
            for (float off = 0; off <= Math.Abs(right - left) / 2; off += .5f)
            {
                foreach (var x in new[] { mid + off, mid - off })
                {
                    if (x < Math.Min(left, right) || x > Math.Max(left, right)) continue;
                    float c = Clear(x);
                    if (c >= DoorGap) { best = x; most = c; goto found; }
                    if (c > most) { best = x; most = c; }
                }
            }
            found:
            at = new Vector3(best, at.y, at.z);
            var list = new System.Collections.Generic.List<string>();
            foreach (var d in doors) list.Add($"{d.Name} {d.At.x:F1}±{d.Half:F1} (width {d.Width:F1}, side offset {d.Side:F1})");
            how = $"{source} {left:F1}..{right:F1}, middle {mid:F1}, {doors.Count} doorways [{string.Join(", ", list)}], clearance {(doors.Count > 0 ? Clear(best).ToString("F1") : "none")}";
            if (doors.Count > 0 && Clear(best) < DoorGap) how += " (no spot clears every doorway by the full gap; the clearest kept)";
            return true;
        }

        // Every frame, so nothing can leave the Noah off its pin for even one frame of the game's doorway checks.
        internal static void HoldPin()
        {
            if (StageAuditActive) return;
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
            KeptOut = false;   // v0.5.1-b step 03: true again only once this pass has switched everything off
            var me = Native;
            if (me == null || me.WasCollected) return;
            if (StageAuditActive)
            {
                KeptOut = false;
                if (parked != me.Pointer) { parked = me.Pointer; ServerMode.Log($"Stage audit: the server Noah plays under test control and keeps its colliders ({me.gameObject.name})"); }
                return;
            }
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
            if (now >= nextReport && (hitsIgnored + thinksSkipped + goldRefused + pickupsRefused + getsRefused) > 0)
            {
                nextReport = now + 20;
                ServerMode.Log($"Server Noah: hits ignored {hitsIgnored}, enemy turns skipped {thinksSkipped}, gold refused {goldRefused}, pickups refused {pickupsRefused}, gets refused {getsRefused}, colliders switched off {bodiesOff}");
            }
        }

        internal static string Summary => $"hits ignored {hitsIgnored}, enemy turns skipped {thinksSkipped}, gold refused {goldRefused}, pickups refused {pickupsRefused}, put back at pin {pinReturns}, coin and mana gathering refused {gathersRefused}, gets refused {getsRefused}, room moves refused {roomMovesRefused}";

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
        // its pickup. Refusing only the gold afterwards still removed the coins from the room (2026-12-17,
        // Test-ServerStartup). So the server Noah reports no gathering position: coins and mana stay where they
        // are, for players to collect.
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

        // Item and summon gets (state Get or GetItem) are reserved by the player character's position as well as
        // by its actions: in the dungeon start room the run's starting supply, three summons, is granted to the
        // player character 0.5 units right of the room's middle, with no map trigger, menu or placement involved
        // (2026-12-17, GetProbe: GetTarget, summons sm_ChrRat0, sm_ChrLut0, sm_ChrJan0, auto-setting on). On the
        // server the get never finished and play stayed in state Get. Nobody plays the server Noah, so it takes
        // nothing: every get is refused before the game reserves it, and the supply stays for the players.
        static int getsRefused;
        static IntKey128 getRefusedRoom;
        [HarmonyPrefix, HarmonyPatch(typeof(GameStateTarget), nameof(GameStateTarget.Reserve))]
        static bool NoGets(BaseStateTarget _target)
        {
            if (!ServerMode.Active || SaveAuditOpening || BossAuditActive || _target == null) return true;
            var get = _target.TryCast<GetTarget>();
            var item = get == null ? _target.TryCast<GetItemTarget>() : null;
            if (get == null && item == null) return true;
            getsRefused++;
            var room = ProbeBehaviour.Manager?.GetStageMng()?.GetCurrentMapId() ?? default;
            if (getsRefused == 1 || room != getRefusedRoom)
            {
                getRefusedRoom = room;
                string what;
                if (get != null)
                {
                    var smn = new System.Collections.Generic.List<string>();
                    if (get.SmnIds != null) foreach (var id in get.SmnIds) smn.Add(id.ToString());
                    what = $"summons [{string.Join(", ", smn)}] placement {get.PlacementId}";
                }
                else what = $"item at placement {item.PlacementId}";
                var me = Native;
                ServerMode.Log($"Server Noah refused a get in {room}: {what}, at {(me != null ? me.transform.position.x.ToString("F1") : "?")}. It stays for the players");
            }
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
            if (!ServerMode.Active || SaveAuditOpening || ServerEncounters.Authorizing) return true;
            pickupsRefused++;
            return false;
        }

        // v0.5.2-b step 12: refuse any room/stage/warp transition on the server that NoahCoop did not ask for,
        // while keeping all native scripted moves working:
        //   - initial startup/load (GameManager.StartGame, !IsGameStarted || IsLoading);
        //   - native state-machine & cutscene transitions outside Main (EnterDungeon, EnterStage, NextStage, Event, PhaseUpdate, Dead, LoadResult);
        //   - explicit stage/dungeon/save load jump targets (bEnterDungeon || bEnterStage || bLoadData).
        // Prevents the inactive server Noah from ever triggering a doorway (FuncitonPointIn door_N, DoorIn) or map jump.
        [HarmonyPrefix, HarmonyPatch(typeof(GameStateTarget), nameof(GameStateTarget.Reserve))]
        static bool GuardRoomMove(BaseStateTarget __0)
        {
            if (!ServerMode.Active || ServerMode.MakingTemplate || StageAuditActive || BossAuditActive || AuthorizedMove || __0 == null) return true;
            if (__0.Type is not (StateTargetType.MapJump or StateTargetType.NextStage or StateTargetType.Warp)) return true;
            var gm = ProbeBehaviour.Manager;
            if (gm == null || gm.WasCollected || !gm.IsGameStarted() || gm.IsLoading()) return true;
            if (gm.mState.state != GameStateType.Main) return true;
            var mj = __0.TryCast<MapJumpTarget>();
            if (mj != null && (mj.bEnterDungeon || mj.bEnterStage || mj.bLoadData)) return true;
            roomMovesRefused++;
            var stage = gm.GetStageMng();
            string where = stage != null && stage.GetDungeonId().IsValid() ? $"{stage.GetStageId()}/{stage.GetCurrentMapId()}/{stage.GetCurrentMapKey()}" : "town";
            var me = Native;
            string pos = me != null ? $"{me.transform.position.x:F2},{me.transform.position.y:F2}" : "?";
            ServerMode.Log($"Server Noah refused an unauthorized room change ({__0.Type}) in {where} at {pos} ({roomMovesRefused} times)");
            return false;
        }
    }
}
