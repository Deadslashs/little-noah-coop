using System;
using System.Runtime.InteropServices;
using UnityEngine;
using UnityEngine.InputSystem;
using static NoahCoop.SteamLobbyApi;

namespace NoahCoop
{
    // Two-member Steam lobby and a versioned handshake on a mod-specific channel.
    internal static partial class SteamLobby
    {
        const int Channel = 73;
        const int LobbyCreated = 513, LobbyEntered = 504;
        static readonly byte[] Hello = { 78, 67, 4, 1 };
        static readonly byte[] Ack = { 78, 67, 4, 2 };
        static readonly byte[] incoming = new byte[4];
        static IntPtr mm, net, utils;
        static ulong call, lobby, peer, self;
        static int callback;
        static float nextPoll, nextHello;
        static bool confirmed;
        internal static bool LauncherGuest { get; private set; }
        static bool hosting;
        internal static bool Hosting { get => TestPeer.Active || hosting; private set => hosting = value; }
        internal static bool CanTest => lobby == 0 && call == 0 && peer == 0 && joinTarget == 0;
        internal static bool PlayingOnline => TestPeer.Active || (confirmed && peer != 0);
        internal static ulong LobbyId => TestPeer.Active ? TestPeer.Id : lobby;
        // Session state (v0.5.1): small, change-driven, so always reliable.
        internal static void SendSession(byte[] data) =>
            SteamAPI_ISteamNetworking_SendP2PPacket(net,peer,data,(uint)data.Length,2,Channel+8);
        internal static bool ReadSession(byte[] data,out uint size,out ulong sender) =>
            SteamAPI_ISteamNetworking_ReadP2PPacket(net,data,(uint)data.Length,out size,out sender,Channel+8);
        internal static void SendWorld(byte[] data) =>
            SteamAPI_ISteamNetworking_SendP2PPacket(net,peer,data,(uint)data.Length,Hosting ? 0 : 2,Channel+7);
        internal static bool ReadWorld(byte[] data,out uint size,out ulong sender) =>
            SteamAPI_ISteamNetworking_ReadP2PPacket(net,data,(uint)data.Length,out size,out sender,Channel+7);
        internal static void SendPose(byte[] packet) { if (TestPeer.Active) TestPeer.Send(packet); else SteamAPI_ISteamNetworking_SendP2PPacket(net, peer, packet, (uint)packet.Length, 0, Channel + 1); }
        internal static bool ReadPose(byte[] packet, out uint size, out ulong sender) =>
            TestPeer.Active ? TestPeer.Read(packet, out size, out sender) : SteamAPI_ISteamNetworking_ReadP2PPacket(net, packet, (uint)packet.Length, out size, out sender, Channel + 1);
        internal static void SendEffect(byte[] data) { if (TestPeer.Active) TestPeer.Send(data); else SteamAPI_ISteamNetworking_SendP2PPacket(net, peer, data, (uint)data.Length, 2, Channel + 2); }
        internal static bool ReadEffect(byte[] data, out uint size, out ulong sender) =>
            TestPeer.Active ? TestPeer.Read(data, out size, out sender) : SteamAPI_ISteamNetworking_ReadP2PPacket(net, data, (uint)data.Length, out size, out sender, Channel + 2);
        internal static bool IsPeer(ulong sender) => TestPeer.Active ? sender == TestPeer.Id : peer != 0 && sender == peer;
        internal static bool PanelOpen => panelOpen;
        internal static string Persona(bool other)
        {
            if (other && TestPeer.Active) return "P2 Companion";
            var friends = SteamAPI_SteamFriends_v017();
            if (friends == IntPtr.Zero) return null;
            var name = other ? SteamAPI_ISteamFriends_GetFriendPersonaName(friends, peer)
                             : SteamAPI_ISteamFriends_GetPersonaName(friends);
            return Marshal.PtrToStringUTF8(name);
        }
        // The other member of the lobby. The server is none, so in a server's world this is the other player.
        // Its own method so the test driver can stand in for a second account.
        [System.Runtime.CompilerServices.MethodImpl(System.Runtime.CompilerServices.MethodImplOptions.NoInlining)]
        internal static string OtherName()
        {
            var user = SteamNative.SteamAPI_SteamUser_v020(); var friends = SteamAPI_SteamFriends_v017(); var rooms = SteamNative.SteamAPI_SteamMatchmaking_v009();
            if (lobby == 0 || user == IntPtr.Zero || friends == IntPtr.Zero || rooms == IntPtr.Zero) return null;
            ulong own = SteamNative.SteamAPI_ISteamUser_GetSteamID(user);
            for (int i = 0; i < SteamAPI_ISteamMatchmaking_GetNumLobbyMembers(rooms, lobby); i++)
            {
                ulong member = SteamAPI_ISteamMatchmaking_GetLobbyMemberByIndex(rooms, lobby, i);
                if (member != own && member != 0) return Marshal.PtrToStringUTF8(SteamAPI_ISteamFriends_GetFriendPersonaName(friends, member));
            }
            return null;
        }
        internal static void SendChest(byte[] packet) =>
            SteamAPI_ISteamNetworking_SendP2PPacket(net, peer, packet, (uint)packet.Length, 0, Channel + 6);
        internal static bool ReadChest(byte[] data, out uint size, out ulong sender) =>
            SteamAPI_ISteamNetworking_ReadP2PPacket(net, data, (uint)data.Length, out size, out sender, Channel + 6);
        internal static void SendDamage(byte[] packet) =>
            SteamAPI_ISteamNetworking_SendP2PPacket(net, peer, packet, (uint)packet.Length, 0, Channel + 5);
        internal static bool ReadDamage(byte[] data, out uint size, out ulong sender) =>
            SteamAPI_ISteamNetworking_ReadP2PPacket(net, data, (uint)data.Length, out size, out sender, Channel + 5);
        internal static void SendParty(byte[] packet) =>
            SteamAPI_ISteamNetworking_SendP2PPacket(net, peer, packet, (uint)packet.Length, 0, Channel + 4);
        internal static bool ReadParty(byte[] data, out uint size, out ulong sender) =>
            SteamAPI_ISteamNetworking_ReadP2PPacket(net, data, (uint)data.Length, out size, out sender, Channel + 4);
        internal static void SendHealth(byte[] packet) =>
            SteamAPI_ISteamNetworking_SendP2PPacket(net, peer, packet, (uint)packet.Length, 0, Channel + 3);
        internal static bool ReadHealth(byte[] data, out uint size, out ulong sender) =>
            SteamAPI_ISteamNetworking_ReadP2PPacket(net, data, (uint)data.Length, out size, out sender, Channel + 3);

        static bool panelOpen, joinPanel, joinRequested, copied;
        static bool savedCursorVisible;
        static CursorLockMode savedCursorLock;
        static string status = "", joinId = "";
        static float noticeUntil, checkStarted;
        static bool slowConnectionReported;

        // A message about play, shown in the game's own banner (falls back to the status line).
        internal static void Notice(string text)
        {
            if (GameNotice.Show(text)) { Plugin.L.LogInfo("[online] " + text); return; }
            Report(text);
        }

        internal static void Report(string text)
        {
            status = text;
            noticeUntil = Time.realtimeSinceStartup + 12f;
            Plugin.L.LogInfo("[online] " + text);
        }

        // The same status again, on screen only.
        internal static void Remind(string text) { if (string.IsNullOrEmpty(text)) return; status = text; noticeUntil = Time.realtimeSinceStartup + 12f; }

        static void OpenPanel(bool joining)
        {
            if (!panelOpen)
            {
                savedCursorVisible = Cursor.visible;
                savedCursorLock = Cursor.lockState;
            }
            panelOpen = true;
            joinPanel = joining;
            copied = false;
            Cursor.lockState = CursorLockMode.None;
            Cursor.visible = true;
        }

        static int selectedDigit;


        static readonly Color Outline = new Color(0.10f, 0.14f, 0.24f, 1f);

        // The status line in the style of the game's HUD labels: its font, white, dark outline,
        // fading out over the last second. Borrows the skin's label style (new GUIStyle() is
        // stripped from this game) and restores it afterwards.
        static bool fontSetFails;
        static void DrawStatusLine()
        {
            float scale = Screen.height / 1080f;
            var line = GUI.skin.label;
            Font oldFont = null; int oldSize = line.fontSize; var oldAlign = line.alignment;
            bool oldWrap = line.wordWrap, oldRich = line.richText; var oldFg = GUI.contentColor;
            bool fontSet = false;
            try
            {
                var hud = GameNotice.HudFont;
                if (hud != null && !fontSetFails)
                {
                    try { oldFont = line.font; line.font = hud; fontSet = true; }
                    catch (Exception e) { fontSetFails = true; Plugin.L.LogWarning("[online] Status line keeps the default font: " + e.Message); }
                }
                line.fontSize = Mathf.RoundToInt(26 * scale);
                line.alignment = TextAnchor.MiddleCenter; line.wordWrap = false; line.richText = false;
                float fade = Mathf.Clamp01(noticeUntil - Time.realtimeSinceStartup);
                var area = new Rect(0, 10 * scale, Screen.width, 72 * scale);   // the HUD font is taller than its size: a 40 high box cut off its descenders
                float o = Mathf.Max(1f, 2f * scale);
                GUI.contentColor = new Color(Outline.r, Outline.g, Outline.b, fade);
                for (int dx = -1; dx <= 1; dx++)
                    for (int dy = -1; dy <= 1; dy++)
                        if (dx != 0 || dy != 0) GUI.Box(new Rect(area.x + dx * o, area.y + dy * o, area.width, area.height), status, line);
                GUI.contentColor = new Color(1f, 1f, 1f, fade);
                GUI.Box(area, status, line);
            }
            finally
            {
                if (fontSet) line.font = oldFont;
                line.fontSize = oldSize; line.alignment = oldAlign;
                line.wordWrap = oldWrap; line.richText = oldRich; GUI.contentColor = oldFg;
            }
        }

        internal static void DrawPanel()
        {
            if (!panelOpen)
            {
                if (status.Length > 0 && Time.realtimeSinceStartup < noticeUntil) DrawStatusLine();
                return;
            }
            // Laid out for 1920 x 1080 like the game's own dialogs, larger on small windows so it stays readable.
            const float W = 960, H = 550;
            float scale = Mathf.Min(Screen.width * .9f / W, Screen.height * .86f / H, Mathf.Max(Screen.height / 1080f * 1.15f, .6f));
            float left = (Screen.width - W * scale) / 2, top = (Screen.height - H * scale) / 2;
            Rect Area(float x, float y, float width, float height) => new Rect(left + x * scale, top + y * scale, width * scale, height * scale);
            var pad = Gamepad.current;
            string layout = pad == null ? "" : pad.layout ?? "";
            bool sony = layout.Contains("Dual") || layout.Contains("PS4") || layout.Contains("PS5");
            string Icon(string xbox, string ps) => pad == null ? null : sony ? "UI_btns_ps4_" + ps : "UI_btns_xbox_" + xbox;

            MenuArt.DrawOr(MenuArt.Dialog, Area(0, 0, W, H), scale);
            MenuArt.Text(Area(120, 24, 720, 56), lobby != 0 ? "Steam Lobby" : joinPanel ? "Join a Steam Lobby" : "Host a Steam Lobby", 36 * scale, MenuArt.Ink, true);
            if (lobby != 0)
            {
                MenuArt.DrawOr(MenuArt.Field, Area(130, 112, 700, 84), scale * .7f);
                MenuArt.Text(Area(150, 112, 660, 84), lobby.ToString(), 42 * scale, MenuArt.Ink, true);
                bool canReady = CanReady;
                if (canReady && MenuArt.Press(Area(488, 206, 342, 78), RouteLink.GuestReady ? "Not ready" : "Ready", Icon("x", "shikaku"), "R", scale, !RouteLink.GuestReady)) RouteLink.SetReady(!RouteLink.GuestReady);
                if (ReadyLine.Length > 0 && ReadyLine != status) MenuArt.Text(Area(60, 288, 840, 36), ReadyLine, 21 * scale, MenuArt.Faint);
                if (MenuArt.Press(canReady ? Area(130, 206, 342, 78) : Area(270, 206, 420, 78), copied ? "Copied" : canReady ? "Copy ID" : "Copy lobby ID", Icon("y", "sankaku"), "Ctrl+C", scale, !canReady)) CopyId();
            }
            else if (joinPanel && call == 0)
            {
                var input = Event.current;
                if (input.type == EventType.KeyDown)
                {
                    char digit = input.character;
                    if (digit >= '0' && digit <= '9' && joinId.Length < 20)
                    {
                        joinId += digit;
                        input.Use();
                    }
                    else if (input.keyCode == KeyCode.Backspace && joinId.Length > 0)
                    {
                        RemoveDigit();
                        input.Use();
                    }
                }
                MenuArt.DrawOr(MenuArt.Field, Area(130, 112, 700, 84), scale * .7f);
                MenuArt.Text(Area(150, 112, 660, 84), joinId.Length == 0 ? "Enter lobby ID" : joinId, 42 * scale, joinId.Length == 0 ? MenuArt.Faint : MenuArt.Ink, true);
                if (MenuArt.Press(Area(130, 206, 342, 78), "Paste", Icon("x", "shikaku"), "Ctrl+V", scale, false)) PasteId();
                if (MenuArt.Press(Area(488, 206, 342, 78), "Join", Icon("a", "batu"), "Enter", scale, true)) joinRequested = true;
                MenuArt.Text(Area(60, 288, 840, 36), pad != null ? $"Digit {selectedDigit}    D-pad up/down: choose    right: add    left: erase" : "Type the numbers or paste the ID your friend sent you.", 21 * scale, MenuArt.Faint);
            }
            // Without an ID to show, the message is what the panel is about.
            float note = lobby == 0 && !(joinPanel && call == 0) ? 196 : 330;
            MenuArt.DrawOr(MenuArt.Note, Area(60, note, 840, 88), scale);
            MenuArt.Text(Area(84, note, 792, 88), status, (status.Length > 66 ? 21 : 24) * scale, MenuArt.Ink);
            // The shared pause (step 16) has its own button here, beside the key: the game's normal menu stays the player's own.
            bool canPause = lobby != 0 && (PauseVote.Possible || HostDecision.CanRetry);
            if (canPause && MenuArt.Press(Area(130, 432, 342, 78), PauseVote.Label, Icon("a", "batu"), "F2", scale, true)) PauseVote.Press();
            if (MenuArt.Press(canPause ? Area(488, 432, 342, 78) : Area(309, 432, 342, 78), "Close", Icon("b", "maru"), "Esc", scale, false)) ClosePanel();
        }
        static void RemoveDigit()
        {
            if (joinId.Length > 0) joinId = joinId.Substring(0, joinId.Length - 1);
        }

        static void CopyId()
        {
            GUIUtility.systemCopyBuffer = lobby.ToString();
            copied = true;
        }

        static void PasteId()
        {
            string value = GUIUtility.systemCopyBuffer ?? "";
            string found = null;
            foreach (System.Text.RegularExpressions.Match match in
                     System.Text.RegularExpressions.Regex.Matches(value, @"[0-9]+"))
            {
                if (!ulong.TryParse(match.Value, out var id) || !IsLobbyId(id)) continue;
                if (found != null && found != match.Value) { found = null; break; }
                found = match.Value;
            }
            joinId = found ?? "";
            Report(found == null ? "Copy a single Steam lobby ID, then paste again." : "Lobby ID pasted. Press Join to connect.");
        }

        static bool IsLobbyId(ulong id) =>
            ((id >> 52) & 15) == 8 && ((id >> 32) & 0x40000) != 0 && (uint)id != 0;

        static void ClosePanel()
        {
            panelOpen = false;
            Cursor.lockState = savedCursorLock;
            Cursor.visible = savedCursorVisible;
        }

        static float nextLauncherCheck;
        static string ReadLauncherRequest()
        {
            float now = Time.realtimeSinceStartup;
            if (now < nextLauncherCheck) return null;
            nextLauncherCheck = now + 1f;
            var path = System.IO.Path.Combine(BepInEx.Paths.ConfigPath, "NoahCoop.launch");
            if (!System.IO.File.Exists(path) || !SteamManager.Initialized) return null;
            try
            {
                var age = DateTime.UtcNow - System.IO.File.GetLastWriteTimeUtc(path);
                string value = System.IO.File.ReadAllText(path).Trim();
                System.IO.File.Delete(path);
                return age.TotalMinutes < 5 ? value : null;
            }
            catch (System.IO.IOException) { return null; }
        }

        internal static void Tick()
        {
            var kb = Keyboard.current;
            if (panelOpen && kb != null)
            {
                if (kb.escapeKey.wasPressedThisFrame) ClosePanel();
                else if (lobby != 0 && kb.ctrlKey.isPressed && kb.cKey.wasPressedThisFrame) CopyId();
                else if (CanReady && kb.rKey.wasPressedThisFrame) RouteLink.SetReady(!RouteLink.GuestReady);
                else if (joinPanel && lobby == 0 && call == 0)
                {
                    if (kb.ctrlKey.isPressed && kb.vKey.wasPressedThisFrame) PasteId();
                    if (kb.enterKey.wasPressedThisFrame || kb.numpadEnterKey.wasPressedThisFrame) joinRequested = true;
                }
            }
            var pad = Gamepad.current;
            bool chord = pad != null && pad.leftShoulder.isPressed && pad.rightShoulder.isPressed;
            bool host = (kb != null && kb.f7Key.wasPressedThisFrame) || (chord && pad.dpad.up.wasPressedThisFrame);
            bool guestKey = (kb != null && kb.f6Key.wasPressedThisFrame) || (chord && pad.dpad.down.wasPressedThisFrame);
            bool leave = (kb != null && kb.f5Key.wasPressedThisFrame) || (chord && pad.dpad.left.wasPressedThisFrame);
            if ((kb != null && kb.f2Key.wasPressedThisFrame) || (chord && pad.dpad.right.wasPressedThisFrame)) PauseVote.Press();
            if (panelOpen && pad != null && !chord)
            {
                if (pad.buttonEast.wasPressedThisFrame) ClosePanel();
                else if (lobby != 0 && pad.buttonNorth.wasPressedThisFrame) CopyId();
                else if (lobby != 0 && (PauseVote.Possible || HostDecision.CanRetry) && pad.buttonSouth.wasPressedThisFrame) PauseVote.Press();
                else if (CanReady && pad.buttonWest.wasPressedThisFrame) RouteLink.SetReady(!RouteLink.GuestReady);
                else if (joinPanel && lobby == 0 && call == 0)
                {
                    if (pad.buttonWest.wasPressedThisFrame) PasteId();
                    if (pad.dpad.up.wasPressedThisFrame) selectedDigit = (selectedDigit + 1) % 10;
                    if (pad.dpad.down.wasPressedThisFrame) selectedDigit = (selectedDigit + 9) % 10;
                    if (pad.dpad.right.wasPressedThisFrame && joinId.Length < 20) joinId += selectedDigit.ToString();
                    if (pad.dpad.left.wasPressedThisFrame) RemoveDigit();
                    if (pad.buttonSouth.wasPressedThisFrame) joinRequested = true;
                }
            }
            if ((host || guestKey) && lobby == 0 && call == 0 && joinTarget == 0) LauncherGuest = false;
            var request = ReadLauncherRequest();
            if (request != null && lobby == 0 && call == 0 && joinTarget == 0)
            {
                if (request == "host") host = true;
                else if (ulong.TryParse(request, out var requestedId) && IsLobbyId(requestedId))
                {
                    OpenPanel(true);
                    LauncherGuest = true;
                    joinId = request;
                    joinRequested = true;
                }
            }
            bool join = joinRequested;
            joinRequested = false;
            if (host || guestKey) OpenPanel(guestKey);
            if (guestKey && call == 0 && lobby == 0 && joinTarget == 0)
            {
                Report("Paste or enter a lobby ID, then press Join.");
            }
            // v0.5.1-b step 04: the lobby decides whether this leads to a co-op server or to the two-game prototype.
            if (join && call == 0 && lobby == 0)
            {
                if (ulong.TryParse(joinId, out var id) && IsLobbyId(id)) BeginJoin(id);
                else Report("Enter or paste the host's numeric lobby ID.");
            }
            if (RouteTick(host, leave)) return;
            if (call == 0 && lobby == 0 && !host) return;
            if (call == 0 && host)
            {
                if (lobby != 0) return;
                if (!SteamManager.Initialized) { Report("Steam is not ready."); return; }
                mm = SteamNative.SteamAPI_SteamMatchmaking_v009();
                net = SteamNative.SteamAPI_SteamNetworking_v006();
                utils = SteamAPI_SteamUtils_v009();
                var user = SteamNative.SteamAPI_SteamUser_v020();
                if (mm == IntPtr.Zero || net == IntPtr.Zero || utils == IntPtr.Zero || user == IntPtr.Zero)
                { Report("Steam interfaces unavailable."); return; }
                self = SteamNative.SteamAPI_ISteamUser_GetSteamID(user);
                callback = LobbyCreated;
                call = SteamAPI_ISteamMatchmaking_CreateLobby(mm, 1, 2); // Friends only
                Report(call == 0 ? "Steam rejected the lobby request." : "Waiting for Steam.");
            }

            if (call != 0)
            {
                if (!SteamAPI_ISteamUtils_IsAPICallCompleted(utils, call, out var failed)) return;
                var result = new byte[callback == LobbyCreated ? 16 : 24];
                bool ok = !failed && SteamAPI_ISteamUtils_GetAPICallResult(utils, call, result, result.Length, callback, out failed) && !failed;
                call = 0;
                if (!ok) { Report("Steam lobby request failed."); return; }
                bool created = callback == LobbyCreated;
                uint status = BitConverter.ToUInt32(result, created ? 0 : 16);
                if (status != 1)
                {
                    Report(!created && status == 2 ? "Join failed. Lobby no longer exists. Ask for a fresh ID."
                        : $"{(created ? "Host" : "Join")} failed (Steam status {status}).");
                    return;
                }
                lobby = BitConverter.ToUInt64(result, created ? 8 : 0); Hosting = created;
                if (created) SteamAPI_ISteamMatchmaking_SetLobbyData(mm, lobby, RouteKey, "direct");
                Plugin.L.LogInfo($"[online] Lobby {lobby}. F5 leaves.");
                Report(created ? "Waiting for your friend to join." : "Joined. Checking connection to host...");
                nextPoll = 0;
            }
            if (lobby == 0) return;
            if (leave)
            {
                SteamAPI_ISteamMatchmaking_LeaveLobby(mm, lobby);
                lobby = 0;
                SetPeer(0);
                Report("Left lobby.");
                return;
            }
            float now = Time.realtimeSinceStartup;
            if (now < nextPoll) return;
            nextPoll = now + 0.2f;
            ulong member = 0;
            int count = SteamAPI_ISteamMatchmaking_GetNumLobbyMembers(mm, lobby);
            for (int i = 0; i < count; i++)
            {
                ulong candidate = SteamAPI_ISteamMatchmaking_GetLobbyMemberByIndex(mm, lobby, i);
                if (candidate != self && candidate != 0) { member = candidate; break; }
            }
            SetPeer(member);
            if (peer == 0) return;
            SteamAPI_ISteamNetworking_AcceptP2PSessionWithUser(net, peer);
            if (!confirmed && now >= nextHello)
            {
                Send(Hello);
                nextHello = now + 2;
                if (!slowConnectionReported && now - checkStarted >= 15)
                {
                    slowConnectionReported = true;
                    Report("Peer joined. No packet reply yet. Retrying...");
                }
            }
            for (int i = 0; i < 8 && SteamAPI_ISteamNetworking_ReadP2PPacket(net, incoming, 4, out uint size, out ulong sender, Channel); i++)
            {
                if (sender != peer || size != 4 || incoming[0] != 78 || incoming[1] != 67 || incoming[2] != 4) continue;
                if (incoming[3] == 1) Send(Ack);
                if (incoming[3] == 2 && !confirmed)
                {
                    confirmed = true;
                    ClosePanel();
                    Report("Shared game connected.");
                }
            }
        }

        static void Send(byte[] message) =>
            SteamAPI_ISteamNetworking_SendP2PPacket(net, peer, message, 4, 2, Channel);

        static void SetPeer(ulong member)
        {
            if (member == peer) return;
            if (peer != 0)
            {
                WorldSync.Reset();
                SessionSync.Reset();
                SteamAPI_ISteamNetworking_CloseP2PChannelWithUser(net,peer,Channel+8);
                SteamAPI_ISteamNetworking_CloseP2PChannelWithUser(net,peer,Channel+7);
                OnlinePlayers.Reset();
                SteamAPI_ISteamNetworking_CloseP2PChannelWithUser(net, peer, Channel + 6);
                SteamAPI_ISteamNetworking_CloseP2PChannelWithUser(net, peer, Channel + 5);
                SteamAPI_ISteamNetworking_CloseP2PChannelWithUser(net, peer, Channel + 4);
                SteamAPI_ISteamNetworking_CloseP2PChannelWithUser(net, peer, Channel + 3);
                SteamAPI_ISteamNetworking_CloseP2PChannelWithUser(net, peer, Channel + 2);
                SteamAPI_ISteamNetworking_CloseP2PChannelWithUser(net, peer, Channel + 1);
                SteamAPI_ISteamNetworking_CloseP2PChannelWithUser(net, peer, Channel);
            }
            peer = member;
            confirmed = false;
            checkStarted = Time.realtimeSinceStartup;
            slowConnectionReported = false;
            nextHello = 0;
            if (lobby != 0) Report(member == 0 ? "Waiting for another player." : "Checking connection to the other player...");
        }
    }

    internal static class SteamLobbyApi
    {
        const string Dll = "steam_api64";
        [DllImport(Dll)] internal static extern IntPtr SteamAPI_SteamFriends_v017();
        [DllImport(Dll)] internal static extern IntPtr SteamAPI_ISteamFriends_GetPersonaName(IntPtr friends);
        [DllImport(Dll)] internal static extern IntPtr SteamAPI_ISteamFriends_GetFriendPersonaName(IntPtr friends, ulong user);
        [DllImport(Dll)] internal static extern IntPtr SteamAPI_SteamUtils_v009();
        [DllImport(Dll)] internal static extern ulong SteamAPI_ISteamMatchmaking_CreateLobby(IntPtr mm, int type, int max);
        [DllImport(Dll)] internal static extern ulong SteamAPI_ISteamMatchmaking_JoinLobby(IntPtr mm, ulong id);
        [DllImport(Dll)] internal static extern void SteamAPI_ISteamMatchmaking_LeaveLobby(IntPtr mm, ulong id);
        [DllImport(Dll)] internal static extern int SteamAPI_ISteamMatchmaking_GetNumLobbyMembers(IntPtr mm, ulong id);
        [DllImport(Dll)] internal static extern int SteamAPI_ISteamMatchmaking_GetLobbyMemberLimit(IntPtr mm, ulong id);
        [DllImport(Dll)] internal static extern void SteamAPI_ISteamMatchmaking_SetLobbyGameServer(IntPtr mm, ulong id, uint ip, ushort port, ulong server);
        [DllImport(Dll)] [return: MarshalAs(UnmanagedType.I1)] internal static extern bool SteamAPI_ISteamMatchmaking_GetLobbyGameServer(IntPtr mm, ulong id, out uint ip, out ushort port, out ulong server);
        [DllImport(Dll)] [return: MarshalAs(UnmanagedType.I1)] internal static extern bool SteamAPI_ISteamMatchmaking_RequestLobbyData(IntPtr mm, ulong id);
        [DllImport(Dll)] internal static extern IntPtr SteamAPI_ISteamMatchmaking_GetLobbyData(IntPtr mm, ulong id, [MarshalAs(UnmanagedType.LPUTF8Str)] string key);
        [DllImport(Dll)] [return: MarshalAs(UnmanagedType.I1)] internal static extern bool SteamAPI_ISteamMatchmaking_SetLobbyData(IntPtr mm, ulong id, [MarshalAs(UnmanagedType.LPUTF8Str)] string key, [MarshalAs(UnmanagedType.LPUTF8Str)] string value);
        [DllImport(Dll)] internal static extern ulong SteamAPI_ISteamMatchmaking_GetLobbyMemberByIndex(IntPtr mm, ulong id, int index);
        [DllImport(Dll)] [return: MarshalAs(UnmanagedType.I1)] internal static extern bool SteamAPI_ISteamUtils_IsAPICallCompleted(IntPtr utils, ulong call, [MarshalAs(UnmanagedType.I1)] out bool failed);
        [DllImport(Dll)] [return: MarshalAs(UnmanagedType.I1)] internal static extern bool SteamAPI_ISteamUtils_GetAPICallResult(IntPtr utils, ulong call, [Out] byte[] result, int size, int callback, [MarshalAs(UnmanagedType.I1)] out bool failed);
        [DllImport(Dll)] [return: MarshalAs(UnmanagedType.I1)] internal static extern bool SteamAPI_ISteamNetworking_SendP2PPacket(IntPtr net, ulong peer, byte[] data, uint size, int mode, int channel);
        [DllImport(Dll)] [return: MarshalAs(UnmanagedType.I1)] internal static extern bool SteamAPI_ISteamNetworking_ReadP2PPacket(IntPtr net, [Out] byte[] data, uint max, out uint size, out ulong sender, int channel);
        [DllImport(Dll)] [return: MarshalAs(UnmanagedType.I1)] internal static extern bool SteamAPI_ISteamNetworking_AcceptP2PSessionWithUser(IntPtr net, ulong peer);
        [DllImport(Dll)] [return: MarshalAs(UnmanagedType.I1)] internal static extern bool SteamAPI_ISteamNetworking_CloseP2PChannelWithUser(IntPtr net, ulong peer, int channel);
    }
}



