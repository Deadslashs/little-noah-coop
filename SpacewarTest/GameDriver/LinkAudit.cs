using System;
using System.Collections.Generic;
using System.Linq;
using System.Reflection;
using System.Runtime.InteropServices;
using Game;
using HarmonyLib;
using UnityEngine;

// v0.5.1-b step 12, QA only: the link between one game and the server.
//   link cut <s>|on     a game: from now on (for <s> seconds) nothing it sends leaves and nothing arrives, as when its internet
//                       connection fails. What it would have sent is kept: Steam delivers such packets late
//   link deaf <s>       a game: only what it sends is lost; it still hears the server
//   link mute on        a game: only its pulses are lost, both ways; requests and answers still pass
//   link ask           a game: its last request to come in reaches the server now, whatever is cut (it was under way)
//   link stall <ms>    a game or the server: its main thread stands still, as while it loads
//   link flash         a game in a run: the pause is asked for and given up again before its menu stands open
//   link join           a game: the link works again
//   link late           a game: what was kept during the last cut arrives now, movement and commands alike
//   link ticket         a game: Steam is told that its ticket is over, as Steam's client does when a game's process is gone
//   link command        a game: a start command goes to the server though the game itself would not send one
//   link status         a game: how it sees the link and whether it stands still; the server: every slot, the leader and the
//                       number of players that keep the session from being empty
internal static class LinkAudit
{
    const BindingFlags Any = BindingFlags.Static | BindingFlags.Public | BindingFlags.NonPublic;
    static Type Mod(string name) => Type.GetType("NoahCoop." + name + ", NoahCoop", true);
    static object S(string type, string field) => AccessTools.Field(Mod(type), field).GetValue(null);
    static object P(string type, string name) => AccessTools.Property(Mod(type), name).GetValue(null);
    static bool Server => (bool)P("ServerMode", "Active");
    static bool patched, passing;
    static volatile bool noOut, noIn, mute;
    static byte[] asked;
    static long until;
    static readonly List<(byte[] Packet, bool Reliable)> kept = new();
    static readonly List<byte[]> held = new();   // reliable packets that came in during a cut: Steam hands them over later
    static byte[] buffer;

    static void Install()
    {
        if (patched) return;
        patched = true;
        buffer = (byte[])S("RouteLink", "buffer");
        var h = new Harmony("noah.test.link");
        h.Patch(AccessTools.Method(Mod("LinkPulse"), "Open"), prefix: new HarmonyMethod(typeof(LinkAudit), nameof(OpenPrefix)));
        h.Patch(AccessTools.Method(Mod("LinkPulse"), "Send"), prefix: new HarmonyMethod(typeof(LinkAudit), nameof(PulseOut)));
        h.Patch(AccessTools.Method(Mod("RouteLink"), "Transmit"), prefix: new HarmonyMethod(typeof(LinkAudit), nameof(TransmitPrefix)));
        h.Patch(AccessTools.Method(Mod("RouteLink"), "Receive"), postfix: new HarmonyMethod(typeof(LinkAudit), nameof(ReceivePostfix)) { priority = Priority.Last });
    }
    static void Expire() { if (until != 0 && Environment.TickCount64 >= until) { until = 0; noOut = noIn = false; } }
    // Pulses in both directions ask Open; a deaf server's game still hears, so only its own pulses are stopped then.
    static bool OpenPrefix(ref bool __result) { Expire(); if (!noIn && !mute) return true; __result = false; return false; }
    static bool PulseOut() { Expire(); return !noOut && !mute; }
    static bool TransmitPrefix(byte[] __0, int __1, bool __2, ref bool __result)
    {
        Expire();
        if (__1 > 3 && __0[3] == 7) { asked = new byte[__1]; Array.Copy(__0, asked, __1); }
        if (passing || !noOut) return true;
        if (kept.Count < 2000) { var b = new byte[__1]; Array.Copy(__0, b, __1); kept.Add((b, __2)); }
        __result = true; return false;
    }
    static ulong target;
    static void ReceivePostfix(ref bool __result, ref uint __0, ref ulong __1)
    {
        Expire();
        if (__result && noIn)
        {
            if (__0 > 3 && !(buffer[3] is 14 or 15 or 17)) { var b = new byte[__0]; Array.Copy(buffer, b, (int)__0); held.Add(b); target = __1; }
            __0 = 0; return;
        }
        if (__result || noIn || held.Count == 0) return;
        var first = held[0]; held.RemoveAt(0);
        Array.Copy(first, buffer, first.Length); __0 = (uint)first.Length; __1 = target; __result = true;
    }

    [DllImport("steam_api64")] static extern void SteamAPI_ISteamUser_CancelAuthTicket(IntPtr user, uint handle);

    static void Late()
    {
        int moves = 0, others = 0;
        passing = true;
        try { foreach (var (b, reliable) in kept) { if (b.Length > 3 && b[3] == 13) moves++; else others++; AccessTools.Method(Mod("RouteLink"), "Transmit").Invoke(null, new object[] { b, b.Length, reliable }); } }
        finally { passing = false; }
        DriverLoop.Log($"link: late packets delivered: movement={moves} others={others}"); kept.Clear();
    }

    static void Status()
    {
        if (Server)
        {
            var text = "link: server";
            foreach (var s in (Array)S("ServerSlots", "slots"))
            {
                object G(string n) => AccessTools.Field(s.GetType(), n).GetValue(s);
                int i = (int)G("Number");
                text += $" part{i}={AccessTools.Method(Mod("ServerSlots"), "TakesPart").Invoke(null, new object[] { i })} waiting{i}={G("Waiting")} lost{i}={(float)G("LostAt") > 0} kept{i}={(ulong)G("Player") != 0} attached{i}={(ulong)G("Attachment") != 0}";
            }
            DriverLoop.Log($"{text} leader={S("ServerSlots", "leader")} connected={S("ServerMode", "playersConnected")} empty={(float)S("ServerMode", "emptySince") != 0} frozen={S("ServerMode", "frozen")} state={DriverLoop.Gm?.mState.state} dt={TimeManager.GetCurrent().UpdateTimeData.GetDeltaTime(TimeCategory.Player):F4} runs={string.Join("+", Enum.GetValues(typeof(TimeCategory)).Cast<TimeCategory>().Where(c => c.ToString() is not ("Max" or "Num") && TimeManager.GetCurrent().UpdateTimeData.GetDeltaTime(c) > 0))} ready={P("ServerMode", "Ready")} left={((float)S("ServerMode", "emptyTimeout") == 0 ? "unlimited" : (float)S("ServerMode", "emptySince") == 0 ? "none" : ((float)S("ServerMode", "emptyTimeout") - (Time.realtimeSinceStartup - (float)S("ServerMode", "emptySince"))).ToString("F0", System.Globalization.CultureInfo.InvariantCulture))}");
            return;
        }
        SystemMenu menu = null;
        foreach (var m in Resources.FindObjectsOfTypeAll<SystemMenu>()) if (m != null && m.gameObject.scene.IsValid() && m.state == BaseMenu.State.Opened) menu = m;
        var me = DriverLoop.Gm?.GetPlayerCtrl()?.Character; var at = me == null ? Vector3.zero : me.transform.position;
        DriverLoop.Log(FormattableString.Invariant($"link: game cut={P("RouteLink", "Cut")} world={P("RouteLink", "Admission")} slot={P("RouteLink", "Slot")} holding={P("LinkHold", "Holding")} paused={menu != null} own={at.x:F3},{at.y:F3} state={DriverLoop.Gm?.mState.state} free={DriverLoop.Gm?.IsFreePlay()} dt={TimeManager.GetCurrent().UpdateTimeData.GetDeltaTime(TimeCategory.Player):F4} scale={Time.timeScale:F2} focus={Application.isFocused}"));
    }

    internal static bool Handle(string cmd)
    {
        if (!cmd.StartsWith("link ", StringComparison.Ordinal)) return false;
        try
        {
            var w = cmd.Split(' ');
            if (w[1] == "status") { Status(); return true; }
            if (w[1] == "stall") { DriverLoop.Log("link: stalls " + w[2] + " ms"); System.Threading.Thread.Sleep(int.Parse(w[2])); return true; }
            if (Server && w[1] == "age")
            {
                // The empty session is made this many seconds older, so the real limit is reached without waiting for it (step 15).
                var since = AccessTools.Field(Mod("ServerMode"), "emptySince"); float was = (float)since.GetValue(null);
                if (was != 0) since.SetValue(null, was - float.Parse(w[2], System.Globalization.CultureInfo.InvariantCulture));
                DriverLoop.Log($"link: the empty session is {(was == 0 ? "not there" : w[2] + " s older")}"); return true;
            }
            if (Server && w[1] == "limit") { AccessTools.Field(Mod("ServerMode"), "emptyTimeout").SetValue(null, float.Parse(w[2], System.Globalization.CultureInfo.InvariantCulture)); DriverLoop.Log("link: the limit is " + w[2] + " s"); return true; }
            if (Server && w[1] == "menu")
            {
                // The game's own system menu, opened as for a player and by nobody the server knows of (step 15).
                foreach (var m in Resources.FindObjectsOfTypeAll<SystemMenu>()) if (m != null && m.gameObject.scene.IsValid()) { GameUtility.ReserveMenu(m.MenuId, default, false); break; }
                DriverLoop.Log("link: opened a menu the server does not know"); return true;
            }
            if (Server) { DriverLoop.Log("link: only a game's own link can be cut"); return true; }
            Install();
            switch (w[1])
            {
                case "cut": case "deaf":
                    kept.Clear(); until = w[2] == "on" ? 0 : Environment.TickCount64 + 1000 * int.Parse(w[2]);
                    noIn = w[1] == "cut"; noOut = true; DriverLoop.Log($"link: {cmd.Substring(5)}"); break;
                case "join": until = 0; noOut = noIn = mute = false; DriverLoop.Log("link: works again"); break;
                case "flash":
                    AccessTools.Method(Mod("LinkHold"), "Begin").Invoke(null, new object[] { "Connection to the co-op server lost. Trying again..." });
                    AccessTools.Method(Mod("LinkHold"), "Tick").Invoke(null, null);
                    AccessTools.Method(Mod("LinkHold"), "End").Invoke(null, new object[] { "a test" }); DriverLoop.Log("link: paused and released at once"); break;
                case "mute": mute = true; DriverLoop.Log("link: pulses are lost"); break;
                case "ask":
                    passing = true;
                    try { AccessTools.Method(Mod("RouteLink"), "Transmit").Invoke(null, new object[] { asked, asked.Length, true }); } finally { passing = false; }
                    DriverLoop.Log("link: an old request to come in arrives"); break;
                case "late": Late(); break;
                case "command":
                    var word = (byte[])AccessTools.Method(Mod("RouteLink"), "Command").Invoke(null, new object[] { (byte)11, 77, 1, 24 });
                    AccessTools.Method(Mod("RouteLink"), "Transmit").Invoke(null, new object[] { word, 24, true }); DriverLoop.Log("link: start command sent past the game's own rules"); break;
                case "ticket":
                    var user = (IntPtr)Mod("SteamNative").GetMethod("SteamAPI_SteamUser_v020", Any).Invoke(null, null);
                    SteamAPI_ISteamUser_CancelAuthTicket(user, (uint)S("RouteLink", "ticketHandle")); DriverLoop.Log("link: ticket cancelled"); break;
                default: DriverLoop.Log("link: what?"); break;
            }
        }
        catch (Exception e) { DriverLoop.Log("link: failed: " + e.GetBaseException().Message); }
        return true;
    }
}
