using System;
using System.Collections.Generic;
using Game;
using Game.Database;
using GR;
using HarmonyLib;
using UnityEngine;

namespace NoahCoop
{
    // v0.5.1-b step 11 (D7): triggering encounters beyond the server's camera.
    // Native investigation of the installed game's GenerateConfigData (848 rows) and trigger tables showed:
    //  - Regular combat rooms start wave 1 via WaveRunCondition.Init on room entry (even beyond the server's camera),
    //    and follow-up waves via NextFromAnd / NextFromOr when earlier waves die. Zero shipped rows use InFuncPoint.
    //  - The player-activated encounters in the installed game are the two Monster House switch variants:
    //      1. MH_Switch   (Crystal_MH / Treasure_MH):  OnAction -> ct0009 (Event/evs_mh01) -> ct0009_1 (GenerateGroup/wav_mns)
    //      2. MH_Switch_S (Treasure_S_MH):             OnAction -> ct0011 (Menu/MonsterHouseMenu) -> OnClick(element)
    //                                                  -> ct0012 (IsRoomElement -> ActivateMHSwitch) -> ct0012_1 (evs_mh01) -> ct0012_2 (wav_mns)
    //
    // Protocol (reliable):
    //   game -> server   N S 1 18 + attachment (8) + counter (4) + player number (1) + kind (1: 1=MH_Switch, 2=MH_Switch_S)
    //                    + x (4) + y (4) + placementId (16) + elementId (16) + room (RoomAddress, 92)
    //
    // The idle server Noah is blocked from activating switches (ServerNoah.NoPickups + ActivateMHSwitch guard).
    // Validated player reports run through the complete native OnAction -> menu/event -> GenerateGroup sequence.
    // Enemy replication and combat outcomes follow in v0.5.2-b.
    internal static class ServerEncounters
    {
        internal const byte KindSwitch = 1, KindSwitchSuper = 2;
        internal const int Size = 58 + RoomAddress.Size;
        internal const float ReportMargin = 1.5f, TrackMargin = 3.0f;

        internal static bool Authorizing;
        internal static bool AuthorizedInRoom;
        internal static int IdleBlocked { get; private set; }

        // Pending validated MonsterHouseMenu element choice (Variant 2: MH_Switch_S)
        static IntKey128 pendingElement;
        static float pendingUntil;
        static bool pendingClicked;
        internal static bool HasPendingMenu => pendingElement.IsValid() && Time.realtimeSinceStartup <= pendingUntil;

        // ---- Client side: report native Monster House switch activations ----
        static uint sent;
        static RoomAddress sentRoom;
        static readonly HashSet<IntKey128> sentInRoom = new();

        internal static void ResetClient() { sentRoom = default; sentInRoom.Clear(); }

        internal static byte[] BuildPacket(int slot, byte kind, uint counter, float x, float y, IntKey128 placementId, IntKey128 elementId, RoomAddress room)
        {
            var b = new byte[Size];
            RouteLink.Sign(b, 18);
            BitConverter.GetBytes(counter).CopyTo(b, 12);
            b[16] = (byte)slot;
            b[17] = kind;
            BitConverter.GetBytes(x).CopyTo(b, 18);
            BitConverter.GetBytes(y).CopyTo(b, 22);
            BitConverter.GetBytes(placementId.Value0).CopyTo(b, 26);
            BitConverter.GetBytes(placementId.Value1).CopyTo(b, 34);
            BitConverter.GetBytes(elementId.Value0).CopyTo(b, 42);
            BitConverter.GetBytes(elementId.Value1).CopyTo(b, 50);
            room.Write(b.AsSpan(58));
            return b;
        }

        static void ReportSwitch(byte kind, IntKey128 placementId, IntKey128 elementId)
        {
            if (ServerMode.Active || !PlayerLink.Active || !PlayerLink.InServerRoom || !placementId.IsValid()) return;
            var gm = ProbeBehaviour.Manager;
            var me = gm == null || gm.WasCollected ? null : gm.GetPlayerCtrl()?.Character;
            var here = PlayerLink.Here;
            if (me == null || !here.Dungeon.IsValid() || !here.Map.IsValid()) return;
            if (!here.SameRoom(sentRoom)) { sentRoom = here; sentInRoom.Clear(); }
            if (!sentInRoom.Add(placementId)) return;
            var pos = me.transform.position;
            var b = BuildPacket(RouteLink.Slot, kind, ++sent, pos.x, pos.y, placementId, elementId, here);
            RouteLink.Post(b, true);
            Plugin.L.LogInfo($"[encounters] reported {(kind == KindSwitchSuper ? "MH_Switch_S" : "MH_Switch")} {placementId}" +
                (elementId.IsValid() ? $" element={elementId}" : "") + $" in {here.Map} at {pos.x:F2},{pos.y:F2}");
        }

        // ---- Native switch lookup & geometry ----
        internal static PlacementObjectBehavior FindSwitch(IntKey128 placementId, PlecementCategory category)
        {
            foreach (var po in UnityEngine.Object.FindObjectsOfType<PlacementObjectBehavior>())
                if (po != null && !po.WasCollected && po.gameObject.activeInHierarchy && po.Category == category && po.PlacementId == placementId)
                    return po;
            return null;
        }

        static PlacementObjectBehavior FindActiveSwitchByCategory(PlecementCategory category)
        {
            foreach (var po in UnityEngine.Object.FindObjectsOfType<PlacementObjectBehavior>())
                if (po != null && !po.WasCollected && po.gameObject.activeInHierarchy && po.Category == category && !po.bActivate)
                    return po;
            return null;
        }

        internal static bool InsideSwitch(float px, float py, PlacementObjectBehavior po, float margin)
        {
            var pos = po.transform.position;
            float cx = pos.x + po.GetOffsetSide();
            float cy = pos.y + po.GetOffsetHeight();
            float halfW = Math.Max(1.0f, po.GetWidth() * 0.5f);
            float height = Math.Max(2.0f, po.GetHeight());
            return Math.Abs(px - cx) <= halfW + margin && py >= cy - height * 0.5f - margin && py <= cy + height + margin;
        }

        internal static bool ValidElement(IntKey128 elementId) =>
            elementId.IsValid() && (elementId == StageManager.ElementIdFire || elementId == StageManager.ElementIdIce || elementId == StageManager.ElementIdWind);

        internal static bool InServerCamera(Vector3 worldPos)
        {
            var cam = Camera.main;
            if (cam == null) return false;
            var vp = cam.WorldToViewportPoint(worldPos);
            return vp.z > 0 && vp.x >= 0f && vp.x <= 1f && vp.y >= 0f && vp.y <= 1f;
        }

        // ---- Server room state & MonsterHouseMenu driver ----
        static readonly HashSet<IntKey128> blockedInRoom = new();
        internal static readonly HashSet<IntKey128> TriggeredInRoom = new();

        internal static void ClearRoom()
        {
            blockedInRoom.Clear();
            TriggeredInRoom.Clear();
            AuthorizedInRoom = false;
            pendingElement = default;
            pendingUntil = 0;
            pendingClicked = false;
        }

        internal static void BeginSuperChoice(IntKey128 elementId, float now)
        {
            pendingElement = elementId;
            pendingUntil = now + 15f;
            pendingClicked = false;
        }

        internal static void HandleMenu(MonsterHouseMenu menu)
        {
            if (menu == null || !HasPendingMenu || pendingClicked || menu.state != BaseMenu.State.Opened) return;
            MonsterHouseSlot chosen = null;
            foreach (var slot in new[] { menu.FireSlot, menu.IceSlot, menu.WindSlot })
                if (slot != null && slot.ElementId == pendingElement) { chosen = slot; break; }
            if (chosen == null)
            {
                ServerMode.Log($"Encounters: MonsterHouseMenu has no slot for element {pendingElement}; clearing pending choice");
                pendingElement = default;
                return;
            }
            pendingClicked = true;
            ServerMode.Log($"Encounters: applying validated MonsterHouseMenu choice {pendingElement}");
            menu.OnClick(chosen);
        }

        internal static void Tick(float now)
        {
            if (!ServerMode.Active || !pendingElement.IsValid()) return;
            if (now > pendingUntil)
            {
                ServerMode.Log($"Encounters: MonsterHouseMenu choice {pendingElement} timed out");
                pendingElement = default;
                pendingClicked = false;
                return;
            }
            var menu = UnityEngine.Object.FindObjectOfType<MonsterHouseMenu>();
            if (menu == null || menu.state == BaseMenu.State.Closed)
            {
                if (pendingClicked) { pendingElement = default; pendingClicked = false; }
                return;
            }
            HandleMenu(menu);
        }

        // ---- Harmony hooks: native MH_Switch / MH_Switch_S paths only ----
        [HarmonyPrefix, HarmonyPatch(typeof(PlacementObjectBehavior), nameof(PlacementObjectBehavior.OnAction))]
        static void BeforePlacementAction(PlacementObjectBehavior __instance)
        {
            if (ServerMode.Active || __instance == null || __instance.WasCollected) return;
            if (__instance.Category == PlecementCategory.MH_Switch && !__instance.bActivate && __instance.IsEnableAction())
                ReportSwitch(KindSwitch, __instance.PlacementId, default);
        }

        [HarmonyPrefix, HarmonyPatch(typeof(MonsterHouseMenu), nameof(MonsterHouseMenu.OnClick))]
        static void BeforeMonsterHouseClick(MonsterHouseSlot _slot)
        {
            if (ServerMode.Active || _slot == null || !_slot.ElementId.IsValid()) return;
            var sw = FindActiveSwitchByCategory(PlecementCategory.MH_Switch_S);
            if (sw != null) ReportSwitch(KindSwitchSuper, sw.PlacementId, _slot.ElementId);
        }

        [HarmonyPrefix, HarmonyPatch(typeof(PlacementObjectBehavior), nameof(PlacementObjectBehavior.ActivateMHSwitch))]
        static bool GuardActivateMHSwitch(PlacementObjectBehavior __instance)
        {
            if (!ServerMode.Active || ServerNoah.StageAuditActive || ServerNoah.BossAuditActive || Authorizing || AuthorizedInRoom) return true;
            IdleBlocked++;
            var id = __instance != null ? __instance.PlacementId : default;
            if (blockedInRoom.Add(id))
                ServerMode.Log($"Encounters: idle server Noah did not activate Monster House switch {id}");
            return false;
        }
    }

    internal static partial class ServerSlots
    {
        internal static void Encounter(ulong from, byte[] packet)
        {
            var s = Holder(from, packet);
            if (s == null) return;
            float now = Time.realtimeSinceStartup;
            var m = Of(s);
            var gm = Manager;

            string Refuse(string why)
            {
                string key = "encounter " + why;
                m.Refused.TryGetValue(key, out int n);
                m.Refused[key] = n + 1;
                if (n < 5) ServerMode.Log($"Encounters: refused trigger from {Name(s)}: {why}");
                return why;
            }

            if (packet[16] != s.Number) { Refuse(packet[16] is 1 or 2 ? $"for P{packet[16]}'s character" : "for no player's character"); return; }
            byte kind = packet[17];
            if (kind is not (ServerEncounters.KindSwitch or ServerEncounters.KindSwitchSuper)) { Refuse("unknown trigger kind"); return; }
            if (!haveRoom || !room.Dungeon.IsValid()) { Refuse("not in a run room"); return; }
            if (!InRoom(s, now)) { Refuse("player not in room"); return; }
            if (!RoomAddress.Read(packet.AsSpan(58)).SameRoom(room)) { Refuse("from another room"); return; }

            float x = BitConverter.ToSingle(packet, 18), y = BitConverter.ToSingle(packet, 22);
            if (!float.IsFinite(x) || !float.IsFinite(y) || Math.Abs(x) > 10000 || Math.Abs(y) > 10000) { Refuse("no real position"); return; }

            var placementId = new IntKey128 { Value0 = BitConverter.ToUInt64(packet, 26), Value1 = BitConverter.ToUInt64(packet, 34) };
            var elementId = new IntKey128 { Value0 = BitConverter.ToUInt64(packet, 42), Value1 = BitConverter.ToUInt64(packet, 50) };
            if (kind == ServerEncounters.KindSwitchSuper && !ServerEncounters.ValidElement(elementId)) { Refuse("invalid element"); return; }

            var category = kind == ServerEncounters.KindSwitchSuper ? PlecementCategory.MH_Switch_S : PlecementCategory.MH_Switch;
            var po = placementId.IsValid() ? ServerEncounters.FindSwitch(placementId, category) : null;
            if (po == null) { Refuse("unknown encounter trigger"); return; }

            // Duplicate check: already activated, already recorded in this room, menu pending, or wav_mns already running.
            if (po.bActivate || ServerEncounters.TriggeredInRoom.Contains(placementId) || ServerEncounters.HasPendingMenu)
            {
                Refuse("duplicate");
                return;
            }
            var waves = gm?.GetEnemyGenerator()?.mCurrentMapData?.ConfigData?.WaveList;
            if (waves != null && waves.TryGetValue(new IntKey128("wav_mns"), out var mnsWave) && mnsWave != null && mnsWave.bRun)
            {
                Refuse("duplicate");
                return;
            }

            if (!po.IsEnable() || !po.IsEnableAction()) { Refuse("trigger not active in room"); return; }
            if (!ServerEncounters.InsideSwitch(x, y, po, ServerEncounters.ReportMargin)) { Refuse("outside trigger boundary"); return; }
            if (!ServerEncounters.InsideSwitch(m.Pos.x, m.Pos.y, po, ServerEncounters.TrackMargin)) { Refuse("player position outside trigger"); return; }

            // Run the complete native OnAction path (MH_Switch -> evs_mh01 -> wav_mns; MH_Switch_S -> MonsterHouseMenu -> element -> ActivateMHSwitch -> evs_mh01 -> wav_mns).
            ServerEncounters.TriggeredInRoom.Add(placementId);
            ServerEncounters.AuthorizedInRoom = true;
            if (kind == ServerEncounters.KindSwitchSuper) ServerEncounters.BeginSuperChoice(elementId, now);

            bool ok = false;
            ServerEncounters.Authorizing = true;
            try
            {
                var param = new TargetActionParam();
                ok = po.OnAction(s.Chara ?? gm?.GetPlayerCtrl()?.Character, ref param);
            }
            finally { ServerEncounters.Authorizing = false; }

            if (!ok)
            {
                ServerEncounters.TriggeredInRoom.Remove(placementId);
                if (kind == ServerEncounters.KindSwitchSuper) ServerEncounters.ClearRoom();
                Refuse("native action refused");
                return;
            }

            m.EncountersAccepted++;
            var pos = po.transform.position;
            var serverNoah = ServerNoah.Pin ?? gm?.GetPlayerCtrl()?.Character?.transform.position ?? Vector3.zero;
            float dist = Vector2.Distance(new Vector2(pos.x, pos.y), new Vector2(serverNoah.x, serverNoah.y));
            bool inCam = ServerEncounters.InServerCamera(pos);
            string elemText = kind == ServerEncounters.KindSwitchSuper ? $" element={elementId}" : "";
            ServerMode.Log(FormattableString.Invariant(
                $"Encounters: {Name(s)} activated {category} {placementId}{elemText} in {room.Map} at {x:F2},{y:F2} (dist {dist:F1} from server Noah, inCamera={inCam})"));
        }
    }
}
