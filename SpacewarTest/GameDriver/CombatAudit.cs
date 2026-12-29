using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Text;
using Game;
using Game.Core;
using Game.Database;
using GR;
using HarmonyLib;
using UnityEngine;

// v0.5.2-b step 01, QA only: what happens in a fight, and developer commands to set one up.
//   combat track on|off   records into combat.log beside the trace: one key=value line per event, flushed at once
//   combat address        the room this game is in (dungeon, seed, stage list, stage, map, key)
//   dev rooms | room <key|mapId|fight|boss> | enemytable [filter] | spawn <charaId[:aiSetId]> [count] [x y] |
//       freeze on|off | clear | items [filter] | passives [filter] |
//       give item|accessory|crystal|passive|potion|potionmax|key|mana|gold <id|amount> [n] | status
// Every dev command is refused unless combat-dev.txt exists beside command.txt at that moment.
// Spawns, reactions, targets and drops are polled every frame: the game's methods behind them take large structs by value
// (patching those crashes the game), and patching CharacterBehaviour.OnReaction crashed both games.
// Whatever a test command forces is marked: a "forced" line with a number and what it touches (an enemy, a room, this
// player's position or inventory, the next room change). Deaths, clears, drops and exits say "natural" or which numbers.
internal static class CombatAudit
{
    static readonly string File_ = Path.Combine(DriverLoop.Dir, "combat.log");
    static readonly string OptIn = Path.Combine(DriverLoop.Dir, "combat-dev.txt");
    static void Say(string s) => DriverLoop.Log("dev: " + s);
    static CultureInfo Inv => CultureInfo.InvariantCulture;
    static string F(float v) => v.ToString("F2", Inv);
    static string P(Vector3 v) => F(v.x) + "," + F(v.y);
    static string S(object o) => o == null ? "-" : (o.ToString() is { Length: > 0 } s ? s.Replace("(Clone)", "").Replace(' ', '_') : "-");
    static GameManager Gm => DriverLoop.Gm is { } g && !g.WasCollected ? g : null;
    static BattleCharaData Me => Gm?.GetPlayerCtrl()?.Character;
    static Type Mod(string name) => Type.GetType("NoahCoop." + name + ", NoahCoop", false);
    static object ModP(string type, string name) => Mod(type) is { } t ? AccessTools.Property(t, name)?.GetValue(null) : null;
    static string Role => (bool)ModP("ServerMode", "Active") ? "server" : ModP("RouteLink", "Slot") is int slot && slot > 0 ? "P" + slot : "solo";

    static long Key(BattleCharaData c) { var h = c.Hdl; return h is null ? 0 : ((long)h.index << 32) | (uint)h.version; }
    static long Key(Handle<CharaTag> h) => h is null ? 0 : ((long)h.index << 32) | (uint)h.version;
    // The game reuses an enemy object for a later wave or room under the same handle, so from its second appearance an
    // enemy is "index.version#life".
    static readonly Dictionary<long, int> lives = new();
    static string H(long k) => k == 0 ? "-" : (k >> 32) + "." + (uint)k + (lives.TryGetValue(k, out var life) ? "#" + life : "");
    static void NextLife(long k) => lives[k] = lives.TryGetValue(k, out var life) ? life + 1 : 2;
    // The handle to force something on: a reuse not yet seen by the record would otherwise take the old life's name.
    static string Id(BattleCharaData c) { if (log != null) Know(c); return H(Key(c)); }
    static bool Foe(BattleCharaData c) => c.BuildCharaType is BattleCharaData.CharaType.Enemy or BattleCharaData.CharaType.Boss;
    static string Room()
    {
        var st = Gm?.GetStageMng();
        return st == null || !st.GetDungeonId().IsValid() ? "town" : $"{S(st.GetStageId())}/{S(st.GetCurrentMapId())}/{S(st.GetCurrentMapKey())}";
    }
    static string Address()
    {
        var st = Gm?.GetStageMng();
        return st == null || !st.GetDungeonId().IsValid() ? "dungeon=- room=town"
            : $"dungeon={S(st.GetDungeonId())} seed={st.GetDungeonSeed()} list={S(st.GetStageListId())} index={st.mStageIdx} select={st.mStageSelectIdx} stage={S(st.GetStageId())} map={S(st.GetCurrentMapId())} key={S(st.GetCurrentMapKey())} room={Room()}";
    }

    // ---- The record ----
    static StreamWriter log;
    static int seq;
    static void Emit(string name, string body)
    {
        if (log == null) return;
        log.WriteLine($"utc={DateTimeOffset.UtcNow.ToUnixTimeMilliseconds()} frame={Time.frameCount} seq={++seq} role={Role} event={name} {body}".TrimEnd());
    }
    // For AggroAudit (step 03): a line of this record, and an enemy's name in it.
    internal static void Note(string name, string body) => Here(name, body);
    internal static string Ref(BattleCharaData c) => Id(c);
    // How far each living side of the players is from an enemy, by handle, the server's own Noah among them.
    internal static string Distances(BattleCharaData enemy, IEnumerable<BattleCharaData> among = null) =>
        string.Join(";", (among ?? Actors()).Where(a => !Foe(a) && !a.IsDeath()).Select(a => $"{H(Key(a))}:{F(Vector2.Distance(enemy.transform.position, a.transform.position))}"));
    internal static string GeneratorOf(BattleCharaData c) => log == null ? "-" : Know(c).Gen;
    static void Here(string name, string body) { if (log == null) return; Follow(); Emit(name, $"at={Room()} {body}"); if (name is "spawn" or "death" or "removed") changed = true; }
    static bool changed; static int changes;

    static void Track(bool on)
    {
        if (!on)
        {
            if (log == null) { Say("combat: not tracking"); return; }
            Poll(); Emit("end", ""); log.Dispose(); log = null; Say($"combat: tracking off after {seq} lines"); return;
        }
        Install();
        log?.Dispose();
        log = new StreamWriter(new FileStream(File_, FileMode.Create, FileAccess.Write, FileShare.ReadWrite | FileShare.Delete), new UTF8Encoding(false)) { AutoFlush = true };
        seq = 0; known.Clear(); waves.Clear(); objects.Clear(); clearedRooms.Clear(); address = null; coins = mana = gold = int.MinValue;
        var options = Environment.GetEnvironmentVariables().Keys.Cast<string>().Where(k => k.StartsWith("NOAH_") && k is not ("NOAH_SESSION" or "NOAH_ROUTE_SAY")).OrderBy(k => k)
            .Select(k => k + "=" + Environment.GetEnvironmentVariable(k));
        var args = Environment.GetCommandLineArgs().Where(a => a.StartsWith("-noah"));
        Emit("header", $"god={(Environment.GetEnvironmentVariable("NOAH_GOD") == "1" ? 1 : 0)} options={S(string.Join(";", options.Concat(args)))} {Address()} {View()}");
        seenInView = true;
        Follow();
        foreach (var line in forced) Emit("forced", line + " earlier=1" + (line.Contains("travel") && travel.Count == 0 ? " used=1" : ""));
        Poll();
        Say("combat: tracking on");
    }

    // ---- What was forced ----
    static int numbers;
    static readonly List<string> forced = new();
    static readonly Dictionary<string, SortedSet<int>> enemyTaint = new();
    static readonly Dictionary<string, SortedSet<int>> roomTaint = new(), playerTaint = new(), remoteTaint = new();
    static readonly SortedSet<int> invTaint = new();
    static readonly List<int> travel = new();

    static void Mark(SortedSet<int> set, int n) => set.Add(n);
    static SortedSet<int> Of<T>(Dictionary<T, SortedSet<int>> d, T k) => d.TryGetValue(k, out var s) ? s : d[k] = new();
    static void Touch(int n, string what, IEnumerable<string> scope)
    {
        var list = scope.ToList();
        foreach (var s in list)
            if (s == "inv") Mark(invTaint, n);
            else if (s == "travel") travel.Add(n);
            // Forced in another process: it reaches this room's enemies too, whichever of them it was.
            else if (s.StartsWith("remote:")) { Mark(Of(remoteTaint, s.Substring(7)), n); Mark(Of(roomTaint, s.Substring(7)), n); }
            else if (s.StartsWith("room:")) Mark(Of(roomTaint, s.Substring(5)), n);
            else if (s.StartsWith("player:")) Mark(Of(playerTaint, s.Substring(7)), n);
            else if (s.StartsWith("enemy:")) Mark(Of(enemyTaint, s.Substring(6)), n);
        var line = $"n={n} cmd={S(what)} at={Room()} scope={string.Join(",", list)}";
        forced.Add(line); Emit("forced", line);
    }
    static IEnumerable<BattleCharaData> Actors()
    {
        var list = Gm?.GetActiveList();
        if (list == null) yield break;
        foreach (var e in list) if (e.Value != null && e.Value.gameObject.activeInHierarchy) yield return e.Value;
    }
    static IEnumerable<BattleCharaData> Foes(bool alive = true) => Actors().Where(c => Foe(c) && (!alive || !c.IsDeath()));
    static IEnumerable<string> Enemies() => Foes().Select(c => "enemy:" + Id(c));

    // Kinds: E every living enemy of this room, R this room, I inventory, P this player's position, T the next room change.
    internal static void Force(string what, string kinds)
    {
        try
        {
            var scope = new List<string>();
            if (kinds.Contains('E')) scope.AddRange(Enemies());
            if (kinds.Contains('R')) scope.Add("room:" + Room());
            if (kinds.Contains('X')) scope.Add("remote:" + Room());
            if (kinds.Contains('P')) scope.Add("player:" + Room());
            if (kinds.Contains('I')) scope.Add("inv");
            if (kinds.Contains('T')) scope.Add("travel");
            Touch(++numbers, what, scope);
        }
        catch (Exception e) { DriverLoop.Log("combat force: " + e.Message); }
    }

    // The driver's older commands that force something. The bots' and the pad's inputs are play, not force.
    internal static void Forcing(string cmd)
    {
        var w = cmd.Split(' ');
        string a = w.Length > 1 ? w[1] : "";
        string kinds = w[0] switch
        {
            "pull" or "deathtest" or "bosshit" or "savekill" => "ER",
            "nextroom" or "nextstage" or "town" or "tryentry" or "endrun" => "T",
            "drop" => "P",
            "spawngold" => "IR",
            "skin" when w.Length > 1 => "I",
            "savefixture" or "savechest" or "savegiveup" or "savesuspend" => "IRT",
            "failnoah" when a is "hit" or "gold" or "onto" or "nudge" or "home" => "ERP",
            "failgate" or "failstory" => "R",
            "party" when a is "hp" or "give" or "row" or "loop" => "I",
            "encounter" when a is "jump" or "mapjump" or "nextstage" => "T",
            "encounter" when a is "move" or "edge" or "near" or "pinfar" => "P",
            "encounter" when a is "interact" or "pick" or "idle" or "forge" or "dup" or "refuse" => "ER",
            _ => null
        };
        if (kinds != null) Force(cmd, kinds);
    }

    static string Origin(params SortedSet<int>[] sets)
    {
        var all = new SortedSet<int>(sets.Where(s => s != null).SelectMany(s => s));
        return all.Count == 0 ? "natural" : "forced:" + string.Join(",", all);
    }
    static SortedSet<int> Get<T>(Dictionary<T, SortedSet<int>> d, T k) => d.TryGetValue(k, out var s) ? s : null;

    // ---- What is seen ----
    sealed class Seen
    {
        internal BattleCharaData C; internal string Name, Side, Target = "-", Action = "-", Type = "None", Room, Gen = "-", Wave = "-", Position = "-"; internal bool Reacting, Dead, Gone; internal int Hp;
    }
    static readonly Dictionary<long, Seen> known = new();
    static readonly Dictionary<string, string> waves = new();
    static readonly HashSet<string> objects = new(), clearedRooms = new();
    static readonly Dictionary<IntKey128, string> spawned = new();   // generator records made by "dev spawn", with their forced number
    static string address;
    static int coins, mana, gold;
    static bool objectsKnown;

    static string Side(BattleCharaData c) => Foe(c) ? "enemy" : c.BuildCharaType == BattleCharaData.CharaType.Player ? "player" : c.BuildCharaType.ToString().ToLowerInvariant();

    static (EnemyGenerator.GenerateData, string) Generator(long key)
    {
        var list = Gm?.GetEnemyGenerator()?.mCurrentMapData?.ConfigData?.GenerateList;
        if (list != null) foreach (var row in list) if (row.Value != null && row.Value.CharaHdl is not null && Key(row.Value.CharaHdl) == key) return (row.Value, S(row.Key));
        return (null, "-");
    }
    static Seen Know(BattleCharaData c, bool existing = false)
    {
        long k = Key(c);
        Follow();
        if (known.TryGetValue(k, out var s))
        {
            // Dead before and alive again with health, or removed without a death and back: the game has given the handle
            // to a new enemy.
            if (!(s.Side == "enemy" && (s.Gone && !s.Dead || s.Dead && !c.IsDeath() && c.Parameter?.GetHp() > 0))) return s;
            NextLife(k);
        }
        s = new Seen { C = c, Name = S(c.gameObject.name), Side = Side(c), Room = Room(), Hp = c.Parameter?.GetHp() ?? 0 };
        var (data, id) = Foe(c) ? Generator(k) : (null, "-");
        s.Gen = id;
        if (data != null) { s.Wave = S(data.Data.WaveGroupId); s.Position = S(data.Data.PositionId); }
        Here("spawn", $"h={H(k)} side={s.Side} type={c.BuildCharaType} name={s.Name} gen={id} wave={(data == null ? "-" : S(data.Data.WaveGroupId))} position={(data == null ? "-" : S(data.Data.PositionId))} chara={S(c.Parameter?.CharaId)} ai={(data == null ? "-" : S(data.Data.AiSetId))} boss={(data != null && data.Data.bBoss ? 1 : 0)} hp={s.Hp}/{c.Parameter?.GetMaxHp() ?? 0} pos={P(c.transform.position)}{(existing ? " existing=1" : "")}");
        known[k] = s;
        return s;
    }

    static void Death(BattleCharaData c, BattleCharaData killer)
    {
        if (c == null || !Foe(c)) { if (c != null && c.BuildCharaType == BattleCharaData.CharaType.Player) Here("playerdeath", $"h={H(Key(c))}"); return; }
        var s = Know(c);
        if (s.Dead) return;
        s.Dead = true;
        Here("death", $"h={H(Key(c))} name={s.Name} killer={(killer == null ? "-" : H(Key(killer)))} killerName={(killer == null ? "-" : S(killer.gameObject.name))} killerType={(killer == null ? "-" : killer.BuildCharaType.ToString())} hp={c.Parameter?.GetHp() ?? 0} origin={Origin(Get(enemyTaint, H(Key(c))), Get(remoteTaint, Room()))}");
    }

    // A new room: its enemies and placements are new to the record; what was there before is gone.
    static void Follow()
    {
        var now = Address();
        if (now == address) return;
        bool moved = address != null;
        address = now; objects.Clear(); waves.Clear(); objectsKnown = false;
        if (moved) { Emit("room", $"{now} {View()}"); seenInView = true; }
        foreach (var k in known.Where(kv => kv.Value.Room != Room()).Select(kv => kv.Key).ToList())
        {
            var s = known[k];
            if (!s.Dead && !s.Gone && s.Side == "enemy") Here("removed", $"h={H(k)} name={s.Name} reason=room_left from={s.Room}");
            known.Remove(k); if (s.Side == "enemy") NextLife(k);
        }
    }

    // What this window shows: where Noah is, the part of the room the camera sees at Noah's depth, whether he is in it
    // and whether the battle camera follows him. The native enemy AI acts on what is on camera, so a camera that stays
    // elsewhere changes a fight.
    static string View()
    {
        var manager = GameMain.GetCurrent()?.GetCameraMng();
        var camera = manager?.GetCamera();
        if (camera == null || !camera.isActiveAndEnabled) camera = Camera.main;
        var me = Me;
        if (camera == null || me == null) return "noah=- view=- inview=- follows=-";
        var at = me.transform.position;
        float depth = Vector3.Dot(at - camera.transform.position, camera.transform.forward);
        var low = camera.ViewportToWorldPoint(new Vector3(0, 0, depth)); var high = camera.ViewportToWorldPoint(new Vector3(1, 1, depth));
        var v = camera.WorldToViewportPoint(at + new Vector3(0, .5f, 0));
        var target = manager?.BtlCameraCtrl?.mCharacter;
        return $"noah={P(at)} view={F(low.x)}..{F(high.x)},{F(low.y)}..{F(high.y)} inview={(v.z > 0 && v.x >= 0 && v.x <= 1 && v.y >= 0 && v.y <= 1 ? 1 : 0)} follows={(target == null ? "none" : target.Pointer == me.Pointer ? "noah" : S(target.gameObject.name))}";
    }

    static bool seenInView = true;
    static float sampleAt;
    // Where a spawned enemy is put: inside this room's walls.
    static float Inside(float x)
    {
        foreach (var s in UnityEngine.Object.FindObjectsOfType<MapSceneData>())
            if (s != null && s.gameObject.activeInHierarchy && s.LeftWall != null && s.RightWall != null)
                return Mathf.Clamp(x, s.LeftWall.transform.position.x + 1.5f, s.RightWall.transform.position.x - 1.5f);
        return x;
    }
    static void PollView()
    {
        // Only while play is free: a room change or a scene moves the camera on purpose.
        var main = Gm.mState?.state == GameStateType.Main ? Gm.mState.GetState(GameStateType.Main)?.TryCast<MainState>() : null;
        if (main == null || !main.bFree) { if (!seenInView) { seenInView = true; Here("view", "noah=- view=- inview=- follows=-"); } return; }
        var view = View();
        bool now = !view.Contains(" inview=0 ");
        if (now != seenInView) { seenInView = now; Here("view", view); }
    }

    // The room's enemies as one list, for comparing processes (step 02): a begin line with the full room address, one row
    // per enemy present and an end line with the row count, all in one frame under consecutive numbers. The generator
    // record an enemy came from (gen=) names it in every process; h= is this process's own handle and life number.
    static void Census(string sample)
    {
        var rows = new List<string>();
        foreach (var c in Actors().Where(a => Foe(a) && a.Character != null && a.Parameter != null).ToList())
        {
            var s = Know(c);
            int hp = c.Parameter.GetHp();
            string h = H(Key(c)); int at = h.IndexOf('#');
            rows.Add($"sample={sample} part=row gen={s.Gen} wave={s.Wave} position={s.Position} chara={S(c.Parameter.CharaId)} h={h} life={(at < 0 ? "1" : h.Substring(at + 1))} name={s.Name} hp={hp} max={c.Parameter.GetMaxHp()} alive={(c.IsDeath() || hp <= 0 ? 0 : 1)}");
        }
        var st = Gm?.GetStageMng();
        Here("census", $"sample={sample} part=begin {Address().Replace(" room=town", "")} cleared={(st != null && st.GetDungeonId().IsValid() && st.IsClearContent() ? 1 : 0)}");
        foreach (var r in rows) Here("census", r);
        Here("census", $"sample={sample} part=end rows={rows.Count}");
    }

    static void Poll()
    {
        if (log == null || Gm == null) return;
        PollView();
        Follow();
        var present = new HashSet<long>();
        var actors = Actors().ToList();
        foreach (var c in actors)
        {
            if (c.Character == null || c.Parameter == null) continue;
            long k = Key(c);
            present.Add(k);
            var s = Know(c, seq <= forced.Count + 1);
            s.Gone = false;
            var act = c.Character.ActionState;
            string anim = S(c.Character.AnimState?.mCurrentAnimData?.AnimData?.AnimName);
            bool reacting = act != null && act.IsReaction();
            string type = act == null ? "None" : act.GetActionType().ToString();
            string action = act?.mCurrentData?.Data is { } d && type != "None" ? S(d.ActionName) : "-";
            if (reacting != s.Reacting)
            {
                s.Reacting = reacting;
                Here("reaction", $"h={H(k)} side={s.Side} state={(reacting ? "start" : "end")} anim={anim} interrupted={(reacting && s.Type is "Basic" or "Skill" ? s.Action : "-")}");
            }
            if ((type != s.Type || action != s.Action) && type is "Basic" or "Skill") Here("action", $"h={H(k)} side={s.Side} type={type} action={action} anim={anim}");
            s.Type = type; s.Action = action;
            int hp = c.Parameter.GetHp();
            if (hp < s.Hp && s.Side == "player") Here("hurt", $"h={H(k)} from={s.Hp} to={hp}");
            s.Hp = hp;
            // Death is normally taken from the game's OnDead; this catches one that did not go through it.
            if (s.Side == "enemy" && !s.Dead && c.IsDeath()) Death(c, null);
        }
        foreach (var kv in known.Where(kv => !present.Contains(kv.Key) && !kv.Value.Gone).ToList())
        {
            kv.Value.Gone = true;
            if (!kv.Value.Dead && kv.Value.Side == "enemy") Here("removed", $"h={H(kv.Key)} name={kv.Value.Name} reason=not_active");
            else if (kv.Value.Side == "enemy") Here("left", $"h={H(kv.Key)} name={kv.Value.Name}");   // a dead one's object is gone: how long it stayed
        }
        var ais = Gm.GetEnemyCtrl()?.Enemies;
        if (ais != null)
            foreach (var kv in ais)
            {
                var ai = kv.Value?.TryCast<AiCompornent>(); var c = ai?.CharaData;
                if (c == null || !known.TryGetValue(Key(c), out var s) || s.Dead) continue;
                var t = ai.Target; string target = t == null ? "-" : H(Key(t));
                if (target == s.Target) continue;
                Here("target", $"h={H(Key(c))} from={s.Target} to={target} toName={(t == null ? "-" : S(t.gameObject.name))} candidates={Distances(c, actors)}");
                s.Target = target;
            }
        // Once a second while enemies live: where Noah and each of them are, and what its AI is doing. A spawn record only
        // says where an enemy was put. Its health is given: the game's death burst takes a corpse's dead flag back a
        // moment before the object is gone.
        if (Time.realtimeSinceStartup >= sampleAt && ais != null && Foes().Any())
        {
            sampleAt = Time.realtimeSinceStartup + 1;
            var list = new List<string>();
            foreach (var kv in ais)
            {
                var ai = kv.Value?.TryCast<AiCompornent>(); var c = ai?.CharaData;
                if (c == null || !Foe(c) || c.IsDeath() || !c.gameObject.activeInHierarchy) continue;
                list.Add($"{H(Key(c))}:{P(c.transform.position)}:cam{(ai.IsInCamera() ? 1 : 0)}:{S(ai.mCurrentCondition.ToString())}:{S(ai.mCurrentActionType.ToString())}:{(ai.Target == null ? "-" : H(Key(ai.Target)))}:hp{c.Parameter?.GetHp() ?? 0}");
            }
            Here("sample", $"{View()} enemies={(list.Count == 0 ? "-" : string.Join(";", list))}");
        }
        var config = Gm.GetEnemyGenerator()?.mCurrentMapData?.ConfigData;
        if (config?.WaveList != null)
            foreach (var kv in config.WaveList)
            {
                var w = kv.Value; if (w == null) continue;
                string id = S(kv.Key), state = $"run={(w.bRun ? 1 : 0)} popped={(w.bPoped ? 1 : 0)} end={(w.bEnd ? 1 : 0)}";
                if (!waves.TryGetValue(id, out var was)) was = "run=0 popped=0 end=0";
                if (was != state) Here("wave", $"id={id} condition={w.Data.RunCondition} {state}");
                waves[id] = state;
            }
        var stage = Gm.GetStageMng();
        string room = Room();
        if (room != "town" && !Gm.IsLoading())
        {
            if (stage.IsClearContent() && clearedRooms.Add(room)) Here("clear", $"by=state origin={(objectsKnown ? Origin(Get(roomTaint, room)) : "before_tracking")}");
            var placed = Gm.GetPlacementObjMng()?.BehaviorList;
            if (placed != null)
            {
                foreach (var e in placed)
                {
                    var o = e.Value?.Obj; if (o == null) continue;
                    if (!objects.Add(S(e.Key)) || !objectsKnown) continue;
                    // Doors and switches that appear are the room's own, not something dropped.
                    if (o.Category.ToString() is var category && (category.Contains("Door") || category.Contains("Switch"))) Here("object", $"id={S(e.Key)} category={category}");
                    else Here("drop", $"kind=object id={S(e.Key)} category={category} origin={Origin(Get(roomTaint, room), invTaint)}");
                }
                objectsKnown = true;
            }
        }
        int c1 = Gm.CoinManager is { } cm && cm != null ? cm.mUngathered : 0, m1 = Gm.ManaManager is { } mm && mm != null ? mm.mUngathered : 0;
        if (coins != int.MinValue && c1 > coins) Here("drop", $"kind=coin amount={c1 - coins} origin={Origin(Get(roomTaint, room), invTaint)}");
        if (mana != int.MinValue && m1 > mana) Here("drop", $"kind=mana amount={m1 - mana} origin={Origin(Get(roomTaint, room), invTaint)}");
        coins = c1; mana = m1;
        if (GameMain.GetCurrent()?.GetGameStatus()?.BtlDataStatus is { } status)
        {
            int g = status.Gold;
            if (gold != int.MinValue && g != gold) Here("gold", $"from={gold} to={g} origin={Origin(Get(roomTaint, room), invTaint)}");
            gold = g;
        }
        if (changed) { changed = false; Census("change" + (++changes)); }
    }

    // ---- The game's own calls with arguments safe to patch ----
    static bool patched;
    static void Install()
    {
        if (patched) return;
        patched = true;
        var h = new Harmony("noah.test.combat");
        h.Patch(AccessTools.Method(typeof(BattleCharaData), nameof(BattleCharaData.UpdateHit)), prefix: new HarmonyMethod(typeof(CombatAudit), nameof(HitBefore)), postfix: new HarmonyMethod(typeof(CombatAudit), nameof(HitAfter)));
        h.Patch(AccessTools.Method(typeof(BattleCharaData), nameof(BattleCharaData.OnDead)), prefix: new HarmonyMethod(typeof(CombatAudit), nameof(Dead)));
        h.Patch(AccessTools.Method(typeof(BattleCharaData), nameof(BattleCharaData.DeadEffect)), prefix: new HarmonyMethod(typeof(CombatAudit), nameof(DeadBurst)));
        h.Patch(AccessTools.Method(typeof(StageManager), nameof(StageManager.ClearContent)), postfix: new HarmonyMethod(typeof(CombatAudit), nameof(Cleared)));
        h.Patch(AccessTools.Method(typeof(GameStateTarget), nameof(GameStateTarget.Reserve)), postfix: new HarmonyMethod(typeof(CombatAudit), nameof(Reserved)));
    }

    sealed class Hits { internal int Hp; internal List<string> List = new(); }
    static void HitBefore(BattleCharaData __instance, out Hits __state)
    {
        __state = null;
        if (log == null) return;
        try
        {
            var data = __instance.mHitInfo?.Data;
            if (data == null || data.Count == 0 || __instance.Parameter == null) return;
            __state = new Hits { Hp = __instance.Parameter.GetHp() };
            foreach (var hit in data)
            {
                if (hit == null) continue;
                var a = hit.AttackChara;
                __state.List.Add($"attacker={(a == null ? "-" : H(Key(a)))} attackerName={(a == null ? "-" : S(a.gameObject.name))} attackerType={hit.AttackCharaType} value={F(hit.Value)} crit={(hit.bCritical ? 1 : 0)} damage={hit.DamageType} heal={(hit.bHealEffect ? 1 : 0)} element={hit.AtkElement} bullet={(hit.bBulletSkill ? 1 : 0)}");
            }
        }
        catch (Exception e) { DriverLoop.Log("combat hit: " + e.Message); }
    }
    static void HitAfter(BattleCharaData __instance, Hits __state)
    {
        if (log == null || __state == null) return;
        try
        {
            var s = Know(__instance);
            int hp = __instance.Parameter.GetHp();
            for (int i = 0; i < __state.List.Count; i++)
                Here("hit", $"h={H(Key(__instance))} side={s.Side} name={s.Name} {__state.List[i]} of={i + 1}/{__state.List.Count} hpBefore={__state.Hp} hpAfter={hp}");
        }
        catch (Exception e) { DriverLoop.Log("combat hit: " + e.Message); }
    }
    static void Dead(BattleCharaData __instance, BattleCharaData __0)
    {
        if (log == null) return;
        try { Death(__instance, __0); } catch (Exception e) { DriverLoop.Log("combat death: " + e.Message); }
    }
    static void DeadBurst(BattleCharaData __instance)
    {
        if (log == null || __instance == null || !Foe(__instance)) return;
        try
        {
            var s = Know(__instance);
            Here("deadeffect", $"h={H(Key(__instance))} gen={s.Gen} name={s.Name}");
        }
        catch (Exception e) { DriverLoop.Log("combat deadeffect: " + e.Message); }
    }
    static void Cleared()
    {
        if (log == null) return;
        try { Follow(); if (clearedRooms.Add(Room())) Here("clear", $"by=ClearContent origin={Origin(Get(roomTaint, Room()))}"); }
        catch (Exception e) { DriverLoop.Log("combat clear: " + e.Message); }
    }
    static void Reserved(BaseStateTarget __0, bool __runOriginal)
    {
        if (__0 == null || __0.Type is not (StateTargetType.MapJump or StateTargetType.NextStage or StateTargetType.Warp or StateTargetType.EnterStage or StateTargetType.EnterDungeon or StateTargetType.EndDungeon)) return;
        try
        {
            // A test's room change takes the next request; with tracking off it is used up all the same.
            var trip = new SortedSet<int>(travel); if (__runOriginal) travel.Clear();
            if (log == null) return;
            var me = Me; string door = "-";
            var map = Gm?.GetStageMng()?.mCurrentMapData;
            var jump = __0.TryCast<MapJumpTarget>();
            if (map?.doorList != null) foreach (var d in map.doorList) if (d.Value.toMapKey == __0.Id) door = S(d.Value.doorId);
            Here("exit", $"type={__0.Type} id={S(__0.Id)} door={door} way={(jump == null ? "-" : jump.way.ToString())} noah={(me == null ? "-" : P(me.transform.position))} warp={(jump == null ? "-" : S(jump.warpId))} bwarp={(jump != null && jump.bWarp ? 1 : 0)} setpos={(jump != null && jump.bSetPos ? 1 : 0)} mapkey={(jump != null && jump.bEnableMapKey ? 1 : 0)} wipe={(jump == null ? "-" : jump.wipeType.ToString())} refused={(__runOriginal ? 0 : 1)} origin={Origin(Get(roomTaint, Room()), Get(playerTaint, Room()), trip)}");
        }
        catch (Exception e) { DriverLoop.Log("combat exit: " + e.Message); }
    }

    // ---- Developer commands ----
    internal static bool Handle(string cmd)
    {
        var w = cmd.Split(' ', StringSplitOptions.RemoveEmptyEntries);
        if (w.Length == 0 || w[0] is not ("combat" or "dev")) return false;
        try
        {
            if (w[0] == "combat")
            {
                if (w.Length == 3 && w[1] == "track") Track(w[2] == "on");
                else if (w.Length == 2 && w[1] == "address") DriverLoop.Log($"combat: address role={Role} {Address()} {View()}");   // reads only, for captures
                else if (w.Length == 2 && w[1] == "camera") DriverLoop.Log($"combat: camera {View()}");
                // Reads only, for the opt-in checks: what a developer command could have changed here.
                else if (w.Length == 2 && w[1] == "state") Status(s => DriverLoop.Log("combat: state " + s));
                // Reads only, for the freeze check: the game's own clock for enemies and each enemy's animation time.
                else if (w.Length == 3 && w[1] == "census")
                {
                    if (log == null) DriverLoop.Log("combat: census refused: not tracking");
                    else { Poll(); Census(w[2]); DriverLoop.Log("combat: census " + w[2] + " written"); }
                }
                else if (w.Length == 2 && w[1] == "clock") DriverLoop.Log("combat: clock " + Clock());
                // Each process records only its own game. When a test forces something in one of them, it tells the others
                // first: "travel" for a room change that will follow, "all" for anything that can reach their room or bag.
                else if (w.Length == 3 && w[1] == "mark" && w[2] is "travel" or "all") { Force("elsewhere " + w[2], w[2] == "all" ? "XIT" : "T"); DriverLoop.Log($"combat: marked {numbers}"); }
                // The user takes this game over, or gives it back: marked in its record (Driver.cs stops the bot).
                else if (w.Length == 3 && w[1] == "handover" && w[2] is "on" or "off") Emit("handover", "state=" + w[2]);
                else DriverLoop.Log("combat: unknown command");
                return true;
            }
            // Opt-in, asked for every command: an isolated copy (the driver loads nowhere else) with the file beside the command.
            if (!DriverPlugin.IsIsolatedTestCopy() || !File.Exists(OptIn)) { Refuse("no combat-dev.txt beside the command file (" + cmd + ")"); return true; }
            Dev(w, cmd);
        }
        catch (Exception e) { Say("error: " + cmd + ": " + e.GetBaseException()); }
        return true;
    }
    static void Refuse(string why) => Say("refused: " + why);

    static bool InRoom(out string why)
    {
        why = null;
        var gm = Gm; var st = gm?.GetStageMng();
        if (st == null || !st.GetDungeonId().IsValid() || Me == null) why = "not in a run";
        else if (gm.IsLoading() || gm.mState.state != GameStateType.Main || gm.GetStateTarget().IsReserve()) why = $"the game is not in play (state {gm.mState.state}, loading {gm.IsLoading()})";
        return why == null;
    }

    static void Dev(string[] w, string cmd)
    {
        string what = w.Length > 1 ? w[1] : "";
        string filter = w.Length > 2 ? w[2] : "";
        switch (what)
        {
            case "status": Status(); return;
            case "gear": Gear(); return;
            case "rooms": Rooms(); return;
            case "enemytable": EnemyTable(filter); return;
            case "items": Items(filter); return;
            case "passives": Passives(filter); return;
            case "aggro": AggroAudit.Command(w, cmd); return;
            case "ai": AiAudit.Command(w, cmd); return;
            case "hit": HitAudit.Command(w, cmd); return;
            case "dmg": HurtAudit.Command(w, cmd); return;
            case "speed" when w.Length == 3 && w[2] is "1" or "2": Speed(w[2] == "2"); return;
            case "trace": case "noah": TraceAudit.Command(w, cmd); return;
            case "freeze" when w.Length == 3 && w[2] is "on" or "off": Freeze(w[2] == "on", cmd); return;
            case "native" when w.Length == 3 && w[2] is "on" or "off": Native(w[2] == "on", cmd); return;
            case "next": Say($"done next {spawnCount + 1}"); return;
            case "flyers": Flyers(); return;
            case "doors": DoorsState(); return;
            case "faildoor": FailDoor(); return;
        }
        if (!InRoom(out var why)) { Refuse(why); return; }
        if (what == "room" && w.Length is 3 or 4) GoTo(w[2], w.Length == 4 ? w[3] : null, cmd);
        else if (what == "spawn" && w.Length is 3 or 4 or 6) Spawn(w, cmd);
        else if (what == "clear" && w.Length == 2) StartClear(cmd);
        else if (what == "thin" && w.Length == 3 && int.TryParse(w[2], out int keep) && keep > 0) Thin(keep, cmd);
        else if (what == "leave" && w.Length is 2 or 3) Leave(w.Length == 3 ? w[2] : null, cmd);
        else if (what == "hurt" && w.Length == 3 && int.TryParse(w[2], out int harm) && harm > 0) Hurt(harm, cmd);
        else if (what == "register" && w.Length == 4 && int.TryParse(w[3], out int number) && number > 0) Spawn(new[] { w[0], w[1], w[2], "1" }, cmd, number);
        else if (what == "give" && w.Length is 4 or 5) Give(w, cmd);
        else Refuse("unknown command " + cmd);
    }

    static void Status() => Status(s => Say(s));
    static void Gear()
    {
        var me = Me;
        var st = GameMain.GetCurrent()?.GetGameStatus();
        var b = st?.BtlDataStatus;
        var allies = new List<string>();
        if (Gm?.mAllyCharaMng?.charaList is { } list)
            foreach (var e in list) if (e != null && e.GetSmnId().IsValid()) allies.Add(S(e.GetSmnId()));
        var acc = new List<string>();
        if (b?.AccessoryList != null) foreach (var a in b.AccessoryList) acc.Add(S(a));
        var cry = new List<string>();
        if (b?.CrystalList != null) foreach (var c in b.CrystalList) cry.Add(S(c));
        acc.Sort(StringComparer.Ordinal); cry.Sort(StringComparer.Ordinal);
        Say($"done gear role={Role} hp={(me?.Parameter?.GetHp() ?? -1)}/{(me?.Parameter?.GetMaxHp() ?? -1)} skin={S(me?.Parameter?.CharaId)} allies=[{string.Join(",", allies)}] accessories=[{string.Join(",", acc)}] crystals=[{string.Join(",", cry)}] potions={(b == null ? "-" : $"{b.PotionNum}/{b.PotionNumMax}")} gold={(b?.Gold ?? -1)} mana={(st == null ? -1 : st.PlaydataStatus.Mana)}");
    }
    static void Status(Action<string> say)
    {
        var st = Gm?.GetStageMng(); var status = GameMain.GetCurrent()?.GetGameStatus()?.BtlDataStatus;
        var wave = Gm?.GetEnemyGenerator()?.mCurrentMapData?.ConfigData?.WaveList;
        var waveText = new List<string>();
        if (wave != null) foreach (var kv in wave) if (kv.Value != null) waveText.Add($"{S(kv.Key)}:{(kv.Value.bEnd ? "end" : kv.Value.bRun ? "run" : "wait")}");
        var passive = Me?.Parameter?.GetPassive()?.mList;
        say($"status role={Role} {Address()} cleared={(st != null && st.GetDungeonId().IsValid() ? st.IsClearContent().ToString() : "-")} enemies={Foes().Count()} waves={string.Join(",", waveText)} frozen={(stopped is not null)} gold={status?.Gold} keys={status?.KeyNum} potions={status?.PotionNum}/{status?.PotionNumMax} items={Bag()} mana={GameMain.GetCurrent()?.GetGameStatus()?.PlaydataStatus.Mana} accessories={status?.AccessoryList?.Count} crystals={status?.CrystalList?.Count} passives={passive?.Count} forced={numbers} tracking={(log != null)}");
        foreach (var c in Foes()) say($"status enemy h={H(Key(c))} name={S(c.gameObject.name)} chara={S(c.Parameter?.CharaId)} hp={c.Parameter?.GetHp()} pos={P(c.transform.position)}");
        say("done status");
    }

    // The bag, where materials and other items go: how many kinds and how many in all.
    static string Bag()
    {
        var list = GameMain.GetCurrent()?.GetGameStatus()?.InventryStatus.ItemList;
        int kinds = 0, all = 0;
        if (list != null) foreach (var row in list) { kinds++; all += row.Value.Num; }
        return $"{kinds}:{all}";
    }

    // Each door of a room with the room and door it leads to.
    static string Doors(StageManager.MapData m)
    {
        var doors = new List<string>();
        if (m.doorList != null) foreach (var d in m.doorList) doors.Add($"{S(d.Key)}>{S(d.Value.toMapKey)}:{S(d.Value.toDoorId)}:{d.Value.exitType}");
        return doors.Count == 0 ? "-" : string.Join(",", doors);
    }

    internal static void RunAuthorized(Action act)
    {
        var m = Mod("ServerNoah") is { } t ? AccessTools.Method(t, "RunAuthorized") : null;
        if (m != null) m.Invoke(null, new object[] { act }); else act();
    }

    static void DoorsState()
    {
        var gm = Gm;
        var st = gm?.GetStageMng();
        if (gm == null || st == null) { Refuse("not in a room"); return; }
        var lockedIds = new HashSet<string>(StringComparer.Ordinal);
        var sws = new List<string>();
        if (gm.GetPlacementObjMng()?.BehaviorList is { } plist)
            foreach (var kv in plist)
                if (kv.Value?.Obj is { } po && !po.WasCollected)
                {
                    if (po.Category is (PlecementCategory.LockingDoor or PlecementCategory.MonsterDoor) && po.gameObject.activeInHierarchy)
                        lockedIds.Add(S(kv.Key));
                    else if (po.Category is (PlecementCategory.MH_Switch or PlecementCategory.MH_Switch_S))
                        sws.Add($"{S(po.PlacementId)}:{(po.bActivate ? 1 : 0)}");
                }
        var doorIds = new SortedSet<string>(StringComparer.Ordinal);
        if (st.mCurrentMapData?.doorList is { } mapDoors)
            foreach (var kv in mapDoors) doorIds.Add(S(kv.Key));
        var dmClosed = new HashSet<string>(StringComparer.Ordinal);
        if (gm.GetDoorObjMng()?.mList is { } dlist)
            foreach (var kv in dlist)
            {
                if (kv.Value == null) continue;
                string id = S(kv.Key);
                doorIds.Add(id);
                var o = kv.Value.Obj?.Obj;
                if (o == null || o.WasCollected || !o.gameObject.activeInHierarchy || o.IsClose() || o.bDelete) dmClosed.Add(id);
            }
        foreach (var id in lockedIds) doorIds.Add(id);
        int open = 0, closed = 0, total = doorIds.Count;
        var active = new List<string>();
        foreach (var id in doorIds)
        {
            if (lockedIds.Contains(id) || dmClosed.Contains(id)) closed++;
            else { open++; active.Add(id); }
        }
        int refused = ModP("ServerNoah", "RoomMovesRefused") is int r ? r : 0;
        Say($"done doors role={Role} room={Room()} cleared={(st.IsClearContent() ? 1 : 0)} open={open} closed={closed} total={total} active=[{string.Join(",", active)}] switches=[{string.Join(",", sws)}] roomMovesRefused={refused}");
    }

    static void FailDoor()
    {
        if (Role != "server") { Refuse("server only"); return; }
        var gm = Gm; var pc = gm?.GetPlayerCtrl(); var me = pc?.Character;
        if (gm == null || pc == null || me == null) { Refuse("no server Noah"); return; }
        Vector3? target = null; string name = "-";
        foreach (var p in UnityEngine.Object.FindObjectsOfType<FunctionPointBehavior>())
            if (p != null && p.gameObject.activeInHierarchy && S(p.GetTargetId()).StartsWith("door")) { target = p.transform.position; name = S(p.GetTargetId()); break; }
        if (target == null)
            foreach (var d in UnityEngine.Object.FindObjectsOfType<DoorObjectBehavior>())
                if (d != null && d.gameObject.activeInHierarchy) { target = d.transform.position; name = S(d.GetTargetId()); break; }
        if (target == null) { Refuse("no doorway in this room"); return; }
        Force("faildoor", "P");
        // Warp the server's Noah straight into the doorway WITHOUT ServerNoah.AuthorizedMove (step 03 repro).
        pc.Warp(target.Value, false);
        Say($"done faildoor door={name} at={P(target.Value)} room={Room()}");
    }

    static void Rooms()
    {
        var maps = Gm?.GetStageMng()?.mapList;
        if (maps == null) { Refuse("not in a stage"); return; }
        foreach (var kv in maps)
            if (kv.Value is { } m) Say($"room key={S(m.mapKey)} map={S(m.mapId)} content={m.contentType} monsterhouse={(m.IsMonsterHouse() || m.IsMonsterHouse_S() ? 1 : 0)} cleared={m.bClearContent} doors={Doors(m)}");
        Say("done rooms");
    }

    static void GoTo(string arg, string door, string cmd)
    {
        var st = Gm.GetStageMng(); var here = st.GetCurrentMapKey();
        var maps = new List<StageManager.MapData>(); foreach (var kv in st.mapList) if (kv.Value != null) maps.Add(kv.Value);
        var to = arg == "fight" ? maps.FirstOrDefault(m => m.mapKey != here && m.contentType == MapContentType.None && !m.bClearContent && !m.IsMonsterHouse() && !m.IsMonsterHouse_S())
            : arg == "boss" ? maps.FirstOrDefault(m => m.contentType == MapContentType.Boss)
            : maps.FirstOrDefault(m => S(m.mapKey) == arg) ?? maps.FirstOrDefault(m => S(m.mapId) == arg);
        if (to != null)
        {
            if (door != null && (to.doorList == null || !to.doorList.ContainsKey(new IntKey128(door)))) { Refuse($"{arg} has no door {door}"); return; }
            Force(cmd, "T");
            Jump(st, to, door);
            arriving = to.mapKey; arriveUntil = Time.realtimeSinceStartup + 90; arrivedSince = 0;
            Say($"done room key={S(to.mapKey)} map={S(to.mapId)}");
            return;
        }
        var id = new IntKey128(arg);
        if (arg is "fight" or "boss" || GameDataManager.GetCurrent()?.MapData?.Find(id) == null) { Refuse($"no {arg} room here"); return; }
        Force(cmd, "T");
        RunAuthorized(() => GameUtility.ReserveMapJump(id, new IntKey128("toDoor_0")));
        Say($"done room map={arg} (not a room of this stage: the game's map jump to its first door)");
    }

    // A room change to one of this stage's rooms, the way a door makes it: the game is given the arrival spot the door
    // on the other side leads to ("toDoor_N", just inside door_N), and puts Noah and the camera there. A change that only
    // carries a position keeps the old room's, which can lie outside the new room, where the camera does not go. The
    // door itself (door_N) is no arrival spot either: Noah stands in the doorway, where a fight's locked door shuts him
    // out, and in the goal room he fell out of the room.
    internal static void Jump(StageManager stage, StageManager.MapData to, string named = null)
    {
        IntKey128 spot = default; bool have = false;
        var from = stage.mCurrentMapData;
        if (named == null && from?.doorList != null) foreach (var d in from.doorList) if (d.Value.toMapKey == to.mapKey) { spot = d.Value.toDoorId; have = true; break; }
        if (!have && to.doorList != null) foreach (var d in to.doorList)
        {
            if (named != null && S(d.Key) != named) continue;
            // A floor door first: an upper one can put Noah on a ledge beside the room.
            bool floor = d.Value.exitType.ToString().EndsWith("Bottom");
            if ((!have || floor) && Spot(stage, to, d.Value, out var found)) { spot = found; have = true; if (floor) break; }
        }
        RunAuthorized(() =>
        {
            if (have) GameUtility.ReserveStageMapJump(to.mapKey, spot, default);
            else GameUtility.ReserveStageMapJump(to.mapKey, Me.transform.position, ActionWay.Right, default);
        });
    }

    // Where walking back through this door's neighbour arrives: the neighbour's own link to it.
    static bool Spot(StageManager stage, StageManager.MapData to, StageManager.MapData.DoorData door, out IntKey128 spot)
    {
        spot = default;
        foreach (var m in stage.mapList)
        {
            if (m.Value?.mapKey != door.toMapKey || m.Value.doorList == null) continue;
            string other = S(door.toDoorId).Replace("toDoor_", "door_");
            foreach (var d in m.Value.doorList) if (S(d.Key) == other && d.Value.toMapKey == to.mapKey) { spot = d.Value.toDoorId; return true; }
        }
        return false;
    }

    // The pairs of enemy and AI the game ships in its spawn lists.
    static List<(IntKey128 Chara, IntKey128 Ai, bool Boss, string Prefab)> Shipped()
    {
        var db = GameDataManager.GetCurrent();
        var all = new Dictionary<string, (IntKey128, IntKey128, bool, string)>();
        var rows = db?.GenerateSpawnData?.Rows;
        if (rows != null)
            foreach (var r in rows)
            {
                if (r == null || !r.CharaId.IsValid()) continue;
                string k = S(r.CharaId) + ":" + S(r.AiSetId);
                if (all.ContainsKey(k)) continue;
                var path = db.BtlCharaParamData?.Find(r.CharaId)?.AssetPath;
                all[k] = (r.CharaId, r.AiSetId, r.bBoss, string.IsNullOrEmpty(path) ? "-" : path.Substring(path.LastIndexOf('/') + 1));
            }
        return all.Values.OrderBy(v => S(v.Item1)).ThenBy(v => S(v.Item2)).ToList();
    }
    static void EnemyTable(string filter)
    {
        var all = Shipped();
        if (all.Count == 0) { Refuse("the game's tables are not loaded"); return; }
        foreach (var e in all)
        {
            string line = $"enemy chara={S(e.Chara)} ai={S(e.Ai)} boss={(e.Boss ? 1 : 0)} prefab={e.Prefab}";
            if (line.Contains(filter, StringComparison.OrdinalIgnoreCase)) Say(line);
        }
        Say($"done enemytable {all.Count} pairs");
    }

    static void Items(string filter)
    {
        var rows = GameDataManager.GetCurrent()?.ItemData?.Rows;
        if (rows == null) { Refuse("the game's tables are not loaded"); return; }
        int n = 0;
        foreach (var r in rows)
        {
            if (r == null) continue;
            n++;
            string line = $"item id={S(r.ID)} type={r.Type} rarity={r.Rarity}";
            if (line.Contains(filter, StringComparison.OrdinalIgnoreCase)) Say(line);
        }
        Say($"done items {n}");
    }
    static void Passives(string filter)
    {
        var rows = GameDataManager.GetCurrent()?.BtlPassiveData?.Rows;
        if (rows == null) { Refuse("the game's tables are not loaded"); return; }
        int n = 0;
        var types = new Dictionary<string, string>();   // what an effect does, which its id need not say
        foreach (var e in GameDataManager.GetCurrent().BtlPassiveEffectData.Rows) if (e != null) types[e.ID.ToString()] = e.Type.ToString();
        foreach (var r in rows)
        {
            if (r == null) continue;
            n++;
            string line = $"passive id={S(r.ID)} effect={S(r.EffectId)} type={(types.TryGetValue(r.EffectId.ToString(), out var type) ? type : "-")}";
            if (line.Contains(filter, StringComparison.OrdinalIgnoreCase)) Say(line);
        }
        Say($"done passives {n}");
    }

    // The room held still with the call the game's menus use, and released by the handle it gave.
    static Handle<TimeTag> stopped;   // compared with "is null" only
    static void Freeze(bool on, string cmd)
    {
        var clocks = TimeManager.GetCurrent();
        if (clocks == null) { Refuse("no clocks yet"); return; }
        if (on == (stopped is not null)) { Refuse(on ? "already frozen" : "not frozen"); return; }
        if (on)
        {
            if (!InRoom(out var why)) { Refuse(why); return; }
            Force(cmd, "ER");
            stopped = clocks.Stop(TimeGroup.Window, 0);
        }
        else
        {
            Force(cmd, "ER");
            clocks.SlowEnd(stopped, true); stopped = null;
        }
        Say($"done freeze {(on ? "on" : "off")}");
    }

    // ---- Spawn: the room's own generator, with a record of its own, as a wave's enemy has ----
    sealed class Spawning { internal IntKey128 Id, Chara; internal int Number, Frames, Index; internal float Since; internal Vector2 At; internal bool NeedRegist; }
    static readonly List<Spawning> spawning = new();
    static int spawnCount;

    // v0.5.2-b step 04: a player's game follows the server's enemies and reports what its copies lose. "native on" takes this
    // game out of that, so it spawns, clears and is forced by itself as before the step; "off" puts it back.
    static bool native, nativePatched;
    static bool NativeTheirs(ref bool __result) { if (!native) return true; __result = false; return false; }
    static bool NativeReport() => !native;
    static void Native(bool on, string cmd)
    {
        var mod = Mod("ServerEnemies");
        if (mod == null) { Refuse("this build has no server enemies"); return; }
        if (!nativePatched)
        {
            var h = new Harmony("noah.test.native");
            h.Patch(AccessTools.Method(mod, "Theirs"), prefix: new HarmonyMethod(typeof(CombatAudit), nameof(NativeTheirs)));
            h.Patch(AccessTools.Method(mod, "Report"), prefix: new HarmonyMethod(typeof(CombatAudit), nameof(NativeReport)));
            h.Patch(AccessTools.Method(mod, "Post"), prefix: new HarmonyMethod(typeof(CombatAudit), nameof(NativeReport)));   // step 06: attacks too
            nativePatched = true;
        }
        Force(cmd, "ER");
        native = on;
        Say($"done native {(on ? "on" : "off")}");
    }

    // Reads only: every shipped wave that places enemies in the air (position fly_*), and which maps use its enemy data.
    static void Flyers()
    {
        var data = GameDataManager.GetCurrent();
        if (data?.GenerateSpawnData == null) { Refuse("no tables yet"); return; }
        var maps = new Dictionary<string, List<string>>();
        foreach (var m in data.MapData.Rows)
        {
            if (m == null) continue;
            var g = S(m.GenerateDataId);
            if (!maps.TryGetValue(g, out var list)) maps[g] = list = new List<string>();
            list.Add(S(m.ID));
        }
        var found = new SortedDictionary<string, List<string>>(StringComparer.Ordinal);
        foreach (var r in data.GenerateSpawnData.Rows)
        {
            if (r == null || !S(r.PositionId).StartsWith("fly_")) continue;
            var key = S(r.ConfigId) + " " + S(r.WaveGroupId);
            if (!found.TryGetValue(key, out var charas)) found[key] = charas = new List<string>();
            charas.Add(S(r.CharaId));
        }
        var configs = new Dictionary<string, string>();
        foreach (var r in data.GenerateConfigData.Rows)
        {
            if (r == null) continue;
            maps.TryGetValue(S(r.GenerateDataId), out var on);
            configs[S(r.ConfigId) + " " + S(r.WaveGroupId)] = $"condition={r.RunCondition} generate={S(r.GenerateDataId)} maps={(on == null ? "-" : string.Join(",", on))}";
        }
        // Every wave with a flier, with what the wave table says of it where it has a row.
        foreach (var kv in found)
        {
            var key = kv.Key.Split(' ');
            Say($"flyer config={key[0]} wave={key[1]} {(configs.TryGetValue(kv.Key, out var row) ? row : "condition=? generate=? maps=?")} fliers={kv.Value.Count} chara={string.Join(",", kv.Value.Distinct())}");
        }
        Say($"done flyers {found.Count} waves");
    }

    // at: only register the record under that number, as the server's developer spawn will name it; nothing is popped here.
    static void Spawn(string[] w, string cmd, int at = 0)
    {
        var name = w[2].Split(':');
        var pick = Shipped().Where(e => S(e.Chara) == name[0] && (name.Length < 2 || S(e.Ai) == name[1])).ToList();
        if (pick.Count == 0) { Refuse("no shipped enemy " + w[2]); return; }
        int count = 1; float x = 0, y = 0;
        if (w.Length > 3 && (!int.TryParse(w[3], out count) || count is < 1 or > 10)) { Refuse("a count of 1 to 10"); return; }
        if (w.Length == 6 && (!float.TryParse(w[4], NumberStyles.Float, Inv, out x) || !float.TryParse(w[5], NumberStyles.Float, Inv, out y))) { Refuse("x and y are numbers"); return; }
        var gm = Gm; var gen = gm.GetEnemyGenerator(); var config = gen?.mCurrentMapData?.ConfigData;
        if (config?.GenerateList == null) { Refuse("this room has no enemy data"); return; }
        // The position and wave of one of this room's own records; rooms without any cannot place one. A record of the
        // same kind is preferred (a flying enemy's position does not suit a walking one), then one already generated.
        IntKey128 position = default, group = default; int best = 0;
        foreach (var row in config.GenerateList)
        {
            if (row.Value == null || spawned.ContainsKey(row.Value.GenerateId)) continue;
            int fit = 1 + (S(row.Value.Data.CharaId) == name[0] ? 2 : 0) + (row.Value.State != EnemyGenerator.PopState.None ? 1 : 0);
            if (fit > best) { position = row.Value.Data.PositionId; group = row.Value.Data.WaveGroupId; best = fit; }
        }
        if (best == 0 || config.WaveList == null || !config.WaveList.ContainsKey(group)) { Refuse("this room has no spawn position"); return; }
        var e1 = pick[0]; var me = Me.transform.position;
        if (at > 0) spawnCount = at - 1;
        Force(cmd, "R");
        int number = numbers;
        // A wave of their own, under the borrowed wave's rules: the room is not clear before they are dead, and popping
        // them pops nothing else.
        var wave = new IntKey128($"dev_wave_{spawnCount + 1:D4}");
        config.WaveList.Add(wave, new EnemyGenerator.WaveGroupData { WaveGroupId = wave, Data = config.WaveList[group].Data });
        if (at > 0)
        {
            for (int i = 0; i < count; i++)
            {
                var id = new IntKey128($"dev_{++spawnCount:D4}");
                gen.RegistChara(e1.Chara, e1.Ai);
                GameMain.GetCurrent()?.GetCharaMng()?.LoadChara(e1.Chara, false);
                if (!gm.RegistChara(e1.Chara)) pendingRegist.Add(e1.Chara);
                var data = new EnemyGenerator.GenerateData { GenerateId = id };
                data.Data = new EnemyGenerator.GenerateData.SpawnData { WaveGroupId = wave, PositionId = position, CharaId = e1.Chara, AiSetId = e1.Ai, bBoss = e1.Boss };
                data.ParamHdl = gm.CreateParameter(e1.Chara, true, e1.Boss ? DifficultyEnemyType.Boss : DifficultyEnemyType.Enemy);
                config.GenerateList.Add(id, data);
                spawned[id] = cmd;
            }
            Say($"done register {at} {S(e1.Chara)} ai={S(e1.Ai)}");
            return;
        }
        for (int i = 0; i < count; i++)
        {
            var id = new IntKey128($"dev_{++spawnCount:D4}");
            gen.RegistChara(e1.Chara, e1.Ai);
            GameMain.GetCurrent()?.GetCharaMng()?.LoadChara(e1.Chara, false);
            bool need = !gm.RegistChara(e1.Chara);
            // What the room's setup makes for each of its records: the record and the enemy's parameters.
            var data = new EnemyGenerator.GenerateData { GenerateId = id };
            data.Data = new EnemyGenerator.GenerateData.SpawnData { WaveGroupId = wave, PositionId = position, CharaId = e1.Chara, AiSetId = e1.Ai, bBoss = e1.Boss };
            data.ParamHdl = gm.CreateParameter(e1.Chara, true, e1.Boss ? DifficultyEnemyType.Boss : DifficultyEnemyType.Enemy);
            config.GenerateList.Add(id, data);
            spawned[id] = cmd;
            spawning.Add(new Spawning { Id = id, Chara = e1.Chara, Number = number, Index = i, Since = Time.realtimeSinceStartup, NeedRegist = need,
                At = w.Length == 6 ? new Vector2(x + i * .8f, y) : new Vector2(Inside(me.x + 3f + i * .8f), me.y + .5f) });
        }
        gen.GenerateWaveGroup(wave);   // the game's own way of popping a wave
        Say($"started spawn {count} x {S(e1.Chara)} ai={S(e1.Ai)} prefab={e1.Prefab}");
    }

    static readonly List<IntKey128> pendingRegist = new();
    static void SpawnTick()
    {
        var cm = GameMain.GetCurrent()?.GetCharaMng();
        if (pendingRegist.Count > 0 && Gm != null && cm != null)
        {
            for (int i = pendingRegist.Count - 1; i >= 0; i--)
                if (!cm.IsLoading(pendingRegist[i]) && Gm.RegistChara(pendingRegist[i])) pendingRegist.RemoveAt(i);
        }
        if (spawning.Count == 0) return;
        var gm = Gm; var gen = gm?.GetEnemyGenerator(); var list = gen?.mCurrentMapData?.ConfigData?.GenerateList;
        for (int i = spawning.Count - 1; i >= 0; i--)
        {
            var s = spawning[i];
            if (list == null || !list.ContainsKey(s.Id)) { spawning.RemoveAt(i); Say($"error: spawn {S(s.Id)}: the room changed"); continue; }
            if (s.NeedRegist && cm != null && !cm.IsLoading(s.Chara) && gm.RegistChara(s.Chara)) s.NeedRegist = false;
            var d = list[s.Id];
            var c = d.CharaHdl is null ? null : Actors().FirstOrDefault(a => Key(a) == Key(d.CharaHdl));
            if (c != null)
            {
                c.Character.SetPosition(s.At);
                Touch(s.Number, "dev spawn", new[] { "enemy:" + Id(c) });
                spawning.RemoveAt(i);
                Say($"done spawn h={H(Key(c))} name={S(c.gameObject.name)} hp={c.Parameter?.GetHp()} at={P(c.transform.position)} state={d.State} after {s.Frames} frames");
                continue;
            }
            // The room's own update pops the reserved records once their characters are loaded.
            s.Frames++;
            if (Time.realtimeSinceStartup - s.Since > 15) { spawning.RemoveAt(i); Say($"error: spawn {S(s.Id)}: nothing appeared in 15 s (state {d.State})"); }
        }
    }

    // ---- Clear: every enemy killed through the game's own death handler, over every wave, until the game says clear ----
    static int clearing; static float clearUntil, clearNext, emptySince; static string clearRoom;
    static readonly Dictionary<long, float> killed = new();
    static readonly HashSet<long> burst = new();
    static int kills;
    static float lastKill;
    // Takes HP off one living enemy of this game and leaves it alive: a damaged enemy that stays so while it is compared.
    // A bot's hits kill a first-stage enemy within half a second of the first one, too soon to take a sample between.
    // One enemy goes the way an escaping one does: the game's own removal call (EnemyController.UpdateEnemyAct uses it),
    // with no death. By record ID, or the first living one.
    static void Leave(string gen, string cmd)
    {
        var records = Gm.GetEnemyGenerator()?.mCurrentMapData?.ConfigData?.GenerateList;
        if (records == null) { Refuse("this room has no enemy records"); return; }
        var living = Foes().ToDictionary(c => Key(c));
        foreach (var row in records)
        {
            var d = row.Value;
            if (d == null || d.CharaHdl is not { } h || !h.IsValid() || !living.TryGetValue(Key(h), out var c) || (gen != null && S(row.Key) != gen)) continue;
            Force(cmd, "E");
            Gm.DeadChara(d.CharaHdl);
            Say($"done left gen={S(row.Key)} h={H(Key(c))}");
            return;
        }
        Refuse(gen == null ? "no living enemy of this room's records" : $"{gen} is not alive here");
    }

    static void Hurt(int harm, string cmd)
    {
        var foe = Foes().Where(c => c.Parameter != null && c.Parameter.GetHp() > harm).OrderBy(c => H(Key(c)), StringComparer.Ordinal).FirstOrDefault();
        if (foe == null) { Refuse($"no living enemy has more than {harm} HP"); return; }
        Force(cmd, "E");
        foe.Parameter.SetHp(foe.Parameter.GetHp() - harm);
        Say($"done hurt h={H(Key(foe))} hp={foe.Parameter.GetHp()}");
    }

    // All but <keep> of the room's living enemies die, as in a clear. The room stays uncleared: in a cleared room the game
    // takes no HP from a Noah (BattleSystemFlg.IsNoHit_NotMapGimmick), so a strike cannot be tried there.
    static void Thin(int keep, string cmd)
    {
        var alive = Foes().Where(c => c.Parameter != null && c.Parameter.GetHp() > 0).OrderBy(c => c.gameObject.name.Contains("Rat0") ? 0 : 1).ThenBy(c => GeneratorOf(c).StartsWith("dev_") ? 1 : 0).ThenBy(c => GeneratorOf(c), StringComparer.Ordinal).ToList();
        var die = alive.Skip(keep).ToList();
        if (die.Count > 0) Force(cmd, "E");
        // With its death burst, as a clear gives it: one left without it stays a corpse and the room can never be called clear.
        foreach (var c in die) { c.Parameter.SetHp(0); c.OnDead(Me); if (!c.IsDeath()) c.bDeath = true; c.DeadEffect(); Gm.DeadChara(c.Hdl); }
        Say($"done thin killed={die.Count} rats={alive.Take(keep).Count(c => c.gameObject.name.Contains("Rat0"))} cleared={(Gm.GetStageMng().IsClearContent() ? 1 : 0)} kept={string.Join(",", alive.Take(keep).Select(c => GeneratorOf(c)))}");
    }

    static void StartClear(string cmd)
    {
        if (Gm.GetStageMng().IsClearContent() && !Foes().Any()) { Refuse("this room is already clear"); return; }
        Force(cmd, "ER");
        clearing = numbers; clearUntil = Time.realtimeSinceStartup + 90; clearNext = 0; emptySince = 0; clearRoom = Room(); killed.Clear(); burst.Clear(); kills = 0; lastKill = Time.realtimeSinceStartup;
        Say("started clear");
    }
    static void ClearTick()
    {
        if (clearing == 0) return;
        float now = Time.realtimeSinceStartup;
        if (now < clearNext) return;
        clearNext = now + .5f;
        var gm = Gm;
        if (Room() != clearRoom) { clearing = 0; Say("error: clear: the room changed"); return; }
        if (gm.IsLoading() || gm.mState.state != GameStateType.Main) return;
        var alive = Foes(false).ToList();
        // One killed earlier that lives again with health is a later wave using the same object, and is killed like any other.
        var fresh = alive.Where(c => !c.IsDeath() && (!killed.ContainsKey(Key(c)) || c.Parameter.GetHp() > 0)).ToList();
        if (fresh.Count > 0) Touch(clearing, "dev clear", fresh.Select(c => "enemy:" + Id(c)));
        foreach (var c in fresh) { killed[Key(c)] = now; burst.Remove(Key(c)); kills++; lastKill = now; c.Parameter.SetHp(0); c.OnDead(Me); if (!c.IsDeath()) c.bDeath = true; }
        // The game's own death burst, should an enemy still stand there a while after its death. Once: each call pays out drops.
        foreach (var c in alive) if (c.IsDeath() && killed.TryGetValue(Key(c), out var at) && now - at > 2f && burst.Add(Key(c))) { c.DeadEffect(); gm.DeadChara(c.Hdl); }
        if (alive.Count > 0 && now - lastKill > 20f) { clearing = 0; Say($"error: clear: nothing died for 20 s after {kills} kills, left: {string.Join(";", alive.Select(c => $"{H(Key(c))}:hp{c.Parameter.GetHp()}:dead{(c.IsDeath() ? 1 : 0)}"))}"); return; }
        if (alive.Count > 0) { emptySince = 0; }
        else
        {
            if (emptySince == 0) emptySince = now;
            if (gm.GetStageMng().IsClearContent()) { clearing = 0; Say($"done clear {kills} enemies"); return; }
            if (now - emptySince > 3f)
            {
                // A wave that waits for a player to walk somewhere is started with the generator's own call.
                var waveList = gm.GetEnemyGenerator()?.mCurrentMapData?.ConfigData?.WaveList;
                var waiting = new List<IntKey128>();
                if (waveList != null) foreach (var kv in waveList) if (kv.Value != null && !kv.Value.bRun) waiting.Add(kv.Key);
                if (waiting.Count > 0) { gm.GetEnemyGenerator().GenerateWaveGroup(waiting[0]); Say($"clear: started waiting wave {S(waiting[0])}"); emptySince = now; }
                else if (now - emptySince > 10f) { clearing = 0; Say($"error: clear: no enemy left after {kills} but the game does not call the room clear"); return; }
            }
        }
        if (now > clearUntil) { clearing = 0; Say("error: clear: not clear after 90 s"); }
    }

    // ---- Give ----
    static void Give(string[] w, string cmd)
    {
        string kind = w[2]; int n = 1, amount = 0;
        if (w.Length == 5 && (!int.TryParse(w[4], out n) || n < 1 || n > 99)) { Refuse("n of 1 to 99"); return; }
        var status = GameMain.GetCurrent()?.GetGameStatus();
        if (status == null) { Refuse("no save loaded"); return; }
        string Now()
        {
            var b = status.BtlDataStatus;
            return $"gold={b.Gold} keys={b.KeyNum} potions={b.PotionNum}/{b.PotionNumMax} items={Bag()} mana={status.PlaydataStatus.Mana} accessories={b.AccessoryList?.Count} crystals={b.CrystalList?.Count}";
        }
        string before = Now(), after;
        var items = GameDataManager.GetCurrent()?.ItemData;
        switch (kind)
        {
            case "gold": case "mana": case "potion": case "potionmax": case "key":
                if (!int.TryParse(w[3], out amount) || amount < 1 || amount > 100000) { Refuse("an amount of 1 to 100000"); return; }
                if (kind == "gold" && Role == "server") { Refuse("the server's Noah takes no gold"); return; }
                if (kind == "potion" && status.BtlDataStatus.IsPotionFull()) { Refuse($"no more potions can be carried ({status.BtlDataStatus.PotionNum}/{status.BtlDataStatus.PotionNumMax})"); return; }
                IntKey128 key = default;
                if (kind == "potionmax" && amount > BattleDataStatus.POTION_MAX_NUM) { Refuse($"at most {BattleDataStatus.POTION_MAX_NUM} potion slots"); return; }
                if (kind == "key") { foreach (var r in items.Rows) if (r != null && r.Type == EnchantmentType.Key) { key = r.ID; break; } if (!key.IsValid()) { Refuse("the game has no key item"); return; } }
                Force(cmd, "I");
                if (kind == "gold") BattleUtil.AddGold(amount, true);
                else if (kind == "mana") BattleUtil.AddMana(amount, true);
                else if (kind == "potion") BattleUtil.AddPotion(amount);
                // The belt's size, as the game's own unlock sets it: a save with none can then carry one.
                else if (kind == "potionmax") status.BtlDataStatus.SetPotionMax(amount, true);
                else BattleUtil.SetItem(key, amount, true);
                break;
            case "item": case "accessory": case "crystal":
                var row = items?.Find(new IntKey128(w[3]));
                if (row == null) { Refuse("unknown item " + w[3]); return; }
                if (kind == "accessory" && row.Type != EnchantmentType.Accessory) { Refuse($"{w[3]} is a {row.Type}, not an accessory"); return; }
                if (kind == "crystal" && row.Type != EnchantmentType.Crystal) { Refuse($"{w[3]} is a {row.Type}, not a crystal"); return; }
                Force(cmd, "I");
                BattleUtil.SetItem(row.ID, n, true);
                break;
            case "passive":
                var passive = Me.Parameter?.GetPassive(); var pid = new IntKey128(w[3]);
                var effect = GameDataManager.GetCurrent()?.BtlPassiveData?.Find(pid);
                if (effect == null) { Refuse("unknown passive " + w[3]); return; }
                if (passive == null) { Refuse("this character takes no passives"); return; }
                Force(cmd, "I");
                // The game adds a passive by its PassiveId; the table's rows are keyed by their own id.
                var give = effect.PassiveId.IsValid() ? effect.PassiveId : pid;
                int had = passive.mList?.Count ?? 0;
                passive.AddPassive(AddPassiveType.Chara, give);
                passive.CalcPassive();
                Say($"done give passive {w[3]} passiveId={S(give)} held={passive.IsExist(give)} count={had}->{passive.mList?.Count}");
                return;
            default: Refuse("unknown kind " + kind); return;
        }
        after = Now();
        Say($"done give {kind} {w[3]} x{n} before [{before}] after [{after}] changed={(before != after)}");
    }

    // The game's delta time for enemies (TimeCategory.Chara), added up every frame: it stands still while the game's clock is stopped.
    static double charaTime;
    static string Clock()
    {
        var clocks = TimeManager.GetCurrent();
        if (clocks?.UpdateTimeData == null) return "none";
        var scales = string.Join(",", Enum.GetValues<TimeCategory>().Select(c => FormattableString.Invariant($"{c}:{clocks.GetTimeScale(c):F2}")));
        var enemies = string.Join(";", Foes().Select(c =>
        {
            var anim = c.Character?.AnimState?.mCurrentAnimData;
            return FormattableString.Invariant($"{H(Key(c))}|{S(anim?.AnimData?.AnimName)}|{(anim == null ? -1f : anim.ElapsedTime):F4}|{P(c.transform.position)}");
        }));
        return FormattableString.Invariant($"frame={Time.frameCount} real={Time.realtimeSinceStartup:F3} game={charaTime:F3} scales={scales} enemies={(enemies.Length == 0 ? "-" : enemies)}");
    }

    // QA only: the whole game at twice the speed, for stretches that prove nothing (waiting, clearing, looking around in one
    // game alone); combat.log says from when to when, and no judged stretch may overlap one. It is Unity's own time scale,
    // which the game's clocks (its slow motion and hit stop) multiply their own on top of. Put back to 2 only from 1: a
    // game that stopped its clock keeps it stopped. Not for co-op: the mod's checks count real seconds.
    static bool fast;
    static void Speed(bool on)
    {
        var mod = Type.GetType("NoahCoop.ServerMode, NoahCoop", false);
        var link = Type.GetType("NoahCoop.PlayerLink, NoahCoop", false);
        if (on && (mod != null && (bool)AccessTools.Property(mod, "Active").GetValue(null) || link != null && (bool)AccessTools.Property(link, "Active").GetValue(null)))
        { Say("refused: speed is for one game alone"); return; }
        if (on != fast) { fast = on; Time.timeScale = on ? 2 : 1; Note("speed", on ? "part=begin scale=2" : "part=end scale=1"); }
        Say($"done speed {(on ? 2 : 1)}");
    }

    internal static void Tick()
    {
        if (fast && Time.timeScale == 1) Time.timeScale = 2;
        var data = TimeManager.GetCurrent()?.UpdateTimeData;
        if (data != null) charaTime += data.GetDeltaTime(TimeCategory.Chara);
        // Test-only dev freeze stops TimeGroup.Window on the server alone; let newly spawned enemies' brief
        // spawn-in mNoHitInterval still count down as on unfrozen clients so Wave 2 does not stay stuck invulnerable.
        if (stopped is not null && Gm != null)
            foreach (var c in Foes())
                if (c.mNoHitInterval > 0f) c.UpdateNoHitInterval(Time.unscaledDeltaTime);
        SpawnTick();
        ClearTick();
        ArrivalTick();
        Poll();
        TraceAudit.Tick();
        HitAudit.Tick();
        HurtAudit.Tick();
    }

    // After "dev room": once play is free in the new room again, Noah has to be on camera there. The goal room's first
    // entry has let him fall out of the room; that is said plainly instead of leaving a room that looks right.
    static IntKey128 arriving; static float arriveUntil, arrivedSince;
    static void ArrivalTick()
    {
        if (arriveUntil == 0) return;
        float now = Time.realtimeSinceStartup;
        var stage = Gm?.GetStageMng();
        var main = Gm?.mState?.state == GameStateType.Main ? Gm.mState.GetState(GameStateType.Main)?.TryCast<MainState>() : null;
        if (stage == null || stage.GetCurrentMapKey() != arriving || main == null || !main.bFree)
        {
            arrivedSince = 0;
            if (now > arriveUntil) { arriveUntil = 0; DriverLoop.Log($"dev: warning: room {S(arriving)}: not in free play there after 90 s"); }
            return;
        }
        if (arrivedSince == 0) { arrivedSince = now; return; }
        if (now - arrivedSince < 3) return;
        arriveUntil = 0;
        var view = View();
        if (view.Contains(" inview=0 ")) DriverLoop.Log($"dev: warning: room {S(arriving)}: Noah is not on camera there (he stands or fell outside the room): {view}");
    }
}
