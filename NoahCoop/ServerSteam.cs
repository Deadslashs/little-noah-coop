using System;
using System.IO;
using System.Runtime.InteropServices;

namespace NoahCoop
{
    // v0.5.0-b: Steam inside the server process.
    // The game itself will not run without its own Steam player login: with SteamManager blocked, the
    // title never appeared and the game threw "SteamManager not initialized" and endless null references
    // (2026-12-14). So that login stays. It is the desktop Steam client's user (P1, on P1's PC), and the
    // desktop client is still needed. Server mode runs no lobby, P2P or
    // invite code on that login (Plugin.Update returns before them). It only reads who P1 is and P1's friends (ServerAccess).
    // On top of it, the server logs into Steam as an anonymous game server under Little Noah's App ID.
    // That gives it its own Steam ID (account type 4), which a lobby can name without the server taking a
    // player slot. The calls are the ones that passed in SpacewarTest/SteamServerTest (Test-SteamServer.ps1).
    // Once logged on it writes that ID to NoahServer-steam.txt in its profile, where P1's game (later the
    // launcher) reads it to point the lobby at the server. The ID is new at every process start, so the lobby
    // must be pointed again after a server restart. A reconnection within the same process kept the same ID
    // (2026-12-19, SteamDrop); the server still writes whatever ID it has at each logon.
    // Step 12 (S32): if the game server loses its Steam login while the process runs, it first waits for Steam's
    // own reconnection, then logs on again itself with growing intervals (10, 20, 40, then every 60 s) for as long
    // as the process runs; no restart. While the login is lost the ID file is removed, since that ID no longer
    // reaches the server, and the server reports itself unavailable. On logon it writes the new ID.
    // Step 12 review: the ID file is kept in step with the login. A removal or write that fails (a locked file) is
    // tried again every 2 s, and a written file is read back; the server is not ready until the file holds its
    // current ID. A new process removes any ID left by one that was killed before it logs on itself.
    // Players reach it through that ID: it accepts their Steam connection requests and answers a hello on
    // channel 90 with the current map (the lobby check, Test-LobbyServer.ps1). A connection or an
    // answer gives no access: ServerAccess decides who may join (v0.5.1-b step 05).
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
        // The game server's Steam connection callbacks (k_iSteamGameServerCallbacks 100 +): connected, connect failure, disconnected.
        const int ServersConnected = 101, ServerConnectFailure = 102, ServersDisconnected = 103;
        const float Grace = 10, FirstLogonLimit = 90, LongestRetry = 60;
        static IntPtr net;
        internal static IntPtr Net => net;
        [DllImport(Dll)] [return: MarshalAs(UnmanagedType.I1)] static extern bool SteamAPI_ISteamNetworking_CloseP2PSessionWithUser(IntPtr n, ulong user);
        internal static void Hangup(ulong player) => SteamAPI_ISteamNetworking_CloseP2PSessionWithUser(net, player);
        static bool manualFailed;
        static readonly byte[] packet = new byte[2048];
        static readonly System.Collections.Generic.HashSet<ulong> players = new System.Collections.Generic.HashSet<ulong>();
        static int answered, declined;
        static readonly System.Collections.Generic.HashSet<ulong> declinedPlayers = new System.Collections.Generic.HashSet<ulong>();
        static string Mask(ulong id) => $"type {(id >> 52) & 0xF}, ...{id % 10000:D4}";

        internal static bool Up { get; private set; }
        internal static bool LoggedOn { get; private set; }
        internal static bool NetworkAvailable { get; private set; }
        internal static ulong Id { get; private set; }
        static IntPtr server;
        internal static IntPtr Server => server;
        // Kept out of its callers, so that the test driver can hold messages back here.
        [System.Runtime.CompilerServices.MethodImpl(System.Runtime.CompilerServices.MethodImplOptions.NoInlining)]
        internal static void Send(ulong to, byte[] data, bool reliable = true) => SteamAPI_ISteamNetworking_SendP2PPacket(net, to, data, (uint)data.Length, reliable ? 2 : 0, Channel);
        static float started, nextReport, waitingSince;
        static bool tried, reportedTimeout, pumpFailed;
        // Step 12: when the login was lost (0 = not lost), the next logon attempt, attempts so far, the lost ID.
        static float lostSince, nextLogon;
        static int attempts;
        static ulong lostId;
        // The ID file: in step with the login (holds Id while logged on, absent otherwise), the next try, failed tries.
        static bool idSynced = true, everOn;
        static float nextIdTry;
        static int idFailures;
        internal static bool IdPublished => idSynced && LoggedOn;
        static string IdFile => Path.Combine(ServerMode.Profile, "NoahServer-steam.txt");

        // The status step while the login is lost (ServerReadiness).
        internal static string LossStep => attempts == 0 ? "Steam login lost: waiting for Steam to reconnect" : $"Steam login lost: logging on again (attempt {attempts})";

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
            if (!on && LoggedOn)
            {
                lostSince = now; lostId = Id; attempts = 0; nextLogon = now + Grace;
                ServerMode.Log($"Steam: game server lost its login (id ...{Id % 10000:D4}); the process keeps running. Waiting {Grace:F0} s for Steam's own reconnection, then logging on again");
                idSynced = false; nextIdTry = 0;
                ServerAccess.Hold();
            }
            if (!on && now >= nextLogon) Retry(now);
            if (on && !LoggedOn)
            {
                Id = SteamAPI_ISteamGameServer_GetSteamID(server);
                var user = SteamAPI_SteamUser_v020();
                ulong player = user != IntPtr.Zero ? SteamAPI_ISteamUser_GetSteamID(user) : 0;
                // Account type is bits 52-55 of a Steam ID: 1 = a player's account, 4 = anonymous game server.
                ServerMode.Log($"Steam: logged on anonymously after {(lostSince > 0 ? now - lostSince : now - started):F1}s{(lostSince > 0 ? " of the outage" : "")}; account type {(Id >> 52) & 0xF} " +
                               $"(4 = anonymous game server), id ...{Id % 10000:D4}; differs from the game's player login: {Id != player}. " +
                               $"The game's own player login is up: {player != 0}, account type {(player >> 52) & 0xF} (the desktop Steam user; never used by server mode)");
                if (lostSince > 0)
                    ServerMode.Log($"Steam: reconnected {now - lostSince:F1} s after the login was lost, without a restart ({(attempts == 0 ? "by Steam itself" : $"after {attempts} logon attempt(s)")}); new server ID: {Id != lostId}");
                lostSince = 0; attempts = 0; everOn = true;
                idSynced = false; nextIdTry = 0;
            }
            LoggedOn = on;
            if (!idSynced && now >= nextIdTry) SyncId(now);
            // Only the first logon has this limit; a later loss is reported as a loss, with its own timing.
            if (!on && !everOn && !reportedTimeout && now - started > FirstLogonLimit) { reportedTimeout = true; ServerMode.Log($"Steam: no anonymous login after {FirstLogonLimit:F0} s"); }
            if (on && now >= nextReport) { nextReport = now + 60; ServerMode.Log($"Steam: still logged on as the anonymous game server; answered {answered} hello(s) from {players.Count} player(s), declined {declined} before readiness"); }
        }

        // Logs on again while the login is missing: after a loss once Steam's own reconnection had its grace
        // period, at startup once the first logon took too long. Intervals grow to a minute and never stop.
        static void Retry(float now)
        {
            attempts++;
            float wait = Math.Min(LongestRetry, Grace * (1 << Math.Min(attempts - 1, 4)));
            nextLogon = now + wait;
            bool asked = LogOn();
            ServerMode.Log($"Steam: logging on again as the anonymous game server (attempt {attempts}{(lostSince > 0 ? $", {now - lostSince:F0} s after the loss" : ", the first logon is taking too long")}); requested: {asked}; next attempt in {wait:F0} s if it does not log on");
        }

        // The single logon call (the test driver can refuse it to keep Steam away).
        [System.Runtime.CompilerServices.MethodImpl(System.Runtime.CompilerServices.MethodImplOptions.NoInlining)]
        internal static bool LogOn()
        {
            SteamAPI_ISteamGameServer_LogOnAnonymous(server);
            return true;
        }

        // Brings the ID file in step with the login: the current ID while logged on, no file otherwise.
        static void SyncId(float now)
        {
            bool want = LoggedOn;
            string file = IdFile, tmp = file + ".tmp";
            try
            {
                if (!want)
                {
                    if (File.Exists(file))
                    {
                        File.Delete(file);
                        ServerMode.Log(lostSince > 0
                            ? "Steam: NoahServer-steam.txt removed until the server logs on again (the old ID no longer reaches it)" + Tries()
                            : "Steam: an old NoahServer-steam.txt from an earlier server process was removed before this one logs on" + Tries());
                    }
                }
                else
                {
                    string have = File.Exists(file) ? File.ReadAllText(file).Trim() : null;
                    if (have != Id.ToString())
                    {
                        File.WriteAllText(tmp, Id + "\n");
                        File.Move(tmp, file, true);
                        if (File.ReadAllText(file).Trim() != Id.ToString()) throw new IOException("the file does not hold the current ID after writing");
                    }
                    ServerMode.Log("Steam: the server's Steam ID is written to NoahServer-steam.txt in its profile, for the lobby" + (have == Id.ToString() ? " (it already held the current ID)" : "") + Tries());
                }
                idSynced = true; idFailures = 0;
            }
            catch (Exception e)
            {
                try { if (File.Exists(tmp)) File.Delete(tmp); } catch { }
                idFailures++;
                nextIdTry = now + 2;
                if (idFailures == 1 || idFailures % 30 == 0)
                    ServerMode.Log($"Steam: could not {(want ? "write the server's Steam ID to" : "remove the old Steam ID from")} NoahServer-steam.txt (try {idFailures}; trying again every 2 s): {e.Message}");
            }
        }
        static string Tries() => idFailures > 0 ? $" after {idFailures + 1} tries" : "";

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
                    if (msg.Callback == ServersConnected) ServerMode.Log("Steam: callback: game server connected to Steam");
                    else if (msg.Callback == ServerConnectFailure && msg.Param != IntPtr.Zero && msg.Size >= 5)
                        ServerMode.Log($"Steam: callback: game server could not connect to Steam, result {Marshal.ReadInt32(msg.Param)}, Steam still retrying: {Marshal.ReadByte(msg.Param, 4) != 0}");
                    else if (msg.Callback == ServersDisconnected && msg.Param != IntPtr.Zero && msg.Size >= 4)
                        ServerMode.Log($"Steam: callback: game server disconnected from Steam, result {Marshal.ReadInt32(msg.Param)}");
                    else if (msg.Callback == ServerAccess.TicketResponse && msg.Param != IntPtr.Zero && msg.Size >= 12) ServerAccess.Confirmed(msg.Param);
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

        // v0.5.1-b step 04: probes the server sent and has no answer to yet (challenge -> player and send time), and the
        // attachments already logged (the first 8 bytes of a game's hello name one).
        static readonly System.Collections.Generic.Dictionary<Guid, (ulong Player, float At)> probes = new();
        static readonly System.Collections.Generic.HashSet<ulong> probed = new System.Collections.Generic.HashSet<ulong>();
        static int ignored;

        // Hello = N S 1 1 + a 16-byte challenge; answer = N S 1 2 + the same challenge + the current map.
        // With each answer goes the server's own probe, N S 1 3 + its challenge, which the game sends back as N S 1 4.
        // Nothing else on this channel does anything: owning the lobby gives a player no control of the world.
        internal static void Answer()
        {
            // Step 13 (S32): a lost Steam login alone stops nothing here. Links made before go on working, and whether one
            // does is judged by its pulses as always (step 12). Whoever is not in yet meets the checks below: not ready.
            ServerSlots.Tick(NetworkAvailable);
            if (!NetworkAvailable) return;
            if (ServerMode.Ready) ServerAccess.Tick();
            for (int i = 0; i < 128 && SteamAPI_ISteamNetworking_ReadP2PPacket(net, packet, (uint)packet.Length, out uint len, out ulong from, Channel); i++)
            {
                bool ours = len == 20 && packet[0] == 78 && packet[1] == 83 && packet[2] == 1;
                if (ours && packet[3] == 4) { ProbeAnswered(from); continue; }
                // Coming in and leaving (step 06). Asked too early, a game is told so.
                if (ours && packet[3] == 7 && ServerSlots.Request(from, packet)) continue;
                if (ours && packet[3] == 9 && ServerSlots.Leave(from, packet)) continue;
                if (len == PlayerLink.Size && packet[0] == 78 && packet[1] == 83 && packet[2] == 1 && packet[3] == 13) { ServerSlots.Command(from, packet); continue; }   // movement (step 09)
                if (len >= PlayerLook.Head && packet[0] == 78 && packet[1] == 83 && packet[2] == 1 && packet[3] == 16) { ServerSlots.Look(from, packet, (int)len); continue; }   // looks (step 10)
                if (len == ServerEncounters.Size && packet[0] == 78 && packet[1] == 83 && packet[2] == 1 && packet[3] == 18) { ServerSlots.Encounter(from, packet); continue; }   // encounters (step 11)
                if (len == ServerEnemies.HitSize && packet[0] == 78 && packet[1] == 83 && packet[2] == 1 && packet[3] == 25) { ServerSlots.EnemyDamage(from, packet); continue; }   // a hit on an enemy (v0.5.2-b step 06)
                if (len == ServerEnemies.AttackSize && packet[0] == 78 && packet[1] == 83 && packet[2] == 1 && packet[3] == 28) { ServerSlots.EnemyAttack(from, packet); continue; }   // an attack of a player's (v0.5.2-b step 06)
                if (len >= ServerSlots.ViewHead && len <= ServerSlots.ViewHead + 16 * ServerSlots.ViewMost && packet[0] == 78 && packet[1] == 83 && packet[2] == 1 && packet[3] == 27) { ServerSlots.EnemyScreen(from, packet, (int)len); continue; }   // the enemies on a player's screen (v0.5.2-b step 05)
                if (len == Hurts.Size && packet[0] == 78 && packet[1] == 83 && packet[2] == 1 && packet[3] == 29) { ServerSlots.Hurt(from, packet); continue; }   // what happened to a player's own Noah (v0.5.2-b step 07)
                // Ready and start (step 07).
                if (len == 25 && packet[0] == 78 && packet[1] == 83 && packet[2] == 1 && packet[3] == 10) { ServerSlots.SetReady(from, packet); continue; }
                if (len == 24 && packet[0] == 78 && packet[1] == 83 && packet[2] == 1 && packet[3] == 11) { ServerSlots.Start(from, packet); continue; }
                if (len == 25 && packet[0] == 78 && packet[1] == 83 && packet[2] == 1 && packet[3] == 21) { ServerSlots.Vote(from, packet); continue; }   // the shared pause (step 16)
                if (len == 24 && packet[0] == 78 && packet[1] == 83 && packet[2] == 1 && packet[3] == 22) { ServerSlots.RetrySave(from, packet); continue; }   // a failed save (step 18)
                // A request for access counts only on a ready server, like a hello (S09).
                if (len > 20 && packet[0] == 78 && packet[1] == 83 && packet[2] == 1 && packet[3] == 5 && (!(ServerMode.Ready || ServerMode.SteamAway && ServerAccess.Knows(from, packet)) || ServerAccess.Handle(from, packet, (int)len))) continue;
                if (!ours || packet[3] != 1)
                {
                    if (++ignored == 1 || ignored % 100 == 0)
                        ServerMode.Log($"Steam: ignored a packet from a player ({Mask(from)}) that is neither a hello nor a probe answer ({ignored} so far)");
                    continue;
                }
                // S09: no answer until every readiness check holds; a Steam login alone is not enough.
                if (!ServerMode.Ready)
                {
                    declined++;
                    if (declinedPlayers.Add(from))
                        ServerMode.Log($"Steam: hello from a player ({Mask(from)}) declined: the server is not ready ({ServerMode.StatusStep})");
                    // Step 18 (S44): it lets nobody in, but says what it waits for. One word, nothing about the session.
                    if (LoggedOn && ServerMode.Waits is { Length: > 0 } word) { waiting[BitConverter.ToUInt64(packet, 4)] = (from, UnityEngine.Time.realtimeSinceStartup); SayWaits(from, packet, 4, word); }
                    continue;
                }
                SteamAPI_ISteamNetworking_AcceptP2PSessionWithUser(net, from);
                var map = System.Text.Encoding.UTF8.GetBytes(ServerMode.Where ?? "?");
                int n = 20 + Math.Min(map.Length, 76);
                var reply = new byte[n];
                Array.Copy(packet, reply, 20); reply[3] = 2;
                Array.Copy(map, 0, reply, 20, n - 20);
                bool sent = SteamAPI_ISteamNetworking_SendP2PPacket(net, from, reply, (uint)n, 2, Channel);
                answered++;
                Probe(from);
                if (players.Add(from))
                    ServerMode.Log($"Steam: hello from a player ({Mask(from)}) through the server's own Steam ID; answered with the current map {ServerMode.Where}: {sent}");
            }
        }

        static readonly System.Collections.Generic.Dictionary<ulong, (ulong Player, float At)> waiting = new();   // attachments told so lately
        static void SayWaits(ulong to, byte[] attachment, int at, string word)
        {
            var text = System.Text.Encoding.UTF8.GetBytes(word);
            var b = new byte[12 + text.Length];
            b[0] = 78; b[1] = 83; b[2] = 1; b[3] = 23; Array.Copy(attachment, at, b, 4, 8); text.CopyTo(b, 12);
            Send(to, b);
        }

        static void Probe(ulong to)
        {
            float now = UnityEngine.Time.realtimeSinceStartup;
            if (probes.Count >= 64)
                foreach (var old in System.Linq.Enumerable.ToArray(probes)) if (now - old.Value.At > 10) probes.Remove(old.Key);
            if (probes.Count >= 64) return;
            // The first half repeats the attachment's name from the hello, so the log can tell attachments apart.
            var ask = new byte[20];
            Array.Copy(packet, ask, 12); ask[3] = 3;
            Array.Copy(Guid.NewGuid().ToByteArray(), 0, ask, 12, 8);
            probes[new Guid(new ReadOnlySpan<byte>(ask, 4, 16))] = (to, now);
            SteamAPI_ISteamNetworking_SendP2PPacket(net, to, ask, 20, 2, Channel);
        }

        static void ProbeAnswered(ulong from)
        {
            var key = new Guid(new ReadOnlySpan<byte>(packet, 4, 16));
            if (!probes.TryGetValue(key, out var asked) || asked.Player != from) return;
            probes.Remove(key);
            if (probed.Count < 256 && probed.Add(BitConverter.ToUInt64(packet, 4)))
                ServerMode.Log($"Steam: a player's game ({Mask(from)}) answered the server's probe after {UnityEngine.Time.realtimeSinceStartup - asked.At:F1} s: the link works both ways (attachment {probed.Count})");
        }

        // For P1's game (later the launcher) on the same PC: the ID the lobby must point to. Written at once and
        // retried until it holds (also when the profile moves to a slot session).
        internal static void WriteId()
        {
            idSynced = false; nextIdTry = 0;
            SyncId(UnityEngine.Time.realtimeSinceStartup);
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
                // An ID left by a server process that was killed belongs to that process: remove it before logging on.
                idSynced = false; nextIdTry = 0;
                SyncId(now);
                LogOn();
                started = now;
                nextLogon = now + FirstLogonLimit;
                ServerMode.Log($"Steam: game server started next to the game's own login, App ID {app}, ports {gamePort}/{queryPort}; logging on anonymously");
            }
            catch (Exception e) { Up = false; ServerMode.Log("Steam: game server could not start: " + e.Message); }
        }

        internal static void Stop()
        {
            if (!Up) return;
            if (ServerMode.HostingEnds)
                foreach (var w in waiting) if (UnityEngine.Time.realtimeSinceStartup - w.Value.At <= 15) SayWaits(w.Value.Player, BitConverter.GetBytes(w.Key), 0, "ended");
            LinkPulse.Stop(ServerMode.HostingEnds);
            if (ServerMode.HostingEnds && waiting.Count > 0) System.Threading.Thread.Sleep(100);
            Up = false;
            try { File.Delete(Path.Combine(ServerMode.Profile, "NoahServer-steam.txt")); } catch { }
            try { SteamGameServer_Shutdown(); } catch { }
        }
    }
}
