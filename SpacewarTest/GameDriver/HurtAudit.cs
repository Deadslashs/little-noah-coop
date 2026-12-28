using System;
using System.Collections.Generic;
using System.Globalization;
using Game;
using Game.Core;
using GR;
using HarmonyLib;
using UnityEngine;

// v0.5.2-b step 07: what happens to each Noah in this process. Reads only, but for "forge".
//   dev dmg on|off    records into combat.log (needs combat track on):
//     "nh"      a Noah's HP, hurt pose, reaction, protection, hit flash or drawn parts changed (checked every frame)
//     "nhit"    a hit or heal the game's UpdateHit worked through on a Noah, with what DamageHp and HealHp were given
//     "popup"   a number the game's own damage display shows
//     "hsent" (player: what the mod tells), "hshown" (player: what it made of the other's), "hjudged" (server)
//   dev dmg noahs     each Noah here: HP and place
//   dev dmg hp <n>    this game's own Noah is given this much HP (developer)     dev dmg potion   the potion button
//   dev dmg forge <k> same|new [slot=n]   send again the k-th message this game has sent
// Who: "own" and "partner" in a player's game; "P1", "P2" and "server" on the server.
internal static class HurtAudit
{
    static Harmony harmony;
    static bool on, forging;
    static readonly CultureInfo Inv = CultureInfo.InvariantCulture;
    static string F(float v) => v.ToString("F2", Inv);
    static string S(object o) => o == null ? "-" : (o.ToString() is { Length: > 0 } s ? s.Replace("(Clone)", "").Replace(' ', '_') : "-");
    static void Say(string s) => DriverLoop.Log("dev: " + s);
    static GameManager Gm => DriverLoop.Gm is { } g && !g.WasCollected ? g : null;
    static Type Mod(string name) => Type.GetType("NoahCoop." + name + ", NoahCoop", false);
    static bool Server => Mod("ServerMode") is { } t && (bool)AccessTools.Property(t, "Active").GetValue(null);

    internal static void Command(string[] w, string cmd)
    {
        string what = w.Length > 2 ? w[2] : "";
        if (what == "on") { Install(); on = true; last.Clear(); shownTexts.Clear(); Say("done dmg on"); }
        else if (what == "off") { on = false; Say("done dmg off"); }
        else if (what == "noahs") Report();
        else if (what == "forge" && w.Length >= 5) Forge(w);
        // This game's own Noah only. Setting HP is a developer's doing and is recorded as such; the potion is the game's own button.
        else if (what == "hp" && w.Length == 4 && int.TryParse(w[3], out int hp) && hp > 0 && Gm?.GetPlayerCtrl()?.Character?.Parameter is { } own)
        {
            own.SetHp(Math.Min(hp, own.GetMaxHp())); CombatAudit.Note("nset", $"hp={own.GetHp()}"); Say($"done dmg hp {own.GetHp()}");
        }
        else if (what == "potion" && Gm?.GetPlayerCtrl()?.Character is { } drinker)
        {
            if (drinker.TryCast<PlayerCharaData>() is { } noah) Say($"done dmg potion asked={(noah.RequestPotion() ? 1 : 0)}");
            else Say($"refused: this Noah is a {drinker.GetIl2CppType().Name}, not a PlayerCharaData");
        }
        else Say("refused: unknown command " + cmd);
    }

    static IEnumerable<(string Who, BattleCharaData C)> Noahs()
    {
        var own = Gm?.GetPlayerCtrl()?.Character;
        if (Server)
        {
            if (own != null) yield return ("server", own);
            foreach (var s in (Array)AccessTools.Field(Mod("ServerSlots"), "slots").GetValue(null))
            {
                var c = AccessTools.Field(s.GetType(), "Chara").GetValue(s) as BattleCharaData;
                if (c != null && !c.WasCollected) yield return ("P" + AccessTools.Field(s.GetType(), "Number").GetValue(s), c);
            }
            yield break;
        }
        if (own != null) yield return ("own", own);
        if (Mod("SecondPlayer") is { } second && AccessTools.Field(second, "P2Chara")?.GetValue(null) is BattleCharaData other && !other.WasCollected) yield return ("partner", other);
    }

    static string Who(BattleCharaData c)
    {
        foreach (var (who, n) in Noahs()) if (n.Pointer == c.Pointer) return who;
        return null;
    }

    static string Anim(BattleCharaData c) => S(c.Character?.AnimState?.mCurrentAnimData?.AnimData?.AnimName);

    // The character effects running on it: the game's hit flash is one of them.
    static string Flash(BattleCharaData c)
    {
        var effects = c.Character?.mCharacterEffect?.mEffects;
        if (effects == null) return "-";
        var ids = new List<string>();
        for (int i = 0; i < effects.mCount; i++) ids.Add(S(effects.mData[i].ID));
        return ids.Count == 0 ? "-" : string.Join(",", ids);
    }

    static int Drawn(BattleCharaData c)
    {
        int n = 0;
        foreach (var r in c.GetComponentsInChildren<Renderer>(true)) if (r.enabled && r.gameObject.activeInHierarchy) n++;
        return n;
    }

    static readonly Dictionary<string, string> last = new();
    static readonly Dictionary<long, string> shownTexts = new();

    internal static void Tick()
    {
        if (!on || Gm == null) return;
        try
        {
            // What the server has for each player, whatever becomes of its stand-in for that player.
            if (Server)
                for (int n = 1; n <= 2; n++)
                {
                    string who = "P" + n, told = "told=" + Told(who);
                    if (last.TryGetValue(who, out var had) && had == told) continue;
                    last[who] = told;
                    CombatAudit.Note("nh", $"who={who} {told}");
                }
            foreach (var (who, c) in Noahs())
            {
                if (Server && who != "server" || c.Parameter == null || c.Character == null) continue;
                var at = c.transform.position;
                string state = $"hp={c.Parameter.GetHp()} max={c.Parameter.GetMaxHp()} anim={Anim(c)} react={(c.Character.IsReaction() ? 1 : 0)} protected={(c.mNoHitInterval > 0 ? 1 : 0)} flash={Flash(c)} drawn={Drawn(c)}";
                if (last.TryGetValue(who, out var was) && was == state) continue;
                last[who] = state;
                CombatAudit.Note("nh", $"who={who} {state} left={F(c.mNoHitInterval)} x={F(at.x)} y={F(at.y)} state={Gm.mState.state}");
            }
            Popups();
        }
        catch (Exception e) { DriverLoop.Log("combat dmg: audit: " + e.Message); }
    }

    // The HP the server has for a player: what that player's game last told it.
    static int Told(string who)
    {
        var motion = ((Array)AccessTools.Field(Mod("ServerSlots"), "motions").GetValue(null)).GetValue(who[1] - '1');
        return (int)AccessTools.Field(motion.GetType(), "Hp").GetValue(motion);
    }

    static void Popups()
    {
        var list = Gm.GetUI()?.mDamageView?.mList;
        if (list == null) return;
        // A number is one place of the display's pool: it is recorded when the place comes into use or its number changes.
        int v = 0;
        foreach (var view in list)
        {
            var data = view?.mTextData;
            v++;
            if (data == null) continue;
            int i = 0;
            foreach (var t in data)
            {
                long key = v * 100000L + i++;
                if (t == null || !t.Active) { shownTexts.Remove(key); continue; }
                string now = t.Value.ToString();
                if (shownTexts.TryGetValue(key, out var was) && was == now) continue;
                shownTexts[key] = now;
                CombatAudit.Note("popup", $"value={now} view={S(view.gameObject.name)}");
            }
        }
    }

    static void Report()
    {
        int n = 0;
        foreach (var (who, c) in Noahs())
        {
            if (c.Parameter == null) continue;
            n++; var at = c.transform.position;
            Say($"dmg noah who={who} hp={c.Parameter.GetHp()} max={c.Parameter.GetMaxHp()} x={F(at.x)} y={F(at.y)}");
        }
        Say($"done dmg noahs {n}");
    }

    // ---- the mod's own messages ----
    static readonly List<byte[]> sent = new();
    static uint U(byte[] b, int at) => BitConverter.ToUInt32(b, at);
    static int I(byte[] b, int at) => BitConverter.ToInt32(b, at);
    static IntKey128 Id(byte[] b, int at) => new() { Value0 = BitConverter.ToUInt64(b, at), Value1 = BitConverter.ToUInt64(b, at + 8) };
    static string Packet(byte[] b) => $"counter={U(b, 12)} slot={b[16]} what={b[17]} visit={U(b, 18)} amount={I(b, 22)} hp={I(b, 26)} max={I(b, 30)} cause={b[34]} enemy={(Id(b, 35).IsValid() ? S(Id(b, 35)) : "-")} sentms={U(b, 59)}";

    static void Sent(byte[] __0)
    {
        if (!on) return;
        try { sent.Add((byte[])__0.Clone()); CombatAudit.Note("hsent", $"k={sent.Count - 1} forged={(forging ? 1 : 0)} {Packet(__0)}"); }
        catch (Exception e) { DriverLoop.Log("combat dmg: audit: " + e.Message); }
    }
    static void Shown(byte[] __0, string __1)
    {
        if (on) CombatAudit.Note("hshown", $"{Packet(__0)} dropped={(__1 == null ? "-" : __1.Replace(' ', '_'))}");
    }
    static void Relayed(byte[] __1)
    {
        if (on && __1.Length > 63 && __1[3] == 30) CombatAudit.Note("hrelay", $"size={__1.Length} {Packet(__1)}");
    }
    static void Arrived(byte[] __0, int __1)
    {
        if (!on || __0[3] != 30) return;
        var link = Mod("PlayerLink");
        object F(string n) => AccessTools.Field(link, n)?.GetValue(null) ?? AccessTools.Property(link, n)?.GetValue(null);
        CombatAudit.Note("harrived", $"size={__1} active={F("Active")} to={(BitConverter.ToUInt64(__0, 4) == (ulong)F("link") ? 1 : 0)} from={__0[16]} other={F("other")}");
    }
    static void Judged(int __0, byte[] __1, string __2)
    {
        if (on) CombatAudit.Note("hjudged", $"player={__0} {Packet(__1)} refused={(__2 == null ? "-" : __2.Replace(' ', '_'))}");
    }

    static void Forge(string[] w)
    {
        if (!int.TryParse(w[3], out int k) || k < 0 || k >= sent.Count || Mod("ServerEnemies") is not { } t) { Say("refused: no such message " + w[3]); return; }
        var b = (byte[])sent[k].Clone();
        for (int i = 5; i < w.Length; i++)
        {
            var kv = w[i].Split('=');
            if (kv[0] == "slot") b[16] = byte.Parse(kv[1]);
        }
        if (w[4] == "new")
        {
            var counter = AccessTools.Field(t, "hurtSent");
            uint next = (uint)counter.GetValue(null) + 1; counter.SetValue(null, next);
            BitConverter.GetBytes(next).CopyTo(b, 12);
        }
        forging = true;
        try { AccessTools.Method(t, "PostHurt").Invoke(null, new object[] { b }); }
        finally { forging = false; }
        Say($"done dmg forge {k} {Packet(b)}");
    }

    // ---- the game's own hits and heals on a Noah ----
    static void Install()
    {
        if (harmony != null) return;
        harmony = new Harmony("local.noah.testdriver.hurt");
        // The way a message takes to the partner: the server's sending, its arrival in the game, and the showing.
        harmony.Patch(AccessTools.Method(Mod("ServerSteam"), "Send"), prefix: new HarmonyMethod(typeof(HurtAudit), nameof(Relayed)));
        harmony.Patch(AccessTools.Method(Mod("PlayerLink"), "Receive"), prefix: new HarmonyMethod(typeof(HurtAudit), nameof(Arrived)));
        harmony.Patch(AccessTools.Method(typeof(BattleCharaData), nameof(BattleCharaData.UpdateHit)),
            prefix: new HarmonyMethod(typeof(HurtAudit), nameof(Before)) { priority = Priority.First + 100 },
            finalizer: new HarmonyMethod(typeof(HurtAudit), nameof(After)));
        harmony.Patch(AccessTools.Method(typeof(BattleCharaParameter), nameof(BattleCharaParameter.DamageHp)), prefix: new HarmonyMethod(typeof(HurtAudit), nameof(Damage)));
        harmony.Patch(AccessTools.Method(typeof(BattleCharaParameter), nameof(BattleCharaParameter.HealHp)), prefix: new HarmonyMethod(typeof(HurtAudit), nameof(Heal)));
        harmony.Patch(AccessTools.Method(Mod("ServerEnemies"), "PostHurt"), prefix: new HarmonyMethod(typeof(HurtAudit), nameof(Sent)));
        harmony.Patch(AccessTools.Method(Mod("HurtShow"), "Showed"), prefix: new HarmonyMethod(typeof(HurtAudit), nameof(Shown)));
        harmony.Patch(AccessTools.Method(Mod("ServerSlots"), "HurtJudged"), prefix: new HarmonyMethod(typeof(HurtAudit), nameof(Judged)));
    }

    sealed class Batch { internal BattleCharaData Who; internal int Hp; internal float Protected; internal List<string> Hits = new(), Calls = new(); }
    static Batch current;

    static void Before(BattleCharaData __instance)
    {
        current = null;
        if (!on) return;
        try
        {
            var data = __instance.mHitInfo?.Data;
            if (data == null || data.Count == 0 || __instance.Parameter == null || Who(__instance) == null) return;
            var batch = new Batch { Who = __instance, Hp = __instance.Parameter.GetHp(), Protected = __instance.mNoHitInterval };
            foreach (var hit in data)
            {
                if (hit == null) continue;
                var a = hit.AttackChara;
                batch.Hits.Add($"attackerType={hit.AttackCharaType} attacker={(a == null ? "-" : CombatAudit.GeneratorOf(a))} name={(a == null ? "-" : S(a.gameObject.name))} value={F(hit.Value)} heal={(hit.bHealEffect ? 1 : 0)} gimmick={(hit.bStageGimmick ? 1 : 0)} hit={(hit.HitHdl is { } h ? h.index + "." + h.version : "-")} quiet={(hit.bDisableView ? 1 : 0)}");
            }
            current = batch;
        }
        catch (Exception e) { DriverLoop.Log("combat dmg: audit: " + e.Message); }
    }

    static void Call(string kind, BattleCharaParameter p, int n)
    {
        if (on && current != null && current.Who.Parameter?.Pointer == p.Pointer) current.Calls.Add($"{kind}:{n}@{p.GetHp()}");
    }
    static void Damage(BattleCharaParameter __instance, int __0) => Call("damage", __instance, __0);
    static void Heal(BattleCharaParameter __instance, int __0) => Call("heal", __instance, __0);

    static void After(BattleCharaData __instance)
    {
        var batch = current;
        if (batch == null || batch.Who.Pointer != __instance.Pointer) return;
        current = null;
        try
        {
            string calls = batch.Calls.Count == 0 ? "-" : string.Join(",", batch.Calls);
            for (int i = 0; i < batch.Hits.Count; i++)
                CombatAudit.Note("nhit", $"who={Who(__instance)} of={i + 1}/{batch.Hits.Count} {batch.Hits[i]} calls={calls} hpBefore={batch.Hp} hpAfter={__instance.Parameter.GetHp()} protectedBefore={F(batch.Protected)}");
        }
        catch (Exception e) { DriverLoop.Log("combat dmg: audit: " + e.Message); }
    }
}
