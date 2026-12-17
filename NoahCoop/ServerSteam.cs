using System;
using System.IO;
using System.Runtime.InteropServices;

namespace NoahCoop
{
    // v0.5.0-b: Steam inside the server process.
    // The game itself will not run without its own Steam player login: with SteamManager blocked, the
    // title never appeared and the game threw "SteamManager not initialized" and endless null references
    // (2026-12-14). So that login stays. It is the desktop Steam client's user (P1, on P1's PC), and the
    // desktop client is still needed. The server never uses that login: server mode runs no lobby, P2P or
    // invite code (Plugin.Update returns before them).
    // On top of it, the server logs into Steam as an anonymous game server under Little Noah's App ID.
    // That gives it its own Steam ID (account type 4), which a lobby can name without the server taking a
    // player slot. The calls are the ones that passed in SpacewarTest/SteamServerTest (Test-SteamServer.ps1).
    // Once logged on it writes that ID to NoahServer-steam.txt in its profile, where P1's game (later the
    // launcher) reads it to point the lobby at the server. The ID is new at every logon, so the lobby must
    // be pointed again after a server restart.
    // Players reach it through that ID: it accepts their Steam connection requests and answers a hello on
    // channel 90 with the current map (the lobby check, Test-LobbyServer.ps1). For now it accepts any
    // player; v0.5.1-b limits it to the lobby's members.
    // The game's Steamworks.NET uses manual callback dispatch, so the game server's pipe is pumped here
    // (manual dispatch, to see connection requests), not by SteamGameServer_RunCallbacks.
    internal static class ServerSteam
    {
        // Resolves to the steam_api64.dll the game has already loaded (as SteamNative does).
        const string Dll = "steam_api64";
        [DllImport(Dll)] [return: MarshalAs(UnmanagedType.I1)] static extern bool SteamInternal_GameServer_Init(uint ip, ushort steamPort, ushort gamePort, ushort queryPort, int mode, string version);
        [DllImport(Dll)] static extern void SteamGameServer_Shutdown();
        [DllImport(Dll)] static extern IntPtr SteamAPI_SteamGameServer_v013();
        [DllImport(Dll)] static extern IntPtr SteamAPI_SteamGameServerUtils_v009();
        [DllImport(Dll)] static extern uint SteamAPI_ISteamUtils_GetAppID(IntPtr u);
        [DllImport(Dll)] static extern void SteamAPI_ISteamGameServer_SetProduct(IntPtr s, string v);
        [DllImport(Dll)] static extern void SteamAPI_ISteamGameServer_SetGameDescription(IntPtr s, string v);
        [DllImport(Dll)] static extern void SteamAPI_ISteamGameServer_SetModDir(IntPtr s, string v);
        [DllImport(Dll)] static extern void SteamAPI_ISteamGameServer_LogOnAnonymous(IntPtr s);
        [DllImport(Dll)] [return: MarshalAs(UnmanagedType.I1)] static extern bool SteamAPI_ISteamGameServer_BLoggedOn(IntPtr s);
        [DllImport(Dll)] static extern ulong SteamAPI_ISteamGameServer_GetSteamID(IntPtr s);
        [DllImport(Dll)] static extern IntPtr SteamAPI_SteamUser_v020();
        [DllImport(Dll)] static extern ulong SteamAPI_ISteamUser_GetSteamID(IntPtr u);
        [DllImport(Dll)] static extern int SteamGameServer_GetHSteamPipe();
        [DllImport(Dll)] static extern void SteamAPI_ManualDispatch_RunFrame(int pipe);
        [DllImport(Dll)] [return: MarshalAs(UnmanagedType.I1)] static extern bool SteamAPI_ManualDispatch_GetNextCallback(int pipe, out CallbackMsg msg);
        [DllImport(Dll)] static extern void SteamAPI_ManualDispatch_FreeLastCallback(int pipe);
        [DllImport(Dll)] static extern IntPtr SteamAPI_SteamGameServerNetworking_v006();
        [DllImport(Dll)] [return: MarshalAs(UnmanagedType.I1)] static extern bool SteamAPI_ISteamNetworking_SendP2PPacket(IntPtr n, ulong to, byte[] data, uint len, int type, int channel);
        [DllImport(Dll)] [return: MarshalAs(UnmanagedType.I1)] static extern bool SteamAPI_ISteamNetworking_ReadP2PPacket(IntPtr n, [Out] byte[] dest, uint cap, out uint len, out ulong from, int channel);
        [DllImport(Dll)] [return: MarshalAs(UnmanagedType.I1)] static extern bool SteamAPI_ISteamNetworking_AcceptP2PSessionWithUser(IntPtr n, ulong user);
        [StructLayout(LayoutKind.Sequential)] struct CallbackMsg { public int User; public int Callback; public IntPtr Param; public int Size; }
        const int SessionRequest = 1202, SessionFailed = 1203, Channel = 90;
        static IntPtr net;
        static bool manualFailed;
        static readonly byte[] packet = new byte[96];
        static readonly System.Collections.Generic.HashSet<ulong> players = new System.Collections.Generic.HashSet<ulong>();
        static int answered, declined;
        static readonly System.Collections.Generic.HashSet<ulong> declinedPlayers = new System.Collections.Generic.HashSet<ulong>();
        static string Mask(ulong id) => $"type {(id >> 52) & 0xF}, ...{id % 10000:D4}";

        internal static bool Up { get; private set; }
        internal static bool LoggedOn { get; private set; }
        internal static bool NetworkAvailable { get; private set; }
        internal static ulong Id { get; private set; }
        static IntPtr server;
        static float started, nextReport, waitingSince;
        static bool tried, reportedTimeout, pumpFailed;

        // Starts once the game's own Steam login is up (steam_api64 is loaded by then).
        internal static void Tick(ushort gamePort)
        {
            float now = UnityEngine.Time.realtimeSinceStartup;
            if (!tried)
            {
                if (waitingSince == 0) waitingSince = now;
                if (!SteamManager.Initialized)
                {
                    if (now - waitingSince > 60 && !reportedTimeout) { reportedTimeout = true; ServerMode.Log("Steam: the game's own Steam login is not up after 60 s (is the desktop Steam client running?)"); }
                    return;
                }
                tried = true; reportedTimeout = false;
                Start(gamePort, (ushort)(gamePort + 1), now);
                return;
            }
            NetworkAvailable = false;
            if (!Up) return;
            try { NetworkAvailable = PollNetwork(); }
            catch (Exception e) { if (!pumpFailed) { pumpFailed = true; ServerMode.Log("Steam: game server callbacks failed: " + e.Message); } }
            bool on = SteamAPI_ISteamGameServer_BLoggedOn(server);
            if (on && !LoggedOn)
            {
                Id = SteamAPI_ISteamGameServer_GetSteamID(server);
                var user = SteamAPI_SteamUser_v020();
                ulong player = user != IntPtr.Zero ? SteamAPI_ISteamUser_GetSteamID(user) : 0;
                // Account type is bits 52-55 of a Steam ID: 1 = a player's account, 4 = anonymous game server.
                ServerMode.Log($"Steam: logged on anonymously after {now - started:F1}s; account type {(Id >> 52) & 0xF} " +
                               $"(4 = anonymous game server), id ...{Id % 10000:D4}; differs from the game's player login: {Id != player}. " +
                               $"The game's own player login is up: {player != 0}, account type {(player >> 52) & 0xF} (the desktop Steam user; never used by server mode)");
                WriteId();
            }
            if (!on && LoggedOn) ServerMode.Log("Steam: game server lost its login");
            LoggedOn = on;
            if (!on && !reportedTimeout && now - started > 90) { reportedTimeout = true; ServerMode.Log("Steam: no anonymous login after 90 s"); }
            if (on && now >= nextReport) { nextReport = now + 60; ServerMode.Log($"Steam: still logged on as the anonymous game server; answered {answered} hello(s) from {players.Count} player(s), declined {declined} before readiness"); }
        }

        // A Steam login can survive a missing networking interface or failed callback pump.
        static bool PollNetwork()
        {
            net = SteamAPI_SteamGameServerNetworking_v006();
            if (net == IntPtr.Zero) return false;
            Pump();
            return true;
        }

        // Pumps the game server's own callback pipe; accepts players' connection requests.
        static void Pump()
        {
            if (manualFailed) { Steamworks.CallbackDispatcher.RunFrame(true); return; }
            int pipe;
            try { pipe = SteamGameServer_GetHSteamPipe(); SteamAPI_ManualDispatch_RunFrame(pipe); }
            catch (Exception e)
            {
                manualFailed = true;
                ServerMode.Log("Steam: manual dispatch unavailable, using the game's dispatcher (connection requests are accepted on the first hello): " + e.Message);
                Steamworks.CallbackDispatcher.RunFrame(true);
                return;
            }
            for (int i = 0; i < 64 && SteamAPI_ManualDispatch_GetNextCallback(pipe, out var msg); i++)
            {
                try
                {
                    if ((msg.Callback == SessionRequest || msg.Callback == SessionFailed) && msg.Param != IntPtr.Zero && msg.Size >= 8)
                    {
                        ulong from = (ulong)Marshal.ReadInt64(msg.Param);
                        if (msg.Callback == SessionRequest)
                            ServerMode.Log($"Steam: connection request from a player ({Mask(from)}) to the server's own Steam ID; accepted: {SteamAPI_ISteamNetworking_AcceptP2PSessionWithUser(net, from)}");
                        else
                            ServerMode.Log($"Steam: connection to a player ({Mask(from)}) failed, Steam error {(msg.Size > 8 ? Marshal.ReadByte(msg.Param, 8) : 0)}");
                    }
                }
                finally { SteamAPI_ManualDispatch_FreeLastCallback(pipe); }
            }
        }

        // Hello = N S 1 1 + a 16-byte challenge; answer = N S 1 2 + the same challenge + the current map.
        internal static void Answer()
        {
            if (!NetworkAvailable || !LoggedOn) return;
            for (int i = 0; i < 16 && SteamAPI_ISteamNetworking_ReadP2PPacket(net, packet, (uint)packet.Length, out uint len, out ulong from, Channel); i++)
            {
                if (len != 20 || packet[0] != 78 || packet[1] != 83 || packet[2] != 1 || packet[3] != 1) continue;
                // S09: no answer until every readiness check holds; a Steam login alone is not enough.
                if (!ServerMode.Ready)
                {
                    declined++;
                    if (declinedPlayers.Add(from))
                        ServerMode.Log($"Steam: hello from a player ({Mask(from)}) declined: the server is not ready ({ServerMode.StatusStep})");
                    continue;
                }
                SteamAPI_ISteamNetworking_AcceptP2PSessionWithUser(net, from);
                var map = System.Text.Encoding.UTF8.GetBytes(ServerMode.Where ?? "?");
                int n = 20 + Math.Min(map.Length, packet.Length - 20);
                var reply = new byte[n];
                Array.Copy(packet, reply, 20); reply[3] = 2;
                Array.Copy(map, 0, reply, 20, n - 20);
                bool sent = SteamAPI_ISteamNetworking_SendP2PPacket(net, from, reply, (uint)n, 2, Channel);
                answered++;
                if (players.Add(from))
                    ServerMode.Log($"Steam: hello from a player ({Mask(from)}) through the server's own Steam ID; answered with the current map {ServerMode.Where}: {sent}");
            }
        }

        // For P1's game (later the launcher) on the same PC: the ID the lobby must point to.
        internal static void WriteId()
        {
            try
            {
                string file = Path.Combine(ServerMode.Profile, "NoahServer-steam.txt"), tmp = file + ".tmp";
                File.WriteAllText(tmp, Id + "\n");
                File.Move(tmp, file, true);
                ServerMode.Log("Steam: the server's Steam ID is written to NoahServer-steam.txt in its profile, for the lobby");
            }
            catch (Exception e) { ServerMode.Log("Steam: could not write the server's Steam ID: " + e.Message); }
        }

        static void Start(ushort gamePort, ushort queryPort, float now)
        {
            try
            {
                // mode 2 = authentication, as in the passing test; version is the session protocol, not the game build.
                Up = SteamInternal_GameServer_Init(0, 0, gamePort, queryPort, 2, "1.0.0.0");
                if (!Up) { ServerMode.Log("Steam: game server init failed"); return; }
                server = SteamAPI_SteamGameServer_v013();
                uint app = SteamAPI_ISteamUtils_GetAppID(SteamAPI_SteamGameServerUtils_v009());
                SteamAPI_ISteamGameServer_SetProduct(server, app.ToString());
                SteamAPI_ISteamGameServer_SetModDir(server, "littlenoah");
                SteamAPI_ISteamGameServer_SetGameDescription(server, "Little Noah co-op server");
                SteamAPI_ISteamGameServer_LogOnAnonymous(server);
                started = now;
                ServerMode.Log($"Steam: game server started next to the game's own login, App ID {app}, ports {gamePort}/{queryPort}; logging on anonymously");
            }
            catch (Exception e) { Up = false; ServerMode.Log("Steam: game server could not start: " + e.Message); }
        }

        internal static void Stop()
        {
            if (!Up) return;
            Up = false;
            try { File.Delete(Path.Combine(ServerMode.Profile, "NoahServer-steam.txt")); } catch { }
            try { SteamGameServer_Shutdown(); } catch { }
        }
    }
}
