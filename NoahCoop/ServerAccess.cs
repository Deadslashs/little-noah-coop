using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Runtime.InteropServices;
using System.Text;
using Task = System.Threading.Tasks.Task;
using Game;
using Game.Core;
using Game.Database;
using UnityEngine;

namespace NoahCoop
{
    // v0.5.1-b step 05 (S18, S33, S35): who may join.
    // A lobby ID only leads to the server. A game that reached it asks for access with a Steam ticket, its versions and
    // whether its own save is past the introduction. The server checks, in this order:
    //   versions     the co-op protocol and the game build must be the same; another mod version must be listed as compatible
    //   identity     Steam itself confirms the ticket belongs to the account that sent it. One connection per account counts:
    //                the newest. The one it replaced is told so and stays out while the newer one is there
    //   permission   P1 needs none. A guest must be P1's Steam friend and be invited by P1; neither replaces the other.
    //                A guest who belongs to the run that is on needs neither again (step 08, S16)
    //   tutorial     each player's own, read natively in their own game and never changed
    // This only answers. ServerSlots lets a player in, and checks all of this again at that moment (step 06).
    internal enum JoinCode : byte { None, Allowed, Checking, Protocol, GameBuild, ModVersion, Identity, NotFriend, NotInvited, NoSave, Tutorial, Replaced,
        Admitted, NotReady, InRun, Full, AlreadyIn, HostTutorial,   // step 06, ServerSlots
        Reserved }                                                  // step 08: a player of the run that is on

    // What both sides compare, sent as key=value lines so that later versions can still read each other's.
    internal static class JoinTerms
    {
        internal const int Protocol = 13;   // 2: slots (step 06), 3: ready and start (step 07), 4: a start names its waiting period, 5: reserved (step 08), 6: movement (step 09), 7: looks (step 10), 8: pulses and lost links (step 12), 9: answers to encounter reports (step 11), 10: the lobby P1's game leads now (step 13), 11: the shared pause (step 16), 12: attacks and hits on enemies (v0.5.2-b step 06), 13: hits and heals of a player, shown to the other (v0.5.2-b step 07)
        // Other mod versions tested to play together with this one. Same protocol alone is not enough (S35).
        static readonly string[] CompatibleMods = { };

        static System.Threading.Tasks.Task<string> assembly;
        // The game's code itself: the version text need not change with every game update.
        static string Assembly
        {
            get
            {
                assembly ??= Task.Run(() =>
                {
                    using var f = new FileStream(Path.Combine(BepInEx.Paths.GameRootPath, "GameAssembly.dll"), FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete);
                    using var sha = System.Security.Cryptography.SHA256.Create();
                    return Convert.ToHexString(sha.ComputeHash(f)).Substring(0, 16);
                });
                return assembly.IsCompletedSuccessfully ? assembly.Result : null;
            }
        }

        // This side's versions, or null for the moment it takes to read the game's code.
        internal static string Versions() => Assembly is { } code
            ? $"protocol={Protocol}\ngame={Application.version}\ncode={code}\nmod={Plugin.Version}\naccepts={string.Join(",", CompatibleMods)}" : null;

        internal static Dictionary<string, string> Read(string text)
        {
            var d = new Dictionary<string, string>();
            foreach (var line in text.Split('\n'))
            {
                int i = line.IndexOf('=');
                if (i > 0) d[line.Substring(0, i)] = line.Substring(i + 1).Trim();
            }
            return d;
        }
        internal static string Get(Dictionary<string, string> d, string key) => d.TryGetValue(key, out var v) ? v : "";

        internal static JoinCode Compare(Dictionary<string, string> mine, Dictionary<string, string> theirs)
        {
            if (Get(theirs, "protocol") != Get(mine, "protocol")) return JoinCode.Protocol;
            if (Get(theirs, "game") != Get(mine, "game") || Get(theirs, "code") != Get(mine, "code")) return JoinCode.GameBuild;
            string a = Get(mine, "mod"), b = Get(theirs, "mod");
            // Either side may know the other: the newer version lists the older ones it still plays with. A game that does
            // not say its version is never compatible, whatever the lists hold.
            bool named = a.Length > 0 && b.Length > 0;
            return named && (a == b || Lists(mine, b) || Lists(theirs, a)) ? JoinCode.Allowed : JoinCode.ModVersion;
        }
        static bool Lists(Dictionary<string, string> d, string mod) => Get(d, "accepts").Split(',', StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries).Contains(mod);

        // Negative when a is the older one, zero when that cannot be told.
        static int Order(string a, string b) => Version.TryParse(a.Contains('.') ? a : a + ".0", out var x) && Version.TryParse(b.Contains('.') ? b : b + ".0", out var y) ? x.CompareTo(y) : 0;

        // What the player reads, and who has to do something about it.
        internal static string Explain(JoinCode code, Dictionary<string, string> mine, Dictionary<string, string> host)
        {
            string key = code switch { JoinCode.Protocol => "protocol", JoinCode.GameBuild => "game", _ => "mod" };
            int order = Order(Get(mine, key), Get(host, key));
            static string Named(string mod) => mod.Length > 0 ? mod : "unknown";
            string versions = $"(yours {Named(Get(mine, "mod"))}, host {Named(Get(host, "mod"))})";
            switch (code)
            {
                case JoinCode.Protocol:
                case JoinCode.ModVersion:
                    return order < 0 ? $"Your co-op mod is too old for this host. Update it, then join again. {versions}"
                        : order > 0 ? $"The host's co-op mod is too old for yours. Ask the host to update it. {versions}"
                        : $"The co-op mods do not match. Both players need the same version. {versions}";
                case JoinCode.GameBuild:
                    return order < 0 ? "Your Little Noah is older than the host's. Update the game in Steam, then join again."
                        : order > 0 ? "The host's Little Noah is older than yours. Ask the host to update the game in Steam."
                        : "The two games are different builds. Both players should update Little Noah in Steam.";
                case JoinCode.Identity: return "Steam could not confirm your account yet. Trying again...";
                case JoinCode.NotFriend: return "Only the host's Steam friends can join. Become Steam friends first.";
                case JoinCode.NotInvited: return "The host has not invited you yet. Waiting for the invitation...";
                case JoinCode.NoSave: return "Load your save first. Waiting for your game...";
                case JoinCode.Tutorial: return "Finish the tutorial in your own save first. Then you can join.";
                case JoinCode.Replaced: return "Your Steam account is now connected from another game. Only one of them can play.";
                case JoinCode.NotReady: return "The host's co-op server is not ready. Waiting for it...";
                case JoinCode.InRun: return "The co-op world is in a run. You can come in once it is back in town.";
                case JoinCode.Reserved: return "Your place is kept. You can come in once the world is back in town.";
                case JoinCode.Full: return "The co-op world is full. Two players are already in it.";
                case JoinCode.AlreadyIn: return "Your Steam account is already in this co-op world from another game.";
                case JoinCode.HostTutorial: return "The host has not finished the tutorial yet. Waiting...";
                case JoinCode.Checking: return "Checking with the host's co-op server...";
                default: return "The host's co-op server does not let this game join.";
            }
        }
        // These end a guest's attempt: versions cannot change while the game is open, and a newer connection of the same
        // account is not pushed out again without the player asking.
        internal static bool Final(JoinCode code) => code is JoinCode.Protocol or JoinCode.GameBuild or JoinCode.ModVersion or JoinCode.Replaced;

        // This player's own introduction, by the game's own rule (ServerMode.IntroductionUnfinished), from the save in play.
        internal static string OwnTutorial()
        {
            var gm = ProbeBehaviour.Manager;
            if (gm == null || gm.WasCollected || !gm.IsGameStarted()) return "none";
            var status = GameMain.GetCurrent()?.GetGameStatus();
            var rows = GameDataManager.GetCurrent()?.PhaseData?.Rows;
            if (status == null || rows == null || rows.Length == 0) return "none";
            var first = rows.First(r => r != null);
            int phase = status.PhaseStatus.GetPhase();
            return phase != first.Phase && rows.Any(r => r != null && r.Phase == phase) && status.FlagStatus.IsGlobalBitFlag(first.Flg) ? "yes" : "no";
        }
    }

    // The server's side. Requests are N S 1 5 + 8 bytes naming the attachment + ticket length + ticket + lines;
    // answers are N S 1 6 + the same 8 bytes + a JoinCode + the server's versions.
    internal static class ServerAccess
    {
        const string Dll = "steam_api64";
        [DllImport(Dll)] static extern int SteamAPI_ISteamGameServer_BeginAuthSession(IntPtr server, byte[] ticket, int size, ulong player);
        [DllImport(Dll)] static extern void SteamAPI_ISteamGameServer_EndAuthSession(IntPtr server, ulong player);
        [DllImport(Dll)] [return: MarshalAs(UnmanagedType.I1)] static extern bool SteamAPI_ISteamFriends_HasFriend(IntPtr friends, ulong user, int flags);
        internal const int TicketResponse = 143;   // ValidateAuthTicketResponse_t
        const int Friend = 4;                       // k_EFriendFlagImmediate: a confirmed friend, not a request or a block
        const float AnswerLimit = 15, Forget = 60;

        sealed class Visitor
        {
            internal ulong Player;
            internal int Number;
            internal string Ticket;
            internal bool Verified, Failed;
            internal float Begun, Seen;
            internal JoinCode Shown;
            internal Dictionary<string, string> Asked;
        }
        static readonly Dictionary<ulong, Visitor> visitors = new();       // by attachment
        static readonly Dictionary<ulong, ulong> sessions = new();         // player -> the attachment whose ticket Steam holds
        static readonly Dictionary<ulong, ulong> replaced = new();         // attachment -> its player, whose newer connection holds the session
        static int count;
        static float nextSweep;

        static string InviteFile => Path.Combine(ServerMode.Profile, "NoahServer.invite");
        static string InvitedFile => Path.Combine(ServerMode.Profile, "NoahServer-invited.txt");

        // P1's account. The server runs on P1's PC, where the game's own login is the desktop Steam user.
        internal static ulong Host()
        {
            var user = SteamNative.SteamAPI_SteamUser_v020();
            return user == IntPtr.Zero ? 0 : SteamNative.SteamAPI_ISteamUser_GetSteamID(user);
        }
        [DllImport(Dll)] [return: MarshalAs(UnmanagedType.I1)] static extern bool SteamAPI_ISteamUser_BLoggedOn(IntPtr user);
        static bool HostOnline() { var user = SteamNative.SteamAPI_SteamUser_v020(); return user != IntPtr.Zero && SteamAPI_ISteamUser_BLoggedOn(user); }
        // Step 13: the lobby P1's game leads now. Steam drops lobbies in an outage and P1's game makes a new one, so P2 is told.
        internal static ulong Lobby()
        {
            ulong host = Host();
            foreach (var x in visitors) if (x.Value.Asked != null && Counts(x.Key) && Account(x.Key) == host && ulong.TryParse(JoinTerms.Get(x.Value.Asked, "lobby"), out var id)) return id;
            return 0;
        }
        internal static bool Knows(ulong from, byte[] packet) => visitors.TryGetValue(BitConverter.ToUInt64(packet, 4), out var v) && v.Player == from;
        // Read from P1's own friends list, through that same login. Own methods, so the test driver can add sandbox players.
        [System.Runtime.CompilerServices.MethodImpl(System.Runtime.CompilerServices.MethodImplOptions.NoInlining)]
        static bool IsFriend(ulong player)
        {
            var friends = SteamLobbyApi.SteamAPI_SteamFriends_v017();
            return friends != IntPtr.Zero && SteamAPI_ISteamFriends_HasFriend(friends, player, Friend);
        }
        static bool Invited(ulong player)
        {
            try { return File.Exists(InvitedFile) && File.ReadAllLines(InvitedFile).Contains(player.ToString()); }
            catch (Exception e) when (e is IOException or UnauthorizedAccessException) { return false; }
        }

        [System.Runtime.CompilerServices.MethodImpl(System.Runtime.CompilerServices.MethodImplOptions.NoInlining)]
        static JoinCode Permission(ulong player)
        {
            ulong host = Host();
            if (host == 0) return JoinCode.Checking;
            if (player == host || ServerSlots.Reserved(player)) return JoinCode.Allowed;
            if (!IsFriend(player)) return JoinCode.NotFriend;
            return Invited(player) ? JoinCode.Allowed : JoinCode.NotInvited;
        }

        [System.Runtime.CompilerServices.MethodImpl(System.Runtime.CompilerServices.MethodImplOptions.NoInlining)]
        static JoinCode Decide(Visitor v, ulong attachment, Dictionary<string, string> mine, Dictionary<string, string> asked)
        {
            if (replaced.ContainsKey(attachment)) return JoinCode.Replaced;
            var versions = JoinTerms.Compare(mine, asked);
            if (versions != JoinCode.Allowed) return versions;
            if (v.Failed) return JoinCode.Identity;
            if (!v.Verified) return JoinCode.Checking;
            var permission = Permission(v.Player);
            // P1's friends list is Steam's: while P1's own Steam is away it takes nobody's place (S32) and lets nobody new in.
            if (permission == JoinCode.NotFriend && !HostOnline()) permission = ServerSlots.Attached(attachment) ? JoinCode.Allowed : JoinCode.Checking;
            if (permission != JoinCode.Allowed) return permission;
            return JoinTerms.Get(asked, "tutorial") switch { "yes" => JoinCode.Allowed, "no" => JoinCode.Tutorial, _ => JoinCode.NoSave };
        }

        // The account a connection stands for. Its own method for the test driver's stand-in players.
        [System.Runtime.CompilerServices.MethodImpl(System.Runtime.CompilerServices.MethodImplOptions.NoInlining)]
        static ulong Account(ulong attachment) => visitors[attachment].Player;

        // Step 06: may this connection join right now? Judged anew from its last request, which its game repeats with every
        // request to come in. None: the server knows no such connection of that account.
        internal static JoinCode Current(ulong from, ulong attachment, out ulong player, out int number)
        {
            player = 0; number = 0;
            if (!visitors.TryGetValue(attachment, out var v) || v.Player != from || v.Asked == null || JoinTerms.Versions() is not { } versions) return JoinCode.None;
            player = Account(attachment); number = v.Number;
            return Decide(v, attachment, JoinTerms.Read(versions), v.Asked);
        }
        // Whether Steam still confirms this connection as its account's one.
        internal static bool Counts(ulong attachment) => visitors.TryGetValue(attachment, out var v) && v.Verified && !replaced.ContainsKey(attachment);
        // When any game of this account was last heard, let in or not.
        internal static float Heard(ulong player) => visitors.Where(x => Account(x.Key) == player).Select(x => x.Value.Seen).DefaultIfEmpty(0).Max();
        // Why a connection may no longer join, or None. A ticket being checked again or a save not loaded yet is no refusal,
        // and a replaced connection's slot waits for the same player's newer one.
        internal static JoinCode Refused(ulong attachment)
        {
            if (!visitors.TryGetValue(attachment, out var v)) return JoinCode.None;
            var code = Current(v.Player, attachment, out _, out _);
            return code is JoinCode.Allowed or JoinCode.Checking or JoinCode.NoSave or JoinCode.Identity or JoinCode.Replaced ? JoinCode.None : code;
        }
        // Whether a game of this account is asking right now and is not refused (step 08).
        internal static bool Waiting(ulong player) => visitors.ToArray().Any(x => Time.realtimeSinceStartup - x.Value.Seen <= 5 && !replaced.ContainsKey(x.Key) && Account(x.Key) == player && Refused(x.Key) == JoinCode.None);
        // P1's game is connected and says its own tutorial is unfinished. A closed one says nothing: the server's world
        // itself comes from a save that is past the tutorial (S18, step 03).
        internal static bool HostTutorialUnfinished()
        {
            ulong host = Host();
            float now = Time.realtimeSinceStartup;
            return visitors.Any(x => x.Value.Asked != null && now - x.Value.Seen <= ServerSlots.Silence && Counts(x.Key) && Account(x.Key) == host && JoinTerms.Get(x.Value.Asked, "tutorial") == "no");
        }

        // A request that reached the server while it is ready. False when it is not one.
        [System.Runtime.CompilerServices.MethodImpl(System.Runtime.CompilerServices.MethodImplOptions.NoInlining)]
        internal static bool Handle(ulong from, byte[] packet, int size)
        {
            if (size < 14 || ((from >> 52) & 15) != 1) return false;
            int length = BitConverter.ToUInt16(packet, 12);
            if (length > 1024 || 14 + length >= size) return false;
            var asked = JoinTerms.Read(Encoding.UTF8.GetString(packet, 14 + length, size - 14 - length));
            if (!asked.ContainsKey("protocol")) return false;
            var versions = JoinTerms.Versions();
            if (versions == null) return true;   // asked again a second later

            float now = Time.realtimeSinceStartup;
            ulong attachment = BitConverter.ToUInt64(packet, 4);
            if (!visitors.TryGetValue(attachment, out var v))
            {
                if (visitors.Count >= 64) return true;
                visitors[attachment] = v = new Visitor { Player = from, Number = ++count };
            }
            if (ServerSlots.Closed(attachment)) { visitors.Remove(attachment); return true; }   // step 12: that link is over
            if (v.Player != from) return true;   // another account cannot speak for this attachment
            v.Seen = now; v.Asked = asked;
            var mine = JoinTerms.Read(versions);
            // A replaced connection counts again only once the newer one is gone, and then with a ticket Steam checks anew.
            if (replaced.ContainsKey(attachment) && !sessions.ContainsKey(from)) replaced.Remove(attachment);
            if (ServerSteam.LoggedOn && !replaced.ContainsKey(attachment) && JoinTerms.Compare(mine, asked) == JoinCode.Allowed) Check(v, attachment, packet, length, now);

            var code = Decide(v, attachment, mine, asked);
            if (code != v.Shown)
            {
                v.Shown = code;
                if (code != JoinCode.Checking)
                    ServerMode.Log($"Access: a player's game (attachment {v.Number}) {(code == JoinCode.Allowed ? "may join" : "may not join: " + code)}; identity confirmed by Steam: {v.Verified}, " +
                                   $"protocol {JoinTerms.Get(asked, "protocol")}, game {JoinTerms.Get(asked, "game")}, mod {JoinTerms.Get(asked, "mod")}, own tutorial finished: {JoinTerms.Get(asked, "tutorial")}");
            }
            var text = Encoding.UTF8.GetBytes(versions);
            var reply = new byte[13 + text.Length];
            Array.Copy(packet, reply, 12); reply[3] = 6; reply[12] = (byte)code;
            text.CopyTo(reply, 13);
            ServerSteam.Send(from, reply);
            return true;
        }

        // Hands a new ticket to Steam. Its answer comes back as a callback (Confirmed).
        static void Check(Visitor v, ulong attachment, byte[] packet, int length, float now)
        {
            if (!v.Verified && !v.Failed && v.Begun > 0 && now - v.Begun > AnswerLimit) { v.Failed = true; ServerMode.Log($"Access: Steam did not answer about the ticket of attachment {v.Number}"); }
            string ticket = length == 0 ? "" : Convert.ToHexString(packet, 14, length);
            if (ticket == v.Ticket) return;
            v.Ticket = ticket; v.Verified = v.Failed = false; v.Begun = now;
            if (length == 0) { v.Failed = true; return; }
            // Steam holds one session per account. Ending it takes away what confirmed the earlier connection too.
            if (sessions.Remove(v.Player)) SteamAPI_ISteamGameServer_EndAuthSession(ServerSteam.Server, v.Player);
            var bytes = new byte[length];
            Array.Copy(packet, 14, bytes, 0, length);
            int result = SteamAPI_ISteamGameServer_BeginAuthSession(ServerSteam.Server, bytes, length, v.Player);
            if (result == 0) sessions[v.Player] = attachment;
            else { v.Failed = true; ServerMode.Log($"Access: Steam refused the ticket of attachment {v.Number} (result {result})"); }
            // Every earlier connection of the account, not only the one that held the session: at most one may count.
            foreach (var old in visitors.Where(x => x.Value.Player == v.Player && x.Key != attachment && !replaced.ContainsKey(x.Key)).Select(x => x.Key).ToArray())
                if (result == 0 || visitors[old].Verified) Unconfirm(old, attachment, result == 0);
        }

        // The account's earlier session has ended, so an earlier connection is no longer confirmed. If Steam took the newer one's ticket,
        // that one replaces it; if not, the earlier one is asked for a new ticket. Its own method, so the test driver can keep two
        // test games on one Steam account apart.
        [System.Runtime.CompilerServices.MethodImpl(System.Runtime.CompilerServices.MethodImplOptions.NoInlining)]
        static void Unconfirm(ulong earlier, ulong newer, bool taken)
        {
            if (!visitors.TryGetValue(earlier, out var old)) return;
            old.Verified = false; old.Failed = true;   // its ticket cannot be used again: the game has to bring a new one
            if (taken) replaced[earlier] = old.Player;
            ServerMode.Log($"Access: attachment {old.Number} is no longer confirmed: the same Steam account connected again as attachment {visitors[newer].Number}{(taken ? " and replaces it" : ", whose ticket was refused")}");
        }

        // ValidateAuthTicketResponse_t: the account, then the result (0 = confirmed). Also sent later if it stops being valid.
        internal static void Confirmed(IntPtr data)
        {
            ulong player = (ulong)Marshal.ReadInt64(data);
            int result = Marshal.ReadInt32(data, 8);
            if (!sessions.TryGetValue(player, out var attachment) || !visitors.TryGetValue(attachment, out var v)) return;
            // Step 13 (S32): Steam lost sight of a player it had confirmed (1: that account is not connected to Steam now). While
            // the link works that takes nothing away; a new connection needs a confirmation again.
            if (result == 1 && v.Verified && ServerSlots.Attached(attachment)) { ServerMode.Log($"Access: the account of attachment {v.Number} is not connected to Steam now; its link decides, not Steam"); return; }
            v.Verified = result == 0; v.Failed = result != 0;
            if (result == 6) ServerSlots.TicketCancelled(attachment);   // k_EAuthSessionResponseAuthTicketCanceled: the game gave it back or has ended
            ServerMode.Log($"Access: Steam {(result == 0 ? "confirmed" : "did not confirm")} the account of attachment {v.Number} (response {result})");
        }

        // Step 12: a lost link was given up. Its connection is forgotten, and Steam's session with that player ends unless
        // another connection of the same account is there.
        internal static void Close(ulong attachment, ulong from)
        {
            if (visitors.Remove(attachment) && sessions.TryGetValue(from, out var held) && held == attachment)
            {
                sessions.Remove(from); SteamAPI_ISteamGameServer_EndAuthSession(ServerSteam.Server, from);
                foreach (var r in replaced.Where(r => r.Value == from).ToArray()) replaced.Remove(r.Key);
            }
            if (!visitors.Any(x => x.Value.Player == from)) ServerSteam.Hangup(from);
        }

        // Called while the server is ready.
        internal static void Tick()
        {
            float now = Time.realtimeSinceStartup;
            if (now < nextSweep) return;
            nextSweep = now + 1;
            foreach (var old in visitors.Where(x => now - x.Value.Seen > Forget).ToArray())
            {
                visitors.Remove(old.Key);
                if (sessions.TryGetValue(old.Value.Player, out var held) && held == old.Key)
                {
                    sessions.Remove(old.Value.Player); SteamAPI_ISteamGameServer_EndAuthSession(ServerSteam.Server, old.Value.Player);
                    foreach (var r in replaced.Where(r => r.Value == old.Value.Player).ToArray()) replaced.Remove(r.Key);
                }
            }
            Invite();
        }

        // The server's Steam login ended (S32, S51). A confirmed connection that has a place keeps its confirmation: it is that
        // same link, and step 12 ends it when it fails. Everything else counts no more and is asked for a new ticket later.
        // Steam still holds the sessions and would refuse the same players' new tickets as duplicates until they are ended.
        internal static void Hold()
        {
            foreach (var x in visitors.ToArray())
            {
                if (x.Value.Verified && !replaced.ContainsKey(x.Key) && ServerSlots.Attached(x.Key)) continue;
                visitors.Remove(x.Key);
                if (sessions.TryGetValue(x.Value.Player, out var held) && held == x.Key) { sessions.Remove(x.Value.Player); SteamAPI_ISteamGameServer_EndAuthSession(ServerSteam.Server, x.Value.Player); }
            }
            foreach (var r in replaced.Where(r => !sessions.ContainsKey(r.Value)).ToArray()) replaced.Remove(r.Key);
            ServerMode.Log($"Access: Steam is away; {visitors.Count} confirmed connection(s) with a place stay, nobody new comes in");
        }

        // P1's word, as a file in the server's profile on P1's PC, like the start command: a friend's Steam ID invites that
        // friend, "-" and the ID takes it back. No packet can do this. The invitation screen comes in v0.5.6-b.
        static void Invite()
        {
            try
            {
                if (!File.Exists(InviteFile)) return;
                string text = File.ReadAllText(InviteFile).Trim();
                bool remove = text.StartsWith("-", StringComparison.Ordinal);
                if (!ulong.TryParse(remove ? text.Substring(1) : text, out var id) || ((id >> 52) & 15) != 1 || (uint)id == 0)
                {
                    File.Delete(InviteFile);
                    ServerMode.Log("Access: an invitation without a player's Steam ID was ignored");
                    return;
                }
                var list = File.Exists(InvitedFile) ? File.ReadAllLines(InvitedFile).Where(l => l.Length > 0).ToList() : new List<string>();
                list.Remove(id.ToString());
                if (!remove) list.Add(id.ToString());
                File.WriteAllLines(InvitedFile + ".tmp", list);
                File.Move(InvitedFile + ".tmp", InvitedFile, true);
                File.Delete(InviteFile);
                ServerMode.Log($"Access: P1 {(remove ? "took back the invitation of" : "invited")} a player; {list.Count} invited");
            }
            catch (Exception e) when (e is IOException or UnauthorizedAccessException) { }   // still being written: read again in a second
        }
    }
}
