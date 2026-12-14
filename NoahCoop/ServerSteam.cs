using System;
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
    // The game's Steamworks.NET uses manual callback dispatch, so the game server's pipe is pumped through
    // its CallbackDispatcher, not SteamGameServer_RunCallbacks.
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

        internal static bool Up { get; private set; }
        internal static bool LoggedOn { get; private set; }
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
            if (!Up) return;
            try { Steamworks.CallbackDispatcher.RunFrame(true); }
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
            }
            if (!on && LoggedOn) ServerMode.Log("Steam: game server lost its login");
            LoggedOn = on;
            if (!on && !reportedTimeout && now - started > 90) { reportedTimeout = true; ServerMode.Log("Steam: no anonymous login after 90 s"); }
            if (on && now >= nextReport) { nextReport = now + 60; ServerMode.Log("Steam: still logged on as the anonymous game server"); }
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
            try { SteamGameServer_Shutdown(); } catch { }
        }
    }
}
