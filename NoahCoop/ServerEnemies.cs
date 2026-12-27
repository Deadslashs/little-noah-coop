using System;
using System.Collections.Generic;
using System.Linq;
using Game;
using Game.Core;
using Game.Database;
using GR;
using HarmonyLib;
using UnityEngine;

namespace NoahCoop
{
    // v0.5.2-b step 04: only the server spawns enemies.
    // Every enemy of the game is a record of the room's enemy generator, and the same record has the same ID in the server's
    // and in a player's game. The server's own spawning stays native. A player's game that is in its own copy of the
    // server's run starts no wave and makes no enemy by itself: which waves run comes from the server, and the enemies are
    // made (with the game's own GenerateEnemy) and ended as the server's list says. Not heard yet means nothing.
    //   server -> game   N S 1 24 + attachment (8) + counter (4) + the last damage report of this player it has dealt with (4)
    //                    + room visit (4) + room (92) + waves (2) + enemies (2)
    //                    + per wave: ID (16), flags (1: 1 run, 2 popped, 4 ended)
    //                    + per enemy: ID (16), state (1: 1 alive, 2 killed, 3 gone, 4 fled, 5 ended by its own action)
    //                      alive: + CharaId (16) + HP (4) + max (4) + x, y + seconds since the server made it (4)
    //                      own action: + skill ID (16) + target player (1) + facing (1)
    //                    sent on every change of these (positions aside; at most 10 a second), once a second, and at once
    //                    to a player who has just arrived in the room
    //   game -> server   N S 1 25 + attachment (8) + counter (4) + player number (1) + record ID (16) + damage (4)
    //                    + room visit (4) + room (92)
    // The damage report is a STOPGAP, so that waves and rooms can still be finished: the game says how much HP its copy
    // lost, from whatever source, and the server takes that off its own enemy. Step 06 replaces it with attacks the server
    // validates. Enemy thinking and movement are the server's since step 05 (ServerEnemyAi, EnemyPuppet). Drops stay each game's own, on the death of its copy (steps 17-21).
    // A death ordered from elsewhere names no killer, on the server and in a player's game: apart from its guards, the
    // game's death handler only runs the attacker's on-kill perks. Naming this game's own Noah would set off its perks for
    // the partner's kills, and naming the server's would let the perks of the save it was seeded from act (S09); a player's
    // stand-in has no perks at all and the handler fails on it. A killer's own perks already run in the killer's own game.
    internal static class ServerEnemies
    {
        internal const int Head = 28 + RoomAddress.Size, ReportSize = 41 + RoomAddress.Size;
        internal const byte Alive = 1, Killed = 2, Gone = 3, Fled = 4, OwnEnded = 5;
        const float OwnLimit = 6;   // a copy that has not ended by its own last action after this long is ended

        sealed class Entry { internal byte State, Target, Way; internal IntKey128 Chara, Skill; internal int Hp, Max; internal float X, Y, Age; }
        sealed class Listed
        {
            internal uint Counter, Applied, Visit; internal RoomAddress Room; internal float At;
            internal readonly Dictionary<IntKey128, byte> Waves = new();
            internal readonly Dictionary<IntKey128, Entry> Enemies = new();
        }
        sealed class Copy
        {
            internal BattleCharaData Chara; internal long Hdl; internal int Known;
            internal bool Died, Ended;   // Died: here, by this game's own doing. Ended: by the server's word
            internal float LeftAt;       // when it was first seen gone without anyone's word; 0: it has not
            internal bool Own; internal float OwnAt;   // running its own end: what it loses by it is nobody's damage
        }

        static Listed latest;
        static readonly Dictionary<IntKey128, Copy> copies = new();
        static readonly Dictionary<IntKey128, int> left = new();   // how often a copy went without anyone's word
        static readonly List<(uint Counter, IntKey128 Id, int Damage, float At)> pending = new();   // reports the server has not dealt with
        static readonly HashSet<string> said = new();
        static RoomAddress mine;
        static IntPtr config;
        static uint sent, visit, heard;   // heard: the newest list's counter, also across a Forget
        static float fault;
        static bool ending;

        static string Room => $"{mine.Stage}/{mine.Map}/{mine.Key}";
        static string Num(float v) => v.ToString("F2", System.Globalization.CultureInfo.InvariantCulture);
        internal static long Key(Handle<CharaTag> h) => h is null ? 0 : ((long)h.index << 32) | (uint)h.version;
        static void Say(string what) => Plugin.L.LogInfo("[enemies] " + what);
        static void Once(string what) { if (said.Add(what)) Plugin.L.LogError("[enemies] " + what); }
        static void Fault(Exception e)
        {
            if (Time.realtimeSinceStartup < fault) return;
            fault = Time.realtimeSinceStartup + 3;
            Plugin.L.LogWarning("[enemies] " + e);
        }

        // ---- The player's game ----
        static GameManager Manager => ProbeBehaviour.Manager is { } gm && !gm.WasCollected ? gm : null;
        // This generator is this player's game's copy of the server's run. Never in solo play, in the two-game mode or on the server.
        static bool Theirs(EnemyGenerator gen)
        {
            if (ServerMode.Active || SteamLobby.PlayingOnline) return false;
            var gm = Manager;
            var stage = gm?.GetStageMng();
            return stage != null && gm.GetEnemyGenerator()?.Pointer == gen.Pointer && PlayerLink.InRunCopy(stage);
        }

        // A room this game has not seen yet, or seen again: nothing of the one before applies.
        static EnemyGenerator.ConfigData Enter(EnemyGenerator gen)
        {
            var data = gen.mCurrentMapData?.ConfigData;
            if (data?.GenerateList == null || data.WaveList == null) return null;
            var here = RoomAddress.Get(Manager.GetStageMng());
            if (data.Pointer == config && here.SameRoom(mine)) return data;
            config = data.Pointer; mine = here; visit = 0;
            copies.Clear(); left.Clear(); pending.Clear(); said.Clear();
            Say($"this game makes none of its own here: room={Room} seed={mine.Seed} has {data.GenerateList.Count} records in {data.WaveList.Count} waves");
            return data;
        }

        static Listed ForThisRoom => latest != null && latest.Room.SameRoom(mine) ? latest : null;

        [HarmonyPrefix, HarmonyPatch(typeof(EnemyGenerator), nameof(EnemyGenerator.UpdateWaveCondition))]
        static bool Waves(EnemyGenerator __instance)
        {
            if (!Theirs(__instance)) return true;
            try
            {
                if (Enter(__instance) is not { } data) return false;
                var list = ForThisRoom;
                foreach (var row in data.WaveList)
                {
                    var w = row.Value;
                    if (w == null || w.bPoped) continue;
                    bool run = list != null && list.Waves.TryGetValue(row.Key, out byte flags) && (flags & 3) != 0;
                    if (run && !w.bRun) Say($"wave {row.Key} started here: room={Room} the server started it");
                    w.bRun = run;
                }
            }
            catch (Exception e) { Fault(e); }
            return false;
        }

        [HarmonyPrefix, HarmonyPatch(typeof(EnemyGenerator), nameof(EnemyGenerator.UpdateCharaGenerate))]
        static bool Enemies(EnemyGenerator __instance, bool __1)
        {
            if (!Theirs(__instance)) return true;
            try
            {
                if (Enter(__instance) is { } data) Follow(__instance, data, __1);
            }
            catch (Exception e) { Fault(e); }
            return false;
        }

        static int Pending(IntKey128 id) => pending.Where(p => p.Id == id).Sum(p => p.Damage);

        static void Follow(EnemyGenerator gen, EnemyGenerator.ConfigData data, bool entry)
        {
            var gm = Manager;
            // Without the link the list is old: nothing is made or ended from it, and what was reported may never arrive.
            if (!PlayerLink.Active || RouteLink.Cut) { pending.Clear(); return; }
            var list = ForThisRoom;
            if (list == null) return;
            if (pending.RemoveAll(p => Time.realtimeSinceStartup - p.At > 5) > 0) Plugin.L.LogWarning($"[enemies] the server did not answer a damage report within 5 s (room={Room})");
            if (list.Visit != visit) { visit = list.Visit; pending.Clear(); left.Clear(); }
            var active = new Dictionary<long, BattleCharaData>();
            foreach (var e in gm.GetActiveList()) if (e.Value != null) active[Key(e.Key)] = e.Value;
            BattleCharaData Present(EnemyGenerator.GenerateData d) =>
                d.CharaHdl is { } h && h.IsValid() && active.TryGetValue(Key(h), out var c) && c.Parameter != null ? c : null;

            // What this game's copies lost since the last look, whatever hit them.
            foreach (var kv in copies)
            {
                var copy = kv.Value;
                if (copy.Died || copy.Ended || copy.Own || !data.GenerateList.ContainsKey(kv.Key) || Present(data.GenerateList[kv.Key]) is not { } c || Key(data.GenerateList[kv.Key].CharaHdl) != copy.Hdl) continue;
                int hp = Math.Max(0, c.Parameter.GetHp());
                if (hp < copy.Known) Report(kv.Key, copy.Known - hp);
                copy.Known = hp;
                if (hp == 0 || c.IsDeath()) copy.Died = true;
            }

            float waited = Time.realtimeSinceStartup - list.At;
            foreach (var row in list.Enemies)
            {
                var id = row.Key; var e = row.Value;
                if (!data.GenerateList.ContainsKey(id)) { Once($"the server has {id} and this game has no such record; nothing is made (room={Room})"); continue; }
                var d = data.GenerateList[id];
                var wave = d.Data.WaveGroupId;
                var c = Present(d);
                copies.TryGetValue(id, out var copy);
                if (e.State == Alive)
                {
                    if (d.Data.CharaId != e.Chara) { Once($"{id} is {d.Data.CharaId} here and {e.Chara} on the server; nothing is made (room={Room})"); continue; }
                    if (c != null)
                    {
                        if (copy == null || copy.Hdl != Key(d.CharaHdl) || copy.Died || copy.Ended || copy.Own) continue;
                        // The server's HP, less what it has not taken off yet. A copy dies here only by this game's own hits.
                        int hp = Math.Max(1, e.Hp - Pending(id));
                        if (c.Parameter.GetHp() != hp) c.Parameter.SetHp(hp);
                        copy.Known = hp;
                        continue;
                    }
                    if (copy != null && d.State == EnemyGenerator.PopState.Poped && d.CharaHdl.IsValid()) continue;   // still on its way out
                    if (copy != null && copy.Died)
                    {
                        if (Pending(id) > 0) continue;   // the server has not said yet
                        Say($"made again follows: {id} died here, the server has dealt with that report and still has it alive (room={Room})");
                    }
                    else if (copy != null && d.State == EnemyGenerator.PopState.End)
                    {
                        // An escaping enemy leaves by each game's own doing until step 05. It is always made again: three
                        // times at once, and after that no sooner than 10 s after it left, so that it cannot flicker.
                        left.TryGetValue(id, out int n);
                        if (copy.LeftAt == 0)
                        {
                            copy.LeftAt = Time.realtimeSinceStartup;
                            left[id] = ++n;
                            if (n <= 3) Say($"{id} left this game by itself ({n}); the server still has it (room={Room})");
                            else if (said.Add($"left {id} {visit}")) Plugin.L.LogWarning($"[enemies] {id} left this game by itself {n} times; from now on it is made again 10 s after it left (room={Room})");
                        }
                        if (n > 3 && Time.realtimeSinceStartup - copy.LeftAt < 10) continue;
                    }
                    Make(gen, gm, d, e, entry || e.Age + waited > 1, wave);
                    continue;
                }
                string how = e.State == Killed ? "killed on the server" : e.State == Fled ? "fled on the server" : e.State == OwnEnded ? "ended by its own action on the server" : "gone on the server without dying";
                if (c != null && copy != null && copy.Hdl == Key(d.CharaHdl))
                {
                    // It runs its last skill here too, and ends by it; the server's word is waited for only so long.
                    if (e.State == OwnEnded && !copy.Ended && !copy.Died)
                    {
                        if (!copy.Own)
                        {
                            Own(copy);
                            if (!c.Character.IsSkillAction() || c.BtlSkill.mRunSkillData?.SkillData?.ID != e.Skill) EnemyPuppet.Start(c, id, e.Skill, e.Target, e.Way, null, 0);
                        }
                        if (Time.realtimeSinceStartup - copy.OwnAt < OwnLimit) continue;
                    }
                    if (!copy.Ended && !copy.Died)
                    {
                        copy.Ended = true; copy.Known = 0;
                        Say($"ended {id} chara={d.Data.CharaId} wave={wave} room={Room} because it was {how}");
                        if (e.State is Killed or OwnEnded) Kill(c); else gm.DeadChara(d.CharaHdl);
                        if (e.State == Fled) gm.GetUI()?.PlayEscapeEnemyEnd();   // the game's own banner, which its act would have shown
                    }
                }
                else if (c == null && d.State != EnemyGenerator.PopState.End)
                {
                    Say($"ended {id} chara={d.Data.CharaId} wave={wave} room={Room} without making it here because it was {how}");
                    gen.DeleteEnemy(d);
                    d.bDead = true;
                }
            }

            foreach (var row in data.GenerateList)
            {
                var d = row.Value;
                if (d == null || list.Enemies.ContainsKey(row.Key) || Present(d) == null) continue;
                Plugin.L.LogError($"[enemies] removed {row.Key} chara={d.Data.CharaId} wave={d.Data.WaveGroupId} room={Room} because the server does not have it");
                gm.DeadChara(d.CharaHdl);
                copies.Remove(row.Key);
            }
        }

        static void Make(EnemyGenerator gen, GameManager gm, EnemyGenerator.GenerateData d, Entry e, bool old, IntKey128 wave)
        {
            var id = d.GenerateId;
            // A record that ended here has given up its parameters; they are made as the room's setup makes them.
            if (d.State == EnemyGenerator.PopState.End)
            {
                d.ParamHdl = gm.CreateParameter(d.Data.CharaId, true, d.Data.bBoss ? DifficultyEnemyType.Boss : DifficultyEnemyType.Enemy);
                d.bDead = false;
                d.State = EnemyGenerator.PopState.Reserve;
                gm.RegistChara(d.Data.CharaId);
                copies.Remove(id);
            }
            gen.GenerateEnemy(id, old);
            if (d.CharaHdl is not { } h || !h.IsValid()) return;   // its character is still loading: the next frame tries again
            BattleCharaData c = null;
            foreach (var a in gm.GetActiveList()) if (a.Value != null && Key(a.Key) == Key(h)) c = a.Value;
            if (c == null || c.Parameter == null) return;
            if (old) c.Character?.SetPosition(new Vector2(e.X, e.Y));
            int hp = Math.Max(1, e.Hp - Pending(id));
            c.Parameter.SetHp(hp);
            copies[id] = new Copy { Chara = c, Hdl = Key(h), Known = hp };
            Say($"made {id} chara={d.Data.CharaId} wave={wave} room={Room} hp={hp}/{c.Parameter.GetMaxHp()} old={(old ? 1 : 0)} because the server has it alive");
        }

        // The game's own death, as for a kill made elsewhere (WorldSync.Apply), with no killer named. The death burst is
        // called at once: left to itself such an enemy stands on for seconds and can still act.
        static void Kill(BattleCharaData c)
        {
            if (c.IsDeath()) return;
            ending = true;
            try
            {
                c.Parameter.SetHp(0);
                c.OnDead(null);
                if (!c.IsDeath()) c.bDeath = true;
                c.DeadEffect();
            }
            finally { ending = false; }
        }

        // A copy running its own end (it blows itself up) reports only what others take from it, hit by hit.
        [HarmonyPrefix, HarmonyPatch(typeof(BattleCharaData), nameof(BattleCharaData.UpdateHit))]
        static void Hitting(BattleCharaData __instance, out (IntKey128 Id, int Hp) __state)
        {
            __state = (default, 0);
            if (copies.Count == 0 || __instance == null) return;
            try
            {
                foreach (var kv in copies)
                {
                    var copy = kv.Value;
                    if (!copy.Own || copy.Died || copy.Ended || copy.Chara.Pointer != __instance.Pointer || copy.Hdl != Key(__instance.Hdl)) continue;
                    var hits = __instance.mHitInfo?.Data;
                    if (hits == null) return;
                    foreach (var hit in hits)
                        if (hit != null && !hit.bHealEffect && FromPlayer(hit.AttackChara)) { __state = (kv.Key, Math.Max(0, __instance.Parameter.GetHp())); return; }
                }
            }
            catch (Exception e) { Fault(e); }
        }
        [HarmonyFinalizer, HarmonyPatch(typeof(BattleCharaData), nameof(BattleCharaData.UpdateHit))]
        static void Hitted(BattleCharaData __instance, (IntKey128 Id, int Hp) __state)
        {
            if (__state.Hp <= 0 || !copies.TryGetValue(__state.Id, out var copy) || copy.Died) return;
            try
            {
                int hp = Math.Max(0, __instance.Parameter.GetHp());
                if (hp < __state.Hp) Report(__state.Id, __state.Hp - hp);
                copy.Known = hp;
                if (hp == 0) copy.Died = true;
            }
            catch (Exception e) { Fault(e); }
        }
        static bool FromPlayer(BattleCharaData c) =>
            c != null && (c.BuildCharaType is BattleCharaData.CharaType.Player or BattleCharaData.CharaType.Ally || CompanionBag.Owns(c));

        // A copy that dies by a hit may be gone before the next look: what was left of it is reported here.
        [HarmonyPrefix, HarmonyPatch(typeof(BattleCharaData), nameof(BattleCharaData.OnDead))]
        static void Died(BattleCharaData __instance, BattleCharaData __0)
        {
            if (ending || copies.Count == 0 || __instance == null) return;
            try
            {
                var h = Key(__instance.Hdl);
                foreach (var kv in copies)
                {
                    var copy = kv.Value;
                    // A copy that left is not this one: the game may give a later enemy its handle and its object.
                    if (copy.Hdl != h || copy.Died || copy.Ended || copy.LeftAt != 0 || copy.Chara.Pointer != __instance.Pointer) continue;
                    // Running its own end, it is a player's kill only if the game names a player's character as the killer.
                    if (copy.Known > 0 && (!copy.Own || FromPlayer(__0))) Report(kv.Key, copy.Known);
                    copy.Known = 0; copy.Died = true;
                }
            }
            catch (Exception e) { Fault(e); }
        }

        static void Own(Copy copy) { copy.Own = true; copy.OwnAt = Time.realtimeSinceStartup; }
        internal static void Owning(IntKey128 id) { if (copies.TryGetValue(id, out var copy) && !copy.Own) Own(copy); }

        static void Report(IntKey128 id, int damage)
        {
            if (!PlayerLink.Active || RouteLink.Cut || visit == 0) return;
            var b = new byte[ReportSize];
            RouteLink.Sign(b, 25);
            BitConverter.GetBytes(++sent).CopyTo(b, 12);
            b[16] = (byte)RouteLink.Slot;
            Put(b, 17, id);
            BitConverter.GetBytes(damage).CopyTo(b, 33);
            BitConverter.GetBytes(visit).CopyTo(b, 37);
            mine.Write(b.AsSpan(41));
            RouteLink.Post(b, true);
            pending.Add((sent, id, damage, Time.realtimeSinceStartup));
        }

        internal static void Put(byte[] b, int at, IntKey128 k)
        {
            BitConverter.GetBytes(k.Value0).CopyTo(b, at);
            BitConverter.GetBytes(k.Value1).CopyTo(b, at + 8);
        }
        internal static IntKey128 Read(byte[] b, int at) => new IntKey128 { Value0 = BitConverter.ToUInt64(b, at), Value1 = BitConverter.ToUInt64(b, at + 8) };

        // The link is cut or left: what was heard before it says nothing any more. Nothing is made or ended until the server
        // speaks again.
        internal static void Forget() { latest = null; pending.Clear(); }

        // From RouteLink: already known to come from the server and to name this attachment.
        internal static void Receive(byte[] b, int size)
        {
            if (size < Head) return;
            uint counter = BitConverter.ToUInt32(b, 12), seen = BitConverter.ToUInt32(b, 20);
            // Counters start higher after every restart of the server, so only a late packet is older.
            if (heard != 0 && unchecked((int)(counter - heard)) <= 0) return;
            heard = counter;
            var list = new Listed { Counter = counter, Applied = BitConverter.ToUInt32(b, 16), Visit = seen, Room = RoomAddress.Read(b.AsSpan(24)), At = Time.realtimeSinceStartup };
            int waves = BitConverter.ToUInt16(b, Head - 4), enemies = BitConverter.ToUInt16(b, Head - 2), at = Head;
            for (int i = 0; i < waves; i++, at += 17)
            {
                if (at + 17 > size) return;
                list.Waves[Read(b, at)] = b[at + 16];
            }
            for (int i = 0; i < enemies; i++)
            {
                if (at + 17 > size) return;
                var id = Read(b, at);
                var e = new Entry { State = b[at + 16] };
                at += 17;
                if (e.State == Alive)
                {
                    if (at + 36 > size) return;
                    e.Chara = Read(b, at); e.Hp = BitConverter.ToInt32(b, at + 16); e.Max = BitConverter.ToInt32(b, at + 20);
                    e.X = BitConverter.ToSingle(b, at + 24); e.Y = BitConverter.ToSingle(b, at + 28); e.Age = BitConverter.ToSingle(b, at + 32);
                    at += 36;
                    if (!float.IsFinite(e.X) || !float.IsFinite(e.Y) || !float.IsFinite(e.Age)) return;
                }
                if (e.State == OwnEnded)
                {
                    if (at + 18 > size) return;
                    e.Skill = Read(b, at); e.Target = b[at + 16]; e.Way = b[at + 17];
                    at += 18;
                }
                list.Enemies[id] = e;
            }
            latest = list;
            pending.RemoveAll(p => unchecked((int)(p.Counter - list.Applied)) <= 0);
        }
    }

    internal static partial class ServerSlots
    {
        sealed class Tracked { internal bool Seen, Died, Reported; internal float Since; internal Act Own; }
        sealed class Reports { internal ulong For; internal uint Last; internal bool Here; }
        static readonly Reports[] reports = { new(), new() };
        static readonly Dictionary<IntKey128, Tracked> enemies = new();
        static IntPtr enemyConfig;
        static RoomAddress enemyRoom;
        // Both start higher after every restart of the server, as the movement counter does.
        static uint enemyVisit = unchecked((uint)(DateTimeOffset.UtcNow.ToUnixTimeMilliseconds() / 10));
        static uint enemySent = unchecked((uint)(DateTimeOffset.UtcNow.ToUnixTimeMilliseconds() / 10));
        static byte[] enemyList;   // the last one sent, to tell a change
        static float enemySentAt, nextEnemies;

        static Reports ReportsOf(Slot s, ulong attachment)
        {
            var r = reports[s.Number - 1];
            if (r.For != attachment) { r.For = attachment; r.Last = 0; }
            return r;
        }

        // The enemy a record stands for in the server's world, if it is there.
        static BattleCharaData ActorOf(GameManager gm, EnemyGenerator.GenerateData d)
        {
            if (d.CharaHdl is not { } h || !h.IsValid()) return null;
            foreach (var a in gm.GetActiveList()) if (a.Value != null && ServerEnemies.Key(a.Key) == ServerEnemies.Key(h)) return a.Value;
            return null;
        }

        // Every frame, after the movement; the world is looked at 30 times a second, at once after a damage report was taken,
        // and not at all with no player connected.
        static void EnemyState(GameManager gm, float now)
        {
            bool list = now >= nextEnemies, act = now >= nextActions;
            if (!list && !act || !slots.Any(s => s.Connected)) return;
            var data = haveRoom ? gm.GetEnemyGenerator()?.mCurrentMapData?.ConfigData : null;
            if (data?.GenerateList == null || data.WaveList == null) return;
            if (data.Pointer != enemyConfig || !room.SameRoom(enemyRoom))
            {
                enemyConfig = data.Pointer; enemyRoom = room; enemyVisit++;
                enemies.Clear(); enemyList = null;
                ClearActions();
            }
            var active = new Dictionary<long, BattleCharaData>();
            foreach (var a in gm.GetActiveList()) if (a.Value != null) active[ServerEnemies.Key(a.Key)] = a.Value;
            if (act) Actions(gm, now, data, active);
            if (!list) return;
            nextEnemies = now + 1f / 30;

            var body = new List<byte>(1024);
            var change = new List<byte>(1024);   // what counts as a change: positions and ages aside
            int waves = 0, count = 0;
            var key = new byte[16];
            void Id(IntKey128 k) { ServerEnemies.Put(key, 0, k); body.AddRange(key); change.AddRange(key); }
            void Both(byte[] v) { body.AddRange(v); change.AddRange(v); }
            foreach (var row in data.WaveList)
            {
                var w = row.Value;
                if (w == null) continue;
                Id(row.Key);
                Both(new[] { (byte)((w.bRun ? 1 : 0) | (w.bPoped ? 2 : 0) | (w.bEnd ? 4 : 0)) });
                waves++;
            }
            foreach (var row in data.GenerateList)
            {
                var d = row.Value;
                if (d == null) continue;
                enemies.TryGetValue(row.Key, out var t);
                var c = d.CharaHdl is { } h && h.IsValid() && active.TryGetValue(ServerEnemies.Key(h), out var found) && found.Parameter != null ? found : null;
                if (c != null)
                {
                    if (t == null) enemies[row.Key] = t = new Tracked { Seen = true, Since = now };
                    if (c.IsDeath() || c.Parameter.GetHp() <= 0) t.Died = true;
                }
                bool ended = d.State == EnemyGenerator.PopState.End, died = d.bDead || t is { Died: true };
                if (died && t is { Reported: false, Own: null }) t.Own = OwnEnd(row.Key, now);
                byte state = escaped.Contains(row.Key) ? ServerEnemies.Fled : t?.Own != null ? ServerEnemies.OwnEnded : died ? ServerEnemies.Killed : ended ? ServerEnemies.Gone : c != null ? ServerEnemies.Alive : t is { Seen: true } ? ServerEnemies.Gone : (byte)0;
                if (state == 0) continue;   // not made yet
                Id(row.Key);
                Both(new[] { state });
                count++;
                if (state == ServerEnemies.OwnEnded)
                {
                    ServerEnemies.Put(key, 0, t.Own.Skill); Both(key.ToArray());
                    Both(new[] { t.Own.Target, t.Own.Way });
                }
                if (state != ServerEnemies.Alive) continue;
                ServerEnemies.Put(key, 0, d.Data.CharaId); Both(key.ToArray());
                Both(BitConverter.GetBytes(c.Parameter.GetHp()));
                Both(BitConverter.GetBytes(c.Parameter.GetMaxHp()));
                var p = c.transform.position;
                body.AddRange(BitConverter.GetBytes(p.x)); body.AddRange(BitConverter.GetBytes(p.y)); body.AddRange(BitConverter.GetBytes(now - t.Since));
            }
            foreach (var r in reports) change.AddRange(BitConverter.GetBytes(r.Last));   // a report dealt with is a change too

            bool changed = enemyList == null || !enemyList.AsSpan().SequenceEqual(change.ToArray());
            bool all = now - enemySentAt >= 1 || changed && now - enemySentAt >= .1f;
            if (all) { enemySentAt = now; enemyList = change.ToArray(); }
            foreach (var s in slots)
            {
                var r = reports[s.Number - 1];
                bool here = s.Connected && s.From != 0 && InRoom(s, now);
                bool arrived = here && !r.Here;
                r.Here = here;
                if (!s.Connected || s.From == 0 || !(all || arrived)) continue;
                var b = new byte[ServerEnemies.Head + body.Count];
                b[0] = 78; b[1] = 83; b[2] = 1; b[3] = 24;
                BitConverter.GetBytes(s.Attachment).CopyTo(b, 4);
                BitConverter.GetBytes(++enemySent).CopyTo(b, 12);
                BitConverter.GetBytes(ReportsOf(s, s.Attachment).Last).CopyTo(b, 16);
                BitConverter.GetBytes(enemyVisit).CopyTo(b, 20);
                room.Write(b.AsSpan(24));
                BitConverter.GetBytes((ushort)waves).CopyTo(b, ServerEnemies.Head - 4);
                BitConverter.GetBytes((ushort)count).CopyTo(b, ServerEnemies.Head - 2);
                body.CopyTo(b, ServerEnemies.Head);
                ServerSteam.Send(s.From, b);
            }
        }

        internal static void EnemyDamage(ulong from, byte[] packet)
        {
            var s = Holder(from, packet);
            if (s == null) return;
            float now = Time.realtimeSinceStartup;
            var m = Of(s);
            var gm = Manager;
            var id = ServerEnemies.Read(packet, 17);
            void Refuse(string why)
            {
                string k = "damage " + why;
                m.Refused.TryGetValue(k, out int n);
                m.Refused[k] = n + 1;
                if (n < 5) ServerMode.Log($"Enemies: refused damage to {id} from {Name(s)}: {why}");
            }
            if (packet[16] != s.Number) { Refuse(packet[16] is 1 or 2 ? $"for P{packet[16]}'s character" : "for no player's character"); return; }
            var r = ReportsOf(s, s.Attachment);
            uint counter = BitConverter.ToUInt32(packet, 12);
            if (r.Last != 0 && unchecked((int)(counter - r.Last)) <= 0) { Refuse("late"); return; }
            r.Last = counter;   // dealt with, taken or refused: the player's game stops counting it as on its way
            if (gm == null || !haveRoom) { Refuse("not in a run room"); return; }
            if (!InRoom(s, now)) { Refuse("player not in room"); return; }
            if (BitConverter.ToUInt32(packet, 37) != enemyVisit || !RoomAddress.Read(packet.AsSpan(41)).SameRoom(room)) { Refuse("from another room"); return; }
            int damage = BitConverter.ToInt32(packet, 33);
            if (damage is < 1 or > 100000) { Refuse("no real damage"); return; }
            var list = gm.GetEnemyGenerator()?.mCurrentMapData?.ConfigData?.GenerateList;
            if (list == null || !list.ContainsKey(id)) { Refuse("unknown enemy"); return; }
            var d = list[id];
            var c = ActorOf(gm, d);
            if (c == null || c.Parameter == null || c.IsDeath() || c.Parameter.GetHp() <= 0 || enemies.TryGetValue(id, out var t) && t.Died) { Refuse("enemy not alive"); return; }
            int before = c.Parameter.GetHp(), hp = Math.Max(0, before - damage);
            c.Parameter.SetHp(hp);
            nextEnemies = 0;
            Wake(gm, c);
            if (hp > 0) return;
            if (!enemies.TryGetValue(id, out t)) enemies[id] = t = new Tracked { Seen = true, Since = now };
            t.Reported = true;
            var wave = d.Data.WaveGroupId;
            ServerMode.Log($"Enemies: {Name(s)}'s report killed {id} chara={d.Data.CharaId} wave={wave} room={room.Stage}/{room.Map}/{room.Key} damage={damage} hp={before}");
            c.OnDead(null);   // no killer is named (see above)
            if (!c.IsDeath()) c.bDeath = true;
            c.DeadEffect();   // at once, as in a player's game
            if (!enemies.TryGetValue(id, out t)) enemies[id] = t = new Tracked { Seen = true, Since = now };
            t.Died = true;
        }
    }
}
