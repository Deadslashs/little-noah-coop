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
    //   server -> game   N S 1 19 + attachment (8) + the report's counter (4)     that switch is on in the server's world
    // A game repeats its report until that answer or until it leaves the room: the player's own switch is on already, so a
    // report that was lost, or refused because the server was not ready for it yet, would never be made again.
    //
    // The idle server Noah is blocked from activating switches (ServerNoah.NoPickups + ActivateMHSwitch guard).
    // Validated player reports run through the complete native OnAction -> menu/event -> GenerateGroup sequence.
    // Enemy replication and combat outcomes follow in v0.5.2-b.
    internal static class ServerEncounters
    {
        internal const byte KindSwitch = 1, KindSwitchSuper = 2;
        internal const int Size = 58 + RoomAddress.Size;
        internal const float ReportMargin = 1.5f, TrackMargin = 3.0f;

        internal static bool Authorizing, ApplyingFromServer;
        internal static int IdleBlocked { get; private set; }

        // Pending validated MonsterHouseMenu element choice (Variant 2: MH_Switch_S)
        static IntKey128 pendingElement;
        static float pendingUntil;
        static bool pendingClicked;
        internal static bool HasPendingMenu => pendingElement.IsValid() && Time.realtimeSinceStartup <= pendingUntil;

        // ---- Client side: report native Monster House switch activations ----
        sealed class Report { internal byte[] Packet; internal float Next; internal int Tries; }
        static uint sent;
        static RoomAddress sentRoom;
        static readonly Dictionary<IntKey128, Report> open = new();   // by switch, in sentRoom; kept while the link is away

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
            if (!here.SameRoom(sentRoom)) { sentRoom = here; open.Clear(); }
            if (open.ContainsKey(placementId)) return;
            var pos = me.transform.position;
            var b = BuildPacket(RouteLink.Slot, kind, ++sent, pos.x, pos.y, placementId, elementId, here);
            if (!RouteLink.Cut) RouteLink.Post(b, true);
            open[placementId] = new Report { Packet = b, Next = Time.realtimeSinceStartup + .5f, Tries = RouteLink.Cut ? 0 : 1 };
            Plugin.L.LogInfo($"[encounters] reported {(kind == KindSwitchSuper ? "MH_Switch_S" : "MH_Switch")} {placementId}" +
                (elementId.IsValid() ? $" element={elementId}" : "") + $" in {here.Map} at {pos.x:F2},{pos.y:F2}");
        }

        // Step 12: apply a Monster House switch activation only after the server has activated it.
        internal static void SyncSwitchFromServer(GameManager gm, IntKey128 switchId, IntKey128 elementId)
        {
            if (gm == null || !switchId.IsValid()) return;
            var stage = gm.GetStageMng();
            if (stage != null && elementId.IsValid() && stage.GetCurrentMapElementId() != elementId)
                stage.SetElementId(elementId);
            var po = gm.GetPlacementObjMng()?.GetObjectBehavior(switchId)
                ?? FindSwitch(switchId, PlecementCategory.MH_Switch)
                ?? FindSwitch(switchId, PlecementCategory.MH_Switch_S);
            if (po == null || po.WasCollected || po.bActivate) return;
            ApplyingFromServer = true;
            try
            {
                po.ActivateMHSwitch(gm.GetPlayerCtrl()?.Character);
                Plugin.L.LogInfo($"[encounters] activated {po.Category} {switchId}" + (elementId.IsValid() ? $" element={elementId}" : "") + " from the server");
            }
            finally { ApplyingFromServer = false; }
        }

        // Every frame while this game has a room.
        internal static void Repeat(float now)
        {
            if (open.Count == 0) return;
            var here = PlayerLink.Here;
            if (here.Map.IsValid() && !here.SameRoom(sentRoom)) { open.Clear(); return; }
            if (RouteLink.Cut || !PlayerLink.InServerRoom) return;
            foreach (var r in open.Values)
            {
                if (now < r.Next) continue;
                r.Next = now + .5f; r.Tries++;
                RouteLink.Sign(r.Packet, 18); r.Packet[16] = (byte)RouteLink.Slot;   // this game may have connected anew
                RouteLink.Post(r.Packet, true);
            }
        }

        internal static void Answered(uint counter)
        {
            foreach (var r in open)
                if (BitConverter.ToUInt32(r.Value.Packet, 12) == counter)
                {
                    Plugin.L.LogInfo($"[encounters] the server has {r.Key} on, after {r.Value.Tries} report(s)");
                    open.Remove(r.Key);
                    return;
                }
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
        // The switches a player's accepted report has set going in this room. Only these may be activated on the server.
        internal static readonly HashSet<IntKey128> TriggeredInRoom = new();
        static IntKey128 pendingSwitch;

        internal static void ClearRoom()
        {
            blockedInRoom.Clear();
            TriggeredInRoom.Clear();
            pendingSwitch = pendingElement = default;
            pendingUntil = 0;
            pendingClicked = false;
        }

        // Nothing came of an accepted report: the switch is as if nobody had touched it.
        internal static void Release(IntKey128 placementId)
        {
            TriggeredInRoom.Remove(placementId);
            if (pendingSwitch == placementId) { pendingSwitch = pendingElement = default; pendingClicked = false; }
        }

        internal static void BeginSuperChoice(IntKey128 placementId, IntKey128 elementId, float now)
        {
            pendingSwitch = placementId;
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
                Release(pendingSwitch);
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
                if (!pendingClicked) Release(pendingSwitch);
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
        static bool BeforePlacementAction(PlacementObjectBehavior __instance, ref bool __result)
        {
            if (ServerMode.Active || __instance == null || __instance.WasCollected) return true;
            if (__instance.Category == PlecementCategory.MH_Switch && !__instance.bActivate && __instance.IsEnableAction())
            {
                if (PlayerLink.Active && PlayerLink.InServerRoom && !ApplyingFromServer)
                {
                    // Step 12: send the request to the server and wait for server confirmation before flipping locally
                    // so wav_mns never runs in a player's game ahead of the server.
                    ReportSwitch(KindSwitch, __instance.PlacementId, default);
                    __result = true;
                    return false;
                }
                ReportSwitch(KindSwitch, __instance.PlacementId, default);
            }
            return true;
        }

        [HarmonyPrefix, HarmonyPatch(typeof(MonsterHouseMenu), nameof(MonsterHouseMenu.OnClick))]
        static bool BeforeMonsterHouseClick(MonsterHouseMenu __instance, MonsterHouseSlot _slot)
        {
            if (ServerMode.Active || _slot == null || !_slot.ElementId.IsValid()) return true;
            var sw = FindActiveSwitchByCategory(PlecementCategory.MH_Switch_S);
            if (sw != null)
            {
                ReportSwitch(KindSwitchSuper, sw.PlacementId, _slot.ElementId);
                if (PlayerLink.Active && PlayerLink.InServerRoom && !ApplyingFromServer)
                {
                    // Close the element menu locally without setting StageManager.ElementId yet; the server sets it
                    // first and broadcasts the confirmed switch + element so ct0012/wav_mns never run early.
                    if (__instance != null)
                    {
                        __instance.DeactivateMenu();
                        __instance.bExit = true;
                    }
                    return false;
                }
            }
            return true;
        }

        [HarmonyPrefix, HarmonyPatch(typeof(PlacementObjectBehavior), nameof(PlacementObjectBehavior.ActivateMHSwitch))]
        static bool GuardActivateMHSwitch(PlacementObjectBehavior __instance)
        {
            var id = __instance != null ? __instance.PlacementId : default;
            if (!ServerMode.Active)
            {
                if (PlayerLink.Active && PlayerLink.InServerRoom && !ApplyingFromServer) return false;
                return true;
            }
            if (ServerNoah.StageAuditActive || ServerNoah.BossAuditActive || Authorizing || TriggeredInRoom.Contains(id)) return true;
            IdleBlocked++;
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
            if (s == null)
            {
                string off = NotTakingPart(from, packet, out int who);
                RefuseOutOfPlay(who, "encounter", "Encounters", "trigger", off);
                return;
            }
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
            if (ServerMode.CombatHeld) { Refuse("world is paused"); return; }
            if (!RoomAddress.Read(packet.AsSpan(58)).SameRoom(room)) { Refuse("from another room"); return; }

            float x = BitConverter.ToSingle(packet, 18), y = BitConverter.ToSingle(packet, 22);
            if (!float.IsFinite(x) || !float.IsFinite(y) || Math.Abs(x) > 10000 || Math.Abs(y) > 10000) { Refuse("no real position"); return; }

            var placementId = new IntKey128 { Value0 = BitConverter.ToUInt64(packet, 26), Value1 = BitConverter.ToUInt64(packet, 34) };
            var elementId = new IntKey128 { Value0 = BitConverter.ToUInt64(packet, 42), Value1 = BitConverter.ToUInt64(packet, 50) };
            if (kind == ServerEncounters.KindSwitchSuper && !ServerEncounters.ValidElement(elementId)) { Refuse("invalid element"); return; }

            var category = kind == ServerEncounters.KindSwitchSuper ? PlecementCategory.MH_Switch_S : PlecementCategory.MH_Switch;
            var po = placementId.IsValid() ? ServerEncounters.FindSwitch(placementId, category) : null;
            if (po == null) { Refuse("unknown encounter trigger"); return; }

            // On already: the answer ends the game's repeats.
            void On()
            {
                var b = new byte[16];
                Array.Copy(packet, b, 16); b[3] = 19;
                ServerSteam.Send(from, b);
            }
            uint counter = BitConverter.ToUInt32(packet, 12);
            void Duplicate() { if (!m.Encounters.Contains(counter)) Refuse("duplicate"); On(); }
            if (po.bActivate) { Duplicate(); return; }
            var waves = gm?.GetEnemyGenerator()?.mCurrentMapData?.ConfigData?.WaveList;
            if (waves != null && waves.TryGetValue(new IntKey128("wav_mns"), out var mnsWave) && mnsWave != null && mnsWave.bRun)
            {
                Duplicate();
                return;
            }
            // Under way, but not on yet: the game asks again.
            if (ServerEncounters.TriggeredInRoom.Contains(placementId) || ServerEncounters.HasPendingMenu) return;

            if (!ServerEncounters.InsideSwitch(x, y, po, ServerEncounters.ReportMargin)) { Refuse("outside trigger boundary"); return; }
            // Once seen at the switch with this very report, the player may walk on while the report is repeated.
            if (!m.Encounters.Contains(counter) && !ServerEncounters.InsideSwitch(m.Pos.x, m.Pos.y, po, ServerEncounters.TrackMargin)) { Refuse("player position outside trigger"); return; }
            m.Encounters.Add(counter);
            if (!po.IsEnable() || !po.IsEnableAction()) { Refuse("trigger not active in room"); return; }

            // Run the complete native OnAction path (MH_Switch -> evs_mh01 -> wav_mns; MH_Switch_S -> MonsterHouseMenu -> element -> ActivateMHSwitch -> evs_mh01 -> wav_mns).
            ServerEncounters.TriggeredInRoom.Add(placementId);
            if (kind == ServerEncounters.KindSwitchSuper) ServerEncounters.BeginSuperChoice(placementId, elementId, now);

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
                ServerEncounters.Release(placementId);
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
