// v0.5.0-b Steam test: an anonymous game server and P1's signed-in Steam client,
// both under Little Noah's App ID 1883260, exchange messages both ways.
// Usage: SteamServerTest server|client <exchange folder> [<seconds to stay up after the exchange>]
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

    // Logs never contain a full Steam ID: only the account type and the last 4 digits.
    static string Mask(ulong id) => $"type {(id >> 52) & 15}, ...{id % 10000:0000}";
    static void Report(string t) { Console.WriteLine(DateTime.UtcNow.ToString("O") + " " + t); Console.Out.Flush(); }
    static void Check(bool ok, string m) { if (!ok) throw new InvalidOperationException(m); }

    static int Main(string[] args)
    {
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
}
