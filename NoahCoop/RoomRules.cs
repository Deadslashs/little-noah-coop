using System;
using System.Buffers.Binary;
using Game;
using GR;
using UnityEngine;

namespace NoahCoop
{
    // The host decides the rules of the room both players are in; the guest's game follows:
    //  - the room's challenge ("Defeat foes without getting hit!", "...within the time limit!"):
    //    each game rolled its own, so the two players saw different challenges and rewards;
    //  - the challenge's result (passed or failed), which decides the reward chest;
    //  - the room clear (doors unlock, the clear chest appears): enemies only the guest's game
    //    still has are removed, then the game's own room clear runs.
    internal static class RoomRules
    {
        const byte Finished = 1, Passed = 2, Cleared = 4;
        static float nextSend;
        static IntKey128 adoptedFor, adoptedMission;
        static bool resultDone, clearDone;

        // Host: twice a second while both are in the same room.
        internal static void Tick()
        {
            if (!SteamLobby.PlayingOnline || TestPeer.Active || !SteamLobby.Hosting) return;
            float now = Time.realtimeSinceStartup;
            if (now < nextSend) return;
            nextSend = now + .5f;
            try
            {
                var gm = SecondPlayer.Gm;
                if (gm == null || gm.IsLoading() || !OnlinePlayers.SameEffectRoom(OnlinePlayers.EffectRoom)) return;
                var stage = gm.GetStageMng();
                if (stage == null) return;
                var status = stage.MissionStatus;
                byte flags = 0;
                if (status != null && status.bExitMission) flags |= Finished;
                if (stage.IsClearMission()) flags |= Passed;
                if (stage.IsClearContent()) flags |= Cleared;
                var map = stage.mCurrentMapData;
                if (map == null) return;
                SessionSync.SendRoomRules(RoomAddress.Get(stage).Key, map.MissionId, flags);
            }
            catch (Exception e) { Plugin.L.LogWarning("[room] " + e.Message); nextSend = now + 3f; }
        }

        // Guest: the host's rules for its room.
        internal static void Receive(ReadOnlySpan<byte> b)
        {
            try
            {
                var gm = SecondPlayer.Gm;
                if (SteamLobby.Hosting || gm == null || gm.IsLoading() || gm.mState.state != GameStateType.Main) return;
                var stage = gm.GetStageMng();
                if (stage == null) return;
                var room = ChestSync.ReadKey(b[48..]);
                if (RoomAddress.Get(stage).Key != room) return;
                var mission = ChestSync.ReadKey(b[28..]);
                byte flags = b[44];
                if (adoptedFor != room) { adoptedFor = room; adoptedMission = default; resultDone = clearDone = false; }

                var map = stage.mCurrentMapData;
                if (map == null) return;
                if (mission.IsValid() && map.MissionId != mission && adoptedMission != mission)
                {
                    adoptedMission = mission;
                    var before = map.MissionId;
                    map.MissionId = mission;
                    var status = stage.MissionStatus;
                    status.SetMission(mission);
                    stage.MissionStatus = status;
                    stage.StartMission();
                    Plugin.L.LogInfo($"[room] Took the host's challenge for this room ({before} -> {mission}).");
                }

                if (!resultDone && (flags & Finished) != 0)
                {
                    resultDone = true;
                    bool passed = (flags & Passed) != 0;
                    if (passed && !map.bClearMission) map.bClearMission = true;
                    var status = stage.MissionStatus;
                    if (!status.bExitMission) { status.ExitMission(); stage.MissionStatus = status; }
                    Plugin.L.LogInfo("[room] Host's challenge ended: " + (passed ? "passed" : "failed") + "; same result here.");
                }

                if (!clearDone && (flags & Cleared) != 0 && !stage.IsClearContent())
                {
                    clearDone = true;
                    int removed = 0;
                    foreach (var entry in gm.GetActiveList())
                    {
                        var c = entry.Value;
                        if (c == null || c.IsDeath() || c.BuildCharaType is not (BattleCharaData.CharaType.Enemy or BattleCharaData.CharaType.Boss)) continue;
                        c.DeadEffect();
                        removed++;
                    }
                    stage.ClearContent();
                    Plugin.L.LogInfo($"[room] Host cleared this room; cleared it here too (removed {removed} enemies only this game had).");
                }
            }
            catch (Exception e) { Plugin.L.LogWarning("[room] " + e.Message); }
        }
    }
}
