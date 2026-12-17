// v0.5.0-b Steam test: an anonymous game server and P1's signed-in Steam client,
// both under Little Noah's App ID 1883260, exchange messages both ways.
// Usage: SteamServerTest server|client <exchange folder> [<seconds to stay up after the exchange>]
// Lobby check (Test-LobbyServer.ps1), with the real headless server running:
//   SteamServerTest lobby <exchange folder> <server's Steam ID file> <max seconds>
//     stands in for P1's game: makes a friends-only lobby with 2 slots, points it at the server's
//     Steam ID and re-points it whenever the server comes back with a new one; stays until <folder>\stop.
//   SteamServerTest join <exchange folder>
//     stands in for P2: knows only the lobby ID, finds the server through the lobby and must get an
//     answer from it. On one PC this runs under P1's own account; a second account is the two-PC test.
//   SteamServerTest probe <server Steam ID or file> [<timeout ms>] [expect-no-answer|expect-no-id]
//     probes the server directly on channel 90 without creating a lobby, for S09 readiness and S32 recovery checks.
using System;
using System.Diagnostics;
using System.IO;
using System.Runtime.InteropServices;
using System.Threading;

internal static class SteamServerTest
{
    const string Dll = "steam_api64";
    const uint AppId = 1883260;
    const int Channel = 74;

    [DllImport(Dll)] [return: MarshalAs(UnmanagedType.I1)] static extern bool SteamInternal_GameServer_Init(uint ip, ushort steamPort, ushort gamePort, ushort queryPort, int mode, string version);
    [DllImport(Dll)] static extern void SteamGameServer_RunCallbacks();
    [DllImport(Dll)] static extern void SteamGameServer_Shutdown();
    [DllImport(Dll)] static extern IntPtr SteamAPI_SteamGameServer_v013();
    [DllImport(Dll)] static extern IntPtr SteamAPI_SteamGameServerNetworking_v006();
    [DllImport(Dll)] static extern IntPtr SteamAPI_SteamGameServerUtils_v009();
    [DllImport(Dll)] static extern void SteamAPI_ISteamGameServer_SetProduct(IntPtr s, string v);
    [DllImport(Dll)] static extern void SteamAPI_ISteamGameServer_SetGameDescription(IntPtr s, string v);
    [DllImport(Dll)] static extern void SteamAPI_ISteamGameServer_SetModDir(IntPtr s, string v);
    [DllImport(Dll)] static extern void SteamAPI_ISteamGameServer_LogOnAnonymous(IntPtr s);
    [DllImport(Dll)] [return: MarshalAs(UnmanagedType.I1)] static extern bool SteamAPI_ISteamGameServer_BLoggedOn(IntPtr s);
    [DllImport(Dll)] static extern ulong SteamAPI_ISteamGameServer_GetSteamID(IntPtr s);
    [DllImport(Dll)] [return: MarshalAs(UnmanagedType.I1)] static extern bool SteamAPI_Init();
    [DllImport(Dll)] static extern void SteamAPI_RunCallbacks();
    [DllImport(Dll)] static extern void SteamAPI_Shutdown();
    [DllImport(Dll)] static extern IntPtr SteamAPI_SteamUser_v020();
    [DllImport(Dll)] static extern ulong SteamAPI_ISteamUser_GetSteamID(IntPtr u);
    [DllImport(Dll)] static extern IntPtr SteamAPI_SteamUtils_v009();
    [DllImport(Dll)] static extern uint SteamAPI_ISteamUtils_GetAppID(IntPtr u);
    [DllImport(Dll)] static extern IntPtr SteamAPI_SteamNetworking_v006();
    [DllImport(Dll)] [return: MarshalAs(UnmanagedType.I1)] static extern bool SteamAPI_ISteamNetworking_SendP2PPacket(IntPtr n, ulong to, byte[] data, uint len, int type, int channel);
    [DllImport(Dll)] [return: MarshalAs(UnmanagedType.I1)] static extern bool SteamAPI_ISteamNetworking_ReadP2PPacket(IntPtr n, byte[] dest, uint cap, out uint len, out ulong from, int channel);
    [DllImport(Dll)] [return: MarshalAs(UnmanagedType.I1)] static extern bool SteamAPI_ISteamNetworking_AcceptP2PSessionWithUser(IntPtr n, ulong user);
    [DllImport(Dll)] static extern IntPtr SteamAPI_SteamMatchmaking_v009();
    [DllImport(Dll)] static extern ulong SteamAPI_ISteamMatchmaking_CreateLobby(IntPtr mm, int type, int max);
    [DllImport(Dll)] static extern void SteamAPI_ISteamMatchmaking_LeaveLobby(IntPtr mm, ulong lobby);
    [DllImport(Dll)] static extern int SteamAPI_ISteamMatchmaking_GetNumLobbyMembers(IntPtr mm, ulong lobby);
    [DllImport(Dll)] static extern ulong SteamAPI_ISteamMatchmaking_GetLobbyMemberByIndex(IntPtr mm, ulong lobby, int i);
    [DllImport(Dll)] static extern int SteamAPI_ISteamMatchmaking_GetLobbyMemberLimit(IntPtr mm, ulong lobby);
    [DllImport(Dll)] static extern ulong SteamAPI_ISteamMatchmaking_GetLobbyOwner(IntPtr mm, ulong lobby);
    [DllImport(Dll)] static extern void SteamAPI_ISteamMatchmaking_SetLobbyGameServer(IntPtr mm, ulong lobby, uint ip, ushort port, ulong server);
    [DllImport(Dll)] [return: MarshalAs(UnmanagedType.I1)] static extern bool SteamAPI_ISteamMatchmaking_GetLobbyGameServer(IntPtr mm, ulong lobby, out uint ip, out ushort port, out ulong server);
    [DllImport(Dll)] [return: MarshalAs(UnmanagedType.I1)] static extern bool SteamAPI_ISteamMatchmaking_RequestLobbyData(IntPtr mm, ulong lobby);
    [DllImport(Dll)] [return: MarshalAs(UnmanagedType.I1)] static extern bool SteamAPI_ISteamMatchmaking_SetLobbyData(IntPtr mm, ulong lobby, string key, string value);
    [DllImport(Dll)] [return: MarshalAs(UnmanagedType.I1)] static extern bool SteamAPI_ISteamUtils_IsAPICallCompleted(IntPtr u, ulong call, [MarshalAs(UnmanagedType.I1)] out bool failed);
    [DllImport(Dll)] [return: MarshalAs(UnmanagedType.I1)] static extern bool SteamAPI_ISteamUtils_GetAPICallResult(IntPtr u, ulong call, [Out] byte[] result, int size, int callback, [MarshalAs(UnmanagedType.I1)] out bool failed);

    // The server's channel and messages (NoahCoop/ServerSteam.cs): hello = N S 1 1 + 16-byte challenge,
    // answer = N S 1 2 + the same challenge + the server's current map.
    const int ServerChannel = 90;

    // Logs never contain a full Steam ID: only the account type and the last 4 digits.
    static string Mask(ulong id) => $"type {(id >> 52) & 15}, ...{id % 10000:0000}";
    static void Report(string t) { Console.WriteLine(DateTime.UtcNow.ToString("O") + " " + t); Console.Out.Flush(); }
    static void Check(bool ok, string m) { if (!ok) throw new InvalidOperationException(m); }

    static int Main(string[] args)
    {
        if (args.Length >= 4 && args[0] == "lobby") return Lobby(Path.GetFullPath(args[1]), Path.GetFullPath(args[2]), int.Parse(args[3]));
        if (args.Length >= 2 && args[0] == "join") return Join(Path.GetFullPath(args[1]));
        if (args.Length >= 2 && args[0] == "probe")
        {
            int timeoutMs = args.Length >= 3 ? int.Parse(args[2]) : 8000;
            string expectation = args.Length >= 4 ? args[3] : "";
            return Probe(args[1], timeoutMs, expectation);
        }
        if (args.Length < 2 || (args[0] != "server" && args[0] != "client")) return 2;
        bool server = args[0] == "server", up = false;
        int stay = args.Length > 2 ? int.Parse(args[2]) : 0;
        string dir = Path.GetFullPath(args[1]);
        Action pump = server ? SteamGameServer_RunCallbacks : SteamAPI_RunCallbacks;
        try
        {
            Report(server ? "Starting the anonymous game server." : "Starting P1's signed-in Steam client.");
            up = server ? SteamInternal_GameServer_Init(0, 0, 27035, 27036, 2, "1.0.0.0") : SteamAPI_Init();
            Check(up, "Steam initialization failed.");
            uint app = SteamAPI_ISteamUtils_GetAppID(server ? SteamAPI_SteamGameServerUtils_v009() : SteamAPI_SteamUtils_v009());
            Check(app == AppId, $"Expected App ID {AppId}, got {app}.");
            ulong self;
            if (server)
            {
                var gs = SteamAPI_SteamGameServer_v013();
                SteamAPI_ISteamGameServer_SetProduct(gs, AppId.ToString());
                SteamAPI_ISteamGameServer_SetModDir(gs, "littlenoah");
                SteamAPI_ISteamGameServer_SetGameDescription(gs, "Little Noah co-op server test");
                SteamAPI_ISteamGameServer_LogOnAnonymous(gs);
                var t = Stopwatch.StartNew();
                while (!SteamAPI_ISteamGameServer_BLoggedOn(gs)) { pump(); Check(t.ElapsedMilliseconds < 90000, "Anonymous login timed out."); Thread.Sleep(25); }
                self = SteamAPI_ISteamGameServer_GetSteamID(gs);
                Check(((self >> 52) & 15) == 4, "Steam did not give an anonymous game-server identity.");
            }
            else
            {
                self = SteamAPI_ISteamUser_GetSteamID(SteamAPI_SteamUser_v020());
                Check(((self >> 52) & 15) == 1, "A signed-in individual Steam account is required.");
            }
            Report($"Logged in under App ID {app} as {Mask(self)}.");
            File.WriteAllText(Path.Combine(dir, args[0] + ".id.tmp"), self.ToString());
            File.Move(Path.Combine(dir, args[0] + ".id.tmp"), Path.Combine(dir, args[0] + ".id"));

            string peerPath = Path.Combine(dir, server ? "client.id" : "server.id");
            var w = Stopwatch.StartNew();
            while (!File.Exists(peerPath)) { pump(); Check(w.ElapsedMilliseconds < 120000, "The other process never logged in."); Thread.Sleep(30); }
            ulong peer = ulong.Parse(File.ReadAllText(peerPath));
            var net = server ? SteamAPI_SteamGameServerNetworking_v006() : SteamAPI_SteamNetworking_v006();

            byte[] challenge = Guid.NewGuid().ToByteArray(), packet = new byte[17], buf = new byte[17];
            packet[0] = 1; Array.Copy(challenge, 0, packet, 1, 16);
            bool mine = false, theirs = false; long next = 0; w.Restart();
            while (!(mine && theirs))
            {
                pump(); long now = w.ElapsedMilliseconds;
                Check(now < 45000, $"Timed out: my message answered={mine}, their message received={theirs}.");
                if (now >= next) { SteamAPI_ISteamNetworking_AcceptP2PSessionWithUser(net, peer); if (!mine) SteamAPI_ISteamNetworking_SendP2PPacket(net, peer, packet, 17, 2, Channel); next = now + 500; }
                while (SteamAPI_ISteamNetworking_ReadP2PPacket(net, buf, 17, out uint len, out ulong from, Channel))
                {
                    if (len != 17 || from != peer) continue;
                    if (buf[0] == 1) { theirs = true; buf[0] = 2; SteamAPI_ISteamNetworking_SendP2PPacket(net, peer, buf, 17, 2, Channel); }
                    else if (buf[0] == 2 && !mine)
                    {
                        bool same = true; for (int i = 0; i < 16; i++) same &= buf[i + 1] == challenge[i];
                        if (same) { mine = true; Report("My message reached the other side and its reply came back."); }
                    }
                }
                Thread.Sleep(10);
            }
            Report("PASS: messages went both ways.");
            // Keep answering so the other side can finish, then optionally stay up to watch the login.
            var end = Stopwatch.StartNew();
            long until = 3000 + stay * 1000L; long lastLog = 0;
            while (end.ElapsedMilliseconds < until)
            {
                pump();
                while (SteamAPI_ISteamNetworking_ReadP2PPacket(net, buf, 17, out uint len, out ulong from, Channel))
                    if (len == 17 && from == peer && buf[0] == 1) { buf[0] = 2; SteamAPI_ISteamNetworking_SendP2PPacket(net, peer, buf, 17, 2, Channel); }
                if (server && stay > 0 && end.ElapsedMilliseconds - lastLog >= 2000)
                {
                    lastLog = end.ElapsedMilliseconds;
                    Report($"Still signed in: {SteamAPI_ISteamGameServer_BLoggedOn(SteamAPI_SteamGameServer_v013())}");
                }
                Thread.Sleep(20);
            }
            if (server && stay > 0) Check(SteamAPI_ISteamGameServer_BLoggedOn(SteamAPI_SteamGameServer_v013()), "The server lost its login.");
            Report("Done.");
            return 0;
        }
        catch (Exception e) { Report("ERROR: " + e.Message); return 1; }
        finally { if (up) { if (server) SteamGameServer_Shutdown(); else SteamAPI_Shutdown(); } }
    }

    static ulong SignIn()
    {
        Check(SteamAPI_Init(), "Steam initialization failed (is the desktop Steam client running?).");
        uint app = SteamAPI_ISteamUtils_GetAppID(SteamAPI_SteamUtils_v009());
        Check(app == AppId, $"Expected App ID {AppId}, got {app}.");
        ulong self = SteamAPI_ISteamUser_GetSteamID(SteamAPI_SteamUser_v020());
        Check(((self >> 52) & 15) == 1, "A signed-in individual Steam account is required.");
        Report($"Signed in under App ID {app} as {Mask(self)}.");
        return self;
    }

    static ulong ReadId(string path)
    {
        try { return File.Exists(path) && ulong.TryParse(File.ReadAllText(path).Trim(), out var id) ? id : 0; }
        catch (IOException) { return 0; }
    }

    static string Members(IntPtr mm, ulong lobby, ulong server, out int count, out bool serverIn)
    {
        count = SteamAPI_ISteamMatchmaking_GetNumLobbyMembers(mm, lobby); serverIn = false;
        var list = new System.Collections.Generic.List<string>();
        for (int i = 0; i < count; i++) { ulong m = SteamAPI_ISteamMatchmaking_GetLobbyMemberByIndex(mm, lobby, i); serverIn |= m == server; list.Add(Mask(m)); }
        return string.Join(", ", list);
    }

    // Stands in for P1's game: hosts the lobby and points it at the server.
    static int Lobby(string dir, string idFile, int maxSeconds)
    {
        bool up = false; IntPtr mm = IntPtr.Zero; ulong lobby = 0;
        try
        {
            ulong self = SignIn(); up = true;
            mm = SteamAPI_SteamMatchmaking_v009(); var utils = SteamAPI_SteamUtils_v009();
            var w = Stopwatch.StartNew(); ulong server;
            while ((server = ReadId(idFile)) == 0) { SteamAPI_RunCallbacks(); Check(w.ElapsedMilliseconds < 120000, "The server never wrote its Steam ID."); Thread.Sleep(100); }
            Check(((server >> 52) & 15) == 4, "The server's Steam ID is not an anonymous game server.");
            Report($"The server's Steam ID, from its profile folder: {Mask(server)}.");

            ulong call = SteamAPI_ISteamMatchmaking_CreateLobby(mm, 1, 2); // friends only, 2 slots: P1 and P2
            Check(call != 0, "Steam rejected the lobby request.");
            bool failed; w.Restart();
            while (!SteamAPI_ISteamUtils_IsAPICallCompleted(utils, call, out failed)) { SteamAPI_RunCallbacks(); Check(w.ElapsedMilliseconds < 30000, "Lobby creation timed out."); Thread.Sleep(25); }
            var result = new byte[16];
            Check(!failed && SteamAPI_ISteamUtils_GetAPICallResult(utils, call, result, 16, 513, out failed) && !failed, "Lobby creation failed.");
            Check(BitConverter.ToUInt32(result, 0) == 1, $"Lobby creation failed (Steam status {BitConverter.ToUInt32(result, 0)}).");
            lobby = BitConverter.ToUInt64(result, 8);
            ulong owner = SteamAPI_ISteamMatchmaking_GetLobbyOwner(mm, lobby);
            Report($"Lobby created: {Mask(lobby)}, friends only, {SteamAPI_ISteamMatchmaking_GetLobbyMemberLimit(mm, lobby)} slots; owner is P1's account: {owner == self}.");

            ulong pointed = 0; int points = 0; string lastMembers = null;
            void Point(ulong id)
            {
                SteamAPI_ISteamMatchmaking_SetLobbyGameServer(mm, lobby, 0, 0, id);
                SteamAPI_ISteamMatchmaking_SetLobbyData(mm, lobby, "noah_server", "1");
                Check(SteamAPI_ISteamMatchmaking_GetLobbyGameServer(mm, lobby, out _, out _, out ulong back), "The lobby reports no game server.");
                pointed = id; points++;
                Report($"Lobby points to the server {Mask(id)}{(points > 1 ? " (re-pointed after the server came back with a new Steam ID)" : "")}; the lobby reads back {Mask(back)}: {back == id}.");
            }
            Point(server);
            File.WriteAllText(Path.Combine(dir, "lobby.id.tmp"), lobby.ToString());
            File.Move(Path.Combine(dir, "lobby.id.tmp"), Path.Combine(dir, "lobby.id"));

            string stop = Path.Combine(dir, "stop"); w.Restart(); long nextCheck = 0;
            while (!File.Exists(stop))
            {
                SteamAPI_RunCallbacks();
                Check(w.ElapsedMilliseconds < maxSeconds * 1000L, "Nobody stopped the lobby in time.");
                if (w.ElapsedMilliseconds >= nextCheck)
                {
                    nextCheck = w.ElapsedMilliseconds + 500;
                    ulong now = ReadId(idFile);
                    if (now != 0 && now != pointed) Point(now);
                    string m = Members(mm, lobby, pointed, out int n, out bool serverIn);
                    if (m != lastMembers)
                    {
                        lastMembers = m;
                        Report($"Lobby members: {n} of {SteamAPI_ISteamMatchmaking_GetLobbyMemberLimit(mm, lobby)} ({m}); the server is a member: {serverIn}; a slot is free for P2: {n < SteamAPI_ISteamMatchmaking_GetLobbyMemberLimit(mm, lobby)}.");
                    }
                }
                Thread.Sleep(20);
            }
            string end = Members(mm, lobby, pointed, out int count, out bool inLobby);
            Report($"At the end: {count} of {SteamAPI_ISteamMatchmaking_GetLobbyMemberLimit(mm, lobby)} members ({end}); the server is a member: {inLobby}; pointed {points} time(s).");
            Report("Done.");
            return 0;
        }
        catch (Exception e) { Report("ERROR: " + e.Message); return 1; }
        finally { if (lobby != 0) SteamAPI_ISteamMatchmaking_LeaveLobby(mm, lobby); if (up) SteamAPI_Shutdown(); }
    }

    // Stands in for P2: knows only the lobby ID.
    static int Join(string dir)
    {
        bool up = false;
        try
        {
            SignIn(); up = true;
            var mm = SteamAPI_SteamMatchmaking_v009(); var net = SteamAPI_SteamNetworking_v006();
            string lobbyFile = Path.Combine(dir, "lobby.id"); var w = Stopwatch.StartNew(); ulong lobby;
            while ((lobby = ReadId(lobbyFile)) == 0) { SteamAPI_RunCallbacks(); Check(w.ElapsedMilliseconds < 60000, "No lobby ID."); Thread.Sleep(50); }
            Report($"Lobby ID given: {Mask(lobby)}; asking Steam for its data: {SteamAPI_ISteamMatchmaking_RequestLobbyData(mm, lobby)}.");
            ulong server = 0; w.Restart();
            while (!(SteamAPI_ISteamMatchmaking_GetLobbyGameServer(mm, lobby, out _, out _, out server) && server != 0))
            { SteamAPI_RunCallbacks(); Check(w.ElapsedMilliseconds < 30000, "The lobby names no game server."); Thread.Sleep(50); }
            Check(((server >> 52) & 15) == 4, "The lobby's game server is not an anonymous game server.");
            Report($"Found the server through the lobby: {Mask(server)}.");

            byte[] challenge = Guid.NewGuid().ToByteArray(), hello = new byte[20], buf = new byte[96];
            hello[0] = 78; hello[1] = 83; hello[2] = 1; hello[3] = 1; Array.Copy(challenge, 0, hello, 4, 16);
            long next = 0; int sent = 0; w.Restart();
            while (true)
            {
                SteamAPI_RunCallbacks(); long now = w.ElapsedMilliseconds;
                Check(now < 45000, $"No answer from the server after {sent} hellos.");
                if (now >= next) { SteamAPI_ISteamNetworking_AcceptP2PSessionWithUser(net, server); SteamAPI_ISteamNetworking_SendP2PPacket(net, server, hello, 20, 2, ServerChannel); sent++; next = now + 500; }
                while (SteamAPI_ISteamNetworking_ReadP2PPacket(net, buf, (uint)buf.Length, out uint len, out ulong from, ServerChannel))
                {
                    if (from != server || len < 20 || buf[0] != 78 || buf[1] != 83 || buf[2] != 1 || buf[3] != 2) continue;
                    bool same = true; for (int i = 0; i < 16; i++) same &= buf[i + 4] == challenge[i];
                    if (!same) continue;
                    string map = System.Text.Encoding.UTF8.GetString(buf, 20, (int)len - 20);
                    Report($"PASS: the server answered through the lobby's Steam ID after {now / 1000.0:F1}s ({sent} hello(s)); its world is at {map}.");
                    Report("Done.");
                    return 0;
                }
                Thread.Sleep(10);
            }
        }
        catch (Exception e) { Report("ERROR: " + e.Message); return 1; }
        finally { if (up) SteamAPI_Shutdown(); }
    }

    // Direct transport probe on channel 90 (no lobby stand-in needed).
    static int Probe(string targetArg, int timeoutMs, string expectation)
    {
        bool up = false;
        bool expectNoAnswer = string.Equals(expectation, "expect-no-answer", StringComparison.OrdinalIgnoreCase);
        bool expectNoId = string.Equals(expectation, "expect-no-id", StringComparison.OrdinalIgnoreCase);
        try
        {
            SignIn(); up = true;
            var net = SteamAPI_SteamNetworking_v006();
            var w = Stopwatch.StartNew();
            ulong server = 0;
            if (!ulong.TryParse(targetArg.Trim(), out server))
            {
                string idFile = Path.GetFullPath(targetArg);
                while ((server = ReadId(idFile)) == 0 && w.ElapsedMilliseconds < timeoutMs)
                {
                    SteamAPI_RunCallbacks();
                    Thread.Sleep(50);
                }
            }
            if (server == 0)
            {
                Report($"PROBE status=NO_SERVER_ID elapsedMs={w.ElapsedMilliseconds}");
                Report("Done.");
                return expectNoId ? 0 : 4;
            }
            Check(((server >> 52) & 15) == 4, "Target Steam ID is not an anonymous game server.");
            Report($"Probing server {Mask(server)} (timeout {timeoutMs}ms, mode {(string.IsNullOrEmpty(expectation) ? "expect-answer" : expectation)}).");

            byte[] challenge = Guid.NewGuid().ToByteArray(), hello = new byte[20], buf = new byte[96];
            hello[0] = 78; hello[1] = 83; hello[2] = 1; hello[3] = 1;
            Array.Copy(challenge, 0, hello, 4, 16);
            bool monitor = expectation == "monitor";
            long next = 0;
            int sent = 0, replies = 0;
            var sendTimer = Stopwatch.StartNew();
            while (w.ElapsedMilliseconds < timeoutMs)
            {
                SteamAPI_RunCallbacks();
                long now = sendTimer.ElapsedMilliseconds;
                if (now >= next)
                {
                    SteamAPI_ISteamNetworking_AcceptP2PSessionWithUser(net, server);
                    SteamAPI_ISteamNetworking_SendP2PPacket(net, server, hello, 20, 2, ServerChannel);
                    sent++;
                    next = now + (monitor ? 100 : 350);
                }
                while (SteamAPI_ISteamNetworking_ReadP2PPacket(net, buf, (uint)buf.Length, out uint len, out ulong from, ServerChannel))
                {
                    if (from != server || len < 20 || buf[0] != 78 || buf[1] != 83 || buf[2] != 1 || buf[3] != 2) continue;
                    bool same = true;
                    for (int i = 0; i < 16; i++) same &= buf[i + 4] == challenge[i];
                    if (!same) continue;
                    string map = System.Text.Encoding.UTF8.GetString(buf, 20, (int)len - 20);
                    Report($"PROBE status=ANSWERED server={Mask(server)} elapsedMs={w.ElapsedMilliseconds} hellos={sent} where={map}");
                    if (monitor) { replies++; continue; }
                    Report("Done.");
                    return expectNoAnswer ? 3 : 0;
                }
                Thread.Sleep(15);
            }
            if (monitor)
            {
                Report($"PROBE status=MONITORED hellos={sent} replies={replies}");
                return replies > 0 ? 0 : 2;
            }
            Report($"PROBE status=NO_ANSWER server={Mask(server)} elapsedMs={w.ElapsedMilliseconds} hellos={sent}");
            Report("Done.");
            return expectNoAnswer ? 0 : 2;
        }
        catch (Exception e) { Report("ERROR: " + e.Message); return 1; }
        finally { if (up) SteamAPI_Shutdown(); }
    }
}
