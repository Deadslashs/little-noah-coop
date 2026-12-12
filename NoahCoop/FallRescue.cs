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

        internal static void Reset() { haveGround = false; lastAnim = null; count = 0; }

        // Diagnostics: the last ~6 s of your own Noah, dumped when a rescue fires. A move of more
        // than TeleportStep in one frame is logged on its own: something placed the Noah there.
        const int Size = 400; const float TeleportStep = 3f;
        struct Sample { public float T; public Vector3 P; public bool G; public string A; }
        static readonly Sample[] history = new Sample[Size];
        static int head, count;
        static string Who => SteamLobby.Hosting ? "host" : "guest";
        static void Record(float now, Vector3 pos, bool onGround)
        {
            if (count > 0)
            {
                var prev = history[(head + Size - 1) % Size];
                float step = Vector2.Distance(prev.P, pos);
                if (step > TeleportStep)
                    Plugin.L.LogInfo($"[fall] {Who} Noah moved {step:0.0} in one frame: {prev.P} -> {pos} (anim {prev.A} -> {lastAnim}, ground {prev.G} -> {onGround})");
            }
            history[head] = new Sample { T = now, P = pos, G = onGround, A = lastAnim };
            head = (head + 1) % Size; if (count < Size) count++;
        }
        static void Dump(float now)
        {
            int start = (head + Size - count) % Size;
            float nextAt = 0; bool prevG = true; string prevA = null;
            for (int i = 0; i < count; i++)
            {
                var s = history[(start + i) % Size];
                bool change = s.G != prevG || s.A != prevA;
                if (change || s.T >= nextAt)
                {
                    Plugin.L.LogInfo($"[fall]   {(s.T - now).ToString("0.00")}s {s.P} ground={s.G} anim={s.A}");
                    nextAt = s.T + 0.25f;
                }
                prevG = s.G; prevA = s.A;
            }
        }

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
                bool onGround = body.IsGround();
                Record(now, pos, onGround);
                if (onGround)
                {
                    haveGround = true; ground = pos; groundAt = now; room = here;
                    return;
                }
                if (!haveGround || now - groundAt < AirLimit || pos.y > ground.y - MinDrop) return;
                var back = new Vector3(ground.x, ground.y + 0.5f, pos.z);
                Plugin.L.LogWarning($"[fall] {Who} Noah fell {now - groundAt:0.0}s to {pos} " +
                    $"(anim {lastAnim}); putting it back on the last ground at {ground}.");
                Dump(now);
                ctrl.Warp(back, true);
                groundAt = now;
                count = 0;
            }
            catch (Exception e) { Plugin.L.LogWarning("[fall] " + e.Message); }
        }
    }
}
