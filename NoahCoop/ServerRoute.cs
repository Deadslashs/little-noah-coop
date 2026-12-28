using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using UnityEngine;
using static NoahCoop.SteamLobbyApi;

namespace NoahCoop
{
    // v0.5.1-b step 04 (S09, S32, D7): the lobby leads to the co-op server.
    // P1's game: the launcher's Host Co-op leaves NoahCoop-hosting.txt, which names the server's heartbeat file. While
    // that heartbeat is fresh the game reads the server's current Steam ID from its profile and asks the server itself.
    // Only a server that answers (it answers only when ready) gets a lobby, and only its ID is written there. After a
    // crash the lobby names no server until the restarted one, which has a new ID, answers.
    // A joining game: reads the lobby without entering it, refuses a missing or malformed ID, and enters only after the
    // named server has answered. If the server stops answering or the lobby names another one, it starts again from
    // fresh lobby data. So an old ID never leads to an attachment.
    // It also asks that server for access (step 05, ServerAccess) and enters the lobby only once it may join.
    // The lobby only locates the server. In such a lobby neither game is the prototype's host and no game-to-game
    // session starts: Hosting and PlayingOnline stay false, whoever owns the lobby. Once its lobby leads to the server, a
    // game asks to come in and gets a slot in the server's world (step 06, ServerSlots).
    internal static partial class SteamLobby
    {
        const string RouteKey = "noah_route", ServerKey = "noah_server";
        const float AnswerLimit = 15, HeartbeatLimit = 10, LookupLimit = 20, WaitLimit = 180;

        static bool routeCall, serverLobby, leftByPlayer, attached, everAttached;
        static ulong joinTarget, named, staleId;
        static float joinStarted, nextRefresh, nextLook, nextHostRead, nextCreate, emptySince;
        static string said, refused, faultSaid;
        // P1's game: what it last wrote is only believed once the lobby itself reads back right (see Publish).
        const ulong Unwritten = ulong.MaxValue;
        static bool written;
        static ulong announced;
        static float nextWrite, routeSeen;
        static JoinCode hostAccess;

        // ---- The hosted server, as this PC's launcher left it ----
        static bool hosted, hostingEnded;
        static ulong hostedId;
        static string HostingFile => Path.Combine(BepInEx.Paths.ConfigPath, "NoahCoop-hosting.txt");

        static bool IsServerId(ulong id) => ((id >> 52) & 15) == 4 && (uint)id != 0;
        static string Short(ulong id) => $"type {(id >> 52) & 15}, ...{id % 10000:D4}";
        static void RouteLog(string text) => Plugin.L.LogInfo("[route] " + text);
        // A status the player sees, once per change.
        static void Say(string text) { if (said == text) return; said = text; Report(text); }

        static Dictionary<string, string> Fields(string file)
        {
            var d = new Dictionary<string, string>();
            using var f = new FileStream(file, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete);
            using var r = new StreamReader(f);
            for (string line; (line = r.ReadLine()) != null;)
            {
                int i = line.IndexOf('=');
                if (i > 0) d[line.Substring(0, i)] = line.Substring(i + 1).Trim();
            }
            return d;
        }

        static void ReadHosting(float now)
        {
            if (now < nextHostRead) return;
            nextHostRead = now + 1;
            bool was = hosted;
            hosted = false; hostedId = 0; hostingEnded = false;
            try
            {
                if (!File.Exists(HostingFile)) { hostingEnded = true; return; }
                if (!Fields(HostingFile).TryGetValue("heartbeat", out var heartbeat) || !File.Exists(heartbeat)) return;
                var beat = Fields(heartbeat);
                beat.TryGetValue("pid", out var pid);
                // A deliberate exit (Stop Hosting, the empty-session timeout) is recorded beside the heartbeat.
                var exit = Path.Combine(Path.GetDirectoryName(heartbeat), "NoahServer-exit.txt");
                if (File.Exists(exit) && Fields(exit).TryGetValue("pid", out var ended) && ended == pid) { hostingEnded = true; return; }
                if (!beat.TryGetValue("at", out var at) || !beat.TryGetValue("profile", out var profile) ||
                    !DateTime.TryParse(at, System.Globalization.CultureInfo.InvariantCulture, System.Globalization.DateTimeStyles.RoundtripKind, out var when) ||
                    Math.Abs((DateTime.UtcNow - when.ToUniversalTime()).TotalSeconds) > HeartbeatLimit) return;
                hosted = true;
                var idFile = Path.Combine(profile, "NoahServer-steam.txt");
                if (File.Exists(idFile) && ulong.TryParse(File.ReadAllText(idFile).Trim(), out var id) && IsServerId(id)) hostedId = id;
            }
            // Replaced or locked at this moment: keep the last answer until the next read a second later.
            catch (IOException) { hosted = was; hostedId = was ? RouteLink.Target : 0; }
            catch (UnauthorizedAccessException) { hosted = was; hostedId = was ? RouteLink.Target : 0; }
        }

        static bool Interfaces()
        {
            if (!SteamManager.Initialized) return false;
            mm = SteamNative.SteamAPI_SteamMatchmaking_v009();
            net = SteamNative.SteamAPI_SteamNetworking_v006();
            utils = SteamAPI_SteamUtils_v009();
            var user = SteamNative.SteamAPI_SteamUser_v020();
            if (mm == IntPtr.Zero || net == IntPtr.Zero || utils == IntPtr.Zero || user == IntPtr.Zero) return false;
            self = SteamNative.SteamAPI_ISteamUser_GetSteamID(user);
            return true;
        }

        // Starts looking for the server a lobby names (Join Friend and the in-game join panel).
        static void BeginJoin(ulong id)
        {
            RouteLink.Drop();
            joinTarget = id; joinStarted = Time.realtimeSinceStartup;
            nextCreate = nextRefresh = nextLook = routeSeen = 0; named = staleId = 0; attached = everAttached = false; said = refused = null;
            Plugin.L.LogInfo($"[online] Joining lobby {id}.");
            Say("Looking for the host's co-op server...");
        }

        // True when the server route owns the lobby this frame, so the prototype's own lobby code must not run.
        static bool RouteTick(bool host, bool leave)
        {
            float now = Time.realtimeSinceStartup;
            if (joinTarget != 0)
            {
                if (!Interfaces()) { Say("Steam is not ready."); return true; }
                if (leave) { LinkHold.End("the player left the co-op world"); RouteLink.Leave(); EndRoute("Left lobby."); return true; }
                GuestRoute(now);
                return true;
            }
            if (call != 0 && !routeCall) return false;                 // a prototype request is under way
            if (lobby != 0 && !serverLobby) return false;              // a prototype lobby
            ReadHosting(now);
            if (!hosted && !serverLobby && !routeCall) { if (RouteLink.Target != 0) RouteLink.Drop(); return false; }
            if (!Interfaces()) return true;
            if (host) { leftByPlayer = false; if (lobby == 0) Say("The co-op lobby opens as soon as the server is ready."); }
            if (leave && lobby != 0) { leftByPlayer = true; LinkHold.End("the player left the co-op world"); RouteLink.Leave(); EndRoute("Left lobby."); return true; }
            HostRoute(now);
            return true;
        }

        // Nobody is in a lobby that Steam dropped, not even this game. Its own method so the test driver can drop one.
        [System.Runtime.CompilerServices.MethodImpl(System.Runtime.CompilerServices.MethodImplOptions.NoInlining)]
        static int Members() => SteamAPI_ISteamMatchmaking_GetNumLobbyMembers(mm, lobby);

        static void EndRoute(string why)
        {
            if (lobby != 0) { SteamAPI_ISteamMatchmaking_LeaveLobby(mm, lobby); RouteLog($"left lobby {lobby}"); }
            RouteLink.Drop();
            lobby = joinTarget = named = 0; serverLobby = attached = false; said = null;
            // A request still under way answers later and is dropped there: its lobby is left again.
            if (why != null) Report(why);
        }

        // The answer to a create or enter request of the route. False while it is pending.
        static bool RouteResult(out ulong id, out uint status)
        {
            id = 0; status = 0;
            if (!SteamAPI_ISteamUtils_IsAPICallCompleted(utils, call, out var failed)) return false;
            bool created = callback == LobbyCreated;
            var result = new byte[created ? 16 : 24];
            bool ok = !failed && SteamAPI_ISteamUtils_GetAPICallResult(utils, call, result, result.Length, callback, out failed) && !failed;
            call = 0; routeCall = false;
            if (!ok) return true;
            status = BitConverter.ToUInt32(result, created ? 0 : 16);
            if (status == 1) id = BitConverter.ToUInt64(result, created ? 8 : 0);
            return true;
        }

        // ---- P1's game ----
        static void HostRoute(float now)
        {
            if (routeCall)
            {
                if (!RouteResult(out ulong made, out uint status)) return;
                if (made == 0) { RouteLog($"Steam did not create the lobby (status {status}); trying again in 10 s"); nextCreate = now + 10; return; }
                if (callback != LobbyCreated || leftByPlayer) { SteamAPI_ISteamMatchmaking_LeaveLobby(mm, made); return; }
                lobby = made; serverLobby = true; hosting = false; emptySince = nextLook = nextWrite = 0; nextRefresh = now + 10;
                named = Unwritten; announced = 0; written = everAttached = false; faultSaid = null;
                RouteLog($"lobby {lobby} created: friends only, {SteamAPI_ISteamMatchmaking_GetLobbyMemberLimit(mm, lobby)} slots, for the co-op server");
            }
            // Step 13 (S32): the server's ID and the lobby only lead to the server. While Steam is away the ID is gone, but a link that
            // works is kept, and one that failed has its ten seconds (step 12). Another ID means that the old one is over: that
            // failed link cannot come back, so this game connects to the current ID at once.
            if (hostedId != RouteLink.Target && !RouteLink.Alive && !(hostedId == 0 && RouteLink.Cut)) { if (hostedId == 0) RouteLink.Drop(); else RouteLink.Aim(hostedId, now); }
            RouteLink.WantIn = !leftByPlayer && (lobby != 0 || RouteLink.Placed);
            RouteLink.Tick(now);
            if (RouteLink.Access != hostAccess)
            {
                hostAccess = RouteLink.Access;
                if (hostAccess > JoinCode.Checking && hostAccess != JoinCode.NoSave) Report(RouteLink.Explain());
            }
            bool answers = hosted && hostedId != 0 && hostedId == RouteLink.Target && RouteLink.Answering(now);
            // Step 18: a server that waits for P1's decision says so itself. The lobby leads P2 to it, so P2 hears why; a new lobby waits for a ready one.
            bool held = hosted && hostedId != 0 && hostedId == RouteLink.Target && HostDecision.Held(now);
            if (lobby != 0) answers |= held;
            if (lobby == 0)
            {
                if (!answers || leftByPlayer || now < nextCreate) return;
                callback = LobbyCreated; nextCreate = now + 10;
                call = SteamAPI_ISteamMatchmaking_CreateLobby(mm, 1, 2);   // friends only: P1 and P2 (D7)
                routeCall = call != 0;
                return;
            }
            if (now < nextLook) return;
            nextLook = now + 0.5f;
            if (hostingEnded) { LinkHold.End("hosting has ended"); EndRoute("Hosting has ended. The co-op lobby is closed."); return; }
            // Steam drops lobbies when its service goes away (S32): make a new one once the server answers again.
            if (Members() == 0)
            {
                if (emptySince == 0) emptySince = now;
                else if (now - emptySince > 5) { { RouteLog($"lobby {lobby} no longer exists; a new one follows"); if (RouteLink.Placed) { lobby = named = 0; serverLobby = false; said = null; } else EndRoute(null); } }
                return;
            }
            emptySince = 0;
            // Steam's own copy, so a write that was taken here but never arrived is seen too.
            if (now >= nextRefresh) { nextRefresh = now + 10; SteamAPI_ISteamMatchmaking_RequestLobbyData(mm, lobby); }

            // Every look compares the lobby itself with what it should say, whatever was written before.
            ulong want = answers ? hostedId : 0;
            string fault = Fault(want);
            if (fault != null)
            {
                if (named == want && now < nextWrite) return;
                if (named == want && faultSaid == null) RouteLog($"the lobby is wrong: {fault}; writing it again");
                nextWrite = now + 2;
                NameServer(want);
                fault = Fault(want);
                if (fault != null)
                {
                    if (faultSaid != fault) { faultSaid = fault; RouteLog($"Steam did not take the lobby's server: {fault}; trying again every 2 s"); }
                    announced = 0;
                    Say(want == 0 ? "The co-op server is not answering. Waiting for it..." : "Steam has not updated the co-op lobby yet. Trying again...");
                    return;
                }
                RouteLog(want == 0 ? "the lobby names no server now" : $"the lobby names the server {Short(want)}; it reads back True");
            }
            faultSaid = null;
            if (held) { announced = 0; return; }
            if (want == 0) { announced = 0; Say(hostedId == 0 && RouteLink.Alive ? SteamAwayText : "The co-op server is not answering. Waiting for it..."); }
            else if (announced != want)
            {
                announced = want;
                Say(everAttached ? "The co-op server is back. The lobby leads to it again." : "Co-op lobby ready. Press F7 for the lobby ID.");
                everAttached = true;
            }
            // Then what is new in the world itself: a refusal, or the guest coming and going.
            if (HostDecision.Speaks) return;
            string party = RouteLink.Admission == JoinCode.Admitted ? RouteLink.Party : RouteLink.Admission.ToString();
            bool admitted = RouteLink.Admission == JoinCode.Admitted, ready = RouteLink.GuestReady, inRun = RouteLink.InRun;
            if (party != hostParty)
            {
                if (admitted)
                {
                    if (party == "1,2") Say(ready && !inRun ? "Your friend is in the co-op world as P2 and is ready." : "Your friend is in the co-op world as P2."); else said = null;   // RouteLink.News tells why it is not
                }
                else if (RouteLink.Admission > JoinCode.Admitted) Say(RouteLink.ExplainAdmission());
            }
            else if (inRun != hostInRun) Say(inRun ? "The co-op run has started." : "The co-op world is back in town.");
            else if (ready != hostReady && admitted && !inRun) Say(ready ? "Your friend is ready." : "Your friend is not ready yet.");
            hostParty = party; hostReady = ready; hostInRun = inRun;
        }
        const string SteamAwayText = "The co-op server lost Steam. You can play on. Nobody can join until Steam is back.";
        // What P1's game tells the server, so that P2 can follow to a new lobby.
        internal static bool LeadsHost => joinTarget == 0;   // P1's game
        internal static ulong LedLobby => serverLobby && joinTarget == 0 ? lobby : 0;
        static string hostParty;
        static bool hostReady, hostInRun;

        // The panel's ready button (P2, in town) and what it says about P2 (both).
        internal static bool CanReady => lobby != 0 && RouteLink.Admission == JoinCode.Admitted && RouteLink.Slot == 2 && !RouteLink.InRun;
        static string ReadyLine => RouteLink.Admission != JoinCode.Admitted ? "" : RouteLink.InRun ? "A run is under way."
            : RouteLink.HostAway ? (RouteLink.GuestReady ? "You are ready. The host is away. Only the host can start the run." : "The host is away. You can already get ready.")
            : RouteLink.Slot == 2 ? (RouteLink.GuestReady ? "You are ready. The host starts the run." : "Tell the host when you are ready. The host can start at any time.")
            : RouteLink.Party != "1,2" ? "You can start a run alone." : RouteLink.GuestReady ? "Your friend is ready." : "Your friend is not ready yet. You can still start.";

        // What is wrong with the lobby when it should name this server (zero: none), or null.
        static string Fault(ulong want)
        {
            if (named != want) return "not written yet";
            if (!written) return "Steam refused the write";
            var p = SteamAPI_ISteamMatchmaking_GetLobbyData(mm, lobby, RouteKey);
            if (p == IntPtr.Zero || System.Runtime.InteropServices.Marshal.PtrToStringUTF8(p) != "server") return "its route mark is missing";
            ulong id = ReadNamed(lobby, out var why);
            if (id == want && (want != 0 || why == "missing")) return null;
            return id != 0 ? "it names another server" : $"its server ID is {why}";
        }

        // The ID is written twice, as the lobby's game server and as data: a reader takes it only while both agree,
        // so it never uses one half of a change. Zero names no server.
        static void NameServer(ulong id) { named = id; written = Publish(id); }

        // Its own method so the test driver can refuse the write, as Steam may.
        [System.Runtime.CompilerServices.MethodImpl(System.Runtime.CompilerServices.MethodImplOptions.NoInlining)]
        static bool Publish(ulong id)
        {
            bool ok = SteamAPI_ISteamMatchmaking_SetLobbyData(mm, lobby, ServerKey, "none");
            SteamAPI_ISteamMatchmaking_SetLobbyGameServer(mm, lobby, 0, 0, id);
            ok &= SteamAPI_ISteamMatchmaking_SetLobbyData(mm, lobby, RouteKey, "server");
            if (id != 0) ok &= SteamAPI_ISteamMatchmaking_SetLobbyData(mm, lobby, ServerKey, id.ToString());
            return ok;
        }

        // The server a lobby names, or 0 with the reason.
        static ulong ReadNamed(ulong from, out string why)
        {
            string text = SteamAPI_ISteamMatchmaking_GetLobbyData(mm, from, ServerKey) is var p && p != IntPtr.Zero
                ? System.Runtime.InteropServices.Marshal.PtrToStringUTF8(p) : null;
            bool has = SteamAPI_ISteamMatchmaking_GetLobbyGameServer(mm, from, out _, out _, out ulong id) && id != 0;
            why = null;
            if (string.IsNullOrEmpty(text) || text == "none") { why = "missing"; return 0; }
            if (!ulong.TryParse(text, out var said) || !IsServerId(said)) { why = "malformed"; return 0; }
            if (!has || id != said) { why = "changing"; return 0; }
            return id;
        }

        // ---- A joining game ----
        static void GuestRoute(float now)
        {
            if (routeCall)
            {
                if (!RouteResult(out ulong entered, out uint status)) return;
                if (entered == 0 && RouteLink.Placed) { RouteLog($"the host's lobby was not entered (status {status}); trying again in 10 s"); nextCreate = now + 10; return; }
                // Steam itself failed to answer, which says nothing about the lobby (step 13; seen once without any outage).
                if (entered == 0 && status == 0 && now - joinStarted <= WaitLimit) { RouteLog("Steam did not answer the request to enter the lobby; trying again in 5 s"); Say("Steam did not answer. Trying again..."); nextCreate = now + 5; return; }
                if (entered == 0)
                {
                    EndRoute(status == 2 ? "Join failed. Lobby no longer exists. Ask for a fresh ID." : status == 4 ? "Join failed. The lobby is full." : $"Join failed (Steam status {status}).");
                    return;
                }
                if (entered != joinTarget) { SteamAPI_ISteamMatchmaking_LeaveLobby(mm, entered); return; }
                lobby = entered; serverLobby = true; hosting = false;
                RouteLog($"entered lobby {lobby}, {SteamAPI_ISteamMatchmaking_GetNumLobbyMembers(mm, lobby)} of {SteamAPI_ISteamMatchmaking_GetLobbyMemberLimit(mm, lobby)} members");
            }
            RouteLink.WantIn = attached;
            RouteLink.Tick(now);
            // Step 13: Steam drops lobbies in an outage. P1's game makes a new one, whose ID comes over the working link; this
            // game enters it, and enters the same one again when only its own Steam was away.
            if (attached && RouteLink.Alive)
            {
                bool gone = lobby != 0 && Members() == 0;
                if (!gone) emptySince = 0; else if (emptySince == 0) emptySince = now;
                bool moved = RouteLink.HostLobby != 0 && RouteLink.HostLobby != joinTarget;
                if (moved || (gone && now - emptySince > 5))
                {
                    RouteLog(moved ? $"the host's game leads a new lobby, {RouteLink.HostLobby}; following it" : $"no longer in lobby {lobby}; entering it again");
                    if (lobby != 0) SteamAPI_ISteamMatchmaking_LeaveLobby(mm, lobby);
                    if (moved) joinTarget = RouteLink.HostLobby;
                    lobby = 0; serverLobby = false; emptySince = nextRefresh = nextCreate = 0;
                }
            }
            if (now >= nextRefresh) { nextRefresh = now + 2; SteamAPI_ISteamMatchmaking_RequestLobbyData(mm, joinTarget); }
            if (now < nextLook) return;
            nextLook = now + 0.25f;

            var data = SteamAPI_ISteamMatchmaking_GetLobbyData(mm, joinTarget, RouteKey);
            string route = data == IntPtr.Zero ? "" : System.Runtime.InteropServices.Marshal.PtrToStringUTF8(data);
            if (route == "direct" && lobby == 0)
            {
                // A lobby made with F7 and no server: the two-game prototype, as before.
                ulong id = joinTarget;
                EndRoute(null);
                RouteLog("the lobby was made for the two-game prototype, without a server");
                callback = LobbyEntered; call = SteamAPI_ISteamMatchmaking_JoinLobby(mm, id);
                Report(call == 0 ? "Steam rejected the lobby request." : "Waiting for Steam.");
                return;
            }
            // Step 12: the lobby only leads to the server. A link that works is kept whatever the lobby says for the moment:
            // when P1's own link is lost, P1's game takes the server's ID out of the lobby, and P2 plays on (S12, S51).
            // One that failed has its ten seconds, unless the lobby names another server by now (step 13).
            bool alive = attached && RouteLink.Alive, trying = attached && RouteLink.Cut;
            if (route != "server" && !alive && !trying)
            {
                if (everAttached) Lost("the lobby is gone");
                if (now - Math.Max(joinStarted, routeSeen) > LookupLimit)
                {
                    RouteLog("refused: Steam knows no such lobby, or it names no route");
                    EndRoute("No co-op server found. The lobby is closed or was made by another mod version. Ask for a fresh ID.");
                }
                return;
            }

            routeSeen = now;
            string why = null;
            ulong server = alive ? RouteLink.Target : ReadNamed(joinTarget, out why);
            if (server == 0 && trying) server = RouteLink.Target;
            if (server == 0)
            {
                Lost($"the lobby's server ID is {why}");
                if (refused != why) { refused = why; RouteLog($"refused: the lobby's server ID is {why}"); }
                if (RouteLink.Target != 0) RouteLink.Drop();
                Say("The host's co-op server is not ready yet. Waiting for it...");
                if (!everAttached && now - joinStarted > WaitLimit) EndRoute("The host's co-op server did not become ready. Try again later.");
                return;
            }
            refused = null;
            if (server != RouteLink.Target)
            {
                if (RouteLink.Target != 0) Lost("the lobby names another server");
                RouteLog($"the lobby names the server {Short(server)}; asking it");
                RouteLink.Aim(server, now);
            }
            // Step 18 (S44): it waits for the host's decision and says so (HostDecision). However long that takes, P2 may wait.
            if (!alive && !trying && HostDecision.Held(now)) { Lost("the server waits for the host's decision"); joinStarted = now; return; }
            if (!alive && !trying && !RouteLink.Answering(now))
            {
                Lost("the server stopped answering");
                if (RouteLink.Waited(now) > AnswerLimit && staleId != server)
                {
                    staleId = server;
                    RouteLog($"refused: the named server {Short(server)} does not answer (an old ID, or not ready)");
                    Say("The host's co-op server does not answer. Checking the lobby again...");
                }
                if (!everAttached && now - joinStarted > WaitLimit) EndRoute("The host's co-op server does not answer. Try again later.");
                return;
            }
            // Reaching the server is not permission: a lobby ID alone lets nobody in (S33).
            var access = RouteLink.Access;
            if (access != JoinCode.Allowed)
            {
                if (access == JoinCode.None) return;
                Lost("the server no longer lets this game join");
                if (JoinTerms.Final(access) || (!everAttached && now - joinStarted > WaitLimit)) { EndRoute(RouteLink.Explain()); return; }
                Say(RouteLink.Explain());
                return;
            }
            if (attached && (lobby != 0 || now < nextCreate))
            {
                if (HostDecision.Speaks || RouteLink.Admission == JoinCode.Admitted && PauseVote.Speaks) return;
                if (RouteLink.Admission == JoinCode.Admitted)
                    Say(RouteLink.InRun ? "The co-op run has started."
                        : RouteLink.HostAway ? (RouteLink.GuestReady ? "You are ready. Only the host can start the run, and the host is away." : $"You are in the co-op world as P{RouteLink.Slot}. The host is away. Press F6 when ready.")   // step 14 (S13)
                        : RouteLink.GuestReady ? "You are ready. The host starts the run." : $"You are in the co-op world as P{RouteLink.Slot}. Press F6 when ready.");
                else if (RouteLink.Admission > JoinCode.Admitted) Say(RouteLink.ExplainAdmission());
                return;
            }
            if (lobby == 0)
            {
                if (now < nextCreate) return;
                callback = LobbyEntered;
                call = SteamAPI_ISteamMatchmaking_JoinLobby(mm, joinTarget);
                routeCall = call != 0;
                if (!routeCall && attached) nextCreate = now + 10;
                else if (!routeCall) EndRoute("Steam rejected the lobby request.");
                return;
            }
            if (attached) return;
            attached = everAttached = true; staleId = 0;
            RouteLog($"attached to the server {Short(server)} through lobby {lobby}; its world is at {RouteLink.Where}");
            ClosePanel();
            Say("Found the host's co-op server.");
        }

        static void Lost(string why)
        {
            if (!attached) return;
            attached = false;
            RouteLog($"detached: {why}; reading the lobby again");
        }
    }

    // The probe both ways between a player's game and the server, on the server's channel (see ServerSteam):
    // hello -> answer, and the server's own probe -> this game's answer. Each hello carries 8 bytes that name this
    // attachment and a counter; only answers from the server asked, to this attachment, count.
    internal static class RouteLink
    {
        const int Channel = 90;
        static readonly byte[] buffer = new byte[32768];   // the server's enemy list is the longest (v0.5.2-b step 04)
        static readonly byte[] hello = new byte[20];
        static IntPtr net;
        static float aimedAt, answeredAt, nextSend;
        static long count;
        static bool probed;
        // Step 05: this game's request for access and the server's last answer.
        [System.Runtime.InteropServices.DllImport("steam_api64")] static extern uint SteamAPI_ISteamUser_GetAuthSessionTicket(IntPtr user, [System.Runtime.InteropServices.Out] byte[] ticket, int max, out uint size);
        [System.Runtime.InteropServices.DllImport("steam_api64")] static extern void SteamAPI_ISteamUser_CancelAuthTicket(IntPtr user, uint handle);
        static uint ticketHandle;
        static byte[] ticket;
        static float nextAsk, nextTicket;
        static Dictionary<string, string> host = new();
        internal static JoinCode Access { get; private set; }
        // Step 06: this game wants a slot, the server's last answer, the slot it has (0: none) and which slots have a player.
        internal static bool WantIn;
        internal static JoinCode Admission { get; private set; }
        internal static int Slot { get; private set; }
        internal static string Party { get; private set; } = "";
        static byte partyMask;
        internal static bool TakesPart(int slot) => Admission == JoinCode.Admitted && slot is 1 or 2 && (partyMask & (1 << slot)) != 0;
        // Step 14 (S12, S13): this is P2's game and P1 takes no part, so P2 leads but cannot start a run.
        internal static bool HostAway => Admission == JoinCode.Admitted && Slot == 2 && Party.Length > 0 && !Party.Split(',').Contains("1");
        // ---- Step 12 (S51): the link itself, by the pulses of both sides (LinkPulse) ----
        // place: the slot this game has or keeps, also while it waits to come in. Cut: the server cannot be reached.
        static int place, tries;
        static float cutAt;
        static string otherWas;
        internal static int Place => place;
        internal static bool Cut { get; private set; }
        internal static bool Alive => Target != 0 && place != 0 && !Cut && LinkPulse.Of(place) is { Heard: true, Down: false };
        // This game has a place in the server's world and its link works, or may still come back.
        internal static bool Placed => Alive || Cut;
        internal static ulong HostLobby { get; private set; }
        static void Link(float now)
        {
            if (place == 0) { if (WantIn && Access == JoinCode.Allowed) LinkPulse.Ask(net, Target, BitConverter.ToUInt64(hello, 4)); return; }
            // The server says that this game may not join (another game of the same account replaced it, say): there is no
            // link to lose any more, and connecting anew would take the place back from that other game.
            if (Access > JoinCode.Checking && Access != JoinCode.Allowed) { Unlink(); return; }
            LinkPulse.Follow(net, false, place, Target, BitConverter.ToUInt64(hello, 4), Admission == JoinCode.Admitted ? LinkState.Playing : LinkState.Waiting);
            var l = LinkPulse.Of(place);
            if (l.Says == LinkState.Leaving)
            {
                Plugin.L.LogInfo("[link] the server says that hosting has ended");
                Unlink(); Out();
                LinkHold.End("hosting has ended");
                SteamLobby.Report("The host has stopped hosting.");
                return;
            }
            if (!Cut)
            {
                if (!l.Down) return;
                Cut = true; cutAt = now; tries = 0; nextSend = 0; startId = 0; wantReady = null; PauseVote.Drop(); ServerEnemies.Forget();   // what was asked before the link failed is not asked again after it
                Plugin.L.LogInfo($"[link] lost: {(l.Age > LinkPulse.LostAfter ? $"nothing heard from the server for {l.Age:F1} s" : $"the server has not heard this game for {l.Deaf:F1} s")}; trying again for {LinkPulse.Keep:F0} s");
                LinkHold.Begin("Connection to the co-op server lost. Trying again...");
                return;
            }
            if (now - cutAt >= LinkPulse.Keep)   // the deadline first, as on the server
            {
                Plugin.L.LogInfo($"[link] not back within {now - cutAt:F1} s and {tries} tries; closed. This game connects anew");
                LinkHold.Say("The co-op server cannot be reached. Still trying. Give Up leaves the run.");
                Drop();
                return;
            }
            if (l.Up && l.Says != LinkState.Lost)
            {
                Cut = false; nextAsk = 0;
                bool playing = l.Says == LinkState.Playing;
                Plugin.L.LogInfo($"[link] back after {now - cutAt:F1} s and {tries} tries; the server says: {l.Says}");
                if (playing) { LinkHold.End("the connection is back"); SteamLobby.Report("The connection to the co-op server is back."); }
                else { Admission = JoinCode.Reserved; Slot = 0; LinkHold.Say(ExplainAdmission()); }
            }
        }
        static void Unlink() { LinkPulse.Forget(place != 0 ? place : 3); place = 0; Cut = false; otherWas = null; ServerEnemies.Forget(); }
        // The game closes: the server is told, so it need not wait for the link to come back.
        internal static void Quit()
        {
            try { Leave(); LinkPulse.Stop(true); }
            catch (Exception e) { Plugin.L.LogWarning("[link] closing: " + e.Message); }
        }
        // What became of the other player, from the server's lines.
        static void News(Dictionary<string, string> told, string party, bool inRun)
        {
            int other = 3 - Slot; bool host = other == 1;
            bool Has(string list) => list.Split(',').Contains(other.ToString());
            string now = Has(party) ? "in" : Has(JoinTerms.Get(told, "lost")) ? "lost" : Has(JoinTerms.Get(told, "waiting")) ? "waiting" : "away", was = otherWas;
            otherWas = now;
            if (was == null || was == now) return;
            string who = host ? "The host" : "Your friend", lead = JoinTerms.Get(told, "leader") == Slot.ToString() && host ? " You lead for now." : "";
            Plugin.L.LogInfo($"[link] P{other}: {was} -> {now}; leader P{JoinTerms.Get(told, "leader")}");
            if (now == "lost") SteamLobby.Notice($"{who} lost connection.{lead}");
            else if (now == "waiting") SteamLobby.Notice($"{who} is connected again and waits to come in.");
            else if (now == "in") { if (host) SteamLobby.Notice("The host is back and leads again."); }
            else if (was == "in") SteamLobby.Report($"{who} left the co-op world.{lead}");
            else SteamLobby.Report(inRun ? $"{who} did not come back. The place is kept." : $"{who} did not come back.");
        }
        internal static string ExplainAdmission() => JoinTerms.Explain(Admission, JoinTerms.Read(Request() ?? ""), host);
        // Movement (step 09, PlayerLink): a packet that names this attachment, and sending it.
        internal static void Sign(byte[] b, byte type) { Array.Copy(hello, b, 12); b[3] = type; }
        [System.Runtime.CompilerServices.MethodImpl(System.Runtime.CompilerServices.MethodImplOptions.NoInlining)]   // the test driver delays it
        internal static void Post(byte[] b, bool reliable) => Transmit(b, b.Length, reliable);
        // Everything this game sends to the server, but its pulses. Its own method so the test driver can cut the link.
        [System.Runtime.CompilerServices.MethodImpl(System.Runtime.CompilerServices.MethodImplOptions.NoInlining)]
        static bool Transmit(byte[] b, int size, bool reliable) => SteamAPI_ISteamNetworking_SendP2PPacket(net, Target, b, (uint)size, reliable ? 2 : 0, Channel);
        [System.Runtime.CompilerServices.MethodImpl(System.Runtime.CompilerServices.MethodImplOptions.NoInlining)]
        static void Moved(byte[] b, int size) => PlayerLink.Receive(b, size);
        static void Out() { Admission = JoinCode.None; Slot = 0; Party = ""; partyMask = 0; GuestReady = InRun = false; wantReady = null; startId = 0; wait = 0; HostLobby = 0; PauseVote.Forget(); HostDecision.Forget(); }
        // Step 07: whether P2 says it is ready, the number of runs the server has started and whether one is on.
        internal static bool GuestReady { get; private set; }
        internal static bool InRun { get; private set; }
        static int run, wait, startWait, startTries;   // startWait: the waiting period P1 knew of when giving the command; tries repeat it unchanged
        static bool? wantReady;
        static long startId;
        static float nextReady, nextStart;
        internal static void SetReady(bool ready) { if (Slot == 2 && !InRun) { wantReady = ready; nextReady = 0; } }
        static int failedStarts;
        internal static void StartRun()
        {
            if (startId != 0) return;   // the last one is still unanswered
            startId = ++count; startWait = wait; startTries = 0; nextStart = 0;
        }
        static byte[] Command(byte type, long id, int runs, int size)
        {
            var b = new byte[size];
            Array.Copy(hello, b, 12); b[3] = type; BitConverter.GetBytes(id).CopyTo(b, 12); BitConverter.GetBytes(runs).CopyTo(b, 20);
            return b;
        }
        // Its own method so the test driver can deliver a command late.
        [System.Runtime.CompilerServices.MethodImpl(System.Runtime.CompilerServices.MethodImplOptions.NoInlining)]
        static void SendCommands(float now)
        {
            if (HostDecision.Due(now, out int fault)) Transmit(Command(22, ++count, fault, 24), 24, true);
            if (Admission != JoinCode.Admitted) return;
            if (wantReady is { } ready)
            {
                if (ready == GuestReady) wantReady = null;
                else if (now >= nextReady) { nextReady = now + 3; var b = Command(10, ++count, run, 25); b[24] = (byte)(ready ? 1 : 0); Transmit(b, 25, true); }
            }
            if (PauseVote.Due(now, out bool yes, out int vote)) { var b = Command(21, ++count, vote, 25); b[24] = (byte)(yes ? 1 : 0); Transmit(b, 25, true); }
            if (startId == 0 || now < nextStart) return;
            if (startTries++ == 3) { startId = 0; SteamLobby.Report("The co-op server did not answer. Try again."); return; }
            nextStart = now + 3;
            Transmit(Command(11, startId, startWait, 24), 24, true);
        }
        internal static string Explain() => Access == JoinCode.Allowed ? "You may join this co-op world." : JoinTerms.Explain(Access, JoinTerms.Read(Request() ?? ""), host);
        internal static ulong Target { get; private set; }
        internal static string Where { get; private set; }

        internal static bool Answering(float now) => Target != 0 && answeredAt > 0 && now - answeredAt <= 15;
        internal static float Waited(float now) => now - Math.Max(aimedAt, answeredAt);

        internal static void Aim(ulong server, float now)
        {
            Drop();
            Target = server; aimedAt = now; nextSend = 0;
            hello[0] = 78; hello[1] = 83; hello[2] = 1; hello[3] = 1;
            Array.Copy(Guid.NewGuid().ToByteArray(), 0, hello, 4, 8);
        }

        internal static void Drop()
        {
            if (Target != 0 && net != IntPtr.Zero) SteamAPI_ISteamNetworking_CloseP2PChannelWithUser(net, Target, Channel);
            Target = 0; answeredAt = 0; count = 0; probed = false; Where = null;
            // Steam tells the server that a ticket was cancelled by account only, which would knock out the newer connection
            // that replaced this one. Such a ticket no longer opens anything, so it is left to end with the game.
            if (Access == JoinCode.Replaced) { ticketHandle = 0; ticket = null; }
            Access = JoinCode.None; nextAsk = nextTicket = 0;
            WantIn = false; Out(); Unlink();
            CancelTicket();
        }

        // The player leaves on purpose, so the server need not wait for silence.
        internal static void Leave()
        {
            WantIn = false;
            if (Target == 0 || net == IntPtr.Zero || Admission == JoinCode.None) return;
            Ask(9);
            Plugin.L.LogInfo("[route] told the server that this game leaves");
            Out(); Unlink();
        }
        static void Ask(byte type)
        {
            var b = new byte[20];
            Array.Copy(hello, b, 20); b[3] = type;
            Transmit(b, 20, true);
        }

        static void CancelTicket()
        {
            if (ticketHandle != 0 && SteamNative.SteamAPI_SteamUser_v020() is var user && user != IntPtr.Zero) SteamAPI_ISteamUser_CancelAuthTicket(user, ticketHandle);
            ticketHandle = 0; ticket = null;
        }

        // What this game says about itself; the test driver changes it to stand for other versions and players.
        [System.Runtime.CompilerServices.MethodImpl(System.Runtime.CompilerServices.MethodImplOptions.NoInlining)]
        static string Request() => JoinTerms.Versions() is { } versions ? $"{versions}\ntutorial={JoinTerms.OwnTutorial()}" : null;

        // Asked every second until allowed (and in, once this game wants in), then every 3 s: P1 may take an invitation back.
        static void Ask(float now)
        {
            if (now < nextAsk || Request() is not { } text) return;
            nextAsk = now + (Access == JoinCode.Allowed && (!WantIn || Admission == JoinCode.Admitted) ? 3 : 1);
            if ((ticket == null || Access == JoinCode.Identity) && now >= nextTicket)
            {
                nextTicket = now + 5;
                CancelTicket();
                var user = SteamNative.SteamAPI_SteamUser_v020();
                var bytes = new byte[1024];
                uint size = 0;
                if (user != IntPtr.Zero) ticketHandle = SteamAPI_ISteamUser_GetAuthSessionTicket(user, bytes, bytes.Length, out size);
                if (ticketHandle != 0) { ticket = new byte[size]; Array.Copy(bytes, ticket, (int)size); }
            }
            if (ticket == null) return;
            if (SteamLobby.LedLobby != 0) text += "\nlobby=" + SteamLobby.LedLobby;
            var lines = System.Text.Encoding.UTF8.GetBytes(text);
            var ask = new byte[14 + ticket.Length + lines.Length];
            Array.Copy(hello, ask, 12); ask[3] = 5;
            BitConverter.GetBytes((ushort)ticket.Length).CopyTo(ask, 12);
            ticket.CopyTo(ask, 14); lines.CopyTo(ask, 14 + ticket.Length);
            Transmit(ask, ask.Length, true);
            if (Access == JoinCode.Allowed && WantIn) Ask(7);   // right behind it, so the server judges what this game says now
        }

        // Its own method so the test driver can sort packets when two test games share one Steam account.
        [System.Runtime.CompilerServices.MethodImpl(System.Runtime.CompilerServices.MethodImplOptions.NoInlining)]
        static bool Receive(out uint size, out ulong from) =>
            SteamAPI_ISteamNetworking_ReadP2PPacket(net, buffer, (uint)buffer.Length, out size, out from, Channel);

        internal static void Tick(float now)
        {
            if (Target == 0) return;
            net = SteamNative.SteamAPI_SteamNetworking_v006();
            if (net == IntPtr.Zero) return;
            for (int i = 0; i < 64 && Receive(out uint size, out ulong from); i++)
            {
                if (from == Target && size > 20 && buffer[0] == 78 && buffer[1] == 83 && buffer[2] == 1 && buffer[3] is 14 or 15 or 17 or 30)
                {
                    if (buffer.AsSpan(4, 8).SequenceEqual(hello.AsSpan(4, 8))) Moved(buffer, (int)size);
                    continue;
                }
                if (from == Target && size > 13 && buffer[0] == 78 && buffer[1] == 83 && buffer[2] == 1 && buffer[3] == 6 && buffer.AsSpan(4, 8).SequenceEqual(hello.AsSpan(4, 8)))
                {
                    host = JoinTerms.Read(System.Text.Encoding.UTF8.GetString(buffer, 13, (int)size - 13));
                    var code = (JoinCode)buffer[12];
                    if (code != JoinCode.Allowed) Out();
                    if (code != Access) { Access = code; if (code != JoinCode.Checking) Plugin.L.LogInfo($"[route] the server says: {code}"); }
                    continue;
                }
                if (from == Target && size >= ServerEnemies.Head && buffer[0] == 78 && buffer[1] == 83 && buffer[2] == 1 && buffer[3] == 24)
                {
                    if (buffer.AsSpan(4, 8).SequenceEqual(hello.AsSpan(4, 8))) ServerEnemies.Receive(buffer, (int)size);
                    continue;
                }
                if (from == Target && size >= 26 && buffer[0] == 78 && buffer[1] == 83 && buffer[2] == 1 && buffer[3] == 26)   // enemy actions (v0.5.2-b step 05)
                {
                    if (buffer.AsSpan(4, 8).SequenceEqual(hello.AsSpan(4, 8))) EnemyPuppet.Receive(buffer, (int)size);
                    continue;
                }
                if (from == Target && size == EnemyPuppet.ReactionSize && buffer[0] == 78 && buffer[1] == 83 && buffer[2] == 1 && buffer[3] == 31)   // enemy reactions (v0.5.2-b step 11)
                {
                    if (buffer.AsSpan(4, 8).SequenceEqual(hello.AsSpan(4, 8))) EnemyPuppet.ReceiveReaction(buffer, (int)size);
                    continue;
                }
                if (from == Target && size == 16 && buffer[0] == 78 && buffer[1] == 83 && buffer[2] == 1 && buffer[3] == 19)
                {
                    if (buffer.AsSpan(4, 8).SequenceEqual(hello.AsSpan(4, 8))) ServerEncounters.Answered(BitConverter.ToUInt32(buffer, 12));
                    continue;
                }
                if (from == Target && size == 24 && buffer[0] == 78 && buffer[1] == 83 && buffer[2] == 1 && buffer[3] == 12 && buffer.AsSpan(4, 8).SequenceEqual(hello.AsSpan(4, 8)))
                {
                    if (startId == 0 || BitConverter.ToInt64(buffer, 12) != startId) continue;
                    startId = 0;
                    Plugin.L.LogInfo($"[route] the server's answer to the start command: {(StartCode)buffer[20]}");
                    SteamLobby.Report(RunStart.Explain((StartCode)buffer[20]));
                    continue;
                }
                if (from == Target && size >= 24 && buffer[0] == 78 && buffer[1] == 83 && buffer[2] == 1 && buffer[3] == 8 && buffer.AsSpan(4, 8).SequenceEqual(hello.AsSpan(4, 8)))
                {
                    if (!WantIn) continue;   // answered after this game left
                    var code = (JoinCode)buffer[12];
                    var told = JoinTerms.Read(System.Text.Encoding.UTF8.GetString(buffer, 14, (int)size - 14).TrimEnd('\0'));
                    string party = JoinTerms.Get(told, "players");
                    bool ready = JoinTerms.Get(told, "ready") == "2", inRun = JoinTerms.Get(told, "world") == "run";
                    int.TryParse(JoinTerms.Get(told, "run"), out int runs);
                    if (int.TryParse(JoinTerms.Get(told, "place"), out int kept) && kept != 0) place = kept;
                    int.TryParse(JoinTerms.Get(told, "wait"), out wait);
                    HostLobby = ulong.TryParse(JoinTerms.Get(told, "lobby"), out ulong led) ? led : 0;
                    int.TryParse(JoinTerms.Get(told, "failed"), out int failed);
                    if (Admission == JoinCode.Admitted && failed > failedStarts) SteamLobby.Report("The run could not start: the server could not save who plays it. Try again.");
                    failedStarts = failed;
                    if (runs != run || inRun) wantReady = null;   // it was meant for the run before
                    if (ready != GuestReady || inRun != InRun || runs != run) Plugin.L.LogInfo($"[route] P2 ready: {ready}; runs started: {runs}; the world is in {(inRun ? "a run" : "town")}");
                    GuestReady = ready; InRun = inRun; run = runs;
                    if (code != Admission || buffer[13] != Slot || party != Party)
                        Plugin.L.LogInfo($"[route] the server's world: {code}{(buffer[13] > 0 ? $", this game is P{buffer[13]}" : "")}; players in it: {(party.Length > 0 ? party : "none")}");
                    Admission = code; Slot = buffer[13]; Party = party;
                    partyMask = 0;
                    if (code == JoinCode.Admitted)
                        foreach (var p in party.Split(','))
                            if (p == "1") partyMask |= 2; else if (p == "2") partyMask |= 4;
                    HostDecision.Told(told);
                    if (code == JoinCode.Admitted)
                    {
                        if (Slot is 1 or 2 && !TakesPart(3 - Slot)) PlayerLink.Exclude(3 - Slot);
                        News(told, party, inRun); PauseVote.Told(told); if (!Cut) LinkHold.End("it takes part again");
                    }
                    else { otherWas = null; PauseVote.Forget(); }
                    if (code == JoinCode.Reserved && LinkHold.Holding && !Cut) LinkHold.Say(ExplainAdmission());
                    continue;
                }
                if (from == Target && size > 12 && buffer[0] == 78 && buffer[1] == 83 && buffer[2] == 1 && buffer[3] == 23 && buffer.AsSpan(4, 8).SequenceEqual(hello.AsSpan(4, 8)))
                {
                    string word = System.Text.Encoding.UTF8.GetString(buffer, 12, (int)size - 12);
                    if (word != "ended") { HostDecision.Heard(word, now); continue; }
                    Plugin.L.LogInfo("[route] the server says that hosting has ended");
                    LinkHold.End("hosting has ended"); Out(); Unlink();
                    SteamLobby.Report("The host has stopped hosting.");
                    continue;
                }
                if (from != Target || size < 20 || buffer[0] != 78 || buffer[1] != 83 || buffer[2] != 1) continue;
                if (buffer[3] == 2)
                {
                    bool mine = true;
                    for (int k = 4; k < 12; k++) mine &= buffer[k] == hello[k];
                    if (!mine) continue;
                    if (answeredAt == 0) Plugin.L.LogInfo($"[route] the server answered after {now - aimedAt:F1} s and {count} hello(s)");
                    answeredAt = now; HostDecision.Answered();
                    Where = System.Text.Encoding.UTF8.GetString(buffer, 20, (int)size - 20);
                }
                else if (buffer[3] == 3 && size == 20)
                {
                    var echo = new byte[20];
                    Array.Copy(buffer, echo, 20); echo[3] = 4;
                    bool sent = Transmit(echo, 20, true);
                    if (!probed) { probed = true; Plugin.L.LogInfo($"[route] the server probed this game; answered: {sent}"); }
                }
            }
            Link(now);
            if (Target == 0) return;
            if ((Answering(now) || Alive) && !Cut) { Ask(now); SendCommands(now); }
            if (now < nextSend) return;
            if (Cut) tries++;
            nextSend = now + (!Cut && Answering(now) && now - answeredAt < 6 ? 3 : 1);
            BitConverter.GetBytes(++count).CopyTo(hello, 12);
            SteamAPI_ISteamNetworking_AcceptP2PSessionWithUser(net, Target);
            Transmit(hello, 20, true);
        }
    }
}
