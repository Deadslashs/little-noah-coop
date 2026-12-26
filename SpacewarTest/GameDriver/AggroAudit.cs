using System;
using System.Collections;
using System.Collections.Generic;
using System.Linq;
using Game;
using Game.Core;
using HarmonyLib;
using UnityEngine;

// v0.5.2-b step 03, QA only, off until a command asks for it: whom a native enemy targets, and test-only help to see
// what it would take for a player's stand-in on the server to attract one. This is not the D9 rule (steps 05 and 08).
//   dev aggro on                 log every target the game gives an enemy (any process); changes nothing
//   dev aggro think on|off       server: lift NoahCoop's "no enemy thinks without players" skip, or put it back
//   dev aggro native             the game's own target stays
//   dev aggro assign <who>       every enemy is given this actor instead (who: noah, P1, P2)
//   dev aggro candidates <list>  the enemy's own notice check (its search area: range, facing, overlap) is run against
//                                these actors; the first one it notices alone is given to it from then on.
//                                Two at once are recorded, none chosen.
//   dev aggro placeholder <who>  candidates mode, until one is chosen: the enemy is given this player's stand-in (the one
//                                who does not walk up) and thinks as usual. Never the server's Noah, and never null:
//                                the game's think throws on a null target. Recorded as chosen=- held=<who>.
//   dev aggro collide <list|none> server: these actors' colliders are on whenever enemies think or act
//   dev aggro off                everything back as it was
internal static class AggroAudit
{
    static Harmony harmony;
    static System.Reflection.MethodInfo modSkip;
    static bool thinking;
    static string mode = "native";
    static readonly List<string> candidates = new(), collide = new();
    static string placeholder;
    sealed class Enemy { internal bool Described; internal string Attracted, Line = ""; internal int Calls; internal float At; }
    static readonly Dictionary<IntPtr, Enemy> enemies = new();

    static readonly Dictionary<int, (GameObject Object, int Layer)> layers = new();
    static void Restore() { foreach (var (o, layer) in layers.Values) if (o != null) o.layer = layer; layers.Clear(); }
    static readonly Dictionary<string, int> hitLooks = new();
    static void Say(string s) => DriverLoop.Log("dev: " + s);
    static GameManager Gm => DriverLoop.Gm is { } g && !g.WasCollected ? g : null;
    static Type Mod(string name) => Type.GetType("NoahCoop." + name + ", NoahCoop", false);
    static bool Server => Mod("ServerMode") is { } t && (bool)AccessTools.Property(t, "Active").GetValue(null);

    // The server's own Noah and the two stand-ins, as they are now.
    static BattleCharaData Actor(string who)
    {
        if (who == "noah") return Gm?.GetPlayerCtrl()?.Character;
        if (!Server || Mod("ServerSlots") is not { } t) return null;
        foreach (var slot in (IEnumerable)AccessTools.Field(t, "slots").GetValue(null))
            if ("P" + AccessTools.Field(slot.GetType(), "Number").GetValue(slot) == who)
                return AccessTools.Field(slot.GetType(), "Chara").GetValue(slot) is BattleCharaData c && !c.WasCollected ? c : null;
        return null;
    }
    static string Name(BattleCharaData c)
    {
        if (c == null) return "-";
        foreach (var who in new[] { "noah", "P1", "P2" }) if (Actor(who) is { } a && a.Pointer == c.Pointer) return who;
        return "other:" + c.gameObject.name.Replace(' ', '_');
    }
    static bool Colliding(BattleCharaData c) => c != null && c.GetComponentsInChildren<Collider2D>(true).Any(x => x.enabled);

    internal static void Command(string[] w, string cmd)
    {
        string what = w.Length > 2 ? w[2] : "";
        var list = w.Length > 3 ? w[3].Split(',', StringSplitOptions.RemoveEmptyEntries).Where(x => x != "none").ToList() : new List<string>();
        if (what == "off") { Off(); Say("done aggro off"); return; }
        if (what == "label" && w.Length == 4) { CombatAudit.Note("aggro-step", "name=" + w[3]); Say("done aggro label " + w[3]); return; }
        if (what is "assign" or "candidates" or "collide" or "placeholder" && list.Any(x => x is not ("noah" or "P1" or "P2"))) { Say("refused: aggro actors are noah, P1 and P2"); return; }
        if (what is "think" or "assign" or "candidates" or "collide" or "placeholder" && !Server) { Say("refused: aggro " + what + " is for the server"); return; }
        Watch();
        if (what == "think" && w.Length == 4 && w[3] is "on" or "off") Think(w[3] == "on");
        else if (what == "native") mode = "native";
        else if (what == "assign" && list.Count == 1) { mode = "assign"; candidates.Clear(); candidates.AddRange(list); }
        else if (what == "candidates" && list.Count > 0) { mode = "candidates"; candidates.Clear(); candidates.AddRange(list); }
        else if (what == "placeholder" && list.Count == 1 && list[0] != "noah") placeholder = list[0];
        else if (what == "collide" && w.Length == 4) { Restore(); collide.Clear(); collide.AddRange(list); }
        else if (what != "on") { Say("refused: unknown command " + cmd); return; }
        hitLooks.Clear();
        enemies.Clear();   // a new arrangement: nothing has attracted anything yet
        var state = $"think={(thinking ? 1 : 0)} mode={mode} actors={(mode == "native" ? "-" : string.Join(",", candidates))} collide={(collide.Count == 0 ? "-" : string.Join(",", collide))}";
        CombatAudit.Note("aggro-setup", state);
        Say("done aggro " + state);
    }

    static void Watch()
    {
        if (harmony != null) return;
        harmony = new Harmony("local.noah.testdriver.aggro");
        harmony.Patch(AccessTools.Method(typeof(AiCompornent), nameof(AiCompornent.SetTarget)), prefix: new HarmonyMethod(typeof(AggroAudit), nameof(Given)));
        harmony.Patch(AccessTools.Method(typeof(EnemyController), nameof(EnemyController.UpdateEnemyThink)), prefix: new HarmonyMethod(typeof(AggroAudit), nameof(Colliders)) { priority = Priority.First });
        harmony.Patch(AccessTools.Method(typeof(BattleCharaData), nameof(BattleCharaData.UpdateHit)), prefix: new HarmonyMethod(typeof(AggroAudit), nameof(Hit)) { priority = Priority.First });
        harmony.Patch(AccessTools.Method(typeof(EnemyController), nameof(EnemyController.UpdateEnemyAct)), prefix: new HarmonyMethod(typeof(AggroAudit), nameof(Colliders)));
    }

    // NoahCoop's own prefix is taken off and put back, so what runs is exactly the game's think.
    static void Think(bool on)
    {
        if (on == thinking) return;
        var think = AccessTools.Method(typeof(EnemyController), nameof(EnemyController.UpdateEnemyThink));
        modSkip ??= AccessTools.Method(Mod("ServerNoah"), "NoTargetWithoutPlayers");
        var mod = Harmony.GetPatchInfo(think)?.Prefixes.FirstOrDefault(p => p.PatchMethod == modSkip);
        if (on)
        {
            if (mod == null) throw new InvalidOperationException("NoahCoop's think skip is not patched in");
            harmony.Unpatch(think, modSkip);
        }
        else new Harmony(modOwner ?? "local.noah.testdriver.aggro").Patch(think, prefix: new HarmonyMethod(modSkip));
        if (mod != null) modOwner = mod.owner;
        thinking = on;
    }
    static string modOwner;

    static void Off()
    {
        if (harmony == null) return;
        Think(false); Restore();
        harmony.UnpatchSelf(); harmony = null;
        mode = "native"; candidates.Clear(); collide.Clear(); enemies.Clear(); placeholder = null;
        CombatAudit.Note("aggro-setup", "off");
    }

    // The game's movement and its search areas use 2D physics: an actor without colliders cannot be noticed or hit.
    // NoahCoop switches them off again on its next pass.
    static void Colliders()
    {
        foreach (var who in collide)
        {
            var c = Actor(who); if (c == null) continue;
            // A stand-in's colliders are on the Default layer, which no enemy search looks at (measured 26 December):
            // each takes the layer of the server Noah's collider of the same name while this help is on.
            var like = who == "noah" ? null : Actor("noah")?.GetComponentsInChildren<Collider2D>(true).ToList();
            foreach (var col in c.GetComponentsInChildren<Collider2D>(true))
            {
                col.enabled = true;
                if (like == null) continue;
                var same = like.FirstOrDefault(x => x.gameObject.name == col.gameObject.name);
                if (same == null || same.gameObject.layer == col.gameObject.layer) continue;
                if (!layers.ContainsKey(col.gameObject.GetInstanceID()))
                {
                    layers[col.gameObject.GetInstanceID()] = (col.gameObject, col.gameObject.layer);
                    CombatAudit.Note("aggro-layer", $"actor={who} collider={col.gameObject.name.Replace(' ', '_')} from={LayerMask.LayerToName(col.gameObject.layer)} to={LayerMask.LayerToName(same.gameObject.layer)}");
                }
                col.gameObject.layer = same.gameObject.layer;
            }
            foreach (var body in c.GetComponentsInChildren<Rigidbody2D>(true)) body.simulated = true;
        }
    }

    // Hits that reach one of the server's three Noahs, before the game (or NoahCoop) deals with them.
    static void Hit(BattleCharaData __instance)
    {
        try
        {
            var hits = __instance.mHitInfo?.Data;
            if (!Server) return;
            var who = Name(__instance);
            if (who is "noah" or "P1" or "P2") hitLooks[who] = hitLooks.GetValueOrDefault(who) + 1;
            if (hits == null || hits.Count == 0) return;
            if (who is "noah" or "P1" or "P2") CombatAudit.Note("aggro-hit", $"actor={who} hits={hits.Count} hp={__instance.Parameter?.GetHp()}");
        }
        catch (Exception ex) { DriverLoop.Log("combat tick: aggro: " + ex.Message); }
    }

    // The enemy's own search area, once per enemy, and what each actor offers it: which layers it looks at, its
    // frames (relative to the enemy, as the game keeps them) and each actor's colliders.
    static void Describe(AiCompornent ai, BattleCharaData me, SearchCollision search)
    {
        var frames = new List<string>();
        if (search.SearchFrames != null) foreach (var f in search.SearchFrames)
            frames.Add($"{f.Shape}:box={f.Box.Rect.x:F2},{f.Box.Rect.y:F2},{f.Box.Rect.width:F2},{f.Box.Rect.height:F2}/{f.Box.Angle:F0}:circle={f.Sphere.Position.x:F2},{f.Sphere.Position.y:F2},{f.Sphere.Radius:F2}");
        var layers = string.Join(",", Enumerable.Range(0, 32).Where(i => (search.mLayerMask & (1 << i)) != 0).Select(i => LayerMask.LayerToName(i)));
        var actors = new List<string>();
        foreach (var who in new[] { "noah", "P1", "P2" })
            if (Actor(who) is { } a)
                actors.Add(who + ":" + string.Join("+", a.GetComponentsInChildren<Collider2D>(true).Select(c => $"{LayerMask.LayerToName(c.gameObject.layer)}/{(c.enabled ? 1 : 0)}/{(c.gameObject.activeInHierarchy ? 1 : 0)}@{c.bounds.center.x:F1},{c.bounds.center.y:F1}")));
        CombatAudit.Note("aggro-search", $"h={CombatAudit.Ref(me)} condition={ai.mCurrentCondition} mask={layers} active={(search.gameObject.activeInHierarchy ? 1 : 0)} frames={string.Join(";", frames)} actors={string.Join(";", actors)}");
    }

    static void Given(AiCompornent __instance, ref BattleCharaData _target)
    {
        try
        {
            var me = __instance.CharaData; if (me == null) return;
            if (!enemies.TryGetValue(__instance.Pointer, out var e)) enemies[__instance.Pointer] = e = new Enemy();
            var native = _target;
            string held = null;   // who the enemy is given only as a placeholder, nothing being chosen
            var noticed = new List<string>(); var seen = new List<string>();
            var search = __instance.mDiscoveryCollider;
            foreach (var who in new[] { "noah", "P1", "P2" })
            {
                var a = Actor(who); if (a == null) continue;
                bool n = search.IsValid() && search.IsDiscoveryTarget(a);
                seen.Add($"{who}:{Vector2.Distance(me.transform.position, a.transform.position):F2}:col{(Colliding(a) ? 1 : 0)}:noticed{(n ? 1 : 0)}:{a.transform.position.x:F2},{a.transform.position.y:F2}:hp{a.Parameter?.GetHp()}");
                if (n && candidates.Contains(who)) noticed.Add(who);
            }
            if (mode == "assign" && Actor(candidates[0]) is { } given) _target = given;
            if (mode == "candidates")
            {
                // A new enemy is not yet where it was put while it is in Init (measured: it sits at x -3): nothing counts then.
                if (e.Attracted == null && noticed.Count == 1 && __instance.mCurrentCondition.ToString() != "Init") e.Attracted = noticed[0];
                if (e.Attracted != null && Actor(e.Attracted) is { } chosen) _target = chosen;
                else
                {
                    if (placeholder != null && Actor(placeholder) is { } stand) { _target = stand; held = placeholder; }
                }
            }
            e.Calls++;
            if (!e.Described && search.IsValid()) { e.Described = true; Describe(__instance, me, search.mSearchCollision); }
            // One line when anything that matters changes, and one a second otherwise; calls counts the game's calls since.
            var chosenName = held != null ? "-" : Name(_target);
            string key = $"native={Name(native)} chosen={chosenName} held={held ?? "-"} both={(noticed.Count > 1 ? 1 : 0)} noticed={string.Join(",", noticed)} cam={(__instance.IsInCamera() ? 1 : 0)} way={me.Character?.GetCharaWay()} condition={__instance.mCurrentCondition} action={__instance.mCurrentActionType} {string.Join(" ", seen.Select(s => { var p = s.Split(':'); return p[0] + p[2] + p[3]; }))}";
            float now = Time.realtimeSinceStartup;
            if (key == e.Line && now - e.At < 1) return;
            e.Line = key; e.At = now;
            CombatAudit.Note("aggro", $"h={CombatAudit.Ref(me)} enemy={me.transform.position.x:F2},{me.transform.position.y:F2} mode={mode} native={Name(native)} chosen={chosenName} held={held ?? "-"} noticed={(noticed.Count == 0 ? "-" : string.Join(",", noticed))} cam={(__instance.IsInCamera() ? 1 : 0)} way={me.Character?.GetCharaWay()} condition={__instance.mCurrentCondition} action={__instance.mCurrentActionType} calls={e.Calls} hitlooks={(hitLooks.Count == 0 ? "-" : string.Join(",", hitLooks.OrderBy(k => k.Key).Select(k => k.Key + ":" + k.Value)))} actors={(seen.Count == 0 ? "-" : string.Join(";", seen))}");
            e.Calls = 0;
        }
        catch (Exception ex) { DriverLoop.Log("combat tick: aggro: " + ex.Message); }
    }
}
