using System;
using System.Net;
using System.Net.Sockets;
using System.Reflection;
using System.Runtime.InteropServices;
using HarmonyLib;

// v0.5.1-b step 04, QA only: looks at and disturbs the lobby's route to the co-op server.
//   route status            what this game's lobby code holds and what the lobby itself says
//   route name <text>       P1's game: writes this server ID ("none", malformed or old) into its lobby and keeps it there
//   route free              P1's game: the mod looks after the lobby again (only its pause ends; nothing it remembers is reset)
//   route break <what>      P1's game: damages the lobby once and leaves the mod to notice: id, old, server or mark
//   route refuse on|off     P1's game: the mod's writes to the lobby fail, as when Steam refuses them
//   route logoff            the server, only in the launcher tests' own disposable copy: logs it off Steam once (S32)
//   route leave             leaves the lobby and stops looking for a server, as F5 does
//   route forget            the same without telling Steam: the test games share one account, so a real leave ends P1's membership too
//   route drop              P1's game: its lobby is gone, as after an outage of Steam; the mod is told nothing (step 13)
//   route failjoin          P2's game: Steam fails to answer its next request to enter a lobby (step 13)
//   route forge             sends this game's own made-up commands and prototype host packets to the server
//   route say <k=v;k=v>     what this game tells the server about itself from now on (protocol, game, code, mod, accepts,
//                           tutorial; a key without "=" is left out). Nothing after "say" ends it. sandbox=A or B makes it a
//                           stand-in player; sandbox=P is P1's account again, but kept apart from P1's own game
//   route again             attaches to the same server anew, as a reconnecting game does
//   route ticket bad|none   replaces this game's Steam ticket once
//   route start             this game sends the start command, whoever it is (step 07)
//   route start hold        the same, but what this game sends stays behind until "route start release", as on a slow connection
//   route ready on|off      P2's game: the ready button (step 14)
//   route hold on|off       this game leaves the server's world and does not ask to come in again until "off" (step 06)
//   route extra B|A <s>     this game also speaks for one more stand-in player over its own attachment and ticket for <s> seconds
//   slots status            the server, launcher tests' copy only: its two player slots, their characters and its own Noah
//   slots watch             the server, same copy: from now on logs every change of the world's phase together with who holds slot 2
//   slots drop              the server, same copy: P2's connection leaves on the first frame after the next run start
//   slots blind             the server, same copy: the slots see no dungeon ID for the first 5 s of the next run
//   slots claim             the server, same copy: for 60 s a player of the last run who is away counts as waiting to come back in
//   access friend A yes|no  the server, launcher tests' copy only: whether stand-in A or B is P1's Steam friend
//   access sessions         the server, same copy: how many connections Steam has confirmed, stand-ins apart, and of how many accounts
//   access check            the server, same copy: one real friend and one stranger against the real friends list, and
//                           the comparison of mod versions
internal static class RouteAudit
{
    const BindingFlags Any = BindingFlags.Static | BindingFlags.Public | BindingFlags.NonPublic;
    static Type Mod(string name) => Type.GetType("NoahCoop." + name + ", NoahCoop", true);
    static object F(string name) => AccessTools.Field(Mod("SteamLobby"), name).GetValue(null);
    static object P(string type, string name) => AccessTools.Property(Mod(type), name).GetValue(null);
    static object Api(string name, params object[] args) => Mod("SteamLobbyApi").GetMethod(name, Any).Invoke(null, args);
    static void Set(string name, object value) => AccessTools.Field(Mod("SteamLobby"), name).SetValue(null, value);

    // Two test games on one PC share one Steam account, and Steam gives a packet to whichever game reads first. Each
    // game passes the packets that name the other's attachment on to it (NOAH_ROUTE_PORT: P1's port, P2's is the next).
    static UdpClient relay;
    static IPEndPoint other;
    static byte[] buffer, hello;
    internal static void Install(Harmony h)
    {
        if (!int.TryParse(Environment.GetEnvironmentVariable("NOAH_ROUTE_PORT"), out int port)) return;
        bool host = Environment.GetEnvironmentVariable("NOAH_DUAL") == "Host";
        relay = new UdpClient(new IPEndPoint(IPAddress.Loopback, host ? port : port + 1));
        other = new IPEndPoint(IPAddress.Loopback, host ? port + 1 : port);
        buffer = (byte[])AccessTools.Field(Mod("RouteLink"), "buffer").GetValue(null);
        hello = (byte[])AccessTools.Field(Mod("RouteLink"), "hello").GetValue(null);
        say = Environment.GetEnvironmentVariable("NOAH_ROUTE_SAY") ?? "";
        h.Patch(AccessTools.Method(Mod("RouteLink"), "Request"), postfix: new HarmonyMethod(typeof(RouteAudit), nameof(Said)));
        h.Patch(AccessTools.Method(Mod("RouteLink"), "Receive"), postfix: new HarmonyMethod(typeof(RouteAudit), nameof(Sort)));
        h.Patch(AccessTools.Method(Mod("RouteLink"), "Tick"), prefix: new HarmonyMethod(typeof(RouteAudit), nameof(LinkPrefix)), postfix: new HarmonyMethod(typeof(RouteAudit), nameof(ExtraTick)));
        DriverLoop.Log("route: packets are sorted between two games on one Steam account");
    }
    static string say = "";
    static void Said(ref string __result)
    {
        if (__result == null || say.Length == 0) return;
        var lines = new System.Collections.Generic.List<string>(__result.Split('\n'));
        foreach (var part in say.Split(';'))
        {
            string key = part.Split('=')[0] + "=";
            lines.RemoveAll(l => l.StartsWith(key, StringComparison.Ordinal));
            if (part.Contains('=')) lines.Add(part);
        }
        __result = string.Join("\n", lines);
    }

    static bool held;
    static void LinkPrefix() { if (held) AccessTools.Field(Mod("RouteLink"), "WantIn").SetValue(null, false); }
    // Every slot number an answer addressed to this game ever carried: replies must reach the game they are for.
    static readonly System.Collections.Generic.SortedSet<int> slotsSeen = new System.Collections.Generic.SortedSet<int>();

    // One more player from this same game: its own attachment name and its own real ticket, in the mod's own packets.
    [DllImport("steam_api64")] static extern uint SteamAPI_ISteamUser_GetAuthSessionTicket(IntPtr user, [Out] byte[] ticket, int max, out uint size);
    static byte[] extra, extraTicket;
    static string extraName, extraAccess, extraWorld;
    static float extraUntil, extraNext;
    static void Extra(string name, int seconds)
    {
        extra = new byte[8]; new Random().NextBytes(extra); extraName = name; extraAccess = extraWorld = null; extraNext = 0;
        extraUntil = UnityEngine.Time.realtimeSinceStartup + seconds;
        var bytes = new byte[1024];
        var user = (IntPtr)Mod("SteamNative").GetMethod("SteamAPI_SteamUser_v020", Any).Invoke(null, null);
        SteamAPI_ISteamUser_GetAuthSessionTicket(user, bytes, bytes.Length, out uint size);
        extraTicket = new byte[size]; Array.Copy(bytes, extraTicket, (int)size);
        DriverLoop.Log($"route: this game now also speaks for stand-in {name}");
    }
    static void ExtraTick()
    {
        float now = UnityEngine.Time.realtimeSinceStartup;
        if (extra == null || now < extraNext) return;
        if (now > extraUntil) { DriverLoop.Log($"route-extra: {extraName} ended"); extra = null; return; }
        extraNext = now + 1;
        var server = (ulong)P("RouteLink", "Target"); var net = (IntPtr)F("net");
        var text = (string)AccessTools.Method(Mod("RouteLink"), "Request").Invoke(null, null);
        if (server == 0 || text == null) return;
        var lines = System.Linq.Enumerable.Where(text.Split('\n'), l => !l.StartsWith("sandbox=", StringComparison.Ordinal));
        var said = System.Text.Encoding.UTF8.GetBytes(string.Join("\n", lines) + "\nsandbox=" + extraName);
        var ask = new byte[14 + extraTicket.Length + said.Length];
        ask[0] = 78; ask[1] = 83; ask[2] = 1; ask[3] = 5; extra.CopyTo(ask, 4);
        BitConverter.GetBytes((ushort)extraTicket.Length).CopyTo(ask, 12); extraTicket.CopyTo(ask, 14); said.CopyTo(ask, 14 + extraTicket.Length);
        var enter = new byte[20]; Array.Copy(ask, enter, 12); enter[3] = 7;
        // It asks to come in whatever it was told about access: the server must decide by itself.
        foreach (var b in new[] { ask, enter }) Api("SteamAPI_ISteamNetworking_SendP2PPacket", net, server, b, (uint)b.Length, 2, 90);
    }
    static bool ExtraReceived(byte[] b, int at)
    {
        if (extra == null || !extra.AsSpan().SequenceEqual(b.AsSpan(at + 4, 8))) return false;
        string code = Enum.ToObject(Mod("JoinCode"), b[at + 12]).ToString();
        if (b[at + 3] == 6 && code != extraAccess) { extraAccess = code; DriverLoop.Log($"route-extra: {extraName} access={code}"); }
        if (b[at + 3] == 8 && code != extraWorld) { extraWorld = code; DriverLoop.Log($"route-extra: {extraName} world={code} slot={b[at + 13]}"); }
        return true;
    }

    // Stand-in players on the server: the two test games share one Steam account, so a request that says sandbox=A is
    // judged as player A. Steam still confirms the real account's ticket.
    // Steam holds one session per account, so the server would let each game replace the other. That stays off between
    // two different stand-ins, and only there.
    static bool accessPatched;
    static string standIn;
    static readonly System.Collections.Generic.Dictionary<ulong, string> standIns = new System.Collections.Generic.Dictionary<ulong, string>();   // by attachment
    static bool UnconfirmPrefix(ulong __0, ulong __1)
    {
        standIns.TryGetValue(__0, out var a); standIns.TryGetValue(__1, out var b);
        if (a == b) return true;
        DriverLoop.Log($"access: two test games on one account kept apart ({a ?? "P1"} and {b ?? "P1"})");
        return false;
    }
    internal static void InstallServer()
    {
        if (!ServerCopy) return;
        try { PatchAccess(); FailureAudit.EnableInLauncherCopy(); DriverLoop.Log("access: stand-in players ready"); }
        catch (Exception e) { DriverLoop.Log("access: failed: " + e.GetBaseException().Message); }
    }
    static void PatchAccess()
    {
        if (accessPatched) return;
        var access = Mod("ServerAccess"); var h = new Harmony("noah.test.access");
        h.Patch(AccessTools.Method(access, "Handle"), prefix: new HarmonyMethod(typeof(RouteAudit), nameof(RequestPrefix)));
        h.Patch(AccessTools.Method(access, "Permission"), prefix: new HarmonyMethod(typeof(RouteAudit), nameof(PermissionPrefix)));
        h.Patch(AccessTools.Method(access, "IsFriend"), postfix: new HarmonyMethod(typeof(RouteAudit), nameof(FriendPostfix)));
        h.Patch(AccessTools.Method(access, "Unconfirm"), prefix: new HarmonyMethod(typeof(RouteAudit), nameof(UnconfirmPrefix)));
        h.Patch(AccessTools.Method(access, "Decide"), prefix: new HarmonyMethod(typeof(RouteAudit), nameof(DecidePrefix)));
        h.Patch(AccessTools.Method(access, "Account"), postfix: new HarmonyMethod(typeof(RouteAudit), nameof(AccountPostfix)));
        h.Patch(AccessTools.Method(Mod("ServerSlots"), "Held"), postfix: new HarmonyMethod(typeof(RouteAudit), nameof(HeldPostfix)));
        h.Patch(AccessTools.Method(Mod("ServerMode"), "ReserveOwnDungeon"), postfix: new HarmonyMethod(typeof(RouteAudit), nameof(RunReserved)));
        h.Patch(AccessTools.Method(Mod("ServerSlots"), "InDungeon"), postfix: new HarmonyMethod(typeof(RouteAudit), nameof(InDungeonPostfix)));
        h.Patch(AccessTools.Method(Mod("ServerSlots"), "Tick"), prefix: new HarmonyMethod(typeof(RouteAudit), nameof(SlotsBefore)), postfix: new HarmonyMethod(typeof(RouteAudit), nameof(SlotsAfter)));
        accessPatched = true;
    }
    static readonly System.Collections.Generic.HashSet<ulong> friends = new System.Collections.Generic.HashSet<ulong>();
    static ulong Id(string name) => 76561201960265729UL + (ulong)(name[0] - 'A');
    static void RequestPrefix(byte[] __1, int __2)
    {
        var text = System.Text.Encoding.UTF8.GetString(__1, 0, __2);
        int i = text.IndexOf("sandbox=", StringComparison.Ordinal);
        standIn = i < 0 ? null : text.Substring(i + 8, 1);
        if (__2 >= 14) standIns[BitConverter.ToUInt64(__1, 4)] = standIn;
    }
    static void DecidePrefix(ulong __1) => standIns.TryGetValue(__1, out standIn);
    static void AccountPostfix(ulong __0, ref ulong __result) { if (standIns.TryGetValue(__0, out var s) && s != null && s != "P") __result = Id(s); }
    static void PermissionPrefix(ref ulong __0) { if (standIn != null && standIn != "P") __0 = Id(standIn); }
    static void FriendPostfix(ulong __0, ref bool __result) { if (__0 == Id("A") || __0 == Id("B")) __result = friends.Contains(__0); }

    [DllImport("steam_api64")] static extern int SteamAPI_ISteamFriends_GetFriendCount(IntPtr f, int flags);
    [DllImport("steam_api64")] static extern ulong SteamAPI_ISteamFriends_GetFriendByIndex(IntPtr f, int index, int flags);
    static bool InServerCopy() => ServerCopy && (bool)P("ServerMode", "Active");
    static bool ServerCopy =>
        System.IO.Path.TrimEndingDirectorySeparator(BepInEx.Paths.GameRootPath).EndsWith(System.IO.Path.DirectorySeparatorChar + System.IO.Path.Combine("SpacewarTest", "Dual", "LauncherServer"), StringComparison.OrdinalIgnoreCase);
    static void Access(string what)
    {
        if (!InServerCopy()) { DriverLoop.Log("access: refused outside the launcher tests' server copy"); return; }
        var access = Mod("ServerAccess");
        if (what == "sessions")
        {
            var all = (System.Collections.IDictionary)AccessTools.Field(access, "visitors").GetValue(null);
            var held = (System.Collections.IDictionary)AccessTools.Field(access, "sessions").GetValue(null);
            int confirmed = 0, sandbox = 0;
            foreach (System.Collections.DictionaryEntry v in all)
                if ((bool)AccessTools.Field(v.Value.GetType(), "Verified").GetValue(v.Value)) { if (standIns.TryGetValue((ulong)v.Key, out var s) && s != null) sandbox++; else confirmed++; }
            DriverLoop.Log($"access: sessions connections={all.Count} stand-ins={sandbox} confirmed={confirmed} accounts={held.Count}");
            return;
        }
        if (what == "check")
        {
            var steam = (IntPtr)Api("SteamAPI_SteamFriends_v017");
            int n = SteamAPI_ISteamFriends_GetFriendCount(steam, 4);
            bool Ask(ulong id) => (bool)AccessTools.Method(access, "IsFriend").Invoke(null, new object[] { id });
            DriverLoop.Log($"access: real friends list readable={n > 0} a friend={(n > 0 ? Ask(SteamAPI_ISteamFriends_GetFriendByIndex(steam, 0, 4)).ToString() : "?")} a stranger={Ask(Id("Z"))}");
            string Compare(string mine, string mineAccepts, string theirs, string theirsAccepts)
            {
                System.Collections.Generic.Dictionary<string, string> D(string mod, string accepts) => new() { ["protocol"] = "1", ["game"] = "1", ["code"] = "x", ["mod"] = mod, ["accepts"] = accepts };
                return AccessTools.Method(Mod("JoinTerms"), "Compare").Invoke(null, new object[] { D(mine, mineAccepts), D(theirs, theirsAccepts) }).ToString();
            }
            DriverLoop.Log($"access: mods same={Compare("2", "", "2", "")} unlisted={Compare("2", "", "1", "")} host-lists-guest={Compare("2", "0,1", "1", "")} guest-lists-host={Compare("1", "", "2", "0,1")}");
            DriverLoop.Log($"access: unnamed mods guest={Compare("2", "", "", "")} host={Compare("", "", "2", "")} both={Compare("", "", "", "")} blank-entries={Compare("2", " ,,", "", ",")} listed-anyway={Compare("2", "1", "", "2")}");
            return;
        }
        PatchAccess();
        var words = what.Split(' ');
        if (words[2] == "yes") friends.Add(Id(words[1])); else friends.Remove(Id(words[1]));
        DriverLoop.Log($"access: stand-in {words[1]} is P1's friend: {friends.Contains(Id(words[1]))}");
    }

    // The moments between a run's start command and the dungeon: what the world looks like, and P2 leaving just then.
    static bool watching, dropArmed, reserved;
    static string phase;
    static bool blindArmed;
    static float blindUntil, claimUntil;
    static void HeldPostfix(ref bool __result) { if (UnityEngine.Time.realtimeSinceStartup < claimUntil) __result = true; }
    static void RunReserved()
    {
        reserved = true;
        var st = DriverLoop.Gm?.GetStageMng();
        DriverLoop.Log($"slot-watch: the start command returned with dungeon={(st != null && st.GetDungeonId().IsValid() ? st.GetDungeonId().ToString() : "none")} in frame {UnityEngine.Time.frameCount}");
        if (blindArmed) { blindArmed = false; blindUntil = UnityEngine.Time.realtimeSinceStartup + 5; }
    }
    // The slots see no dungeon ID, and so a world that looks like town, for the first 5 s of a run.
    static void InDungeonPostfix(ref bool __result) { if (UnityEngine.Time.realtimeSinceStartup < blindUntil) __result = false; }
    static object SlotTwo(string field) { var s = ((Array)AccessTools.Field(Mod("ServerSlots"), "slots").GetValue(null)).GetValue(1); return AccessTools.Field(s.GetType(), field).GetValue(s); }
    static string Phase()
    {
        var gm = DriverLoop.Gm; var st = gm?.GetStageMng(); ulong p = (ulong)SlotTwo("Player");
        string where = st == null ? "stage=none" : $"dungeon={(st.GetDungeonId().IsValid() ? st.GetDungeonId().ToString() : "none")} reserved={gm.GetStateTarget().IsReserve()} loading={gm.IsLoading()} started={gm.IsGameStarted()}";
        return $"{where} slot2={(p == 0 ? "nobody" : p == Id("A") ? "A" : p == Id("B") ? "B" : "other")} in2={SlotTwo("Connected")}";
    }
    static void SlotsBefore()
    {
        if (!reserved) return;
        reserved = false;
        if (!dropArmed) return;
        dropArmed = false;
        ulong attachment = (ulong)SlotTwo("Attachment");
        var visitor = ((System.Collections.IDictionary)AccessTools.Field(Mod("ServerAccess"), "visitors").GetValue(null))[attachment];
        var packet = new byte[20]; packet[0] = 78; packet[1] = 83; packet[2] = 1; packet[3] = 9; BitConverter.GetBytes(attachment).CopyTo(packet, 4);
        string before = Phase();
        var done = AccessTools.Method(Mod("ServerSlots"), "Leave").Invoke(null, new object[] { AccessTools.Field(visitor.GetType(), "Player").GetValue(visitor), packet });
        DriverLoop.Log($"slot-watch: P2 left ({done}) at {before}");
    }
    static void SlotsAfter()
    {
        if (!watching) return;
        string now = Phase();
        if (now != phase) { phase = now; DriverLoop.Log($"slot-watch: frame {UnityEngine.Time.frameCount} {now}"); }
    }

    static void Slots()    {
        if (!InServerCopy()) { DriverLoop.Log("slots: refused outside the launcher tests' server copy"); return; }
        var own = DriverLoop.Gm?.GetPlayerCtrl()?.Character;
        var text = new System.Text.StringBuilder("slots: status");
        var seen = new System.Collections.Generic.HashSet<IntPtr>();
        int separate = 0, colliders = 0;
        foreach (var s in (Array)AccessTools.Field(Mod("ServerSlots"), "slots").GetValue(null))
        {
            object G(string n) => AccessTools.Field(s.GetType(), n).GetValue(s);
            ulong player = (ulong)G("Player"); var c = (Game.BattleCharaData)G("Chara");
            string who = player == 0 ? "nobody" : player == Id("A") ? "A" : player == Id("B") ? "B" : player == (ulong)AccessTools.Method(Mod("ServerAccess"), "Host").Invoke(null, null) ? "P1" : "other";
            bool lives = c != null && !c.WasCollected && c.gameObject.activeInHierarchy;
            if (lives && seen.Add(c.Pointer) && c.Pointer != own?.Pointer) separate++;
            if (lives) foreach (var col in c.GetComponentsInChildren<UnityEngine.Collider2D>(true)) if (col.enabled) colliders++;
            text.Append($" slot{G("Number")}={who} in{G("Number")}={G("Connected")} character{G("Number")}={(lives ? c.Pointer.ToInt64().ToString("X") : "none")}");
        }
        int noahs = 0; var active = DriverLoop.Gm?.GetActiveList();
        if (active != null) foreach (var kv in active) if (kv.Value != null && kv.Value.gameObject.name.StartsWith("Pfb_ChrNoa", StringComparison.Ordinal)) noahs++;
        text.Append($" separate={separate} noahs={noahs} server={(own == null ? "none" : own.Pointer.ToInt64().ToString("X"))} colliders={colliders} connected={AccessTools.Field(Mod("ServerMode"), "playersConnected").GetValue(null)} ready={P("ServerMode", "Ready")} where={P("ServerMode", "Where")}");
        DriverLoop.Log(text.ToString());
    }

    static void Sort(ref bool __result, ref uint __0, ref ulong __1)
    {
        if (__result)
        {
            if (__0 >= 16 && hello.AsSpan(4, 8).SequenceEqual(buffer.AsSpan(4, 8))) { Mine(); return; }
            if (__0 < 16) return;   // the shortest packet that names an attachment (N S 1 19)
            if (ExtraReceived(buffer, 0)) { __0 = 0; return; }
            var b = new byte[8 + __0];
            BitConverter.GetBytes(__1).CopyTo(b, 0); Array.Copy(buffer, 0, b, 8, (int)__0);
            try { relay.Send(b, b.Length, other); } catch (SocketException) { }
            __0 = 0;   // the mod skips an empty packet
            return;
        }
        try
        {
            if (relay.Available == 0) return;
            IPEndPoint from = null; var b = relay.Receive(ref from);
            if (b.Length < 24 || b.Length - 8 > buffer.Length || ExtraReceived(b, 8) || !hello.AsSpan(4, 8).SequenceEqual(b.AsSpan(12, 8))) return;
            __1 = BitConverter.ToUInt64(b, 0); __0 = (uint)(b.Length - 8); Array.Copy(b, 8, buffer, 0, b.Length - 8); __result = true; Mine();
        }
        catch (SocketException) { }   // the other game is not open
    }

    static void Mine() { if (buffer[3] == 8 && buffer[13] > 0) slotsSeen.Add(buffer[13]); }

    internal static bool Handle(string cmd)
    {
        if (cmd is "slots watch" or "slots drop" or "slots blind")
        {
            if (!InServerCopy()) { DriverLoop.Log("slots: refused outside the launcher tests' server copy"); return true; }
            PatchAccess(); watching = true;
            if (cmd == "slots drop") dropArmed = true;
            if (cmd == "slots blind") blindArmed = true;
            DriverLoop.Log($"slot-watch: watching; at the next run start P2 leaves: {dropArmed}, the dungeon ID stays hidden from the slots: {blindArmed}");
            return true;
        }
        if (cmd == "slots claim")
        {
            if (!InServerCopy()) { DriverLoop.Log("slots: refused outside the launcher tests' server copy"); return true; }
            PatchAccess(); claimUntil = UnityEngine.Time.realtimeSinceStartup + 60;
            DriverLoop.Log("slot-claim: a player who is away counts as waiting for 60 s");
            return true;
        }
        if (cmd == "slots status")
        {
            try { Slots(); } catch (Exception e) { DriverLoop.Log("slots: failed: " + e.GetBaseException().Message); }
            return true;
        }
        if (cmd.StartsWith("access ", StringComparison.Ordinal))
        {
            try { Access(cmd.Substring(7).Trim()); }
            catch (Exception e) { DriverLoop.Log("access: failed: " + e.GetBaseException().Message); }
            return true;
        }
        if (!cmd.StartsWith("route ", StringComparison.Ordinal)) return false;
        try { Do(cmd.Substring(6).Trim()); }
        catch (Exception e) { DriverLoop.Log("route: failed: " + e.GetBaseException().Message); }
        return true;
    }

    [DllImport("steam_api64")] static extern IntPtr SteamAPI_SteamGameServer_v013();
    [DllImport("steam_api64")] static extern void SteamAPI_ISteamGameServer_LogOff(IntPtr s);
    static void LogOff()
    {
        if (!InServerCopy()) { DriverLoop.Log("route: logoff refused outside the launcher tests' server copy"); return; }
        SteamAPI_ISteamGameServer_LogOff(SteamAPI_SteamGameServer_v013());
        DriverLoop.Log("route: asked Steam to log the server off");
    }

    static bool failJoin, failPatched;
    static void ResultPostfix(bool __result, ref ulong __0, ref uint __1)
    {
        if (!__result || !failJoin) return;
        failJoin = false; __0 = 0; __1 = 0; DriverLoop.Log("route-result: failed");
    }
    static ulong dropped;
    static bool MembersPrefix(ref int __result) { if ((ulong)F("lobby") != dropped) return true; __result = 0; return false; }
    static void Do(string what)
    {
        if (what == "again") { AccessTools.Method(Mod("RouteLink"), "Drop").Invoke(null, null); DriverLoop.Log("route: attaching anew"); return; }
        if (what == "logoff") { LogOff(); return; }
        if (what is "start" or "start hold" or "start release")
        {
            if (!holdPatched)
            {
                new Harmony("noah.test.late").Patch(AccessTools.Method(Mod("RouteLink"), "SendCommands"), prefix: new HarmonyMethod(typeof(RouteAudit), nameof(SendCommandsPrefix)));
                holdPatched = true;
            }
            holdCommands = what == "start hold";
            if (what != "start release") AccessTools.Method(Mod("RouteLink"), "StartRun").Invoke(null, null);
            // The build reviewed on 22 December named the runs instead (the control for this test).
            var names = AccessTools.Field(Mod("RouteLink"), "startWait") ?? AccessTools.Field(Mod("RouteLink"), "startRun");
            DriverLoop.Log($"route: start command {(what == "start" ? "sent" : holdCommands ? "given and held back" : "delivered now")}; it names {names.GetValue(null)}");
            return;
        }
        if (what is "ready on" or "ready off") { AccessTools.Method(Mod("RouteLink"), "SetReady").Invoke(null, new object[] { what == "ready on" }); DriverLoop.Log("route: pressed " + what); return; }
        if (what is "hold on" or "hold off")
        {
            held = what == "hold on";
            if (held) AccessTools.Method(Mod("RouteLink"), "Leave").Invoke(null, null);
            DriverLoop.Log($"route: this game stays out of the server's world: {held}");
            return;
        }
        if (what.StartsWith("extra ", StringComparison.Ordinal)) { var w = what.Split(' '); Extra(w[1], int.Parse(w[2])); return; }
        if (what == "forget") Set("lobby", 0UL);
        if (what is "leave" or "forget") AccessTools.Method(Mod("RouteLink"), "Leave").Invoke(null, null);
        if (what is "leave" or "forget") { AccessTools.Method(Mod("SteamLobby"), "EndRoute").Invoke(null, new object[] { "Left lobby." }); DriverLoop.Log("route: left"); return; }
        if (what == "say" || what.StartsWith("say ", StringComparison.Ordinal)) { say = what.Substring(3).Trim(); DriverLoop.Log("route: this game now says [" + say + "]"); return; }
        if (what.StartsWith("ticket ", StringComparison.Ordinal))
        {
            var bytes = what.EndsWith("none", StringComparison.Ordinal) ? new byte[0] : new byte[200];
            new Random(5).NextBytes(bytes);
            AccessTools.Field(Mod("RouteLink"), "ticket").SetValue(null, bytes);
            AccessTools.Field(Mod("RouteLink"), "nextAsk").SetValue(null, 0f);
            AccessTools.Field(Mod("RouteLink"), "nextTicket").SetValue(null, UnityEngine.Time.realtimeSinceStartup + 4);
            DriverLoop.Log($"route: this game's ticket is now {bytes.Length} made-up bytes");
            return;
        }
        var lobby = (ulong)F("lobby"); var mm = (IntPtr)F("mm");
        if (what.StartsWith("name ", StringComparison.Ordinal))
        {
            string text = what.Substring(5).Trim();
            if (lobby == 0) { DriverLoop.Log("route: no lobby to change"); return; }
            Set("nextLook", float.MaxValue);   // the mod no longer corrects the lobby
            ulong.TryParse(text, out var id);
            Api("SteamAPI_ISteamMatchmaking_SetLobbyData", mm, lobby, "noah_server", text);
            Api("SteamAPI_ISteamMatchmaking_SetLobbyGameServer", mm, lobby, 0u, (ushort)0, id);
            DriverLoop.Log("route: the lobby now names " + text);
            return;
        }
        if (what == "free") { Set("nextLook", 0f); DriverLoop.Log("route: the mod looks after the lobby again"); return; }
        if (what == "failjoin")
        {
            if (!failPatched) { failPatched = true; new Harmony("noah.test.join").Patch(AccessTools.Method(Mod("SteamLobby"), "RouteResult"), postfix: new HarmonyMethod(typeof(RouteAudit), nameof(ResultPostfix))); }
            failJoin = true; DriverLoop.Log("route: the next request to enter a lobby fails"); return;
        }
        if (what == "drop")
        {
            // Both test games are one account, so Steam goes on counting a member: the mod is told that nobody is in this lobby.
            if (dropped == 0) new Harmony("noah.test.drop").Patch(AccessTools.Method(Mod("SteamLobby"), "Members"), prefix: new HarmonyMethod(typeof(RouteAudit), nameof(MembersPrefix)));
            dropped = lobby; Api("SteamAPI_ISteamMatchmaking_LeaveLobby", mm, lobby); DriverLoop.Log("route: Steam dropped lobby " + lobby); return;
        }
        if (what == "forge") { Forge(); return; }
        if (what.StartsWith("break ", StringComparison.Ordinal))
        {
            if (lobby == 0) { DriverLoop.Log("route: no lobby to change"); return; }
            void Data(string key, string value) => Api("SteamAPI_ISteamMatchmaking_SetLobbyData", mm, lobby, key, value);
            void Server(ulong id) => Api("SteamAPI_ISteamMatchmaking_SetLobbyGameServer", mm, lobby, 0u, (ushort)0, id);
            ulong old = (ulong)F("named") ^ 4242;
            switch (what.Substring(6).Trim())
            {
                case "id": Data("noah_server", "none"); break;
                case "old": Data("noah_server", old.ToString()); Server(old); break;
                case "server": Server(old); break;
                case "mark": Data("noah_route", ""); break;
                default: DriverLoop.Log("route: break what?"); return;
            }
            DriverLoop.Log($"route: damaged the lobby; it now says {Says(lobby)}");
            return;
        }
        if (what is "refuse on" or "refuse off")
        {
            if (!refusePatched)
            {
                new Harmony("noah.test.publish").Patch(AccessTools.Method(Mod("SteamLobby"), "Publish"), prefix: new HarmonyMethod(typeof(RouteAudit), nameof(PublishPrefix)));
                refusePatched = true;
            }
            refuse = what == "refuse on";
            DriverLoop.Log($"route: lobby writes refused={refuse}");
            return;
        }
        int members = lobby != 0 ? (int)Api("SteamAPI_ISteamMatchmaking_GetNumLobbyMembers", mm, lobby) : 0;
        int limit = lobby != 0 ? (int)Api("SteamAPI_ISteamMatchmaking_GetLobbyMemberLimit", mm, lobby) : 0;
        DriverLoop.Log($"route: status lobby={lobby} members={members}/{limit} serverLobby={F("serverLobby")} joining={F("joinTarget")} attached={F("attached")} named={F("named")} says={(lobby != 0 ? Says(lobby) : "nothing")} " +
                       $"target={P("RouteLink", "Target")} where={P("RouteLink", "Where")} hosting={P("SteamLobby", "Hosting")} playingOnline={P("SteamLobby", "PlayingOnline")} peer={F("peer")} access={P("RouteLink", "Access")} world={P("RouteLink", "Admission")} slot={P("RouteLink", "Slot")} party=[{P("RouteLink", "Party")}] ready={P("RouteLink", "GuestReady")} inRun={P("RouteLink", "InRun")} runs={AccessTools.Field(Mod("RouteLink"), "run").GetValue(null)} play={Play()} slotsSeen=[{string.Join(",", slotsSeen)}] tutorial={AccessTools.Method(Mod("JoinTerms"), "OwnTutorial").Invoke(null, null)}");
    }

    // Where this game's own world is and whether its Noah can be moved.
    static string Play()
    {
        var gm = Il2CppSystem.Object.ReferenceEquals(DriverLoop.Gm, null) ? null : DriverLoop.Gm;
        if (gm?.GetStageMng() is not { } st) return "none";
        return $"{(st.GetDungeonId().IsValid() ? "dungeon" : "town")},{gm.mState.state},{(gm.IsFreePlay() ? "free" : "held")}";
    }

    static bool holdCommands, holdPatched;
    static bool SendCommandsPrefix() => !holdCommands;

    static bool refuse, refusePatched;
    static bool PublishPrefix(ref bool __result) { if (!refuse) return true; __result = false; return false; }

    // What the lobby itself says: the ID a joining game would use, or why it would use none.
    static string Says(ulong lobby)
    {
        var mark = (IntPtr)Api("SteamAPI_ISteamMatchmaking_GetLobbyData", (IntPtr)F("mm"), lobby, "noah_route");
        if (mark == IntPtr.Zero || Marshal.PtrToStringUTF8(mark) != "server") return "no-mark";
        var args = new object[] { lobby, null };
        var id = (ulong)AccessTools.Method(Mod("SteamLobby"), "ReadNamed").Invoke(null, args);
        return id != 0 ? id.ToString() : (string)args[1];
    }

    static void Forge()
    {
        var server = (ulong)P("RouteLink", "Target"); var net = (IntPtr)F("net");
        if (server == 0) { DriverLoop.Log("route: no server to send to"); return; }
        int sent = 0;
        void Send(byte[] data, int channel) { if ((bool)Api("SteamAPI_ISteamNetworking_SendP2PPacket", net, server, data, (uint)data.Length, 2, channel)) sent++; }
        // Every unused message type of the server's own channel, a hello of the wrong length, and commands as text.
        for (int type = 5; type < 60; type++) { var b = new byte[20]; b[0] = 78; b[1] = 83; b[2] = 1; b[3] = (byte)type; Send(b, 90); }
        Send(new byte[] { 78, 83, 1, 1 }, 90);
        foreach (var text in new[] { "NoahServer.start", "NoahServer.suspend", "NoahServer.giveup", "start", "host" }) Send(System.Text.Encoding.UTF8.GetBytes(text), 90);
        // The two-game prototype's channels, where a host's word would move the other game.
        for (int channel = 73; channel <= 81; channel++) { var b = new byte[64]; b[8] = (byte)'N'; b[9] = (byte)'S'; b[10] = 1; Send(b, channel); }
        DriverLoop.Log($"route: forged {sent} packets to the server");
    }
}
