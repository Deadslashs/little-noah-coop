using System;
using System.Collections.Generic;
using System.Globalization;
using System.Linq;
using Game;
using HarmonyLib;
using UnityEngine;

// v0.5.2-b step 03, QA only, off until asked: what a Noah sets off where it stands, in any process.
//   dev trace on|off        record into combat.log, one "trace" line each:
//                             call=function-point  the game's play state has a doorway or other function point around Noah
//                             call=action-target   the thing Noah can act on changed
//                             call=object-action   a placed object's action was called (switches, chests, supplies)
//                             request=...          the game was asked to change state (recorded before NoahCoop may refuse it)
//                             call=add-gold        the game was asked to give the run gold (recorded before a refusal)
//                             world                room, game state or what the run holds changed
//                           GameTrigger.RunTigger itself takes 16-byte keys by value and is never patched.
//   dev noah move <x> <y>   server: the server's Noah is moved by the game's own warp
//   dev noah pin on|off     server: off stops NoahCoop's pin (colliders stay off, refusals stay on); on restores it
internal static class TraceAudit
{
    static Harmony harmony;
    static string inner = "", target = "", world = "";
    static void Say(string s) => DriverLoop.Log("dev: " + s);
    static GameManager Gm => DriverLoop.Gm is { } g && !g.WasCollected ? g : null;
    static BattleCharaData Me => Gm?.GetPlayerCtrl()?.Character;
    static Type Mod(string name) => Type.GetType("NoahCoop." + name + ", NoahCoop", false);
    static string At() { var c = Me; return c == null ? "noah=-" : $"noah={c.transform.position.x.ToString("F2", CultureInfo.InvariantCulture)},{c.transform.position.y.ToString("F2", CultureInfo.InvariantCulture)} col={(c.GetComponentsInChildren<Collider2D>(true).Any(x => x.enabled) ? 1 : 0)}"; }

    internal static void Command(string[] w, string cmd)
    {
        if (w[1] == "trace" && w.Length == 3 && w[2] is "on" or "off") { if (w[2] == "on") On(); else Off(); Say("done trace " + w[2]); return; }
        if (w[1] == "trace" && w.Length == 4 && w[2] == "label") { CombatAudit.Note("trace-step", "name=" + w[3]); Say("done trace label " + w[3]); return; }
        if (Mod("ServerMode") is not { } t || !(bool)AccessTools.Property(t, "Active").GetValue(null)) { Say("refused: " + cmd + " is for the server"); return; }
        if (w.Length == 5 && w[2] == "move")
        {
            var me = Me;
            var to = new Vector3(float.Parse(w[3], CultureInfo.InvariantCulture), float.Parse(w[4], CultureInfo.InvariantCulture), me.transform.position.z);
            CombatAudit.Note("trace", $"moved {At()} to={w[3]},{w[4]}");
            Gm.GetPlayerCtrl().Warp(to, false);
            Say("done noah move");
        }
        else if (w.Length == 4 && w[2] == "pin" && w[3] is "on" or "off")
        {
            // The stage audit's switch stops the pin and leaves already switched-off colliders off.
            AccessTools.Property(Mod("ServerNoah"), "StageAuditActive").SetValue(null, w[3] == "off");
            CombatAudit.Note("trace", "pin=" + w[3] + " " + At());
            Say("done noah pin " + w[3]);
        }
        else Say("refused: unknown command " + cmd);
    }

    static void On()
    {
        inner = target = world = "";
        if (harmony != null) return;
        harmony = new Harmony("local.noah.testdriver.trace");
        harmony.Patch(AccessTools.Method(typeof(GameStateTarget), nameof(GameStateTarget.Reserve)), prefix: new HarmonyMethod(typeof(TraceAudit), nameof(Request)) { priority = Priority.First });
        harmony.Patch(AccessTools.Method(typeof(PlacementObjectBehavior), nameof(PlacementObjectBehavior.OnAction)), prefix: new HarmonyMethod(typeof(TraceAudit), nameof(ObjectAction)) { priority = Priority.First });
        harmony.Patch(AccessTools.Method(typeof(BattleUtil), nameof(BattleUtil.AddGold)), prefix: new HarmonyMethod(typeof(TraceAudit), nameof(Gold)) { priority = Priority.First });
        CombatAudit.Note("trace", "on " + At());
    }
    static void Off() { if (harmony == null) return; CombatAudit.Note("trace", "off " + At()); harmony.UnpatchSelf(); harmony = null; }

    static void Request(BaseStateTarget _target)
    {
        try { if (_target != null) CombatAudit.Note("trace", $"request={_target.Type} id={_target.Id} {At()}"); }
        catch (Exception e) { DriverLoop.Log("combat tick: trace: " + e.Message); }
    }
    static void Gold(int __0)
    {
        try { CombatAudit.Note("trace", $"call=add-gold value={__0} {At()}"); }
        catch (Exception e) { DriverLoop.Log("combat tick: trace: " + e.Message); }
    }
    static void ObjectAction(PlacementObjectBehavior __instance)
    {
        try { CombatAudit.Note("trace", $"call=object-action id={__instance.PlacementId} target={__instance.GetTargetId()} type={__instance.mTargetType} {At()}"); }
        catch (Exception e) { DriverLoop.Log("combat tick: trace: " + e.Message); }
    }

    internal static void Tick()
    {
        if (harmony == null || Gm == null) return;
        var state = Gm.mState;
        var main = state?.state == GameStateType.Main ? state.GetState(GameStateType.Main)?.TryCast<MainState>() : null;
        if (main != null)
        {
            var ids = new List<string>();
            if (main.innerFunction != null) foreach (var d in main.innerFunction) if (d?.target != null) ids.Add(d.target.GetTargetId().ToString());
            var now = string.Join(",", ids);
            if (now != inner) { inner = now; CombatAudit.Note("trace", $"call=function-point inside={(now.Length == 0 ? "-" : now)} {At()}"); }
            var act = main.actionTargetId.ToString();
            if (act != target) { target = act; CombatAudit.Note("trace", $"call=action-target id={(act.Length == 0 ? "-" : act)} {At()}"); }
        }
        var st = Gm.GetStageMng(); var status = GameMain.GetCurrent()?.GetGameStatus()?.BtlDataStatus;
        var w = $"room={(st != null && st.GetDungeonId().IsValid() ? st.GetCurrentMapId().ToString() + "/" + st.GetCurrentMapKey() : "town")} state={state?.state} gold={status?.Gold} keys={status?.KeyNum} potions={status?.PotionNum} accessories={status?.AccessoryList?.Count} crystals={status?.CrystalList?.Count} passives={Me?.Parameter?.GetPassive()?.mList?.Count}";
        if (w != world) { world = w; CombatAudit.Note("trace", $"world {w} {At()}"); }
    }
}
