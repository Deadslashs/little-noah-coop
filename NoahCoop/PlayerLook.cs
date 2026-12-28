using System;
using System.Collections.Generic;
using System.Linq;
using Game;
using Game.Database;
using GR;
using UnityEngine;

namespace NoahCoop
{
    // v0.5.1-b step 10 (D7): what the other player looks like. PlayerLink moves the other Noah; this adds the skin, the HP,
    // the Lilliputs with their attacks, and the effects of both. Each game reads its own actors, the server passes that on to
    // the other game, and that game shows it on actors of the game's own that have no colliders, make no decisions and hit
    // nothing.
    //   game -> server   N S 1 16 + attachment + counter (4, one per kind) + player number + 0 + kind + count
    //                    + the sender's clock in ms + the room + the body
    //   server -> game   N S 1 17, the same for the other player, as with movement (PlayerLink)
    //   Look      skin's character (16) + height (4) + HP + most HP + the Lilliputs' IDs (16 each), twice a second and when it changes
    //   Party     the Lilliputs that can be seen: which + way + orientation (2) + x, y + animation + its time + height, with every movement
    //   Effect    its number + prefab + actor + marks + position + rotation + bone (16) + size
    //   Fly       the effects that move by themselves (thrown things): number + x, y + rotation each, 30 times a second
    //   End       the number of an effect that is over in its own game (sent reliably)
    //   Line      where an effect that is a line, such as a beam, begins and ends: number + x, y, z twice, 30 times a second
    internal static class PlayerLook
    {
        internal const byte Look = 1, Party = 2, Effect = 3, End = 4, Fly = 5, Line = 6, Kinds = 7;
        internal const int Head = 24 + RoomAddress.Size, LookSize = 28, PoseSize = 24, EffectSize = 58, FlySize = 28, LineSize = 28, MaxParty = 16;

        // Counters that may arrive out of order: each of the last 64 counts once, older ones never.
        internal struct Window
        {
            uint top; ulong seen; bool any;
            internal void Close() => seen = ulong.MaxValue;
            internal void Clear() { any = false; }
            internal bool Take(uint n, bool inOrder)
            {
                if (!any) { any = true; top = n; seen = 1; return true; }
                int ahead = unchecked((int)(n - top));
                if (ahead > 0) { seen = (ahead > 63 ? 0 : seen << ahead) | 1; top = n; return true; }
                if (inOrder || ahead <= -64 || (seen & (1UL << -ahead)) != 0) return false;
                seen |= 1UL << -ahead; return true;
            }
        }

        // What a packet must look like, for the server and the receiving game alike. Null: fine.
        internal static string Fault(byte[] b, int size)
        {
            int n = b[19];
            int body = b[18] switch { Look => LookSize + 16 * n, Party => PoseSize * n, Effect => EffectSize, End => 4, Fly => FlySize * n, Line => LineSize, _ => -1 };
            if (body < 0 || n > MaxParty || size != Head + body) return "malformed";
            var db = GameDataManager.GetCurrent();
            switch (b[18])
            {
                case Look:
                {
                    if (SkinOf(Key(b, Head)) == null) return "no such skin";
                    float height = F(b, Head + 16); int hp = I(b, Head + 20), max = I(b, Head + 24);
                    if (!(height > .01f && height < 100) || max <= 0 || hp < 0 || hp > max) return "no real HP or height";
                    for (int i = 0; i < n; i++) if (db?.BtlAllyData?.Find(Key(b, Head + LookSize + 16 * i)) == null) return "no such Lilliput";
                    break;
                }
                case Party:
                    for (int i = 0; i < n; i++) if (b[Head + PoseSize * i] >= MaxParty || F(b, Head + PoseSize * i + 20) is not (> .01f and < 100) || !Real(F(b, Head + PoseSize * i + 4)) || !Real(F(b, Head + PoseSize * i + 8))) return "no real position";
                    break;
                case Effect:
                    for (int i = 0; i < 7; i++) if (!Real(F(b, Head + 10 + 4 * i))) return "no real position";
                    if (F(b, Head + 54) is not (> .001f and < 100)) return "no real position";
                    break;
                case Fly:
                    for (int i = 0; i < n; i++) for (int k = 1; k < 7; k++) if (!Real(F(b, Head + FlySize * i + 4 * k))) return "no real position";
                    break;
                case Line:
                    for (int k = 1; k < 7; k++) if (!Real(F(b, Head + 4 * k))) return "no real position";
                    break;
            }
            return null;
        }
        static bool Real(float v) => float.IsFinite(v) && Math.Abs(v) <= 10000;
        static int I(byte[] b, int at) => BitConverter.ToInt32(b, at);
        static float F(byte[] b, int at) => BitConverter.ToSingle(b, at);
        internal static IntKey128 Key(byte[] b, int at) => new IntKey128 { Value0 = BitConverter.ToUInt64(b, at), Value1 = BitConverter.ToUInt64(b, at + 8) };
        static void Put(byte[] b, int at, int v) => BitConverter.GetBytes(v).CopyTo(b, at);
        static void Put(byte[] b, int at, float v) => BitConverter.GetBytes(v).CopyTo(b, at);
        static void Put(byte[] b, int at, IntKey128 k) { BitConverter.GetBytes(k.Value0).CopyTo(b, at); BitConverter.GetBytes(k.Value1).CopyTo(b, at + 8); }

        // The game's skin table names the character set (Noa3); the character is that with Chr before it.
        static Dictionary<IntKey128, string> skins;
        internal static string SkinOf(IntKey128 chara)
        {
            if (skins == null || skins.Count == 0)
            {
                var rows = GameDataManager.GetCurrent()?.BattleCharaSkinData?.Rows;
                if (rows == null) return null;
                skins = new Dictionary<IntKey128, string>();
                foreach (var r in rows) if (r != null) skins[new IntKey128("Chr" + r.CharaSetId)] = r.ID.ToString();
            }
            return skins.TryGetValue(chara, out var id) ? id : null;
        }

        // ---- This player's own look ----
        static readonly uint[] sent = new uint[Kinds];
        static byte[] lastLook;
        static float nextLook, nextRead;
        static readonly List<BattleCharaData> mine = new();   // the own Lilliputs, in order

        static byte[] Packet(byte kind, int count, int body, float now, RoomAddress here)
        {
            var b = new byte[Head + body];
            RouteLink.Sign(b, 16);
            b[16] = (byte)RouteLink.Slot; b[18] = kind; b[19] = (byte)count;
            BitConverter.GetBytes((uint)(now * 1000)).CopyTo(b, 20);
            here.Write(b.AsSpan(24));
            return b;
        }
        static void Post(byte[] b) { BitConverter.GetBytes(++sent[b[18]]).CopyTo(b, 12); RouteLink.Post(b, b[18] == End); }

        internal static void ReadOwn(GameManager gm, List<IntKey128> ids)
        {
            mine.Clear();
            var list = gm.mAllyCharaMng?.charaList;
            if (list == null || CompanionBag.Controlling) return;
            foreach (var e in list)
            {
                if (e == null || !e.GetSmnId().IsValid() || mine.Count == MaxParty) continue;
                ids?.Add(e.GetSmnId()); mine.Add(e.Chara);
            }
        }
        // Which of the own actors this is: 0 Noah, 1 and up the Lilliputs, -1 none.
        internal static int Own(CharacterBehaviour body, BattleCharaData me)
        {
            if (body == null) return -1;
            if (me.Character != null && me.Character.Pointer == body.Pointer) return 0;
            for (int i = 0; i < mine.Count; i++) if (mine[i]?.Character != null && mine[i].Character.Pointer == body.Pointer) return i + 1;
            return -1;
        }

        internal static bool Makes(string effect) => mine.Exists(c => CompanionBag.Makes(effect, c));
        internal static float Nearest(Vector3 at, BattleCharaData me)
        {
            float d = (at - me.transform.position).sqrMagnitude;
            foreach (var c in mine) if (c != null && !c.WasCollected && c.gameObject.activeInHierarchy) d = Mathf.Min(d, (at - c.transform.position).sqrMagnitude);
            return d;
        }

        // With every movement command.
        internal static void Send(GameManager gm, BattleCharaData me, RoomAddress here, float now)
        {
            var ids = new List<IntKey128>();
            ReadOwn(gm, ids);
            if (now >= nextRead && me.Parameter != null)
            {
                nextRead = now + .1f;
                var b = Packet(Look, ids.Count, LookSize + 16 * ids.Count, now, here);
                int max = Math.Max(1, me.Parameter.GetMaxHp());
                Put(b, Head, me.Parameter.CharaId); Put(b, Head + 16, Mathf.Abs(me.transform.lossyScale.y));
                Put(b, Head + 20, Mathf.Clamp(me.Parameter.GetHp(), 0, max)); Put(b, Head + 24, max);
                for (int i = 0; i < ids.Count; i++) Put(b, Head + LookSize + 16 * i, ids[i]);
                var look = b.AsSpan(Head).ToArray();
                if (lastLook == null || now >= nextLook || !look.AsSpan().SequenceEqual(lastLook)) { lastLook = look; nextLook = now + .5f; Post(b); }
            }
            if (mine.Count == 0) return;
            var shown = Enumerable.Range(0, mine.Count).Where(i => mine[i]?.Character != null && !mine[i].WasCollected && mine[i].gameObject.activeInHierarchy).ToList();
            var p = Packet(Party, shown.Count, PoseSize * shown.Count, now, here);
            for (int k = 0; k < shown.Count; k++)
            {
                var c = mine[shown[k]]; int at = Head + PoseSize * k;
                var state = c.Character.AnimState?.mCurrentAnimData; string clip = state?.AnimData?.AnimName;
                p[at] = (byte)shown[k]; p[at + 1] = (byte)c.Character.GetCharaWay();
                BitConverter.GetBytes(PlayerLink.Orientation(c)).CopyTo(p, at + 2);
                Put(p, at + 4, c.transform.position.x); Put(p, at + 8, c.transform.position.y);
                Put(p, at + 12, string.IsNullOrEmpty(clip) ? 0 : Animator.StringToHash(clip)); Put(p, at + 16, state?.ElapsedTime ?? 0f);
                Put(p, at + 20, Mathf.Clamp(Mathf.Abs(c.transform.lossyScale.y), .02f, 99));
            }
            Post(p);
        }

        internal static void SendEffect(uint number, int prefab, int actor, bool attached, bool inverted, Vector3 at, Quaternion q, IntKey128 bone, float size, float now)
        {
            var b = Packet(Effect, 0, EffectSize, now, PlayerLink.Here); int h = Head;
            Put(b, h, (int)number); Put(b, h + 4, prefab); b[h + 8] = (byte)actor; b[h + 9] = (byte)((attached ? 1 : 0) | (inverted ? 2 : 0));
            Put(b, h + 10, at.x); Put(b, h + 14, at.y); Put(b, h + 18, at.z);
            Put(b, h + 22, q.x); Put(b, h + 26, q.y); Put(b, h + 30, q.z); Put(b, h + 34, q.w); Put(b, h + 38, bone); Put(b, h + 54, Mathf.Clamp(size, .01f, 99));
            Post(b);
        }
        internal static void SendFly(List<(uint Number, Vector3 At, Quaternion Turn)> all, float now)
        {
            for (int from = 0; from < all.Count; from += MaxParty)
            {
                int n = Math.Min(MaxParty, all.Count - from);
                var b = Packet(Fly, n, FlySize * n, now, PlayerLink.Here);
                for (int i = 0; i < n; i++)
                {
                    var (number, at, q) = all[from + i]; int h = Head + FlySize * i;
                    Put(b, h, (int)number); Put(b, h + 4, at.x); Put(b, h + 8, at.y); Put(b, h + 12, q.x); Put(b, h + 16, q.y); Put(b, h + 20, q.z); Put(b, h + 24, q.w);
                }
                Post(b);
            }
        }
        internal static void SendLine(uint number, Vector3 from, Vector3 to, float now)
        {
            var b = Packet(Line, 0, LineSize, now, PlayerLink.Here); Put(b, Head, (int)number);
            for (int k = 0; k < 3; k++) { Put(b, Head + 4 + 4 * k, from[k]); Put(b, Head + 16 + 4 * k, to[k]); }
            Post(b);
        }
        internal static void SendEnd(uint number, float now) { var b = Packet(End, 0, 4, now, PlayerLink.Here); Put(b, Head, (int)number); Post(b); }

        // ---- The other player's look ----
        sealed class Frame { internal float Sent; internal byte[] Data; }
        static readonly Window[] taken = new Window[Kinds];
        static readonly List<Frame> party = new(), events = new();   // oldest first; events are effects and their ends
        static readonly Dictionary<int, List<(float Sent, Vector2 At, Quaternion Turn)>> flights = new();   // by the effect's number
        static readonly HashSet<int> ended = new();
        static bool known;
        static IntKey128 chara, loading;
        static float height, loadUntil;
        internal static int Hp { get; private set; }
        internal static int MaxHp { get; private set; }
        internal static readonly List<IntKey128> Roster = new();

        internal static void ClearEffects() { party.Clear(); events.Clear(); flights.Clear(); RemoteEffects.EndAll(); }
        internal static void Forget()
        {
            known = false; Hp = MaxHp = 0; Roster.Clear(); ended.Clear(); loading = default;
            for (int i = 0; i < Kinds; i++) taken[i].Clear();
            ClearEffects();
        }
        internal static void Reset() { Forget(); lastLook = null; loose = default; }

        // From PlayerLink, which has checked that it is for this connection and from the player it shows.
        internal static void Receive(byte[] b, int size)
        {
            if (size < Head || Fault(b, size) != null || !taken[b[18]].Take(BitConverter.ToUInt32(b, 12), b[18] is Look or Party)) return;
            if (b[18] == Look)
            {
                var id = Key(b, Head);
                var ids = Enumerable.Range(0, b[19]).Select(i => Key(b, Head + LookSize + 16 * i)).ToList();
                if (!known || id != chara || !ids.SequenceEqual(Roster))
                    Plugin.L.LogInfo($"[players] P{b[16]} wears {SkinOf(id)} ({id}) and has {(ids.Count == 0 ? "no Lilliputs" : string.Join(" ", ids))}");
                known = true; chara = id; height = F(b, Head + 16); Hp = I(b, Head + 20); MaxHp = I(b, Head + 24);
                Roster.Clear(); Roster.AddRange(ids);
                return;
            }
            if (b[18] == Fly)
            {
                float when = BitConverter.ToUInt32(b, 20) / 1000f;
                for (int i = 0; i < b[19]; i++)
                {
                    int h = Head + FlySize * i, number = I(b, h);
                    if (!flights.TryGetValue(number, out var way)) { if (flights.Count > 128) flights.Clear(); flights[number] = way = new(); }
                    int k = way.Count; while (k > 0 && way[k - 1].Sent > when) k--;
                    way.Insert(k, (when, new Vector2(F(b, h + 4), F(b, h + 8)), new Quaternion(F(b, h + 12), F(b, h + 16), F(b, h + 20), F(b, h + 24))));
                }
                return;
            }
            var data = new byte[size]; Array.Copy(b, data, size);
            var list = b[18] == Party ? party : events;
            var one = new Frame { Sent = BitConverter.ToUInt32(b, 20) / 1000f, Data = data };
            int place = list.Count; while (place > 0 && list[place - 1].Sent > one.Sent) place--;
            list.Insert(place, one);
            if (list.Count > 128) list.RemoveAt(0);
        }

        static IntKey128 loose;   // the character the shown Noah was made from
        // The skin the other Noah must be made from, once its model is there. Null: not yet.
        internal static IntKey128? Chara(float now)
        {
            if (!known) return null;
            if ((SecondPlayer.Active || SecondPlayer.Hidden) && loose != chara) { RemoteEffects.EndAll(); SecondPlayer.Despawn("the other player wears another skin"); }
            var cm = SecondPlayer.Cm;
            if (cm == null) return null;
            if (!cm.mReslist.ContainsKey(chara))
            {
                if (loading != chara) { loading = chara; loadUntil = now + 20; Plugin.L.LogInfo($"[players] loading {chara} for the other player"); }
                cm.LoadChara(chara, false);
                return null;
            }
            if (cm.IsLoading(chara))
            {
                if (loading != chara) { loading = chara; loadUntil = now + 20; }
                if (now < loadUntil) return null;
                loadUntil = now + 20; Plugin.L.LogWarning($"[players] {chara} is still loading after 20 s");
                return null;
            }
            return loose = chara;
        }

        // Every frame while the other Noah is shown: its size, its HP in the game's own gauge, its Lilliputs.
        static float nextGauge;
        internal static void Update(BattleCharaData other, float now)
        {
            if (!known) return;
            SecondPlayer.MatchHeight(other, height);
            if (other.Parameter is { } p)
            {
                // The gauge shows a share of the most HP; this copy's own most HP need not be the player's.
                int hp = Hp == 0 ? 0 : Math.Max(1, Mathf.RoundToInt((float)Hp / MaxHp * p.GetMaxHp()));
                if (p.GetHp() != hp) p.SetHp(hp);
                if (now >= nextGauge) { nextGauge = now + .25f; Gauge(other); }
            }
            CompanionBag.Pose(Roster);
        }

        // The game's gauge for enemies, which it has in a dungeon only. In town nobody loses HP and the game shows none.
        static void Gauge(BattleCharaData other)
        {
            var list = EnemyHpGaugeManager.GetInstance()?.m_GaugeList;
            if (list == null) return;
            bool any = false;
            foreach (var g in list) { if (g == null) continue; any = true; if (g.IsUsed() && g.CharaData?.Pointer == other.Pointer) { g.HpGauge?.Show(true); return; } }
            if (any) EnemyHpGaugeManager.GetInstance().ShowHpGauge(other);
        }

        internal static void HideGauge(BattleCharaData other)
        {
            if (other == null) return;
            try
            {
                var list = EnemyHpGaugeManager.GetInstance()?.m_GaugeList;
                if (list == null) return;
                foreach (var g in list)
                    if (g != null && g.IsUsed() && g.CharaData?.Pointer == other.Pointer) g.DisableHpGauge();
            }
            catch (Exception e) { Plugin.L.LogWarning("[players] HideGauge failed: " + e.Message); }
        }

        // After the other Noah has been placed: its Lilliputs where they were at that moment, then the effects that began by then.
        internal static void Render(BattleCharaData other, float t)
        {
            while (party.Count > 2 && party[1].Sent <= t) party.RemoveAt(0);
            var a = party.Count > 0 ? party[0] : null; var b = party.Count > 1 ? party[1] : a;
            if (b != null && t >= b.Sent) a = b;
            for (int i = 0; i < Roster.Count; i++)
            {
                var c = CompanionBag.Actor(i, Roster[i]);
                if (c?.Character == null) continue;
                int p = Find(a, i);
                if (c.gameObject.activeSelf != p >= 0) c.gameObject.SetActive(p >= 0);
                if (p < 0) continue;
                SecondPlayer.MatchHeight(c, F(a.Data, p + 20));
                var at = new Vector2(F(a.Data, p + 4), F(a.Data, p + 8));
                int q = a == b ? -1 : Find(b, i);
                if (q >= 0 && t > a.Sent && new Vector2(F(b.Data, q + 4), F(b.Data, q + 8)) is var to && (to - at).sqrMagnitude < 4) at = Vector2.Lerp(at, to, (t - a.Sent) / (b.Sent - a.Sent));
                PlayerLink.Show(c, at, a.Data[p + 1], BitConverter.ToUInt16(a.Data, p + 2), I(a.Data, p + 12), F(a.Data, p + 16));
            }
            for (int i = 0; i < events.Count; i++)
            {
                var e = events[i];
                if (e.Sent > t) continue;
                events.RemoveAt(i--);
                int number = I(e.Data, Head);
                if (e.Data[18] == End) { if (ended.Count >= 512) ended.Clear(); ended.Add(number); RemoteEffects.EndOne(number); continue; }
                if (ended.Contains(number)) continue;   // overtaken by its own end on a slow link
                if (e.Data[18] == Line) { RemoteEffects.Stretch(number, new Vector3(F(e.Data, Head + 4), F(e.Data, Head + 8), F(e.Data, Head + 12)), new Vector3(F(e.Data, Head + 16), F(e.Data, Head + 20), F(e.Data, Head + 24))); continue; }
                if (t - e.Sent > 1) continue;   // long over
                int who = e.Data[Head + 8];
                var actor = who == 0 || who > Roster.Count ? other : CompanionBag.Actor(who - 1, Roster[who - 1]) ?? other;
                RemoteEffects.Show(number, I(e.Data, Head + 4), actor, (e.Data[Head + 9] & 1) != 0, (e.Data[Head + 9] & 2) != 0,
                    new Vector3(F(e.Data, Head + 10), F(e.Data, Head + 14), F(e.Data, Head + 18)),
                    new Quaternion(F(e.Data, Head + 22), F(e.Data, Head + 26), F(e.Data, Head + 30), F(e.Data, Head + 34)), Key(e.Data, Head + 38), F(e.Data, Head + 54));
            }
            List<int> over = null;
            foreach (var (number, way) in flights)
            {
                while (way.Count > 1 && way[1].Sent <= t) way.RemoveAt(0);
                if (t - way[^1].Sent > 2) { (over ??= new()).Add(number); continue; }
                if (way[0].Sent > t) continue;
                float part = way.Count > 1 ? (t - way[0].Sent) / (way[1].Sent - way[0].Sent) : 0;
                RemoteEffects.Place(number, way.Count > 1 ? Vector2.Lerp(way[0].At, way[1].At, part) : way[0].At, way[0].Turn);
            }
            if (over != null) foreach (int number in over) flights.Remove(number);
        }
        static int Find(Frame f, int which)
        {
            if (f != null) for (int k = 0; k < f.Data[19]; k++) if (f.Data[Head + PoseSize * k] == which) return Head + PoseSize * k;
            return -1;
        }
    }
}
