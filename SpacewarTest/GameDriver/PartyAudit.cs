using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Reflection;
using System.Text;
using Game;
using GR;
using HarmonyLib;
using UnityEngine;

// v0.5.1-b step 10, QA only: what each player looks like in their own game, in the other game and on the server.
//   party status            a game: its own skin, HP and Lilliputs, and the same of the other player as shown; the server: what it passes on
//   party track <s>         records for <s> seconds, frame by frame, into looks.log beside the trace: O = own, S = the other as shown, each
//                           with every actor's animation, place and way; E = effect sent, R = effect shown, X = an effect the game made
//                           by itself on an actor that is only shown; G = any effect in its first eight frames: which one, its age, whether it is on, its place, turn and size;
//                           B = a thrown thing's flight, by its number, own or shown
//   party hp <n>            a game: this player's HP (and keeps -God from filling it up). "party hp full" ends it
//   party name <text>       a game: stands in for the other lobby member's Steam name (both test games share one account)
//   party forge             a game: looks for the other player's character, of no skin, with no Lilliput, cut short, from another room, twice
//   party give <id>         a game: one more Lilliput for this player, put into the attack row
//   party list              the Lilliputs in the game's table, one of each two versions
//   party row <id> ...      a game: these Lilliputs in place of its own
//   party unread            a game: as if every shown actor had been drawn before its animations were loaded
//   party loop on|off       a game: start or end a real looping effect attached to this player's Noah
//   party stale             a game: feed a valid type 17 effect packet stamped with another room into PlayerLink.Receive
//   party left              the names of all effects that are on now, anywhere
//   party fx                every effect that is on now, near this player or on an actor
//   party skins             the game's own skin table
internal static class PartyAudit
{
    const BindingFlags Any = BindingFlags.Static | BindingFlags.Public | BindingFlags.NonPublic;
    // The mod from before step 10 has only some of this; its status then says what it shows.
    static Type Mod(string name) => Type.GetType("NoahCoop." + name + ", NoahCoop", false);
    static object S(string type, string field) => Mod(type) is { } t ? AccessTools.Field(t, field)?.GetValue(null) : null;
    static object P(string type, string name) => Mod(type) is { } t ? AccessTools.Property(t, name)?.GetValue(null) : null;
    static bool Server => (bool)P("ServerMode", "Active");
    static void Log(string s) => DriverLoop.Log("party: " + s);
    static string F(float v) => v.ToString("F2", CultureInfo.InvariantCulture);
    static BattleCharaData Own => DriverLoop.Gm is { } gm && !gm.WasCollected ? gm.GetPlayerCtrl()?.Character : null;
    static BattleCharaData Shown => (BattleCharaData)(Mod("PlayerLook") != null ? P("PlayerLink", "Shown") : S("SecondPlayer", "P2Chara"));
    static readonly string Looks = Path.Combine(DriverLoop.Dir, "looks.log");

    static bool patched;
    static void Install()
    {
        if (patched || Server || Mod("PlayerLook") == null) return;
        patched = true;
        var h = new Harmony("noah.test.party");
        h.Patch(AccessTools.Method(Mod("PlayerLink"), "Render"), postfix: new HarmonyMethod(typeof(PartyAudit), nameof(Sample)));
        h.Patch(AccessTools.Method(Mod("PlayerLook"), "SendEffect"), prefix: new HarmonyMethod(typeof(PartyAudit), nameof(Sent)));
        h.Patch(AccessTools.Method(Mod("RemoteEffects"), "Show"), prefix: new HarmonyMethod(typeof(PartyAudit), nameof(Seen)));
        h.Patch(AccessTools.Method(typeof(EffectComponent), nameof(EffectComponent.OnEnable)), postfix: new HarmonyMethod(typeof(PartyAudit), nameof(Enabled)));
        h.Patch(AccessTools.Method(Mod("SteamLobby"), "OtherName"), prefix: new HarmonyMethod(typeof(PartyAudit), nameof(NamePrefix)));
    }

    static string name;
    static bool NamePrefix(ref string __result) { if (name == null) return true; __result = name; return false; }

    // ---- Recording ----
    static float until;
    static readonly List<string> lines = new();
    static readonly List<EffectComponent> made = new();
    static readonly List<(EffectComponent Fx, bool Replay, int Frame)> watched = new();
    static long Ms => DateTimeOffset.UtcNow.ToUnixTimeMilliseconds();
    static readonly Dictionary<int, string> names = new();
    static string Name(EffectComponent fx) { string n = fx.gameObject.name.Replace("(Clone)", "").Trim(); names[Animator.StringToHash(n)] = n; return n; }
    static string Of(int hash) => names.TryGetValue(hash, out var n) ? n : hash.ToString();
    static string V(Vector3 v) => F(v.x) + "," + F(v.y);
    static void Sent(int prefab, int actor, bool attached, Vector3 at) { if (until > 0) lines.Add($"E {Ms} {Of(prefab)} {actor} {attached} {V(at)}"); }
    static void Seen(int prefab, BattleCharaData actor, bool attached, Vector3 at) { if (until > 0) lines.Add($"R {Ms} {Of(prefab)} {Index(actor)} {attached} {V(at)}"); }
    static void Enabled(EffectComponent __instance)
    {
        if (__instance == null) return;
        Name(__instance);
        if (until <= 0) return;
        bool replay = (bool)S("RemoteEffects", "replaying");
        watched.Add((__instance, replay, Time.frameCount));
        if (!replay) made.Add(__instance);
    }
    static int Index(BattleCharaData c)
    {
        if (c == null) return -1;
        if (Shown?.Pointer == c.Pointer) return 0;
        var r = Roster; for (int i = 0; i < r.Count; i++) if (Actor(i, r[i])?.Pointer == c.Pointer) return i + 1;
        return -1;
    }
    static List<IntKey128> Roster => (List<IntKey128>)S("PlayerLook", "Roster") ?? new();
    static BattleCharaData Actor(int i, IntKey128 id) => (BattleCharaData)AccessTools.Method(Mod("CompanionBag"), "Actor").Invoke(null, new object[] { i, id });
    static string One(BattleCharaData c) => c?.Character == null || c.WasCollected ? "none" : !c.gameObject.activeInHierarchy ? "hidden" :
        $"{c.Character.AnimState?.mCurrentAnimData?.AnimData?.AnimName}|{V(c.transform.position)}|{c.Character.GetCharaWay()}";
    static List<(IntKey128 Id, BattleCharaData C)> Mine()
    {
        var all = new List<(IntKey128, BattleCharaData)>();
        var list = DriverLoop.Gm?.mAllyCharaMng?.charaList;
        if (list != null) foreach (var e in list) if (e != null && e.GetSmnId().IsValid()) all.Add((e.GetSmnId(), e.Chara));
        return all;
    }
    static void Line(long ms, string whose, uint number, EffectComponent fx)
    {
        if (fx == null || fx.WasCollected || !fx.gameObject.activeInHierarchy || !fx.IsLine() || fx.mLine == null || fx.mLine.positionCount < 2) return;
        var l = fx.mLine; Vector3 a = l.GetPosition(0), b = l.GetPosition(l.positionCount - 1);
        if (!l.useWorldSpace) { a = l.transform.TransformPoint(a); b = l.transform.TransformPoint(b); }
        lines.Add($"L {ms} {whose} {number} {V(a)} {V(b)} {Name(fx)} {F(l.widthMultiplier)}");
    }
    static void Sample()
    {
        if (until == 0) return;
        if (Time.realtimeSinceStartup > until) { until = 0; File.WriteAllLines(Looks, lines); Log($"tracked {lines.Count} lines"); lines.Clear(); made.Clear(); watched.Clear(); return; }
        long ms = Ms;
        lines.Add($"O {ms} {One(Own)} {string.Join(" ", Mine().Select(x => One(x.C)))}");
        var r = Roster;
        lines.Add($"S {ms} {One(Shown)} {string.Join(" ", r.Select((id, i) => One(Actor(i, id))))}");
        foreach (var fx in made)
            if (fx != null && !fx.WasCollected && Shown is { } o)
            {
                var body = fx.AttachObject?.Character; int who = body == null ? -1 : o.Character.Pointer == body.Pointer ? 0 : -1;
                for (int i = 0; who < 0 && body != null && i < r.Count; i++) if (Actor(i, r[i])?.Character?.Pointer == body.Pointer) who = i + 1;
                bool near = body == null && (fx.transform.position - o.transform.position).sqrMagnitude < 1 && Own != null && (fx.transform.position - Own.transform.position).sqrMagnitude > 4;
                if (who >= 0 || near) lines.Add($"X {ms} {Name(fx)} {who} {fx.IsAttach} {V(fx.transform.position)}");
            }
        made.Clear();
        if (S("RemoteEffects", "flying") is System.Collections.IEnumerable own)
            foreach (var f in own)
            {
                var t = f.GetType(); var fx = (EffectComponent)AccessTools.Field(t, "Fx").GetValue(f);
                if (fx != null && !fx.WasCollected && fx.gameObject.activeInHierarchy) lines.Add($"B {ms} own {AccessTools.Field(t, "Number").GetValue(f)} {V(fx.transform.position)} {Name(fx)}");
            }
        if (S("PlayerLook", "flights") is System.Collections.IDictionary flights)
            foreach (var (n, fx) in (Dictionary<int, EffectComponent>)S("RemoteEffects", "loose"))
                if (flights.Contains(n) && fx != null && !fx.WasCollected && fx.gameObject.activeInHierarchy) lines.Add($"B {ms} shown {n} {V(fx.transform.position)} {Name(fx)}");
        // The two ends of every beam, in its own game and shown.
        if (S("RemoteEffects", "going") is List<(EffectComponent, uint, int)> going) foreach (var (fx, n, _) in going) Line(ms, "own", n, fx);
        if (S("RemoteEffects", "shown") is Dictionary<int, EffectComponent> there) foreach (var (n, fx) in there) Line(ms, "shown", (uint)n, fx);
        for (int i = watched.Count - 1; i >= 0; i--)
        {
            var (fx, replay, frame) = watched[i];
            int age = Time.frameCount - frame;
            if (age >= 8) watched.RemoveAt(i);
            if (fx == null || fx.WasCollected) continue;
            var t = fx.transform; var e = t.eulerAngles; var s = t.lossyScale;
            lines.Add($"G {ms} {Name(fx)} {fx.Pointer}/{frame} {age} {(replay ? "shown" : "made")} on={fx.gameObject.activeInHierarchy} at={V(t.position)} turn={e.x:F0},{e.y:F0},{e.z:F0} scale={F(s.x)},{F(s.y)},{F(s.z)} bone={fx.AttachBoneName}");
        }
    }

    // ---- Status ----
    static string Gauge()
    {
        var list = EnemyHpGaugeManager.GetInstance()?.m_GaugeList;
        if (list == null || Shown == null) return "none";
        foreach (var g in list) if (g != null && g.IsUsed() && g.CharaData?.Pointer == Shown.Pointer) return (g.gameObject.activeInHierarchy ? "" : "off:") + F(g.HpGauge?.Fill?.fillAmount ?? -1);
        return "none";
    }
    static object Motion(int i, string field) { var s = ((Array)S("ServerSlots", "motions")).GetValue(i); return AccessTools.Field(s.GetType(), field).GetValue(s); }
    static void Status()
    {
        if (Server)
        {
            var text = new StringBuilder("server");
            for (int i = 0; i < 2; i++)
            {
                var refused = ((IEnumerable<KeyValuePair<string, int>>)Motion(i, "Refused")).Where(kv => kv.Key.StartsWith("look")).Select(kv => kv.Key.Replace(' ', '-') + ":" + kv.Value);
                text.Append($" p{i + 1}=[{((string)Motion(i, "Look"))?.Replace(' ', '_') ?? "nothing"}] hp{i + 1}={Motion(i, "Hp")}/{Motion(i, "MaxHp")} relayed{i + 1}={Motion(i, "Relayed")} refused{i + 1}=[{string.Join(",", refused)}]");
            }
            Log(text.ToString()); return;
        }
        var me = Own; var o = Shown; var r = Roster;
        int noahs = 0, bodies = 0, party = 0;
        foreach (var kv in DriverLoop.Gm.GetActiveList())
            if (kv.Value != null && kv.Value.gameObject.activeInHierarchy && (kv.Value.gameObject.name.StartsWith("Pfb_ChrNoa", StringComparison.Ordinal) || kv.Value.gameObject.name.StartsWith("Pfb_ChrZip", StringComparison.Ordinal))) noahs++;
        for (int i = 0; i < r.Count; i++) if (Actor(i, r[i]) is { } a) { party++; bodies += a.GetComponentsInChildren<Collider2D>(true).Count(c => c.enabled); }
        if (o != null) bodies += o.GetComponentsInChildren<Collider2D>(true).Count(c => c.enabled);
        Log($"game me=P{P("RouteLink", "Slot")} skin={me?.Parameter?.CharaId} model={me?.gameObject.name} height={F(Math.Abs(me?.transform.lossyScale.y ?? 0))} hp={me?.Parameter?.GetHp()}/{me?.Parameter?.GetMaxHp()} party=[{string.Join(",", Mine().Select(x => x.Id.ToString()))}] " +
            $"othermodel={o?.gameObject.name ?? "none"} otherheight={F(Math.Abs(o?.transform.lossyScale.y ?? 0))} otherhp={P("PlayerLook", "Hp")}/{P("PlayerLook", "MaxHp")} copyhp={o?.Parameter?.GetHp()}/{o?.Parameter?.GetMaxHp()} gauge={Gauge()} otherparty=[{string.Join(",", r.Select(x => x.ToString()))}] made={party} colliders={bodies} noahs={noahs} " +
            $"fxsent={S("RemoteEffects", "sent")} fxgot={S("RemoteEffects", "got")} fxmade={S("RemoteEffects", "made")} fxunknown={S("RemoteEffects", "noAsset")} looping={((System.Collections.ICollection)S("RemoteEffects", "shown"))?.Count} state={DriverLoop.Gm.mState.state} free={DriverLoop.Gm.IsFreePlay()}");
    }

    internal static bool KeepHp;
    static int hp;
    static bool giving;
    static EffectComponent testLoop;
    static EffectComponent FindLoopAsset() =>
        Resources.FindObjectsOfTypeAll<EffectComponent>().FirstOrDefault(fx =>
            fx != null && !fx.gameObject.scene.IsValid() &&
            (fx.IsLoop() || fx.bLoopEffect || fx.GetComponentsInChildren<ParticleSystem>(true).Any(ps => ps.main.loop)) &&
            fx.GetComponent<BattleCharaRing>() == null &&
            fx.gameObject.name.IndexOf("Enm", StringComparison.OrdinalIgnoreCase) < 0 &&
            fx.gameObject.name.IndexOf("Dead", StringComparison.OrdinalIgnoreCase) < 0);
    internal static void Tick()
    {
        if (giving && DriverLoop.Gm?.mAllyCharaMng is { } all) { all.LoadUpdate(); if (!all.IsLoading()) { all.UpdateAlly(); giving = false; Log("given"); } }
        if (KeepHp && Own?.Parameter is { } p && p.GetHp() != hp) p.SetHp(hp);
    }

    static void Forge()
    {
        var look = Mod("PlayerLook");
        int head = (int)AccessTools.Field(look, "Head").GetValue(null);
        var own = (byte[])AccessTools.Field(look, "lastLook").GetValue(null);
        var real = (byte[])AccessTools.Method(look, "Packet").Invoke(null, new object[] { (byte)1, (int)((own.Length - 28) / 16), own.Length, Time.realtimeSinceStartup, P("PlayerLink", "Here") });
        own.CopyTo(real, head);
        uint n = ((uint[])AccessTools.Field(look, "sent").GetValue(null))[1];
        byte me = real[16];
        void Send(uint number, Action<byte[]> change, int cut = 0) { var b = real.Take(real.Length - cut).ToArray(); BitConverter.GetBytes(number).CopyTo(b, 12); change(b); AccessTools.Method(Mod("RouteLink"), "Post").Invoke(null, new object[] { b, true }); }
        Send(n + 1, b => b[16] = (byte)(3 - me));
        Send(n + 1, b => b[16] = 9);
        Send(n + 1, b => b[head] ^= 0x55);
        Send(n + 1, b => BitConverter.GetBytes(-5).CopyTo(b, head + 20));
        Send(n + 1, b => { }, 1);
        Send(n + 1, b => b[72] ^= 0x55);
        Send(n - 1, b => { });
        Log($"forged seven looks as P{me}");
    }

    internal static bool Handle(string cmd)
    {
        if (!cmd.StartsWith("party ", StringComparison.Ordinal)) return false;
        try
        {
            Install();
            var w = cmd.Split(' ');
            switch (w[1])
            {
                case "status": Status(); break;
                case "track": if (File.Exists(Looks)) File.Delete(Looks); lines.Clear(); until = Time.realtimeSinceStartup + float.Parse(w[2], CultureInfo.InvariantCulture); Log("tracking"); break;
                case "hp": KeepHp = w[2] != "full"; if (KeepHp) hp = int.Parse(w[2]); else Own.Parameter.SetHp(Own.Parameter.GetMaxHp()); Tick(); Log("hp " + w[2]); break;
                case "name": name = cmd.Substring(11); Log("name set"); break;
                case "forge": Forge(); break;
                case "give":
                    var id = new IntKey128(w[2]); var data = GameMain.GetCurrent().GetGameStatus().BtlDataStatus;
                    data.AddAlly(id); bool put = data.SetAllySlot(id);
                    DriverLoop.Gm.mAllyParameterManager.UpdateParamData(); DriverLoop.Gm.mAllyCharaMng.LoadAlly(out _); giving = true;
                    Log($"give {id} in the attack row: {put}"); break;
                case "list":
                    Log("list " + string.Join(",", GameDataManager.GetCurrent().BtlAllyData.Rows.ToArray().Where(r => r != null).Select(r => r.ID.ToString()).Where(x => (x[^1] - '0') % 2 == 0))); break;
                case "row":
                {
                    var ids = w.Skip(2).Select(x => new IntKey128(x)).ToList(); var all = GameMain.GetCurrent().GetGameStatus().BtlDataStatus;
                    foreach (var t in new[] { AllySlotType.A, AllySlotType.B, AllySlotType.C }) for (int i = 0; i < all.Slot[(int)t].EnableSlotNum; i++) all.DeleteAllySlot(t, i);
                    all.ResetAllyUse();   // emptying a slot leaves its Lilliput counted as in use
                    // Only what is missing: the game refuses a Lilliput in its first version once three of it were given.
                    string Owned() => string.Join(",", ids.Select(x => { var s = x.ToString(); return all.GetAllyNum(x) + "+" + all.GetAllyNum(new IntKey128(s[..^1] + (char)(s[^1] + 1))); }));
                    string had = Owned();
                    foreach (var g in ids.GroupBy(x => x.ToString())) for (int n = all.GetAllyNum(g.First()); n < g.Count(); n++) all.AddAlly(g.First());
                    var sets = ids.Take(5).Select((x, i) => all.SetAllySlot(AllySlotType.A, x, i)).ToList();
                    DriverLoop.Gm.mAllyParameterManager.UpdateParamData(); DriverLoop.Gm.mAllyCharaMng.LoadAlly(out _); giving = true;
                    Log("row " + string.Join(",", sets) + " slots " + string.Join("/", all.Slot.Select(s => s.EnableSlotNum)) + " owned " + had + " then " + Owned()); break;
                }
                case "unread":
                    var known = (Dictionary<IntPtr, Dictionary<int, string>>)S("PlayerLink", "clips");
                    foreach (var names in known.Values) names.Clear();
                    Log($"unread {known.Count} actors"); break;
                case "loop":
                {
                    if (w.Length > 2 && w[2] == "off")
                    {
                        if (testLoop != null && !testLoop.WasCollected && testLoop.gameObject.activeSelf) testLoop.OnEffectEnd(true);
                        testLoop = null;
                        Log("loop off"); break;
                    }
                    var asset = FindLoopAsset();
                    if (asset == null || Own?.Character == null) { Log("loop failed: no looping asset or player"); break; }
                    var param = new EffectManager.CreateEffectParam { Position = Own.transform.position, Rotation = Quaternion.identity, bAttach = true, AttachObject = Own.Character.GetEffectAttachObject() };
                    testLoop = GameMain.GetCurrent()?.GetEffectMng()?.CreateEffect(asset, ref param);
                    Log(testLoop != null ? "loop on " + Name(testLoop) : "loop failed: CreateEffect returned null"); break;
                }
                case "stale":
                {
                    var look = Mod("PlayerLook"); var linkType = Mod("PlayerLink");
                    var asset = FindLoopAsset();
                    int head = (int)AccessTools.Field(look, "Head").GetValue(null);
                    int body = (int)AccessTools.Field(look, "EffectSize").GetValue(null);
                    byte effectKind = (byte)AccessTools.Field(look, "Effect").GetValue(null);
                    var p = (byte[])AccessTools.Method(look, "Packet").Invoke(null, new object[] { effectKind, 0, body, Time.realtimeSinceStartup, P("PlayerLink", "Here") });
                    p[3] = 17;
                    BitConverter.GetBytes((ulong)S("PlayerLink", "link")).CopyTo(p, 4);
                    BitConverter.GetBytes((uint)S("PlayerLink", "received") + 1000u).CopyTo(p, 12);
                    p[16] = (byte)(int)S("PlayerLink", "other");
                    p[17] = (byte)(int)S("PlayerLink", "life");
                    p[24 + 48] ^= 0x55;   // alter Map key so it names another room
                    BitConverter.GetBytes(999999).CopyTo(p, head);
                    BitConverter.GetBytes(asset != null ? Animator.StringToHash(Name(asset)) : 12345).CopyTo(p, head + 4);
                    var pos = Own != null ? Own.transform.position : Vector3.zero;
                    BitConverter.GetBytes(pos.x).CopyTo(p, head + 10);
                    BitConverter.GetBytes(pos.y).CopyTo(p, head + 14);
                    BitConverter.GetBytes(pos.z).CopyTo(p, head + 18);
                    BitConverter.GetBytes(1f).CopyTo(p, head + 34);
                    BitConverter.GetBytes(1f).CopyTo(p, head + 54);
                    string fault = (string)AccessTools.Method(look, "Fault").Invoke(null, new object[] { p, p.Length });
                    int evBefore = ((System.Collections.ICollection)S("PlayerLook", "events")).Count;
                    int shownBefore = ((System.Collections.ICollection)S("RemoteEffects", "shown")).Count;
                    AccessTools.Method(linkType, "Receive").Invoke(null, new object[] { p, p.Length });
                    int evAfter = ((System.Collections.ICollection)S("PlayerLook", "events")).Count;
                    int shownAfter = ((System.Collections.ICollection)S("RemoteEffects", "shown")).Count;
                    Log($"stale fault={fault ?? "none"} events={evBefore}->{evAfter} shown={shownBefore}->{shownAfter}"); break;
                }
                case "left":
                    Log("left " + string.Join(" ", UnityEngine.Object.FindObjectsOfType<EffectComponent>().Where(f => f.GetComponent<BattleCharaRing>() == null).Select(f => Name(f)).OrderBy(n => n))); break;
                case "fx":
                    foreach (var fx in UnityEngine.Object.FindObjectsOfType<EffectComponent>())
                    {
                        var body = fx.AttachObject?.Character;
                        if (body == null && Own != null && (fx.transform.position - Own.transform.position).sqrMagnitude > 100) continue;
                        Log($"fx {Name(fx)} on={body?.gameObject.name ?? "-"} parent={fx.transform.parent?.name} loop={fx.IsLoop()}/{fx.bLoopEffect} end={fx.bEnd} attach={fx.IsAttach} at={V(fx.transform.position)} scale={F(fx.transform.lossyScale.x)}");
                    }
                    foreach (var r in UnityEngine.Object.FindObjectsOfType<BattleCharaRing>())
                        Log($"ring {r.gameObject.name} owner={r.mOwner?.gameObject.name} shown={r.mOwner != null && r.mOwner.Pointer == Shown?.Pointer} active={r.IsActive()} default={F(r.mDefaultRingScale)} lerp={F(r.mLerpScale)} scale={F(r.transform.lossyScale.x)} ringscale={F(r.mOwner?.mRingScale ?? 0)} final={F(r.mOwner?.GetFinalRingScale() ?? 0)} at={V(r.transform.position)}");
                    Log("fx done"); break;
                case "skins":
                    foreach (var r in GameDataManager.GetCurrent().BattleCharaSkinData.Rows) if (r != null) Log($"skin {r.ID} set={r.CharaSetId} type={r.SkinCharaType}");
                    Log("skins done; worn " + BattleUtil.GetSkin()); break;
                default: Log("what?"); break;
            }
        }
        catch (Exception e) { Log("failed: " + e.GetBaseException()); }
        return true;
    }
}
