using System;
using Game;
using UnityEngine;

namespace NoahCoop
{
    // A refused way on at a side of the room: Noah stays at the exit, running on the spot, until it opens. The hold is a
    // wall on one side only: turning, jumping, attacking and walking off are the game's own. Only the position is held, so
    // the run animation is the one the game plays (at a wall of the game's own, Noah stands still instead).
    // Exits in the floor or the ceiling are not held: Noah is put 2.5 units back, as before.
    internal static class ExitHold
    {
        // How far short of where the exit was asked for Noah is held, so that he is outside its area, and how far inside the
        // camera's edge. Past Away from the hold, on either side, he has left it.
        const float Short = .12f, Inside = .4f, Away = 1.5f;
        static bool on; static float holdX, dir, saidAt = -10f;
        static string room; static IntPtr noah; static Func<bool> open;

        // Called for each refusal; true when the player is to be told.
        internal static bool Refuse(Game.GameManager gm, Func<bool> allowed)
        {
            var ctrl = gm?.GetPlayerCtrl(); var me = ctrl?.Character;
            if (me?.Character == null) return Told();
            float way = me.Character.GetCharaWay() == ActionWay.Right ? 1f : -1f;
            if (on && way == dir && Room(gm) == room) return false;
            var at = me.transform.position;
            string door = SideDoor(at);
            if (door == null)
            {
                on = false;
                ctrl.Warp(at + new Vector3(-2.5f * way, 0, 0), true);
                Plugin.L.LogInfo($"[exit] no side exit at x={at.x:F2} y={at.y:F2}: Noah is put back");
                return Told();
            }
            holdX = at.x - way * Short;
            // Exits can lie past the camera's edge: the hold is where Noah is still seen.
            var camera = Camera.main;
            if (camera != null)
            {
                float depth = Vector3.Dot(at - camera.transform.position, camera.transform.forward);
                float edge = camera.ViewportToWorldPoint(new Vector3(way > 0 ? 1 : 0, .5f, depth)).x - way * Inside;
                if ((holdX - edge) * way > 0) holdX = edge;
            }
            on = true; dir = way; room = Room(gm); noah = me.Pointer; open = allowed;
            Plugin.L.LogInfo($"[exit] held at x={holdX:F2} before {door}, asked for at x={at.x:F2}");
            Keep();
            return Told();
        }

        static bool Told()
        {
            float now = Time.realtimeSinceStartup;
            if (now - saidAt < 3f) return false;
            saidAt = now;
            return true;
        }

        static string Room(Game.GameManager gm)
        {
            var stage = gm.GetStageMng();
            return stage == null ? "" : $"{stage.GetDungeonId()}|{stage.GetStageId()}|{stage.GetCurrentMapKey()}";
        }

        // The door whose area Noah is at, if it stands upright: an area wider than it is tall is a drop or a way up.
        static string SideDoor(Vector3 at)
        {
            foreach (var p in UnityEngine.Object.FindObjectsOfType<FunctionPointBehavior>())
            {
                if (p == null || !p.gameObject.activeInHierarchy || p.Height <= p.Width) continue;
                string id = p.GetTargetId().ToString();
                if (id.StartsWith("door") && Mathf.Abs(at.x - p.transform.position.x) <= p.Width / 2 + .6f) return id;
            }
            return null;
        }

        // Every physics step and every frame.
        internal static void Keep()
        {
            if (!on) return;
            var gm = ProbeBehaviour.Manager;
            if (gm == null || gm.WasCollected || !gm.IsGameStarted()) { Release("the game ended"); return; }
            var me = gm.GetPlayerCtrl()?.Character;
            if (me?.Character == null || me.Pointer != noah || me.IsDeath()) { Release("Noah changed"); return; }
            if (gm.IsLoading() || Room(gm) != room) { Release("the room changed"); return; }
            if (LinkHold.Holding) { Release("the run stands still"); return; }
            if (open()) { Release("the way is open"); return; }
            var at = me.transform.position;
            float past = (at.x - holdX) * dir;
            if (Mathf.Abs(past) > Away) { Release(past < 0 ? "walked away" : "moved elsewhere"); return; }
            if (past <= 0) return;
            at.x = holdX; me.transform.position = at;
            var body = me.Character.GetRigidbody();
            if (body == null) return;
            var spot = body.position; spot.x = holdX; body.position = spot;
            var speed = body.velocity; if (speed.x * dir > 0) { speed.x = 0; body.velocity = speed; }
        }

        static void Release(string why)
        {
            on = false; open = null;
            Plugin.L.LogInfo("[exit] released: " + why);
        }
    }
}
