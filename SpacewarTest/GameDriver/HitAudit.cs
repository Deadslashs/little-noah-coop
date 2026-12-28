using System;
using System.Collections;
using System.Collections.Generic;
using System.Globalization;
using Game;
using Game.Core;
using Game.Database;
using GR;
using HarmonyLib;
using UnityEngine;

// v0.5.2-b step 06: what one hit on an enemy is, and where it came from. Reads only, but for "give" and "press".
//   dev hit on        records into combat.log (needs combat track on): a "cast" line for each skill a player's character or
//                     Lilliput starts, and an "impact" line for each hit an enemy's UpdateHit works through, with what
//                     BattleCharaParameter.DamageHp was given for it
//   dev hit accessories <passive type>   the accessories whose passive has an effect of that type (Explode01, ...)
//   dev hit allies    the game's table of Lilliputs        dev hit skills <filter>   its skill effects
//   dev hit give <summon id>   as picked up: into the run's bag and a free slot      dev hit party   who is out
//   dev hit press on|off       the bot also presses the two skill buttons (Y, B) every second while it fights
//   dev hit gimmicks  the map gimmicks standing in this room, and whether they can hit
//   dev hit spare on|off       enemies lose no HP here: DamageHp is given 0 after what it was asked for is recorded, so that
//                              one enemy lives through every kind of attack and its statuses can build up
//   dev hit maps <filter>      the game's table of maps, to jump to another stage's rooms
//   dev hit keep on|off        this game's own Noah is filled up every frame, so that a long look does not kill it
//   dev hit statuses           the game's table of status effects, and its damage cap
//   dev hit tough <hp>|0       every enemy's maximum HP is raised to this: on the server it is filled up once, and in a player's
//                              game only the maximum is raised, so that the server's list carries the HP
//   dev hit hps                the living enemies: record, HP and place
//   dev hit move <gen> <x> <y> put an enemy somewhere
//   dev hit traps              where this room's gimmicks stand
//   dev hit weaken <hp> [gen]  (server) every living enemy's HP (or one record's) is lowered to this, recorded as such
//   dev hit refused            the mod's own count of refused attacks and hits (server)
//   dev hit forge <k> same|new [attack=n] [slot=n] [impact=n] [id=gen]   send again the k-th packet this game has sent
// Recorded besides impact and cast: sent (player: each attack and hit the mod sends), verdict (server: what it made of each)
// and hp (server: every change of an enemy's HP, with the game's own DamageHp and HealHp calls behind it).
internal static class HitAudit
{
    internal static bool Press;
    static Harmony harmony;
    static bool on;
    static readonly CultureInfo Inv = CultureInfo.InvariantCulture;
    static string F(float v) => v.ToString("F2", Inv);
    static string S(object o) => o == null ? "-" : (o.ToString() is { Length: > 0 } s ? s.Replace("(Clone)", "").Replace(' ', '_') : "-");
    static void Say(string s) => DriverLoop.Log("dev: " + s);
    static GameManager Gm => DriverLoop.Gm is { } g && !g.WasCollected ? g : null;
    static Type Mod(string name) => Type.GetType("NoahCoop." + name + ", NoahCoop", false);

    internal static void Command(string[] w, string cmd)
    {
        string what = w.Length > 2 ? w[2] : "";
        if (what == "on") { Install(); on = true; casts.Clear(); Say("done hit on"); }
        else if (what == "off") { on = false; Say("done hit off"); }
        else if (what == "allies") Allies();
        else if (what == "skills") Skills(w.Length > 3 ? w[3] : "");
        else if (what == "give" && w.Length == 4) Give(w[3]);
        else if (what == "party") Party();
        else if (what == "press" && w.Length == 4) { Press = w[3] == "on"; Say("done hit press " + w[3]); }
        else if (what == "gimmicks") Gimmicks();
        else if (what == "spare" && w.Length == 4) { spare = w[3] == "on"; Say("done hit spare " + w[3]); }
        else if (what == "maps") Maps(w.Length > 3 ? w[3] : "");
        else if (what == "keep" && w.Length == 4) { keep = w[3] == "on"; Say("done hit keep " + w[3]); }
        else if (what == "statuses") Statuses();
        else if (what == "accessories" && w.Length == 4) Accessories(w[3]);
        else if (what == "tough" && w.Length == 4 && int.TryParse(w[3], out int max)) { tough = max; Say("done hit tough " + max); }
        else if (what == "hps") Hps();
        else if (what == "move" && w.Length == 6) Move(w[3], float.Parse(w[4], Inv), float.Parse(w[5], Inv));
        else if (what == "traps") Traps();
        else if (what == "weaken" && w.Length is 4 or 5 && int.TryParse(w[3], out int low) && low > 0) Weaken(low, w.Length == 5 ? w[4] : null);
        else if (what == "refused") Refused();
        else if (what == "armors") Armors();
        else if (what == "stuns") Stuns();
        else if (what == "nohit" && w.Length == 5 && float.TryParse(w[4], NumberStyles.Float, Inv, out float nhs) && nhs > 0 && nhs <= 15) NoHit(w[3], nhs);
        else if (what == "forge" && w.Length >= 5) Forge(w);
        else Say("refused: unknown command " + cmd);
    }

    static void NoHit(string gen, float seconds)
    {
        if (!Server) { Say("refused: no server here"); return; }
        foreach (var c in Enemies())
            if (Alive(c) && CombatAudit.GeneratorOf(c) == gen)
            {
                c.SetNoHitInterval(seconds);
                CombatAudit.Force($"hit nohit {gen} {F(seconds)}", "ER");
                Say($"done hit nohit {gen} seconds={F(seconds)} nohit={(c.IsNoHit() || c.mNoHitInterval > 0f ? 1 : 0)} interval={F(c.mNoHitInterval)}");
                return;
            }
        Say("refused: no such enemy " + gen);
    }

    static void Stuns()
    {
        var db = GameDataManager.GetCurrent();
        if (db?.BattleStatusEffectData?.Rows == null || db.StatusEffectSetData?.Rows == null) { Say("refused: the game's tables are not loaded"); return; }
        var stunIds = new HashSet<string>();
        foreach (var r in db.BattleStatusEffectData.Rows)
            if (r != null && r.Type == StatusEffectType.Stun) { stunIds.Add(r.StatusId.ToString()); Say($"hit stunstatus id={S(r.StatusId)} time={F(r.Time)} sum={F(r.SumAccumulator)}"); }
        var setIds = new HashSet<string>();
        foreach (var s in db.StatusEffectSetData.Rows)
            if (s != null && stunIds.Contains(s.StatusEffectId.ToString())) { setIds.Add(s.ID.ToString()); Say($"hit stunset id={S(s.ID)} status={S(s.StatusEffectId)} accum={F(s.Accumulator)}"); }
        int n = 0;
        if (db.BtlSkillEffectData?.Rows != null)
            foreach (var e in db.BtlSkillEffectData.Rows)
                if (e != null && setIds.Contains(e.StatusEffectSetId.ToString())) { n++; Say($"hit stuneffect id={S(e.ID)} set={S(e.StatusEffectSetId)} element={e.Element}"); }
        Say($"done hit stuns {n}");
    }

    static void Armors()
    {
        var db = GameDataManager.GetCurrent();
        if (db?.BtlCharaParamData?.Rows == null) { Say("refused: the game's tables are not loaded"); return; }
        int n = 0;
        foreach (var r in db.BtlCharaParamData.Rows)
        {
            if (r == null) continue;
            string id = S(r.ID);
            if (!id.EndsWith("_E", StringComparison.OrdinalIgnoreCase) && !id.EndsWith("_B", StringComparison.OrdinalIgnoreCase)) continue;
            if (r.ArmorPower != BattleCharaData.ArmorPower.None || r.WeightPower > 0f)
            {
                n++;
                Say($"hit armor chara={id} armor={r.ArmorPower} weight={F(r.WeightPower)} breakRate={F(r.BreakRate)} resistStun={F(r.ResistStun)} hp={r.Hp}");
            }
        }
        Say($"done hit armors {n}");
    }

    static void Statuses()
    {
        var rows = GameDataManager.GetCurrent()?.BattleStatusEffectData?.Rows;
        if (rows == null) { Say("refused: the game's tables are not loaded"); return; }
        int n = 0;
        foreach (var r in rows)
            if (r != null) { n++; Say($"hit statusrow id={S(r.StatusId)} type={r.Type} value={F(r.Value)} time={F(r.Time)} interval={F(r.IntervalTime)} sum={F(r.SumAccumulator)}"); }
        Say($"done hit statuses {n} damagemax={GameDefinition.DamageMax}");
    }

    static void Accessories(string type)
    {
        var data = GameDataManager.GetCurrent();
        if (data?.ItemData == null) { Say("refused: the game's tables are not loaded"); return; }
        var effects = new HashSet<string>();
        foreach (var e in data.BtlPassiveEffectData.Rows) if (e != null && e.Type.ToString() == type) effects.Add(e.ID.ToString());
        var passives = new HashSet<string>();
        foreach (var p in data.BtlPassiveData.Rows) if (p != null && effects.Contains(p.EffectId.ToString())) passives.Add(p.PassiveId.ToString());
        int n = 0;
        foreach (var r in data.ItemData.Rows)
            if (r != null && r.Type == EnchantmentType.Accessory && passives.Contains(r.PassiveId.ToString())) { n++; Say($"hit accessory item={S(r.ID)} type={type} rarity={r.Rarity}"); }
        Say($"done hit accessories {n}");
    }

    static int tough;
    static long room;
    static readonly HashSet<long> filled = new();
    static IEnumerable<BattleCharaData> Enemies()
    {
        foreach (var e in Gm.GetActiveList()) if (e.Value != null && Foe(e.Value) && e.Value.Parameter != null) yield return e.Value;
    }
    static bool Alive(BattleCharaData c) => !c.IsDeath() && c.Parameter.GetHp() > 0;

    static void Raise(BattleCharaParameter p, int max)
    {
        var a = p.mBaseStatus; a.Hp = max; p.mBaseStatus = a;
        var b = p.mSumStatus; b.Hp = max; p.mSumStatus = b;
        var c = p.mSumStatusNotBuff; c.Hp = max; p.mSumStatusNotBuff = c;
    }

    static void Hps()
    {
        int n = 0;
        foreach (var c in Enemies())
        {
            if (!Alive(c)) continue;
            n++; var at = c.transform.position;
            Say($"hit hp gen={CombatAudit.GeneratorOf(c)} hp={c.Parameter.GetHp()} max={c.Parameter.GetMaxHp()} x={F(at.x)} y={F(at.y)}");
        }
        Say($"done hit hps {n} cleared={Cleared()}");
    }

    static int Cleared() => Gm?.GetStageMng()?.mCurrentMapData is { } m ? (m.bClearContent ? 1 : 0) : -1;

    static void Move(string gen, float x, float y)
    {
        foreach (var c in Enemies())
            if (Alive(c) && CombatAudit.GeneratorOf(c) == gen) { c.Character.SetPosition(new Vector2(x, y)); Say($"done hit move {gen} {F(x)},{F(y)}"); return; }
        Say("refused: no such enemy " + gen);
    }

    static void Traps()
    {
        var found = UnityEngine.Object.FindObjectsOfType<BattleMapGimmickComponent>();
        foreach (var g in found) Say($"hit trap kind={g.GetIl2CppType().Name} x={F(g.transform.position.x)} y={F(g.transform.position.y)}");
        Say($"done hit traps {found.Length}");
    }

    static void Weaken(int low, string only)
    {
        if (!Server) { Say("refused: no server here"); return; }
        int n = 0;
        foreach (var c in Enemies())
        {
            if (!Alive(c) || c.Parameter.GetHp() <= low || (only != null && CombatAudit.GeneratorOf(c) != only)) continue;
            int was = c.Parameter.GetHp(); c.Parameter.SetHp(low); n++;
            string gen = CombatAudit.GeneratorOf(c);
            if (on) CombatAudit.Note("hp", $"gen={gen} from={was} to={low} max={c.Parameter.GetMaxHp()} why=weaken");
            lastHp[c.Pointer.ToInt64()] = (gen, low);
        }
        Say($"done hit weaken {n}");
    }

    // ---- the mod's own messages ----
    static readonly List<byte[]> sentPackets = new();
    static bool forging;
    static uint U(byte[] b, int at) => BitConverter.ToUInt32(b, at);
    static int I(byte[] b, int at) => BitConverter.ToInt32(b, at);
    static IntKey128 Id(byte[] b, int at) => new() { Value0 = BitConverter.ToUInt64(b, at), Value1 = BitConverter.ToUInt64(b, at + 8) };
    static string Packet(byte[] b) => b[3] == 28
        ? $"type=attack counter={U(b, 12)} slot={b[16]} visit={U(b, 17)} attack={U(b, 21)} actor={b[25]} smn={S(Id(b, 26))} data={S(Id(b, 42))} idx={I(b, 58)} ax={F(BitConverter.ToSingle(b, 62))} ay={F(BitConverter.ToSingle(b, 66))} way={b[70]}"
        : $"type=hit counter={U(b, 12)} slot={b[16]} visit={U(b, 17)} attack={U(b, 21)} hit={I(b, 25)}.{I(b, 29)} gen={S(Id(b, 33))} amount={I(b, 49)} element={b[53]} flags={b[54]}"
          + (b.Length >= 114 ? $" react={(Id(b, 55).IsValid() ? S(Id(b, 55)) : "-")} ap={b[87]} sw={b[88]} rflags={b[89]} stun={(Id(b, 98).IsValid() ? S(Id(b, 98)) : "-")}" : "");

    static void Sent(byte[] __0)
    {
        if (!on) return;
        try
        {
            sentPackets.Add((byte[])__0.Clone());
            CombatAudit.Note("sent", $"k={sentPackets.Count - 1} forged={(forging ? 1 : 0)} {Packet(__0)} cleared={Cleared()}");
        }
        catch (Exception e) { DriverLoop.Log("combat hit: audit: " + e.Message); }
    }

    // ServerSlots.Judged(int player, byte[] packet, string refused, Verdict seen, BattleCharaData enemy)
    static void Judging(object[] __args)
    {
        if (!on) return;
        try
        {
            var b = (byte[])__args[1];
            var seen = __args[3];
            object Of(string n) => AccessTools.Field(seen.GetType(), n).GetValue(seen);
            string why = __args[2] is string s ? s.Replace(' ', '_') : "-";
            var c = __args[4] as BattleCharaData;
            string world = c == null ? "" : $" before={Of("Before")} after={Of("After")} age={F((float)Of("Age"))} fromplayer={F((float)Of("FromPlayer"))} fromattack={F((float)Of("FromAttack"))} guard={((bool)Of("Guard") ? 1 : 0)} invul={((bool)Of("Invulnerable") ? 1 : 0)}";
            CombatAudit.Note("verdict", $"player={__args[0]} refused={why} {Packet(b)}{world} cleared={Cleared()}");
            // What this verdict took is not a change of the server's own.
            if (c != null && why == "-") lastHp[c.Pointer.ToInt64()] = (CombatAudit.GeneratorOf(c), (int)Of("After"));
        }
        catch (Exception e) { DriverLoop.Log("combat hit: audit: " + e.Message); }
    }

    static void Refused()
    {
        if (Mod("ServerSlots") is not { } t) { Say("refused: no server here"); return; }
        var motions = (Array)AccessTools.Field(t, "motions").GetValue(null);
        for (int i = 0; i < motions.Length; i++)
        {
            var m = motions.GetValue(i);
            var counts = (SortedDictionary<string, int>)AccessTools.Field(m.GetType(), "Refused").GetValue(m);
            foreach (var kv in counts) if (kv.Key.StartsWith("damage ")) Say($"hit refusedcount p={i + 1} why={kv.Key.Substring(7).Replace(' ', '_')} n={kv.Value}");
        }
        Say("done hit refused");
    }

    static void Forge(string[] w)
    {
        if (!int.TryParse(w[3], out int k) || k < 0 || k >= sentPackets.Count || Mod("ServerEnemies") is not { } t) { Say("refused: no such packet " + w[3]); return; }
        var b = (byte[])sentPackets[k].Clone();
        for (int i = 5; i < w.Length; i++)
        {
            var kv = w[i].Split('=');
            if (kv[0] == "attack") BitConverter.GetBytes(uint.Parse(kv[1])).CopyTo(b, 21);
            else if (kv[0] == "slot") b[16] = byte.Parse(kv[1]);
            else if (kv[0] == "impact" && b[3] == 25) BitConverter.GetBytes(int.Parse(kv[1])).CopyTo(b, 29);
            else if (kv[0] == "id" && b[3] == 25) { var id = new IntKey128(kv[1]); BitConverter.GetBytes(id.Value0).CopyTo(b, 33); BitConverter.GetBytes(id.Value1).CopyTo(b, 41); }
        }
        if (w[4] == "new")
        {
            var counter = AccessTools.Field(t, "sent");
            uint next = (uint)counter.GetValue(null) + 1; counter.SetValue(null, next);
            BitConverter.GetBytes(next).CopyTo(b, 12);
        }
        forging = true;
        try { AccessTools.Method(t, "Post").Invoke(null, new object[] { b }); }
        finally { forging = false; }
        Say($"done hit forge {k} {Packet(b)}");
    }

    // ---- the server's enemies' HP, change by change ----
    static readonly Dictionary<long, (string Gen, int Hp)> lastHp = new();
    static readonly List<(long Who, string What)> calls = new();
    static void Healing(BattleCharaParameter __instance, int __0) => Call("heal", __instance, __0);
    static void Call(string kind, BattleCharaParameter p, int n)
    {
        if (!on || Gm == null || !Server) return;
        foreach (var c in Enemies()) if (c.Parameter.Pointer == p.Pointer) { calls.Add((c.Pointer.ToInt64(), $"{kind}:{n}")); return; }
    }

    static void Ledger()
    {
        foreach (var c in Enemies())
        {
            long key = c.Pointer.ToInt64(); string gen = CombatAudit.GeneratorOf(c); int hp = Math.Max(0, c.Parameter.GetHp());
            if (gen == "-") continue;
            if (!lastHp.TryGetValue(key, out var was) || was.Gen != gen) CombatAudit.Note("hp", $"gen={gen} from=- to={hp} max={c.Parameter.GetMaxHp()} why=first");
            else if (was.Hp != hp)
            {
                var mine = calls.FindAll(x => x.Who == key);
                CombatAudit.Note("hp", $"gen={gen} from={was.Hp} to={hp} max={c.Parameter.GetMaxHp()} why={(mine.Count == 0 ? "?" : string.Join(",", mine.ConvertAll(x => x.What)))}");
            }
            lastHp[key] = (gen, hp);
        }
        calls.Clear();
    }

    static void Allies()
    {
        var rows = GameDataManager.GetCurrent()?.BtlAllyData?.Rows;
        if (rows == null) { Say("refused: the game's tables are not loaded"); return; }
        var skills = GameDataManager.GetCurrent().BtlSkillData;
        string Skill(IntKey128 id) => !id.IsValid() ? "-" : skills.Find(id) is { } s ? $"{S(id)}/{s.Category}/{s.SkillAssetName}" : S(id);
        int n = 0;
        foreach (var r in rows)
        {
            if (r == null) continue;
            n++;
            Say($"hit ally id={S(r.ID)} chara={S(r.CharaId)} rarity={r.Rarity} skill={Skill(r.SkillId)} unique={Skill(r.UniqeSkillId)} special={Skill(r.SpecialSkillId)}");
        }
        Say($"done hit allies {n}");
    }

    static void Skills(string filter)
    {
        var rows = GameDataManager.GetCurrent()?.BtlSkillEffectData?.Rows;
        if (rows == null) { Say("refused: the game's tables are not loaded"); return; }
        int n = 0;
        foreach (var r in rows)
        {
            if (r == null) continue;
            string line = $"hit effect id={S(r.ID)} damage={r.DamageType} element={r.Element} power={F(r.SkillPower)} status={(r.StatusEffectSetId.IsValid() ? S(r.StatusEffectSetId) : "-")}";
            if (!line.Contains(filter, StringComparison.OrdinalIgnoreCase)) continue;
            n++; Say(line);
        }
        Say($"done hit skills {n}");
    }

    static void Give(string id)
    {
        var status = GameMain.GetCurrent()?.GetGameStatus();
        var row = GameDataManager.GetCurrent()?.BtlAllyData?.Find(new IntKey128(id));
        if (status == null || row == null) { Say("refused: no run, or no such Lilliput " + id); return; }
        var data = status.BtlDataStatus;
        data.AddAlly(row.ID);
        bool slot = data.SetAllySlot(row.ID);
        status.BtlDataStatus = data;
        Gm.mAllyParameterManager.UpdateParamData();
        Gm.mAllyCharaMng.LoadAlly(out _);
        loading = Time.realtimeSinceStartup;
        Say($"done hit give {id} slot={(slot ? 1 : 0)} stock={data.AllyStockList?.Count}");
    }
    static float loading;
    static bool keep, spare;

    static void Maps(string filter)
    {
        var rows = GameDataManager.GetCurrent()?.MapData?.Rows;
        if (rows == null) { Say("refused: the game's tables are not loaded"); return; }
        int n = 0;
        foreach (var r in rows)
            if (r != null && S(r.ID).Contains(filter, StringComparison.OrdinalIgnoreCase)) { n++; Say($"hit map id={S(r.ID)}"); }
        Say($"done hit maps {n}");
    }

    static void Party()
    {
        var list = Gm?.mAllyCharaMng?.charaList;
        int n = 0;
        if (list != null)
            foreach (var e in list)
            {
                if (e == null || !e.GetSmnId().IsValid()) continue;
                n++;
                Say($"hit member smn={S(e.GetSmnId())} actor={(e.Chara == null ? "-" : S(e.Chara.gameObject.name))} active={(e.Chara != null && e.Chara.gameObject.activeInHierarchy ? 1 : 0)}");
            }
        Say($"done hit party {n}");
    }

    static void Gimmicks()
    {
        var found = UnityEngine.Object.FindObjectsOfType<BattleMapGimmickComponent>();
        var seen = new SortedDictionary<string, int>(StringComparer.Ordinal);
        foreach (var g in found)
        {
            if (g == null) continue;
            string k = $"{g.GetIl2CppType().Name} id={S(g.GimicId)} play={g.PlayType}";
            seen[k] = seen.TryGetValue(k, out var n) ? n + 1 : 1;
        }
        foreach (var kv in seen) Say($"hit gimmick {kv.Key} count={kv.Value}");
        Say($"done hit gimmicks {found.Length}");
    }

    static void Install()
    {
        if (harmony != null) return;
        harmony = new Harmony("local.noah.testdriver.hit");
        // Before the mod takes the partner's mirrored hits out of the list, so that they are seen too.
        harmony.Patch(AccessTools.Method(typeof(BattleCharaData), nameof(BattleCharaData.UpdateHit)),
            prefix: new HarmonyMethod(typeof(HitAudit), nameof(Before)) { priority = Priority.First + 100 },
            finalizer: new HarmonyMethod(typeof(HitAudit), nameof(After)));
        harmony.Patch(AccessTools.Method(typeof(BattleCharaParameter), nameof(BattleCharaParameter.DamageHp)), prefix: new HarmonyMethod(typeof(HitAudit), nameof(Damage)));
        harmony.Patch(AccessTools.Method(typeof(BattleCharaParameter), nameof(BattleCharaParameter.HealHp)), prefix: new HarmonyMethod(typeof(HitAudit), nameof(Healing)));
        harmony.Patch(AccessTools.Method(Mod("ServerEnemies"), "Post"), prefix: new HarmonyMethod(typeof(HitAudit), nameof(Sent)));
        harmony.Patch(AccessTools.Method(Mod("ServerSlots"), "Judged"), prefix: new HarmonyMethod(typeof(HitAudit), nameof(Judging)));
    }

    sealed class Batch { internal BattleCharaData Who; internal int Hp; internal List<string> Hits = new(); internal List<string> Taken = new(); }
    static Batch current;

    static bool Server => Mod("ServerMode") is { } t && (bool)AccessTools.Property(t, "Active").GetValue(null);
    static bool Foe(BattleCharaData c) => c != null && c.BuildCharaType is BattleCharaData.CharaType.Enemy or BattleCharaData.CharaType.Boss;
    static string H(Handle<CharaTag> h) => h is null ? "-" : h.index + "." + h.version;
    static string H(Handle<SkillTag> h) => h is null ? "-" : h.index + "." + h.version;
    static string H(Handle<HitTag> h) => h is null ? "-" : h.index + "." + h.version;

    static string Side(BattleCharaData a)
    {
        if (a == null) return "none";
        if (Gm?.GetPlayerCtrl()?.Character?.Pointer == a.Pointer) return "noah";
        if (Gm?.mAllyCharaMng?.charaList is { } list) foreach (var e in list) if (e?.Chara != null && e.Chara.Pointer == a.Pointer) return "lilliput";
        if (Mod("CompanionBag") is { } bag && AccessTools.Method(bag, "Owns", new[] { typeof(BattleCharaData) }) is { } owns && (bool)owns.Invoke(null, new object[] { a })) return "partner";
        return Foe(a) ? "enemy" : "other";
    }

    static void Before(BattleCharaData __instance)
    {
        current = null;
        if (!on || !Foe(__instance)) return;
        try
        {
            var data = __instance.mHitInfo?.Data;
            if (data == null || data.Count == 0 || __instance.Parameter == null) return;
            var batch = new Batch { Who = __instance, Hp = __instance.Parameter.GetHp() };
            var skill = __instance.BtlSkill;
            var body = __instance.Character;
            string state = $"guard={(skill.IsGuard() ? 1 : 0)} invul={(skill.IsInvulnerable() ? 1 : 0)} nohit={(__instance.bNoHit ? 1 : 0)} bodynohit={(body != null && body.IsNoHit() ? 1 : 0)} autoguard={(__instance.bAutoGurad ? 1 : 0)} acting={(body != null && body.IsSkillAction() ? 1 : 0)} armor={__instance.Parameter.GetArmor()} sa={(skill.IsSuperArmor() ? 1 : 0)} lightnr={(__instance.IsLightAtkNoReaction() ? 1 : 0)} nohitint={F(__instance.mNoHitInterval)}";
            foreach (var hit in data)
            {
                if (hit == null) continue;
                var a = hit.AttackChara;
                var set = hit.StatusEffectSetData;
                batch.Hits.Add($"from={Side(a)} attacker={(a == null ? "-" : H(a.Hdl))} attackerName={(a == null ? "-" : S(a.gameObject.name))} attackerType={hit.AttackCharaType} smn={(hit.SmnId.IsValid() ? S(hit.SmnId) : "-")} skill={H(hit.SkillHdl)} hit={H(hit.HitHdl)} idx={hit.SkillAtkIdx} value={F(hit.Value)} dtype={hit.DamageType} heal={(hit.bHealEffect ? 1 : 0)} element={hit.AtkElement} bullet={(hit.bBulletSkill ? 1 : 0)} passive={(hit.bPassiveSkill ? 1 : 0)} gimmick={(hit.bStageGimmick ? 1 : 0)} status={(set == null || !set.StatusEffectId.IsValid() ? "-" : S(set.StatusEffectId))} crit={(hit.bCritical ? 1 : 0)} part={(hit.PartId.IsValid() ? S(hit.PartId) : "-")} react={(hit.ReactionData == null ? "-" : S(hit.ReactionData.ID))} ap={hit.ActionPower} sw={hit.SkillWeightType} back={(hit.bBackAttack ? 1 : 0)} wp={F(hit.ActionWeightPower)} brk={F(hit.BreakValue)} way={F(hit.Way.x)},{F(hit.Way.y)} {state}");
            }
            current = batch;
        }
        catch (Exception e) { DriverLoop.Log("combat hit: audit: " + e.Message); }
    }

    static void Damage(BattleCharaParameter __instance, ref int __0)
    {
        if (!on) return;
        try
        {
            Call("damage", __instance, __0);
            if (current == null || current.Who.Parameter?.Pointer != __instance.Pointer) return;
            current.Taken.Add($"{__0}@{__instance.GetHp()}");
            if (spare) __0 = 0;
        }
        catch (Exception e) { DriverLoop.Log("combat hit: audit: " + e.Message); }
    }

    static void After(BattleCharaData __instance)
    {
        var batch = current;
        if (batch == null || batch.Who.Pointer != __instance.Pointer) return;
        current = null;
        try
        {
            int hp = __instance.Parameter.GetHp();
            string taken = batch.Taken.Count == 0 ? "-" : string.Join(",", batch.Taken);
            for (int i = 0; i < batch.Hits.Count; i++)
                CombatAudit.Note("impact", $"h={CombatAudit.Ref(__instance)} gen={CombatAudit.GeneratorOf(__instance)} name={S(__instance.gameObject.name)} of={i + 1}/{batch.Hits.Count} {batch.Hits[i]} dmgcalls={batch.Taken.Count} dmg={taken} hpBefore={batch.Hp} hpAfter={hp} cleared={Cleared()}");
        }
        catch (Exception e) { DriverLoop.Log("combat hit: audit: " + e.Message); }
    }

    static readonly Dictionary<long, string> casts = new();

    internal static void Tick()
    {
        if (loading != 0 && Gm?.mAllyCharaMng is { } m)
        {
            m.LoadUpdate();
            if (!m.IsLoading()) { m.UpdateAlly(); loading = 0; }
        }
        if (keep && Gm?.GetPlayerCtrl()?.Character?.Parameter is { } own && own.GetHp() > 0 && own.GetHp() < own.GetMaxHp()) own.SetHp(own.GetMaxHp());
        if (Gm?.GetEnemyGenerator()?.mCurrentMapData?.ConfigData is { } data && data.Pointer.ToInt64() != room)
        {
            room = data.Pointer.ToInt64(); lastHp.Clear(); filled.Clear(); calls.Clear();
        }
        if (tough > 0 && Gm != null)
            foreach (var c in Enemies())
            {
                if (!Alive(c) || c.Parameter.GetMaxHp() >= tough) continue;
                Raise(c.Parameter, tough);
                // Filled once: if the game later works the maximum out again, only the maximum is raised again.
                if (!Server || !filled.Add(c.Pointer.ToInt64())) continue;
                c.Parameter.SetHp(tough);
                if (!on) continue;
                CombatAudit.Note("hp", $"gen={CombatAudit.GeneratorOf(c)} from=- to={tough} max={tough} why=tough");
                lastHp[c.Pointer.ToInt64()] = (CombatAudit.GeneratorOf(c), tough);
            }
        if (!on || Gm == null) return;
        if (Server) Ledger();
        foreach (var entry in Gm.GetActiveList())
        {
            var c = entry.Value;
            if (c == null || Foe(c)) continue;
            var run = c.BtlSkill.mRunSkillData;
            if (run?.SkillData == null || run.SkillHdl is null) continue;
            string now = H(run.SkillHdl);
            long key = c.Pointer.ToInt64();
            if (casts.TryGetValue(key, out var was) && was == now) continue;
            casts[key] = now;
            CombatAudit.Note("cast", $"h={CombatAudit.Ref(c)} from={Side(c)} name={S(c.gameObject.name)} skill={now} data={S(run.SkillData.ID)} idx={run.SkillAtkIdx} type={run.SkillType} slot={run.AllySlotType} x={F(c.transform.position.x)} y={F(c.transform.position.y)} way={c.Character?.GetCharaWay()}");
        }
    }
}
