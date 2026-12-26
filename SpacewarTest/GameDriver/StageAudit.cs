using System;
using System.Collections.Generic;
using System.IO;
using Game;
using Game.Gameplay;
using GR;
using HarmonyLib;
using UnityEngine;

// Step 14 (S03): one continuous stage on the headless server, played with controlled inputs.
// Isolated test copy and profile only. The server's Noah is driven through the game's own controller 0 (QaInput):
// it walks, jumps and attacks; enemies take damage and die through the game's own combat. Nothing here sets HP,
// calls a death handler or skips a stage. Between rooms the Noah goes through the door on the shortest path to the
// stage's goal (the door graph from the game's own stage data); doorways move the player by position natively.
// Every fallback (stepping onto a door it could not walk to, or the room-change reservation a door makes) is logged
// and counted, so a run can be judged on how it moved.
internal static class StageAudit
{
    internal static bool Enabled { get; private set; }

    internal static void Enable()
    {
        if (Environment.GetEnvironmentVariable("NOAH_STAGE_AUDIT") != "1" || Environment.GetEnvironmentVariable("NOAH_QA_INPUT") != "1") return;
        var args = Environment.GetCommandLineArgs();
        int index = Array.IndexOf(args, "-noah-server");
        if (index < 0 || index + 1 >= args.Length || Array.IndexOf(args, "-noah-stage-audit") < 0) return;
        var root = Path.TrimEndingDirectorySeparator(Path.GetFullPath(BepInEx.Paths.GameRootPath));
        var profile = new DirectoryInfo(args[index + 1]);
        if (!root.EndsWith(Path.DirectorySeparatorChar + Path.Combine("SpacewarTest", "Dual", "Server"), StringComparison.OrdinalIgnoreCase)
            || profile.Name != "p1" || profile.Parent == null
            || !profile.Parent.Name.StartsWith("stage-", StringComparison.Ordinal)
            || !string.Equals(profile.Parent.Parent?.FullName, Path.Combine(root, "Profiles"), StringComparison.OrdinalIgnoreCase))
            return;
        var server = Type.GetType("NoahCoop.ServerNoah, NoahCoop", true);
        AccessTools.Property(server, "BossAuditActive").SetValue(null, true);   // enemies act and the run's supply can be taken
        AccessTools.Property(server, "StageAuditActive").SetValue(null, true);  // colliders kept, no pin
        StoryAudit.EnableBossSampling();
        Enabled = true;
        DriverLoop.Log("AUDIT isolated stage controls enabled");
    }
}

public partial class DriverLoop
{
    static bool stageOn; static float stageUntil;
    static IntKey128 stageRoom; static bool haveStageRoom; static float roomSince, noEnemySince, doorSince, nextKillScan, nextStageNote;
    static string doorTarget; static int doorStep; static float doorStepAt;
    static readonly Dictionary<int, (string name, string type, float hp, float max)> alive = new();
    static int kills, bossKills, walkedDoors, steppedDoors, reservedDoors, roomsEntered;
    static string lastNote;
    static float nextConfirm; static int confirms; static float nextFightNote;
    static string doorTo; static int wrongDoors; static readonly HashSet<string> stepNext = new HashSet<string>();

    static void StageNote(string s) { if (s == lastNote) return; lastNote = s; Log("stage: " + s); }

    static bool StageCommand(string cmd)
    {
        if (!cmd.StartsWith("stage ")) return false;
        if (!StageAudit.Enabled) { Log("stage refused outside the isolated stage audit"); return true; }
        var arg = cmd.Substring(6).Trim();
        if (arg == "off") { stageOn = false; followUntil = 0; Log("stage: off"); return true; }
        if (arg == "report") { Log(StageReport()); return true; }
        stepNext.Clear(); stageOn = true; stageUntil = Time.realtimeSinceStartup + float.Parse(arg, System.Globalization.CultureInfo.InvariantCulture);
        haveStageRoom = false; lastNote = null;
        Log("stage: playing for " + arg + "s with controlled inputs");
        return true;
    }

    static string StageReport() =>
        $"stage report: rooms entered {roomsEntered}, kills {kills} (bosses {bossKills}), doors walked {walkedDoors}, stepped onto {steppedDoors}, reserved {reservedDoors}, wrong doors walked {wrongDoors}";

    static bool FreePlay(GameManager gm) =>
        gm != null && !gm.WasCollected && gm.IsGameStarted() && !gm.IsLoading() && gm.mState.state == GameStateType.Main &&
        gm.IsFreePlay() && !gm.GetStateTarget().IsReserve();

    // Every enemy and boss that was alive and is now dead, with its last HP: the game's own combat killed it.
    static void ScanKills(float now)
    {
        if (now < nextKillScan) return;
        nextKillScan = now + .25f;
        var seen = new HashSet<int>();
        foreach (var ch in UnityEngine.Object.FindObjectsOfType<BattleCharaData>())
        {
            if (ch == null || ch.Parameter == null || ch.BuildCharaType is not (BattleCharaData.CharaType.Enemy or BattleCharaData.CharaType.Boss)) continue;
            int id = ch.GetInstanceID(); seen.Add(id);
            float hp = ch.Parameter.GetHp(), max = ch.Parameter.GetMaxHp();
            bool dead = ch.Parameter.IsDead() || hp <= 0 || ch.IsDeath();
            if (!dead && ch.gameObject.activeInHierarchy) { alive[id] = (ch.name, ch.BuildCharaType.ToString(), hp, max); continue; }
            if (alive.TryGetValue(id, out var was))
            {
                alive.Remove(id); kills++;
                if (was.type == "Boss") bossKills++;
                Log($"kill: {was.name} ({was.type}) max {was.max:0.##}, last seen alive at {was.hp:0.##}, now {hp:0.##} dead={ch.IsDeath()}");
            }
        }
        var gone = new List<int>();
        foreach (var k in alive.Keys) if (!seen.Contains(k)) gone.Add(k);
        foreach (var k in gone) { Log($"vanished: {alive[k].name} ({alive[k].type}) last at {alive[k].hp:0.##}"); alive.Remove(k); }
    }

    // The door of this room on the shortest path (by the stage's own door list) to its goal room.
    static StageManager.MapData.DoorData? NextDoor(StageManager stage, out string why)
    {
        why = "";
        var maps = stage.mapList; var cur = stage.GetCurrentMapKey();
        if (maps == null) { why = "no map list"; return null; }
        var byKey = new Dictionary<string, StageManager.MapData>();
        StageManager.MapData goal = null;
        foreach (var kv in maps)
        {
            if (kv.Value == null) continue;
            byKey[kv.Value.mapKey.ToString()] = kv.Value;
            if (kv.Value.contentType == MapContentType.Goal) goal = kv.Value;
        }
        if (goal == null) { why = "no goal room in this stage"; return null; }
        var start = cur.ToString(); var target = goal.mapKey.ToString();
        if (start == target) { why = "this is the goal room"; return null; }
        var first = new Dictionary<string, StageManager.MapData.DoorData?>();
        var queue = new Queue<string>(); queue.Enqueue(start); first[start] = null;
        while (queue.Count > 0)
        {
            var at = queue.Dequeue();
            if (at == target) break;
            if (!byKey.TryGetValue(at, out var m) || m.doorList == null) continue;
            foreach (var kv in m.doorList)
            {
                var d = kv.Value;
                var to = d.toMapKey.ToString();
                if (first.ContainsKey(to) || !byKey.ContainsKey(to)) continue;
                first[to] = at == start ? d : first[at];
                queue.Enqueue(to);
            }
        }
        if (!first.TryGetValue(target, out var door) || door == null) { why = "no door path to the goal " + goal.mapId; return null; }
        why = $"toward goal {goal.mapId}";
        return door;
    }

    static Vector3? DoorPosition(string doorId)
    {
        foreach (var p in UnityEngine.Object.FindObjectsOfType<PlacementObjectBehavior>())
            if (p != null && p.gameObject.activeInHierarchy && p.GetTargetId().ToString() == doorId) return p.transform.position;
        foreach (var d in UnityEngine.Object.FindObjectsOfType<DoorObjectBehavior>())
            if (d != null && d.gameObject.activeInHierarchy && d.GetTargetId().ToString() == doorId) return d.transform.position;
        foreach (var p in UnityEngine.Object.FindObjectsOfType<FunctionPointBehavior>())
            if (p != null && p.gameObject.activeInHierarchy && p.GetTargetId().ToString() == doorId) return p.transform.position;
        foreach (var p in UnityEngine.Object.FindObjectsOfType<MapFunctionPointBehavior>())
            if (p != null && p.gameObject.activeInHierarchy && p.GetTargetId().ToString() == doorId) return p.transform.position;
        return null;
    }

    // One step of the walk to a spot, with the pad: toward it, jumping up to it or when stuck, down when it is below.
    static void WalkTo(BattleCharaData me, Vector3 to, float now)
    {
        var d = to - me.transform.position;
        float dir = Mathf.Abs(d.x) > .2f ? Mathf.Sign(d.x) : 0;
        bool onGround = me.Character != null && me.Character.IsGround();
        bool stuck = dir != 0 && onGround && Mathf.Abs(me.transform.position.x - lastX) < .02f;
        if (stuck) { if (stuckSince == 0) stuckSince = now; } else stuckSince = 0;
        lastX = me.transform.position.x;
        long buttons = JumpButtons(now, (d.y > 1.2f || (stuckSince != 0 && now - stuckSince > .3f)), onGround);
        QaInput.Hold(new Vector2(dir, d.y < -1.2f && Mathf.Abs(d.x) < 1 ? -1 : 0), buttons);
    }

    // "walk door <seconds>": to the nearest door of this room, by the pad alone (no warp, no reservation).
    static float walkUntil; static string walkDoor; static Vector3 walkAt; static IntKey128 walkRoom;
    static bool WalkCommand(string cmd)
    {
        if (!cmd.StartsWith("walk door ")) return false;
        var stage = Gm?.GetStageMng(); var me = Gm?.GetPlayerCtrl()?.Character;
        if (stage?.mCurrentMapData?.doorList == null || me == null) { Log("walk: not in a stage"); return true; }
        float best = float.MaxValue; walkDoor = null;
        foreach (var kv in stage.mCurrentMapData.doorList)
        {
            var at = DoorPosition(kv.Value.doorId.ToString());
            if (at == null) continue;
            float distance = Vector2.Distance(me.transform.position, at.Value);
            if (distance < best) { best = distance; walkAt = at.Value; walkDoor = kv.Value.doorId.ToString(); }
        }
        if (walkDoor == null) { Log("walk: no door object in this room"); return true; }
        followUntil = 0; walkRoom = stage.GetCurrentMapKey(); stuckSince = 0;
        walkUntil = Time.realtimeSinceStartup + float.Parse(cmd.Substring(10), System.Globalization.CultureInfo.InvariantCulture);
        Log($"walk: to {walkDoor} at {walkAt.x:F1},{walkAt.y:F1}");
        return true;
    }

    static void WalkTick(float now)
    {
        if (walkUntil == 0) return;
        var gm = Gm; var me = gm?.GetPlayerCtrl()?.Character;
        if (me == null) return;
        if (gm.GetStageMng().GetCurrentMapKey() != walkRoom) { walkUntil = 0; Log($"walk: through {walkDoor}"); return; }
        if (now >= walkUntil) { walkUntil = 0; Log($"walk: did not get through {walkDoor}; at {me.transform.position.x:F1},{me.transform.position.y:F1}"); return; }
        // A doorway takes the player as they enter it: past its spot, walk back and forth across it.
        if (FreePlay(gm)) WalkTo(me, Mathf.Abs(walkAt.x - me.transform.position.x) < .3f ? walkAt + new Vector3(Mathf.Sin(now * 3) * 1.5f, 0) : walkAt, now);
    }

    static void StageTick(float now)
    {
        if (!stageOn) return;
        try
        {
            if (now >= stageUntil) { stageOn = false; followUntil = 0; Log("stage: time is up; " + StageReport()); return; }
            var gm = Gm;
            if (gm == null || gm.WasCollected) return;
            ScanKills(now);
            var stage = gm.GetStageMng(); var pc = gm.GetPlayerCtrl(); var me = pc?.Character;
            if (stage == null || me == null || !stage.GetDungeonId().IsValid()) return;
            if (!FreePlay(gm))
            {
                followUntil = 0;
                doorSince = now;   // the walk to a door is timed in free play only
                // A get (summons or an item) waits on the game's own dialog: a player confirms it with A.
                if (gm.mState.state == GameStateType.Get && now >= nextConfirm)
                {
                    nextConfirm = now + 1;
                    QaInput.Press("pad 0 0 150 A");
                    confirms++;
                    Log($"stage: confirmed the get dialog with A ({confirms})");
                }
                if (now >= nextStageNote) { nextStageNote = now + 5; StageNote($"waiting: state {gm.mState.state}, free {gm.IsFreePlay()}, loading {gm.IsLoading()}"); }
                return;
            }
            var key = stage.GetCurrentMapKey();
            var map = stage.mapList != null && stage.mapList.ContainsKey(key) ? stage.mapList[key] : null;
            if (!haveStageRoom || key != stageRoom)
            {
                if (haveStageRoom && doorTarget != null)
                {
                    if (doorStep == 0) walkedDoors++;
                    Log($"door: through {doorTarget} ({(doorStep == 0 ? "walked" : doorStep == 1 ? "stepped onto it" : "reserved")})");
                    // The walk can brush another door on the way (two doors on one wall): the next time, step onto
                    // the intended door instead of walking (counted as stepped).
                    if (key.ToString() != doorTo) { stepNext.Add(stageRoom.ToString() + "|" + doorTarget); wrongDoors++; Log($"door: {doorTarget} was meant for map {doorTo}, but the walk went through another door to map {key}; it is stepped onto next time"); }
                }
                haveStageRoom = true; stageRoom = key; roomSince = now; noEnemySince = 0; doorTarget = null; doorStep = 0; roomsEntered++;
                Log($"stage: entered {stage.GetStageId()}/{stage.GetCurrentMapId()} content={map?.contentType} type={map?.mapType} cleared={stage.IsClearContent()} at {me.transform.position.x:F1},{me.transform.position.y:F1}");
            }
            if (now - roomSince < 1.5f) { followUntil = 0; return; }
            var enemy = NearestEnemy(me.transform.position);
            if (enemy != null)
            {
                noEnemySince = 0; doorTarget = null; doorStep = 0;
                clearing = true; clearStay = false; clearAssist = false; followUntil = now + 1;   // the clear bot fights it
                StageNote("fighting in " + stage.GetCurrentMapId());
                if (now >= nextFightNote)
                {
                    nextFightNote = now + 10;
                    var t = target ?? enemy; var tp = t.transform.position; var mp = me.transform.position;
                    Log($"fight: {t.name} hp {t.Parameter?.GetHp()} at {tp.x:F1},{tp.y:F1}; Noah at {mp.x:F1},{mp.y:F1}, {Vector2.Distance(mp, tp):F1} away, jump phase {jumpPhase}");
                }
                return;
            }
            if (noEnemySince == 0) noEnemySince = now;
            bool open = !stage.IsNotClearContent();
            if (!open)
            {
                // Never leave a room the game has not cleared: explore for the rest of its content (a wave that has
                // not started, an enemy out of sight). A room that stays uncleared ends the audit, so it fails.
                if (now - noEnemySince >= 120)
                {
                    Log($"stage: error {stage.GetStageId()}/{stage.GetCurrentMapId()} still not cleared after 120 s with no enemy in sight; {StageReport()}");
                    stageOn = false; followUntil = 0; return;
                }
                clearing = true; clearStay = false; clearAssist = false; followUntil = now + 1;
                StageNote($"exploring {stage.GetCurrentMapId()}: content not cleared, no enemy in sight");
                return;
            }
            if (now - noEnemySince < 2) { followUntil = 0; return; }
            var next = NextDoor(stage, out var why);
            if (next == null)
            {
                followUntil = 0;
                StageNote($"holding in {stage.GetStageId()}/{stage.GetCurrentMapId()}: {why}; cleared={stage.IsClearContent()} ({StageReport()})");
                return;
            }
            var door = next.Value;
            string id = door.doorId.ToString();
            var at = DoorPosition(id);
            if (doorTarget != id)
            {
                doorTarget = id; doorTo = door.toMapKey.ToString(); doorSince = now; doorStep = 0;
                Log($"door: heading for {id} to {door.toMapKey} at {(at == null ? "-" : $"{at.Value.x:F1},{at.Value.y:F1}")} from {me.transform.position.x:F1},{me.transform.position.y:F1} ({why}; content open={open})");
                if (at != null && stepNext.Contains(key.ToString() + "|" + id))
                {
                    doorStep = 1; doorStepAt = now; steppedDoors++;
                    Log($"door: stepping onto {id}: its walk went through another door before");
                    CombatAudit.Force("stage door step", "P");
                    pc.Warp(at.Value, false);
                    return;
                }
            }
            if (doorStep == 0 && at != null && now - doorSince < 15)
            {
                // walk there: the clear bot's walk with this door as the goal
                var d = at.Value - me.transform.position;
                followUntil = 0;
                WalkTo(me, at.Value, now);
                return;
            }
            if (doorStep == 0 && at != null)
            {
                doorStep = 1; doorStepAt = now; steppedDoors++;
                Log($"door: could not walk to {id} in 15 s (at {me.transform.position.x:F1},{me.transform.position.y:F1}, door at {at.Value.x:F1},{at.Value.y:F1}); stepping onto it");
                CombatAudit.Force("stage door step", "P");
                pc.Warp(at.Value, false);
                return;
            }
            if (doorStep == 0) { doorStep = 1; doorStepAt = now - 10; Log($"door: no object for {id} in this room"); }
            if (doorStep == 1 && now - doorStepAt >= 4)
            {
                doorStep = 2; reservedDoors++;
                Log($"door: {id} did not move the Noah; asking for the room change it makes to {door.toMapKey}");
                CombatAudit.Force("stage door reservation", "T");
                GameUtility.ReserveStageMapJump(door.toMapKey, door.toDoorId, default);
            }
        }
        catch (Exception e) { Log("stage: error " + e.Message); stageOn = false; followUntil = 0; }
    }
}
