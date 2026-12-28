using System;
using System.Collections.Generic;
using System.Linq;
using Game;
using UnityEngine;

namespace NoahCoop
{
    // v0.5.1-b step 09 (D5, D7), the server: each player moves the character of their own slot and no other (PlayerLink has
    // the packets). Who is speaking is decided by the connection that holds the slot, never by the number in the command:
    // a command that names the other player's character is refused. So are commands older than the last one, from another
    // room than the server's, or without a real position. Accepted ones place the character and go on to the other player.
    // The characters have no colliders: hits, doors and enemy waves come with step 11 and v0.5.2-b.
    internal static partial class ServerSlots
    {
        sealed class Motion
        {
            internal uint Last;
            internal ulong For;   // the attachment that Last counts for
            internal byte Life;
            internal float At, MovedAt;
            internal Vector2 Pos;
            internal ActionWay Way;
            internal int Accepted;
            internal bool Told = true;
            internal readonly SortedDictionary<string, int> Refused = new();
            internal readonly PlayerLook.Window[] Looks = new PlayerLook.Window[PlayerLook.Kinds];   // step 10
            internal string Look;
            internal int Hp, MaxHp, Relayed, EncountersAccepted;
            internal readonly HashSet<uint> Encounters = new();   // step 11: this room's reports that came from a player standing at the switch
        }
        static readonly Motion[] motions = { new(), new() };
        static Motion Of(Slot s) => motions[s.Number - 1];
        // Starts higher after every restart of the server (100 a second, more than is ever sent), so a game that goes on with
        // the same attachment never takes the new server's commands for old ones.
        static uint relayed = unchecked((uint)(DateTimeOffset.UtcNow.ToUnixTimeMilliseconds() / 10));
        static RoomAddress room;
        static bool haveRoom;
        static float nextWorld;

        // A game that leaves and comes back keeps its attachment and its counter, so what it sent before it left stays late.
        static void Connected(Slot s)
        {
            var m = Of(s); bool again = m.For == s.Attachment; m.Look = null; m.Relayed = 0;
            for (int i = 0; i < m.Looks.Length; i++) if (again) m.Looks[i].Close(); else m.Looks[i].Clear();
            Restart(s, m);
        }
        static void Restart(Slot s, Motion m) { if (m.For != s.Attachment) { m.For = s.Attachment; m.Last = 0; m.Encounters.Clear(); } m.At = 0; m.Life++; m.Accepted = 0; m.Told = true; m.Refused.Clear(); }

        static string Refusal(Slot s, byte[] p, Vector2 at)
        {
            if (p[16] != s.Number) return p[16] is 1 or 2 ? $"for P{p[16]}'s character" : "for no player's character";
            if (Of(s).Last != 0 && unchecked((int)(BitConverter.ToUInt32(p, 12) - Of(s).Last)) <= 0) return "late";
            if (!float.IsFinite(at.x) || !float.IsFinite(at.y) || Math.Abs(at.x) > 10000 || Math.Abs(at.y) > 10000) return "no real position";
            return haveRoom && RoomAddress.Read(p.AsSpan(44)).SameRoom(room) ? null : "from another room";
        }

        internal static void Command(ulong from, byte[] packet)
        {
            var s = Holder(from, packet);
            if (s == null)
            {
                string off = NotTakingPart(from, packet, out int who);
                if (who is 1 or 2) RefuseOutOfPlay(who, "move", "Players", "a movement command", off, 1);
                return;
            }
            float now = Time.realtimeSinceStartup;
            var at = new Vector2(BitConverter.ToSingle(packet, 20), BitConverter.ToSingle(packet, 24));
            var m = Of(s); string why = Refusal(s, packet, at);
            if (why != null)
            {
                m.Refused.TryGetValue(why, out int n); m.Refused[why] = n + 1;
                if (n == 0) ServerMode.Log($"Players: refused a movement command from {Name(s)}: {why}");
                return;
            }
            if (m.Accepted++ == 0) ServerMode.Log($"Players: {Name(s)} moves its own character");
            var way = (ActionWay)(sbyte)packet[28];   // above the low byte: pictures for the other player's game only
            if ((at - m.Pos).sqrMagnitude > .0004f || way != m.Way) { m.MovedAt = now; m.Told = false; }
            m.Last = BitConverter.ToUInt32(packet, 12); m.At = now; m.Pos = at; m.Way = way;
            foreach (var o in slots)
            {
                if (o == s || !o.Connected || o.From == 0) continue;
                var copy = new byte[PlayerLink.Size];
                Array.Copy(packet, copy, copy.Length);
                copy[3] = 14; BitConverter.GetBytes(o.Attachment).CopyTo(copy, 4); BitConverter.GetBytes(++relayed).CopyTo(copy, 12); copy[17] = m.Life;
                ServerSteam.Send(o.From, copy, false);
            }
        }

        // What a player looks like (step 10, PlayerLook): checked and passed on to the other player's game. The server's own
        // characters keep the server's look: nobody sees them.
        internal static void Look(ulong from, byte[] packet, int size)
        {
            var s = Holder(from, packet);
            if (s == null)
            {
                string off = NotTakingPart(from, packet, out int who);
                if (who is 1 or 2) RefuseOutOfPlay(who, "look", "Players", "a look update", off, 1);
                return;
            }
            var m = Of(s);
            string why = packet[16] != s.Number ? packet[16] is 1 or 2 ? $"for P{packet[16]}'s character" : "for no player's character" : PlayerLook.Fault(packet, size);
            why ??= !haveRoom || !RoomAddress.Read(packet.AsSpan(24)).SameRoom(room) ? "from another room" : null;
            why ??= m.Looks[packet[18]].Take(BitConverter.ToUInt32(packet, 12), packet[18] is PlayerLook.Look or PlayerLook.Party) ? null : "late";
            if (why != null)
            {
                why = "look " + why;
                m.Refused.TryGetValue(why, out int n); m.Refused[why] = n + 1;
                if (n == 0) ServerMode.Log($"Players: refused what {Name(s)} looks like: {why.Substring(5)}");
                return;
            }
            if (packet[18] == PlayerLook.Look)
            {
                m.Hp = BitConverter.ToInt32(packet, PlayerLook.Head + 20); m.MaxHp = BitConverter.ToInt32(packet, PlayerLook.Head + 24);
                var ids = Enumerable.Range(0, packet[19]).Select(i => PlayerLook.Key(packet, PlayerLook.Head + PlayerLook.LookSize + 16 * i).ToString());
                string look = $"{PlayerLook.SkinOf(PlayerLook.Key(packet, PlayerLook.Head))} with {(packet[19] == 0 ? "no Lilliputs" : string.Join(" ", ids))}";
                if (look != m.Look) { m.Look = look; ServerMode.Log($"Players: {Name(s)} wears {look}, HP {m.Hp}/{m.MaxHp}"); }
            }
            foreach (var o in slots)
            {
                if (o == s || !o.Connected || o.From == 0) continue;
                var copy = new byte[size];
                Array.Copy(packet, copy, size);
                copy[3] = 17; BitConverter.GetBytes(o.Attachment).CopyTo(copy, 4); BitConverter.GetBytes(++relayed).CopyTo(copy, 12); copy[17] = m.Life;
                ServerSteam.Send(o.From, copy, packet[18] == PlayerLook.End);
                m.Relayed++;
            }
        }

        // Every frame: the room, each character where its player has it, and what the log says about it.
        static void Movement(GameManager gm, float now)
        {
            var before = room; bool had = haveRoom;
            haveRoom = gm != null && gm.IsGameStarted() && !gm.IsLoading() && gm.GetStageMng() != null;
            if (haveRoom) { var r = RoomAddress.Get(gm.GetStageMng()); if (r.Map.IsValid()) room = r; else haveRoom = false; }   // between two rooms there is none
            bool changed = haveRoom && (!had || !room.SameRoom(before));
            if (changed) { foreach (var m in motions) { m.At = 0; m.Encounters.Clear(); } ClearCharacters("the room changed"); ServerEncounters.ClearRoom(); }
            foreach (var s in slots)
            {
                var m = Of(s);
                if (!s.Connected || m.At == 0) continue;
                if (s.Chara != null && !s.Chara.WasCollected && s.Chara.Character != null)
                {
                    s.Chara.Character.SetPosition(m.Pos);
                    if (m.Way is ActionWay.Left or ActionWay.Right) s.Chara.Character.SetWay(m.Way);
                }
                if (m.Told || now - m.MovedAt < 1) continue;
                m.Told = true;
                ServerMode.Log(FormattableString.Invariant($"Players: {Name(s)} stands at {m.Pos.x:F2},{m.Pos.y:F2} facing {m.Way}; commands accepted {m.Accepted}, refused {RefusedText(m)}"));
            }
            if (!haveRoom || (now < nextWorld && !changed)) return;
            nextWorld = now + 1;
            var stand = ServerNoah.Pin ?? gm.GetPlayerCtrl()?.Character?.transform.position ?? Vector3.zero;
            foreach (var s in slots)
            {
                if (!s.Connected || s.From == 0) continue;
                var b = new byte[PlayerLink.WorldSize];
                b[0] = 78; b[1] = 83; b[2] = 1; b[3] = 15; BitConverter.GetBytes(s.Attachment).CopyTo(b, 4);
                BitConverter.GetBytes(stand.x).CopyTo(b, 12); BitConverter.GetBytes(stand.y).CopyTo(b, 16);
                room.Write(b.AsSpan(20));
                ServerSteam.Send(s.From, b);
            }
        }
        static string RefusedText(Motion m) => m.Refused.Count == 0 ? "0" : string.Join(", ", m.Refused.Select(r => $"{r.Value} {r.Key}"));
        // In a run a character stands for a player who is really there: heard from in this room.
        static bool InRoom(Slot s, float now) => Of(s).At > 0 && now - Of(s).At < 2;
    }
}
