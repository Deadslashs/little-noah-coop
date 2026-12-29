using System;
using System.Collections.Generic;
using System.Globalization;
using System.Linq;
using System.Reflection;
using System.Text;
using Game;
using Game.Database;
using GR;
using HarmonyLib;
using UnityEngine;

// v0.5.1-b step 11 (D7), QA only: inspect native Monster House switches (MH_Switch and MH_Switch_S),
// out-of-camera Init enemy AI state, and test server-validated activation, invalid/duplicate rejection, and idle-Noah blocking.
internal static class EncounterAudit
{
    static Type Mod(string name) => Type.GetType("NoahCoop." + name + ", NoahCoop", false);
    static object S(string type, string field) => Mod(type) is { } t ? AccessTools.Field(t, field)?.GetValue(null) : null;
    static object P(string type, string name) => Mod(type) is { } t ? AccessTools.Property(t, name)?.GetValue(null) : null;
    static bool Server => (bool)P("ServerMode", "Active");
    static void Log(string s) => DriverLoop.Log("encounter: " + s);
    static string F(float v) => v.ToString("F2", CultureInfo.InvariantCulture);

    static object Motion(int i, string field)
    {
        var s = ((Array)S("ServerSlots", "motions")).GetValue(i);
        return AccessTools.Field(s.GetType(), field).GetValue(s);
    }

    static PlacementObjectBehavior FindSwitch(string idStr)
    {
        var id = new IntKey128(idStr);
        foreach (var po in UnityEngine.Object.FindObjectsOfType<PlacementObjectBehavior>())
            if (po != null && !po.WasCollected && po.gameObject.activeInHierarchy && po.PlacementId == id &&
                po.Category is PlecementCategory.MH_Switch or PlecementCategory.MH_Switch_S)
                return po;
        return null;
    }

    static void Scan()
    {
        var gm = DriverLoop.Gm;
        var st = gm?.GetStageMng();
        var gen = gm?.GetEnemyGenerator();
        var cfg = gen?.mCurrentMapData?.ConfigData;
        var me = gm?.GetPlayerCtrl()?.Character;
        var cam = Camera.main;
        string camRange = "none";
        if (cam != null)
        {
            var left = cam.ViewportToWorldPoint(new Vector3(0, 0.5f, Math.Abs(cam.transform.position.z)));
            var right = cam.ViewportToWorldPoint(new Vector3(1, 0.5f, Math.Abs(cam.transform.position.z)));
            camRange = $"{F(left.x)}..{F(right.x)}";
        }
        var curMap = st?.mCurrentMapData;
        var sb = new StringBuilder();
        sb.Append($"scan role={(Server ? "server" : "P" + P("RouteLink", "Slot"))} stage={st?.GetStageId()} map={st?.GetCurrentMapId()} key={st?.GetCurrentMapKey()} seed={st?.GetDungeonSeed()} ");
        sb.Append($"content={(curMap != null ? curMap.contentType.ToString() : "none")} elem={(curMap != null && curMap.ElementId.IsValid() ? curMap.ElementId.ToString() : "none")} ");
        sb.Append($"noah={(me != null ? $"{F(me.transform.position.x)},{F(me.transform.position.y)}" : "none")} camX={camRange} state={gm?.mState.state}");
        if (Server)
        {
            var r1 = ((IEnumerable<KeyValuePair<string, int>>)Motion(0, "Refused")).Where(kv => kv.Key.StartsWith("encounter")).Select(kv => kv.Key.Replace(' ', '-') + ":" + kv.Value);
            var r2 = ((IEnumerable<KeyValuePair<string, int>>)Motion(1, "Refused")).Where(kv => kv.Key.StartsWith("encounter")).Select(kv => kv.Key.Replace(' ', '-') + ":" + kv.Value);
            var trig = ((IEnumerable<IntKey128>)S("ServerEncounters", "TriggeredInRoom")).Select(k => k.ToString());
            sb.Append($" accepted1={Motion(0, "EncountersAccepted")} accepted2={Motion(1, "EncountersAccepted")} idleBlocked={P("ServerEncounters", "IdleBlocked")}");
            sb.Append($" triggered=[{string.Join(",", trig)}] refused1=[{string.Join(",", r1)}] refused2=[{string.Join(",", r2)}]");
        }
        Log(sb.ToString());

        if (cfg?.WaveList != null)
        {
            foreach (var kv in cfg.WaveList)
            {
                var w = kv.Value;
                if (w == null) continue;
                int total = 0, spawned = 0;
                if (cfg.GenerateList != null)
                    foreach (var g in cfg.GenerateList)
                        if (g.Value != null && g.Value.Data.WaveGroupId == kv.Key)
                        {
                            total++;
                            if (g.Value.State != EnemyGenerator.PopState.None) spawned++;
                        }
                Log($"wave id={kv.Key} cond={w.Data.RunCondition} run={w.bRun} pop={w.bPoped} end={w.bEnd} enemies={spawned}/{total}");
            }
        }
        var ec = gm?.GetEnemyCtrl();
        if (ec?.Enemies != null)
        {
            foreach (var kv in ec.Enemies)
            {
                var ai = kv.Value?.TryCast<AiCompornent>();
                var ch = kv.Value?.GetCharaData();
                if (ch == null) continue;
                var p = ch.transform.position;
                bool inCam = ai != null && ai.IsInCamera();
                bool vpInCam = cam != null && cam.WorldToViewportPoint(p) is var evp && evp.z > 0 && evp.x >= 0 && evp.x <= 1 && evp.y >= 0 && evp.y <= 1;
                Log($"enemy name={ch.gameObject.name} at={F(p.x)},{F(p.y)} inCam={inCam} vpInCam={vpInCam} cond={(ai != null ? ai.mCurrentCondition.ToString() : "?")} act={(ai != null ? ai.mCurrentActionType.ToString() : "?")} atk={(ai != null ? ai.bEnableAttack.ToString() : "?")} disc={(ai != null ? ai.mDiscoveryCollider.IsValid().ToString() : "?")}");
            }
        }
        foreach (var po in UnityEngine.Object.FindObjectsOfType<PlacementObjectBehavior>())
        {
            if (po == null || po.WasCollected) continue;
            if (po.Category is PlecementCategory.MH_Switch or PlecementCategory.MH_Switch_S)
            {
                var p = po.transform.position;
                float dist = me != null ? Vector2.Distance(new Vector2(p.x, p.y), new Vector2(me.transform.position.x, me.transform.position.y)) : -1f;
                bool inCam = cam != null && cam.WorldToViewportPoint(p) is var vp && vp.z > 0 && vp.x >= 0 && vp.x <= 1 && vp.y >= 0 && vp.y <= 1;
                Log($"mhswitch id={po.PlacementId} cat={po.Category} act={po.bActivate} en={po.IsEnable()}/{po.IsEnableAction()} at={F(p.x)},{F(p.y)} size={F(po.GetWidth())}x{F(po.GetHeight())} dist={F(dist)} inCam={inCam}");
            }
        }
        Log("scan done");
    }

    static void Rooms()
    {
        var st = DriverLoop.Gm?.GetStageMng();
        if (st?.mapList == null) { Log("rooms none"); return; }
        foreach (var kv in st.mapList)
        {
            var m = kv.Value;
            if (m == null) continue;
            Log($"room stage={st.GetStageId()} key={m.mapKey} map={m.mapId} content={m.contentType} mh={m.IsMonsterHouse()} mhs={m.IsMonsterHouse_S()} clear={m.bClearContent}");
        }
        Log("rooms done");
    }

    static void Jump(string keyStr)
    {
        var gm = DriverLoop.Gm;
        var st = gm?.GetStageMng();
        var pc = gm?.GetPlayerCtrl();
        if (st?.mapList == null || pc?.Character == null) { Log("jump failed: not in stage"); return; }
        foreach (var kv in st.mapList)
        {
            var m = kv.Value;
            if (m != null && m.mapKey.ToString() == keyStr)
            {
                CombatAudit.Jump(st, m);
                Log($"jump {m.mapKey} ({m.mapId})");
                return;
            }
        }
        Log("jump failed: unknown key " + keyStr);
    }

    static void NextStage()
    {
        CombatAudit.RunAuthorized(() => GameUtility.ReserveNextStage(0, false));
        Log("nextstage reserved");
    }

    static void MapJump(string mapIdStr)
    {
        var gm = DriverLoop.Gm;
        var pc = gm?.GetPlayerCtrl();
        if (pc?.Character == null) { Log("mapjump failed: no player"); return; }
        var id = new IntKey128(mapIdStr);
        if (GameDataManager.GetCurrent()?.MapData?.Find(id) == null) { Log("mapjump failed: unknown map " + mapIdStr); return; }
        CombatAudit.RunAuthorized(() => GameUtility.ReserveMapJump(id, new IntKey128("toDoor_0")));   // arrive just inside a door: a kept position can lie outside the room
        Log($"mapjump {mapIdStr}");
    }

    static void MhMaps()
    {
        var db = GameDataManager.GetCurrent();
        if (db?.MapData?.Rows != null)
        {
            foreach (var r in db.MapData.Rows)
            {
                if (r == null) continue;
                var id = r.ID.ToString();
                if (id.Contains("_emh_") || id.Contains("_mns_"))
                    Log($"mhmap id={id}");
            }
        }
        Log("mhmaps done");
    }

    static void MoveEdge(string side)
    {
        var pc = DriverLoop.Gm?.GetPlayerCtrl();
        if (pc?.Character == null) { Log("edge failed: no player"); return; }
        float left = -14f, right = 14f;
        foreach (var s in UnityEngine.Object.FindObjectsOfType<MapSceneData>())
            if (s != null && s.gameObject.activeInHierarchy && s.LeftWall != null && s.RightWall != null)
            { left = s.LeftWall.transform.position.x + 1.5f; right = s.RightWall.transform.position.x - 1.5f; break; }
        float x = side == "right" ? right : left;
        var p = pc.Character.transform.position;
        pc.Warp(new Vector3(x, p.y, p.z), true);
        Log($"moved edge {side} to {F(x)},{F(p.y)} (walls={F(left - 1.5f)}..{F(right + 1.5f)})");
    }

    static void MovePlayer(float x, float y)
    {
        var pc = DriverLoop.Gm?.GetPlayerCtrl();
        if (pc?.Character == null) { Log("move failed: no player"); return; }
        var z = pc.Character.transform.position.z;
        pc.Warp(new Vector3(x, y, z), true);
        Log($"moved to {F(x)},{F(y)}");
    }

    static void MoveNearSwitch(string idStr, float offsetX)
    {
        var po = FindSwitch(idStr);
        if (po == null) { Log("near failed: no switch " + idStr); return; }
        var p = po.transform.position;
        MovePlayer(p.x + offsetX, p.y);
    }

    // Moves ServerNoah's pin (and thus the server camera) to the far side of the room so the switch is beyond camera.
    static void PinFar(string idStr)
    {
        if (!Server) { Log("pinfar failed: server only"); return; }
        var po = FindSwitch(idStr);
        var gm = DriverLoop.Gm;
        var me = gm?.GetPlayerCtrl()?.Character;
        if (po == null || me == null) { Log("pinfar failed: no switch or noah"); return; }
        float left = -14f, right = 14f;
        foreach (var s in UnityEngine.Object.FindObjectsOfType<MapSceneData>())
            if (s != null && s.gameObject.activeInHierarchy && s.LeftWall != null && s.RightWall != null)
            { left = s.LeftWall.transform.position.x + 2f; right = s.RightWall.transform.position.x - 2f; break; }
        float sx = po.transform.position.x;
        float targetX = Math.Abs(sx - left) > Math.Abs(sx - right) ? left : right;
        var dest = new Vector3(targetX, me.transform.position.y, me.transform.position.z);
        var sn = Mod("ServerNoah");
        AccessTools.Field(sn, "pin").SetValue(null, dest);
        AccessTools.Field(sn, "havePin").SetValue(null, true);
        AccessTools.Field(sn, "pinSettle").SetValue(null, 10);
        gm.GetPlayerCtrl().Warp(dest, false);
        Log($"pinfar {idStr} serverNoah={F(dest.x)},{F(dest.y)} switch={F(sx)},{F(po.transform.position.y)} dist={F(Math.Abs(dest.x - sx))}");
    }

    static void Interact(string idStr)
    {
        var po = FindSwitch(idStr);
        var me = DriverLoop.Gm?.GetPlayerCtrl()?.Character;
        if (po == null || me == null) { Log("interact failed: no switch or player"); return; }
        var param = new TargetActionParam();
        bool ok = po.OnAction(me, ref param);
        Log($"interact {idStr} cat={po.Category} ok={ok}");
    }

    static void PickElement(string elemName)
    {
        var menu = UnityEngine.Object.FindObjectOfType<MonsterHouseMenu>();
        if (menu == null || menu.state != BaseMenu.State.Opened) { Log("pick failed: MonsterHouseMenu not open"); return; }
        MonsterHouseSlot slot = elemName.ToLowerInvariant() switch
        {
            "fire" => menu.FireSlot,
            "ice" => menu.IceSlot,
            "wind" => menu.WindSlot,
            _ => null
        };
        if (slot == null) { Log("pick failed: no slot " + elemName); return; }
        menu.OnClick(slot);
        Log($"pick {elemName} elem={slot.ElementId}");
    }

    static void IdleTest(string idStr)
    {
        if (!Server) { Log("idle failed: server only"); return; }
        var po = FindSwitch(idStr);
        var me = DriverLoop.Gm?.GetPlayerCtrl()?.Character;
        if (po == null || me == null) { Log("idle failed: no switch or noah"); return; }
        var param = new TargetActionParam();
        bool actionOk = po.OnAction(me, ref param);
        po.ActivateMHSwitch(me);
        Log($"idle {idStr} actionOk={actionOk} bActivate={po.bActivate} blocked={P("ServerEncounters", "IdleBlocked")}");
    }

    static void Forge(byte kind, string idStr)
    {
        var enc = Mod("ServerEncounters");
        var build = AccessTools.Method(enc, "BuildPacket");
        var post = AccessTools.Method(Mod("RouteLink"), "Post");
        var here = P("PlayerLink", "Here");
        int me = (int)P("RouteLink", "Slot");
        if (me == 0) me = (int)P("RouteLink", "Place");
        var po = FindSwitch(idStr);
        var pos = po != null ? po.transform.position : Vector3.zero;
        var id = new IntKey128(idStr);
        var elem = kind == 2 ? StageManager.ElementIdFire : default;
        uint c = 900000;

        void Send(int slot, byte k, float x, float y, IntKey128 pid, IntKey128 eid, bool badRoom = false)
        {
            var b = (byte[])build.Invoke(null, new object[] { slot, k, ++c, x, y, pid, eid, here });
            if (badRoom) b[58 + 48] ^= 0x55;
            post.Invoke(null, new object[] { b, true });
        }

        Send(3 - me, kind, pos.x, pos.y, id, elem);                                  // 1. wrong slot
        Send(0, kind, pos.x, pos.y, id, elem);                                       // 2. invalid slot
        Send(me, kind, pos.x, pos.y, id, elem, badRoom: true);                       // 3. wrong room
        Send(me, kind, float.NaN, pos.y, id, elem);                                  // 4. non-finite position
        Send(me, kind, pos.x, pos.y, new IntKey128("po_nonexistent_99"), elem);      // 5. unknown trigger
        Send(me, kind, pos.x + 25f, pos.y, id, elem);                                // 6. reported outside boundary
        Send(me, kind, pos.x, pos.y, id, elem);                                      // 7. player tracked outside boundary
        if (kind == 2) Send(me, kind, pos.x, pos.y, id, new IntKey128("bad_elem"));  // 8. invalid element (super only)

        Log($"forged {(kind == 2 ? 8 : 7)} invalid triggers as P{me} for {idStr} (kind={kind})");
    }

    static void Duplicate(byte kind, string idStr)
    {
        var enc = Mod("ServerEncounters");
        var build = AccessTools.Method(enc, "BuildPacket");
        var post = AccessTools.Method(Mod("RouteLink"), "Post");
        var here = P("PlayerLink", "Here");
        int me = (int)P("RouteLink", "Slot");
        if (me == 0) me = (int)P("RouteLink", "Place");
        var pos = DriverLoop.Gm?.GetPlayerCtrl()?.Character?.transform.position ?? Vector3.zero;
        var elem = kind == 2 ? StageManager.ElementIdFire : default;
        var b = (byte[])build.Invoke(null, new object[] { me, kind, 950000u, pos.x, pos.y, new IntKey128(idStr), elem, here });
        post.Invoke(null, new object[] { b, true });
        Log($"dup sent for {idStr} (kind={kind}) as P{me} at {F(pos.x)},{F(pos.y)}");
    }

    // The server's game turns a player's accepted report down, as while it is not ready for it.
    static bool refusing, refusePatched;
    static bool RefusePrefix(ref bool __result)
    {
        if (!refusing || !(bool)S("ServerEncounters", "Authorizing")) return true;
        __result = false; return false;
    }
    static void RefuseNative(bool on)
    {
        if (!Server) { Log("refuse failed: server only"); return; }
        if (!refusePatched)
        {
            refusePatched = true;
            new Harmony("noah.test.encounter").Patch(AccessTools.Method(typeof(PlacementObjectBehavior), "OnAction"), prefix: new HarmonyMethod(typeof(EncounterAudit), nameof(RefusePrefix)));
        }
        refusing = on; Log("refuse " + on);
    }

    internal static bool Handle(string cmd)
    {
        if (!cmd.StartsWith("encounter ", StringComparison.Ordinal)) return false;
        try
        {
            var w = cmd.Split(' ');
            switch (w[1])
            {
                case "scan": Scan(); break;
                case "rooms": Rooms(); break;
                case "jump": Jump(w[2]); break;
                case "mapjump": MapJump(w[2]); break;
                case "mhmaps": MhMaps(); break;
                case "nextstage": NextStage(); break;
                case "move": MovePlayer(float.Parse(w[2], CultureInfo.InvariantCulture), float.Parse(w[3], CultureInfo.InvariantCulture)); break;
                case "edge": MoveEdge(w.Length > 2 ? w[2] : "left"); break;
                case "near": MoveNearSwitch(w[2], w.Length > 3 ? float.Parse(w[3], CultureInfo.InvariantCulture) : 0f); break;
                case "pinfar": PinFar(w[2]); break;
                case "interact": Interact(w[2]); break;
                case "pick": PickElement(w[2]); break;
                case "refuse": RefuseNative(w[2] == "on"); break;
                case "idle": IdleTest(w[2]); break;
                case "forge": Forge(byte.Parse(w[2], CultureInfo.InvariantCulture), w[3]); break;
                case "dup": Duplicate(byte.Parse(w[2], CultureInfo.InvariantCulture), w[3]); break;
                default: Log("what?"); break;
            }
        }
        catch (Exception e) { Log("failed: " + e.GetBaseException()); }
        return true;
    }
}
