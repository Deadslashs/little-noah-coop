using System;
using System.Collections.Generic;
using System.Globalization;
using Game;
using Game.Core;
using GR;
using UnityEngine;

// QA only, isolated test copies: what holds Noah at an exit.
//   exit probe                  Noah, the camera's view, the room's walls and its door areas
//   exit push <left|right|up> <seconds>   holds the pad that way, sampling every frame; a line every quarter second
//   exit push off
internal static class ExitAudit
{
    static float until, started, nextLine; static Vector2 stick;
    static int frames, runFrames, outFrames; static float lowX, highX, lowY, highY;

    static GameManager Gm => DriverLoop.Gm is { } g && !g.WasCollected ? g : null;
    static BattleCharaData Me => Gm?.GetPlayerCtrl()?.Character;
    static string F(float v) => v.ToString("F2", CultureInfo.InvariantCulture);

    static Camera Lens()
    {
        var camera = GameMain.GetCurrent()?.GetCameraMng()?.GetCamera();
        return camera == null || !camera.isActiveAndEnabled ? Camera.main : camera;
    }

    static (float left, float right, bool inView) View(Vector3 at)
    {
        var camera = Lens();
        float depth = Vector3.Dot(at - camera.transform.position, camera.transform.forward);
        var v = camera.WorldToViewportPoint(at + new Vector3(0, .5f, 0));
        return (camera.ViewportToWorldPoint(new Vector3(0, .5f, depth)).x, camera.ViewportToWorldPoint(new Vector3(1, .5f, depth)).x,
            v.z > 0 && v.x >= 0 && v.x <= 1 && v.y >= 0 && v.y <= 1);
    }

    static string Sample()
    {
        var me = Me; var at = me.transform.position; var view = View(at); var c = me.Character;
        return $"x={F(at.x)} y={F(at.y)} state={c.mCmnState} control={c.mCtrlCmnState} wall={(c.IsFrontWall() ? 1 : 0)} ground={(c.IsGround() ? 1 : 0)} view={F(view.left)}..{F(view.right)} inview={(view.inView ? 1 : 0)}";
    }

    internal static bool Handle(string cmd)
    {
        if (!cmd.StartsWith("exit ")) return false;
        var w = cmd.Split(' ');
        if (Me == null) { DriverLoop.Log("exit: no Noah"); return true; }
        if (w[1] == "probe") { Probe(); return true; }
        if (w[1] == "at") { DriverLoop.Log("exit: now " + Sample()); return true; }
        if (w[1] == "push" && w[2] == "off") { if (until != 0) End(); return true; }
        if (w[1] == "push" && w.Length == 4)
        {
            stick = w[2] == "left" ? Vector2.left : w[2] == "up" ? Vector2.up : Vector2.right;
            started = Time.realtimeSinceStartup; until = started + float.Parse(w[3], CultureInfo.InvariantCulture); nextLine = 0;
            frames = runFrames = outFrames = 0; lowX = lowY = float.MaxValue; highX = highY = float.MinValue;
            DriverLoop.Log($"exit: pushing {w[2]} from {Sample()}");
            return true;
        }
        DriverLoop.Log("exit: unknown command " + cmd);
        return true;
    }

    internal static void Tick()
    {
        if (until == 0) return;
        float now = Time.realtimeSinceStartup;
        var me = Me;
        if (me == null || now >= until) { End(); return; }
        QaInput.Hold(stick, 0);
        var at = me.transform.position;
        // The range and the animation are what Noah does once he has stopped advancing: the last part of the push.
        if (now - started > 2.5f)
        {
            frames++; lowX = Math.Min(lowX, at.x); highX = Math.Max(highX, at.x); lowY = Math.Min(lowY, at.y); highY = Math.Max(highY, at.y);
            if (me.Character.mCmnState.ToString() == "Run") runFrames++;
            if (!View(at).inView) outFrames++;
        }
        if (now >= nextLine) { nextLine = now + .25f; DriverLoop.Log($"exit: t={F(now - started)} {Sample()}"); }
    }

    static void End()
    {
        until = 0;
        DriverLoop.Log($"exit: pushed frames={frames} run={runFrames} offview={outFrames} x={F(lowX)}..{F(highX)} y={F(lowY)}..{F(highY)} {(Me == null ? "" : "now " + Sample())}");
    }

    static string Boxes(IEnumerable<Collider2D> all)
    {
        var text = "";
        foreach (var c in all) text += $" [{c.GetIl2CppType().Name} enabled={c.enabled} trigger={c.isTrigger} x={F(c.bounds.min.x)}..{F(c.bounds.max.x)} y={F(c.bounds.min.y)}..{F(c.bounds.max.y)}]";
        return text;
    }

    static void Probe()
    {
        var me = Me; var at = me.transform.position;
        DriverLoop.Log($"exit: noah {Sample()} col={me.Character.MapColColliderSize} off={me.Character.MapColColliderOffset} layer={me.gameObject.layer}");
        foreach (var c in me.GetComponentsInChildren<Collider2D>(true))
            DriverLoop.Log($"exit: noahcol {c.name} {c.GetIl2CppType().Name} enabled={c.enabled} trigger={c.isTrigger} layer={c.gameObject.layer}/{LayerMask.LayerToName(c.gameObject.layer)} x={F(c.bounds.min.x)}..{F(c.bounds.max.x)} y={F(c.bounds.min.y)}..{F(c.bounds.max.y)}");
        foreach (var map in UnityEngine.Object.FindObjectsOfType<MapSceneData>())
            foreach (var (name, wall) in new[] { ("left", map.LeftWall), ("right", map.RightWall), ("leftbottom", map.LeftWallBottom), ("rightbottom", map.RightWallBottom) })
            {
                if (wall == null) { DriverLoop.Log($"exit: wall {map.gameObject.scene.name} {name} none"); continue; }
                var cols = new List<Collider2D>(); foreach (var one in wall.GetComponentsInChildren<Collider2D>(true)) cols.Add(one);
                DriverLoop.Log($"exit: wall {map.gameObject.scene.name} {name} active={wall.activeInHierarchy} pos={F(wall.transform.position.x)},{F(wall.transform.position.y)} layer={wall.layer}/{LayerMask.LayerToName(wall.layer)} colliders={cols.Count}" +
                    Boxes(cols));
            }
        foreach (var p in UnityEngine.Object.FindObjectsOfType<FunctionPointBehavior>())
            if (p != null && p.gameObject.activeInHierarchy) DriverLoop.Log($"exit: point {p.name} id={p.GetTargetId()} type={p.TargetType} way={p.Way} pos={F(p.transform.position.x)},{F(p.transform.position.y)} width={F(p.Width)} height={F(p.Height)} on={p.bEnable}");
        foreach (var p in UnityEngine.Object.FindObjectsOfType<MapFunctionPointBehavior>())
            if (p != null && p.gameObject.activeInHierarchy) DriverLoop.Log($"exit: mappoint {p.name} id={p.GetTargetId()} type={p.TargetType} pos={F(p.transform.position.x)},{F(p.transform.position.y)} width={F(p.Width)} height={F(p.Height)} on={p.bEnable}");
    }
}
