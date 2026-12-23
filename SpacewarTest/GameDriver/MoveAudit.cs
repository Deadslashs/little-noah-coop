using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Reflection;
using Game;
using HarmonyLib;
using UnityEngine;

// v0.5.1-b step 09, QA only: movement between the two games and the server.
//   move status             a game: its own Noah, the other one as shown and what they are; the server: each slot's character
//   move track <s>          records every frame's positions for <s> seconds into moves.log beside the trace (all three processes)
//   move slow <ms> <jitter> <loss>   this game's movement packets, both ways, arrive this late, up to <jitter> ms later still
//                           (so also out of order), and <loss> percent never arrive. "move slow off" ends it
//   move forge              a game: commands for the other player's character, for none, late, from another room and without a
//                           position, beside its real ones
//   move old                a game: sends its first recorded command again, as a packet that was long under way
internal static class MoveAudit
{
    const BindingFlags Any = BindingFlags.Static | BindingFlags.Public | BindingFlags.NonPublic;
    static Type Mod(string name) => Type.GetType("NoahCoop." + name + ", NoahCoop", true);
    static object S(string type, string field) => AccessTools.Field(Mod(type), field).GetValue(null);
    static object P(string type, string name) => AccessTools.Property(Mod(type), name).GetValue(null);
    static bool Server => (bool)P("ServerMode", "Active");
    static readonly string Moves = Path.Combine(DriverLoop.Dir, "moves.log");
    static bool patched;
    static float until;
    static readonly List<string> samples = new();

    static string F(float v) => v.ToString("F3", CultureInfo.InvariantCulture);
    static string At(BattleCharaData c) => c == null || c.WasCollected || c.Character == null ? "none" : $"{F(c.transform.position.x)},{F(c.transform.position.y)},{c.Character.GetCharaWay()}";
    static BattleCharaData Own => DriverLoop.Gm is { } gm && !gm.WasCollected ? gm.GetPlayerCtrl()?.Character : null;
    static BattleCharaData Shown => (bool)S("PlayerLink", "visible") ? (BattleCharaData)S("SecondPlayer", "P2Chara") : null;
    static object Slot(int i, string field) { var s = ((Array)S("ServerSlots", "slots")).GetValue(i); return AccessTools.Field(s.GetType(), field).GetValue(s); }
    static object Motion(int i, string field) { var s = ((Array)S("ServerSlots", "motions")).GetValue(i); return AccessTools.Field(s.GetType(), field).GetValue(s); }

    static void Install()
    {
        if (patched) return;
        patched = true;
        var h = new Harmony("noah.test.move");
        if (Server) { h.Patch(AccessTools.Method(Mod("ServerSlots"), "Tick"), postfix: new HarmonyMethod(typeof(MoveAudit), nameof(Sample))); return; }
        h.Patch(AccessTools.Method(Mod("PlayerLink"), "Render"), postfix: new HarmonyMethod(typeof(MoveAudit), nameof(Sample)));
        h.Patch(AccessTools.Method(Mod("PlayerLink"), "Tick"), prefix: new HarmonyMethod(typeof(MoveAudit), nameof(Deliver)));
        h.Patch(AccessTools.Method(Mod("SecondPlayer"), "Tick"), prefix: new HarmonyMethod(typeof(MoveAudit), nameof(KeysPrefix)));
        h.Patch(AccessTools.Method(Mod("RouteLink"), "Post"), prefix: new HarmonyMethod(typeof(MoveAudit), nameof(PostPrefix)));
        h.Patch(AccessTools.Method(Mod("RouteLink"), "Moved"), prefix: new HarmonyMethod(typeof(MoveAudit), nameof(MovedPrefix)));
    }

    static int keys;   // frames in which the prototype's test keys could have moved the other Noah
    static void KeysPrefix() { if (SecondNoah) keys++; }
    static bool SecondNoah => (bool)P("SecondPlayer", "Active");

    static void Sample()
    {
        if (until == 0) return;
        if (Time.realtimeSinceStartup > until)
        {
            until = 0;
            File.WriteAllLines(Moves, samples);
            DriverLoop.Log($"move: tracked {samples.Count} frames"); samples.Clear();
            return;
        }
        long ms = DateTimeOffset.UtcNow.ToUnixTimeMilliseconds();
        samples.Add(Server ? $"{ms} {At((BattleCharaData)Slot(0, "Chara"))} {At((BattleCharaData)Slot(1, "Chara"))}" : $"{ms} {At(Own)} {At(Shown)}");
    }

    // ---- A slow, uneven and lossy link ----
    static int late, jitter, loss, dropped, delivered;
    static readonly System.Random random = new(9);
    static readonly List<(float Due, byte[] Packet, bool Out)> under = new();
    static bool passing;
    static byte[] first;
    static bool Hold(byte[] b, int size, bool outward)
    {
        if (outward && first == null && b[3] == 13) { first = new byte[size]; Array.Copy(b, first, size); }
        if (passing || late + jitter + loss == 0) return true;
        if (random.Next(100) < loss) { dropped++; return false; }
        var copy = new byte[size]; Array.Copy(b, copy, size);
        under.Add((Time.realtimeSinceStartup + (late + random.Next(jitter + 1)) / 1000f, copy, outward));
        return false;
    }
    static bool PostPrefix(byte[] __0) => Hold(__0, __0.Length, true);
    static bool MovedPrefix(byte[] __0, int __1) => Hold(__0, __1, false);
    static void Deliver()
    {
        float now = Time.realtimeSinceStartup;
        for (int i = 0; i < under.Count; i++)
        {
            var p = under[i];
            if (p.Due > now) continue;
            under.RemoveAt(i--); delivered++; passing = true;
            try { if (p.Out) Post(p.Packet); else AccessTools.Method(Mod("PlayerLink"), "Receive").Invoke(null, new object[] { p.Packet, p.Packet.Length }); }
            finally { passing = false; }
        }
    }
    static void Post(byte[] b) => AccessTools.Method(Mod("RouteLink"), "Post").Invoke(null, new object[] { b, false });

    static void Forge()
    {
        var real = (byte[])((byte[])S("PlayerLink", "outgoing")).Clone();
        AccessTools.Method(Mod("RouteLink"), "Sign").Invoke(null, new object[] { real, (byte)13 });
        uint n = BitConverter.ToUInt32(real, 12);
        byte own = real[16];
        void Send(Action<byte[]> change) { var b = (byte[])real.Clone(); BitConverter.GetBytes(n + 1).CopyTo(b, 12); BitConverter.GetBytes(BitConverter.ToSingle(b, 20) + 50f).CopyTo(b, 20); change(b); passing = true; try { Post(b); } finally { passing = false; } }
        Send(b => b[16] = (byte)(3 - own));
        Send(b => b[16] = 9);
        Send(b => BitConverter.GetBytes(n - 5).CopyTo(b, 12));
        Send(b => b[92] ^= 0x55);
        Send(b => BitConverter.GetBytes(float.NaN).CopyTo(b, 20));
        Send(b => b[4] ^= 0x55);   // names nobody's attachment
        DriverLoop.Log($"move: forged six commands as P{own}, each 50 units away");
    }

    static string Noahs()
    {
        int n = 0;
        foreach (var kv in DriverLoop.Gm.GetActiveList()) if (kv.Value != null && kv.Value.gameObject.activeInHierarchy && kv.Value.gameObject.name.StartsWith("Pfb_ChrNoa", StringComparison.Ordinal)) n++;
        return n.ToString();
    }
    static string Place() { var st = DriverLoop.Gm?.GetStageMng(); return st == null ? "none" : $"{st.GetCurrentMapId()}/{(st.GetDungeonId().IsValid() ? st.GetDungeonSeed() : 0)}"; }

    static void Status()
    {
        if (Server)
        {
            string text = "move: server";
            for (int i = 0; i < 2; i++)
            {
                var refused = new List<string>();
                foreach (var kv in (IEnumerable<KeyValuePair<string, int>>)Motion(i, "Refused")) refused.Add(kv.Key.Replace(' ', '-') + ":" + kv.Value);
                text += $" p{i + 1}={At((BattleCharaData)Slot(i, "Chara"))} accepted{i + 1}={Motion(i, "Accepted")} refused{i + 1}=[{string.Join(",", refused)}]";
            }
            DriverLoop.Log($"{text} own={At(Own)} noahs={Noahs()} place={Place()}");
            return;
        }
        int bodies = 0; if (Shown != null) foreach (var c in Shown.GetComponentsInChildren<Collider2D>(true)) if (c.enabled) bodies++;
        string clip = Shown?.Character?.AnimState?.mCurrentAnimData?.AnimData?.AnimName, mine = Own?.Character?.AnimState?.mCurrentAnimData?.AnimData?.AnimName;
        DriverLoop.Log($"move: game me=P{P("RouteLink", "Slot")} own={At(Own)} other={At(Shown)} noahs={Noahs()} place={Place()} state={DriverLoop.Gm.mState.state} free={DriverLoop.Gm.IsFreePlay()} delay={F((float)S("PlayerLink", "delay"))} colliders={bodies} clip={mine} otherclip={clip} testkeys={keys} dropped={dropped} delivered={delivered}");
    }

    internal static bool Handle(string cmd)
    {
        if (!cmd.StartsWith("move ", StringComparison.Ordinal)) return false;
        try
        {
            Install();
            var w = cmd.Split(' ');
            switch (w[1])
            {
                case "status": Status(); break;
                case "track": if (File.Exists(Moves)) File.Delete(Moves); samples.Clear(); until = Time.realtimeSinceStartup + float.Parse(w[2], CultureInfo.InvariantCulture); DriverLoop.Log("move: tracking"); break;
                case "slow":
                    if (w[2] == "off") late = jitter = loss = 0; else { late = int.Parse(w[2]); jitter = int.Parse(w[3]); loss = int.Parse(w[4]); }
                    DriverLoop.Log($"move: packets now {late} ms late, up to {jitter} ms more, {loss} percent lost"); break;
                case "forge": Forge(); break;
                case "old": if (first == null) { DriverLoop.Log("move: nothing recorded"); break; } passing = true; try { Post(first); } finally { passing = false; } DriverLoop.Log($"move: sent command {BitConverter.ToUInt32(first, 12)} again"); break;
                default: DriverLoop.Log("move: what?"); break;
            }
        }
        catch (Exception e) { passing = false; DriverLoop.Log("move: failed: " + e.GetBaseException()); }
        return true;
    }
}
