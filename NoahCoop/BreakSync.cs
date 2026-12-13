using System;
using System.Collections.Generic;
using Game;
using GR;
using UnityEngine;

namespace NoahCoop
{
    // Breakable objects (barrels, crates, rocks): breaking one in either game breaks it in the
    // other too, with the game's own break effect (DestructibleObjectManager.DestroyObject).
    // Whatever it drops follows the usual rules: the host's item drops are the real ones
    // (ChestSync), coins go to the shared pot (GoldShare).
    internal static class BreakSync
    {
        static readonly HashSet<IntKey128> alive = new(), fromPartner = new();
        static readonly List<IntKey128> gone = new();
        static IntPtr map;
        static float next;

        static bool Broken(DestructibleObjectManager dm, IntKey128 mapKey, IntKey128 id)
        {
            if (!dm.BehaviorList.TryGetValue(id, out var obj) || obj == null || obj.WasCollected) return true;
            if (!obj.gameObject.activeInHierarchy) return true;
            try { return dm.IsDestroy(mapKey, id); } catch { return false; }
        }

        internal static void Tick(GameManager gm, float now)
        {
            if (!SteamLobby.PlayingOnline || TestPeer.Active || gm == null || now < next) return;
            next = now + .1f;
            try
            {
                if (!OnlinePlayers.SameEffectRoom(OnlinePlayers.EffectRoom)) return;
                var dm = gm.GetDestructibleObjMng();
                if (dm?.BehaviorList == null || dm.mCurrentMapData == null) return;
                if (dm.mCurrentMapData.Pointer != map) { map = dm.mCurrentMapData.Pointer; alive.Clear(); fromPartner.Clear(); }
                var mapKey = RoomAddress.Get(gm.GetStageMng()).Key;
                gone.Clear();
                foreach (var id in alive) if (Broken(dm, mapKey, id)) gone.Add(id);
                foreach (var id in gone)
                {
                    alive.Remove(id);
                    if (fromPartner.Remove(id)) continue;
                    SessionSync.SendBreak(id);
                    Plugin.L.LogInfo("[break] Broke " + id + "; breaking it in the partner's game.");
                }
                foreach (var entry in dm.BehaviorList)
                    if (!alive.Contains(entry.Key) && !fromPartner.Contains(entry.Key) && !Broken(dm, mapKey, entry.Key)) alive.Add(entry.Key);
            }
            catch (Exception e) { Plugin.L.LogWarning("[break] " + e.Message); next = now + 2f; }
        }

        internal static void Receive(IntKey128 id)
        {
            try
            {
                var gm = SecondPlayer.Gm;
                var dm = gm?.GetDestructibleObjMng();
                if (dm?.BehaviorList == null || !alive.Contains(id)) return;
                fromPartner.Add(id);
                dm.DestroyObject(id);
                Plugin.L.LogInfo("[break] Partner broke " + id + "; broken here too.");
            }
            catch (Exception e) { Plugin.L.LogWarning("[break] " + e.Message); }
        }
    }
}
