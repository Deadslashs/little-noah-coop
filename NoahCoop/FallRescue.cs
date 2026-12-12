using System;
using Game;
using UnityEngine;

namespace NoahCoop
{
    // Safety net for falling out of a room. The game has no rescue for this, because in solo play
    // the level cannot be left except through an exit. In a dual test the guest once dropped off a
    // floating-island room and fell for 61 s until the host's room change pulled it out. While
    // online in a run: if your own Noah has been off the ground for AirLimit seconds and is well
    // below where it last stood, it is put back there. Each rescue is logged with both positions,
    // so the cause can be found.
    internal static class FallRescue
    {
        const float AirLimit = 4f, MinDrop = 8f;
        static bool haveGround;
        static Vector3 ground;
        static float groundAt;
        static RoomAddress room;
        static string lastAnim;

        internal static void Reset() { haveGround = false; lastAnim = null; }

        internal static void Tick()
        {
            try
            {
                float now = Time.realtimeSinceStartup;
                if (!SteamLobby.PlayingOnline || SessionSync.LocalPhase != SessionSync.Phase.InRun) { Reset(); return; }
                var gm = ProbeBehaviour.Manager;
                if (gm == null || gm.WasCollected || gm.mState?.state != GameStateType.Main || GuestEntry.InTransition(gm))
                { groundAt = now; return; }
                var stage = gm.GetStageMng();
                var ctrl = gm.GetPlayerCtrl(); var me = ctrl?.Character; var body = me?.Character;
                if (stage == null || ctrl == null || me == null || body == null) { groundAt = now; return; }
                var here = RoomAddress.Get(stage);
                if (haveGround && !here.SameRoom(room)) haveGround = false;
                var pos = me.transform.position;
                lastAnim = body.AnimState?.mCurrentAnimData?.AnimData?.AnimName ?? lastAnim;
                if (body.IsGround())
                {
                    haveGround = true; ground = pos; groundAt = now; room = here;
                    return;
                }
                if (!haveGround || now - groundAt < AirLimit || pos.y > ground.y - MinDrop) return;
                var back = new Vector3(ground.x, ground.y + 0.5f, pos.z);
                Plugin.L.LogWarning($"[fall] {(SteamLobby.Hosting ? "host" : "guest")} Noah fell {now - groundAt:0.0}s to {pos} " +
                    $"(anim {lastAnim}); putting it back on the last ground at {ground}.");
                ctrl.Warp(back, true);
                groundAt = now;
            }
            catch (Exception e) { Plugin.L.LogWarning("[fall] " + e.Message); }
        }
    }
}
