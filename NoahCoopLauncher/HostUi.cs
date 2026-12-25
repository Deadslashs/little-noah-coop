using System;
using System.Diagnostics;
using System.Drawing;
using System.IO;
using System.Threading.Tasks;
using System.Windows.Forms;

// Step 13 (S08, S11, S24-25, S37): Host Co-op in the launcher window, and the tray.
//  - Host Co-op: prepares the server copy and the template, lets P1 pick a save slot, shows the S08 prompt for a
//    slot that has a session (Resume, Start New Session after confirmation, Cancel), starts the server through the
//    watchdog and opens P1's game. One server at a time: the button stays off while hosting.
//  - While hosting the window shows the server's status and P1's controls: Start run, Stop Hosting (Save & Quit,
//    Give Up with confirmation, Cancel), Retry and End when saving failed, Retry when blocked, and approval of a
//    stage rollback (S44). Each control is a file in the server's profile, which the server checks itself.
//  - Closing the window while hosting keeps hosting and the watchdog: the launcher goes to the tray (S24).
//    A launcher opened again finds a running watchdog and shows its hosting.
internal sealed class HostUi
{
    readonly Form form;
    readonly string root;
    readonly bool development;
    readonly Control[] lobbyControls;
    readonly Button host;
    readonly Label mod;
    readonly Func<Task> prepare;
    HostCoop.Config config;
    Process watchdog;
    HostCoop.Snapshot last;
    NotifyIcon tray;
    Panel panel;
    Label status;
    Button startRun, stopHosting, retry, end, approve, back;
    Button timeout;
    readonly Timer poll = new Timer { Interval = 1000 };
    bool busy, exiting;

    internal HostUi(Form form, LauncherTheme theme, string root, bool development, Control[] lobbyControls, Button host, Label mod, Func<Task> prepare)
    {
        this.form = form; this.root = root; this.development = development;
        this.lobbyControls = lobbyControls; this.host = host; this.mod = mod; this.prepare = prepare;
        config = HostCoop.Load(root);
        Build(theme);
        host.Text = "Host Co-op";
        host.Name = "HostCoop";
        host.Click += async (s, e) => await Host();
        poll.Tick += (s, e) => Refresh();
        form.FormClosing += Closing;
        form.Shown += (s, e) => Reattach();
    }

    internal bool Hosting { get { return watchdog != null && !watchdog.HasExited; } }

    void Build(LauncherTheme theme)
    {
        panel = new Panel { Left = 51, Top = 272, Width = 628, Height = 137, Visible = false, Name = "HostingPanel", BackColor = Color.White };
        status = new Label { Font = new Font("Segoe UI", 14, GraphicsUnit.Pixel), AutoEllipsis = true, UseMnemonic = false, Left = 4, Top = 0, Width = 620, Height = 86, Name = "HostStatus" };
        startRun = theme.ActionButton("Start run", "StartRun", 0, 88, 135, 45, true);
        stopHosting = theme.ActionButton("Stop Hosting...", "StopHosting", 139, 88, 162, 45, false);
        retry = theme.ActionButton("Retry", "RetryServer", 305, 88, 108, 45, false);
        end = theme.ActionButton("End at checkpoint", "EndAtCheckpoint", 417, 88, 211, 45, false);
        approve = theme.ActionButton("Approve rollback...", "ApproveRollback", 305, 88, 220, 45, false);
        back = theme.ActionButton("Back", "HostBack", 0, 88, 135, 45, false);
        panel.Controls.AddRange(new Control[] { status, startRun, stopHosting, retry, end, approve, back });
        form.Controls.Add(panel);
        panel.BringToFront();
        // A flat button drawn as a link: it takes keyboard focus, Enter and the button-click message like any button.
        timeout = new Button { UseCompatibleTextRendering = true, Left = 345, Top = 241, Width = 333, Height = 31, TextAlign = ContentAlignment.MiddleRight, FlatStyle = FlatStyle.Flat, ForeColor = LauncherTheme.Link,
            BackColor = Color.White, Font = new Font(form.Font, FontStyle.Underline), Cursor = Cursors.Hand, Name = "EmptyTimeout" };
        timeout.FlatAppearance.BorderSize = 0;
        timeout.FlatAppearance.MouseOverBackColor = timeout.FlatAppearance.MouseDownBackColor = Color.White;
        ShowTimeout();
        timeout.Click += (s, e) => ChooseTimeout();
        form.Controls.Add(timeout);
        timeout.BringToFront();
        // Each command goes to the server shown when P1 clicked (Step 13 review: never to a replacement).
        startRun.Click += (s, e) => Send(last, "NoahServer.start", "", StartSent);
        retry.Click += (s, e) => Send(last, "NoahServer.retry", "", "Retry sent to the server.");
        end.Click += (s, e) =>
        {
            var chosen = last;
            if (Ask(Friend(chosen) + "End hosting at the last valid checkpoint? The next start resumes from it.", "End at checkpoint"))
                Send(chosen, "NoahServer.end", "", "End sent to the server.");
        };
        approve.Click += (s, e) => Approve();
        stopHosting.Click += async (s, e) => await StopHosting();
        back.Click += (s, e) => ShowLobby();
        tray = new NotifyIcon { Icon = form.Icon ?? SystemIcons.Application, Text = "Little Noah Co-op", Visible = false };
        var menu = new ContextMenuStrip();
        menu.Items.Add("Open", null, (s, e) => ShowWindow());
        menu.Items.Add("Stop Hosting...", null, async (s, e) => { ShowWindow(); await StopHosting(); });
        menu.Items.Add("Exit", null, (s, e) => ExitFromTray());
        tray.ContextMenuStrip = menu;
        tray.DoubleClick += (s, e) => ShowWindow();
    }

    const string StartSent = "Start command sent to the server.", BackInTown = "Back in town. Start the next run when you like.",
        StartFailed = "The run did not start: who plays it could not be saved. Try again.";
    bool startFailing;

    void ShowTimeout()
    {
        timeout.Text = "Empty-session timeout: " + (config.Timeout == "unlimited" ? "unlimited" : config.Timeout + " min");
    }

    void ChooseTimeout()
    {
        using (var d = new Form { Text = "Empty-session timeout", ClientSize = new Size(360, 150), FormBorderStyle = FormBorderStyle.FixedDialog,
            StartPosition = FormStartPosition.CenterParent, MaximizeBox = false, MinimizeBox = false })
        {
            var info = new Label { UseMnemonic = false, Left = 12, Top = 10, Width = 336, Height = 40, Text = "When every player has left a session, the server waits this long, then stops and keeps the session to resume." };
            var box = new ComboBox { Left = 12, Top = 58, Width = 200, DropDownStyle = ComboBoxStyle.DropDownList, Name = "TimeoutChoice" };
            foreach (var v in new[] { "5", "10", "15", "30", "60", "unlimited" }) box.Items.Add(v == "unlimited" ? "Unlimited" : v + " minutes");
            int at = Array.IndexOf(new[] { "5", "10", "15", "30", "60", "unlimited" }, config.Timeout);
            box.SelectedIndex = at >= 0 ? at : 2;
            var ok = new Button { Text = "Save", Left = 180, Top = 104, Width = 80, DialogResult = DialogResult.OK, Name = "TimeoutSave" };
            var cancel = new Button { Text = "Cancel", Left = 268, Top = 104, Width = 80, DialogResult = DialogResult.Cancel };
            d.Controls.AddRange(new Control[] { info, box, ok, cancel });
            d.AcceptButton = ok; d.CancelButton = cancel;
            if (LauncherTheme.Show(d, form) != DialogResult.OK) return;
            string value = new[] { "5", "10", "15", "30", "60", "unlimited" }[box.SelectedIndex];
            try { HostCoop.SaveTimeout(config, value); ShowTimeout(); }
            catch (Exception ex) { MessageBox.Show(form, ex.Message, "Little Noah Co-op"); }
            if (Hosting) MessageBox.Show(form, "The new timeout applies the next time hosting starts.", "Little Noah Co-op");
        }
    }

    // ---- Host Co-op ----

    async Task Host()
    {
        if (busy || Hosting) return;   // repeated clicks start nothing more
        busy = true;
        foreach (var l in lobbyControls) l.Enabled = false;   // v0.5.1-b step 02: no join while hosting is prepared
        try
        {
            config = HostCoop.Load(root);
            if (HostCoop.RunningWatchdog(config) != null) { Reattach(); return; }
            HostCoop.RequireNoServer(config);   // before anything is prepared or changed
            await prepare();
            var c = config;
            Action<string> say = text => { if (!form.IsDisposed) form.BeginInvoke(new Action(() => mod.Text = text)); };
            mod.Text = await Task.Run(() => HostCoop.EnsureServerCopy(c, say));
            string problem;
            HostCoop.CheckTemplate(c, out problem);
            if (problem != null)
            {
                if (!Ask(problem + "\r\n\r\nSet it aside (it is kept beside it for review) and make a new one? This takes a few minutes. No: hosting does not start.", "Server template"))
                    return;
                mod.Text = "Template set aside: " + HostCoop.SetAsideTemplate(c);
            }
            var template = await Task.Run(() => HostCoop.MakeTemplate(c, say));
            mod.Text = "Server copy and template ready.";
            var slot = PickSlot();
            if (slot == null) return;
            bool fresh = false;
            if (slot.HasSession)
            {
                string choice = Recovery(slot);
                if (choice == null) return;
                fresh = choice == "new";
            }
            HostCoop.RequireNoServer(c);   // again: P1 may have taken a while to choose
            Launcher.SetJoinRequest(root, null);
            watchdog = HostCoop.StartWatchdog(c, template, slot, fresh, Application.ExecutablePath);
            ShowHosting();   // Step 13 review: the server is managed from here whatever happens to P1's game launch
            if (c.LaunchGame && !GameRunning() && await ServerOnline()) LaunchGame();
        }
        catch (Exception ex) { MessageBox.Show(form, ex.Message, "Host Co-op"); }
        finally { busy = false; if (!Hosting && !form.IsDisposed) foreach (var l in lobbyControls) l.Enabled = true; }
    }

    // v0.5.1-b step 02: another copy of the game started before the server's Steam login can keep the server out of
    // Steam (v0.5.0-b step 07), so P1's game opens once the server is online. False when hosting ended first. After two
    // minutes without a login the game opens anyway: the server keeps trying, and P1 can still finish the introduction.
    async Task<bool> ServerOnline()
    {
        mod.Text = "Your game opens once the server is on Steam...";
        for (int i = 0; i < 240; i++)
        {
            if (!Hosting) { mod.Text = "Your game was not opened: hosting has ended."; return false; }
            if (last != null && last.SteamId != null) { mod.Text = "Server online. Opening your game..."; return true; }
            await Task.Delay(500);
        }
        mod.Text = "The server is not on Steam yet. Opening your game; the server keeps trying.";
        return true;
    }

    // Opens P1's game through Steam. A failure leaves hosting running; P1 can open the game from Steam.
    void LaunchGame()
    {
        try
        {
            Launcher.StartGame(root, development);
            mod.Text = "Load the hosted slot in your game.";
        }
        catch (Exception ex)
        {
            mod.Text = "Your game could not be opened; the server keeps hosting.";
            MessageBox.Show(form, "Hosting has started, but your game could not be opened: " + ex.Message +
                "\r\n\r\nOpen Little Noah from Steam and load the hosted slot. The server keeps running and is managed from this window.", "Host Co-op");
        }
    }

    // P1's own game (this folder's LittleNoah.exe) is running; the server's copy does not count.
    bool GameRunning()
    {
        string exe = Path.GetFullPath(Path.Combine(root, "LittleNoah.exe"));
        foreach (var p in Process.GetProcessesByName("LittleNoah"))
            using (p)
                try { if (string.Equals(p.MainModule.FileName, exe, StringComparison.OrdinalIgnoreCase)) return true; }
                catch (System.ComponentModel.Win32Exception) { }
                catch (InvalidOperationException) { }   // it closed meanwhile
                catch (NullReferenceException) { }   // it has only just started: .NET knows no main module of it yet
        return false;
    }

    HostCoop.SlotInfo PickSlot()
    {
        var slots = HostCoop.Slots(config);
        using (var d = new Form { Text = "Host Co-op: choose a save slot", ClientSize = new Size(600, 230), FormBorderStyle = FormBorderStyle.FixedDialog,
            StartPosition = FormStartPosition.CenterParent, MaximizeBox = false, MinimizeBox = false })
        {
            var info = new Label { UseMnemonic = false, Left = 12, Top = 10, Width = 576, Height = 36, Text = "Choose the save slot to host. Load the same slot in your game. A slot without a save waits for you to finish the introduction." };
            d.Controls.Add(info);
            HostCoop.SlotInfo picked = null;
            for (int i = 0; i < 3; i++)
            {
                var s = slots[i];
                var b = new Button { Text = s.Summary, Left = 12, Top = 52 + i * 52, Width = 576, Height = 46, TextAlign = ContentAlignment.MiddleLeft,
                    Name = "Slot" + s.Slot + s.Slot };
                b.Click += (sender, e) => { picked = s; d.DialogResult = DialogResult.OK; };
                d.Controls.Add(b);
            }
            var cancel = new Button { Text = "Cancel", Left = 508, Top = 210 - 2, Width = 80, Height = 0, DialogResult = DialogResult.Cancel, Visible = false };
            d.Controls.Add(cancel); d.CancelButton = cancel;
            return LauncherTheme.Show(d, form) == DialogResult.OK ? picked : null;
        }
    }

    // S08: Resume, Start New Session (after confirmation) or Cancel without changes. Returns "resume", "new" or null.
    string Recovery(HostCoop.SlotInfo s)
    {
        while (true)
        {
            string choice = null;
            using (var d = new Form { Text = "Co-op session in slot " + s.Slot, ClientSize = new Size(480, 250), FormBorderStyle = FormBorderStyle.FixedDialog,
                StartPosition = FormStartPosition.CenterParent, MaximizeBox = false, MinimizeBox = false })
            {
                var text = new Label { UseMnemonic = false, Left = 12, Top = 10, Width = 456, Height = 180, Text = HostCoop.RecoveryText(s), Name = "RecoveryText" };
                var resume = new Button { Text = "Resume Session", Left = 12, Top = 200, Width = 140, Height = 36, Name = "ResumeSession" };
                var fresh = new Button { Text = "Start New Session", Left = 160, Top = 200, Width = 150, Height = 36, Name = "NewSession" };
                var cancel = new Button { Text = "Cancel", Left = 380, Top = 200, Width = 88, Height = 36, DialogResult = DialogResult.Cancel, Name = "CancelSession" };
                resume.Click += (sender, e) => { choice = "resume"; d.DialogResult = DialogResult.OK; };
                fresh.Click += (sender, e) => { choice = "new"; d.DialogResult = DialogResult.OK; };
                d.Controls.AddRange(new Control[] { text, resume, fresh, cancel });
                d.CancelButton = cancel;
                if (LauncherTheme.Show(d, form) != DialogResult.OK) return null;
            }
            if (choice == "resume") return choice;
            if (Ask("Start a new co-op session in slot " + s.Slot + "? The current session is archived, not deleted, and a new world is made from your save.", "Start New Session"))
                return "new";
        }
    }

    bool Ask(string text, string title)
    {
        return MessageBox.Show(form, text, title, MessageBoxButtons.YesNo, MessageBoxIcon.Question, MessageBoxDefaultButton.Button2) == DialogResult.Yes;
    }

    // ---- Hosting ----

    void Reattach()
    {
        var running = HostCoop.RunningWatchdog(config);
        if (running == null) return;
        watchdog = running;
        ShowHosting();
    }

    void ShowHosting()
    {
        foreach (var c in lobbyControls) c.Visible = false;
        host.Enabled = false;
        panel.Visible = true;
        back.Visible = false;
        Refresh();
        poll.Start();
    }

    void ShowLobby()
    {
        poll.Stop();
        panel.Visible = false;
        foreach (var c in lobbyControls) c.Visible = c.Enabled = true;
        watchdog = null;
        tray.Visible = false;
    }

    void Refresh()
    {
        // Whether hosting has ended is decided before the read: the watchdog writes its final status before it exits,
        // so a read after an exit is never older than that status (the poll stops once hosting has ended).
        bool hosting = Hosting;
        last = HostCoop.Read(config, watchdog);
        var s = last;
        string server = s.Server == null ? (s.Stale ? "starting (the previous server's status is ignored)" : "starting") : s.Server;
        string text;
        if (!hosting)
        {
            text = "Hosting has ended: " + Ended(s);
            poll.Stop();
        }
        else
            text = "Hosting slot server: " + server + (s.Step != null ? " - " + s.Step : "") +
                   (s.Restarts > 0 ? "\r\nWatchdog restarts: " + s.Restarts : "") +
                   "\r\nSteam: " + (s.SteamId != null ? "server online" : server == "unavailable" ? "Steam login lost; reconnecting" : "not yet logged on") +
                   (server == "ready" && s.Guest != null ? "\r\nP2: " + Players(s) : "") +
                   (s.Watch == "restarting" ? "\r\nThe watchdog is restarting the server: " + s.WatchWhy : "");
        if (status.Text != text) status.Text = text;
        bool inTown = s.Step != null && s.Step.StartsWith("Ready: waiting in town for P1's start command", StringComparison.Ordinal);
        if (inTown && !startRun.Visible && mod.Text == StartSent) mod.Text = startFailing ? StartFailed : BackInTown;
        else if (!inTown && startRun.Visible && (mod.Text == BackInTown || mod.Text == StartFailed)) mod.Text = "";   // the next run, also when started from P1's game
        // Waiting in town again straight after this step means that no run began.
        startFailing = s.Step != null && s.Step.StartsWith("Starting the run: saving who plays it", StringComparison.Ordinal);
        startRun.Visible = hosting && inTown && s.Profile != null;
        stopHosting.Visible = hosting;
        retry.Visible = hosting && (server == "blocked" || (server == "paused" && s.Step != null && s.Step.StartsWith("Waiting for P1: saving failed", StringComparison.Ordinal)));
        end.Visible = hosting && server == "paused" && s.Step != null && s.Step.StartsWith("Waiting for P1: saving failed", StringComparison.Ordinal);
        approve.Visible = hosting && s.RollbackRequest != null;
        if (approve.Visible) retry.Visible = end.Visible = false;
        back.Visible = !hosting;
        if (!hosting) tray.Visible = false;
    }

    // Who is in the co-op world. A player who waits for town or whose link is lost has the game open, so nobody is told to open it.
    string Players(HostCoop.Snapshot s)
    {
        string guest = s.Guest == "absent" ? "not here" : s.Guest == "waiting" ? "waiting for the world to return to town" : s.Guest == "lost" ? "connection lost, reconnecting" : s.Guest;
        return guest +
            (s.Host == "waiting" ? ". You are waiting: you come in when the world is back in town." :
             s.Host == "lost" ? ". Your game lost its connection and is reconnecting." :
             s.Host != "absent" || s.Guest == "absent" ? "" :
             GameRunning() ? ". Your game is open but not in the co-op world yet." : ". You are away: open Little Noah from Steam to come back.");
    }

    static string Ended(HostCoop.Snapshot s)
    {
        switch (s.Watch)
        {
            case "finished": return s.WatchWhy ?? "the server stopped";
            case "gave-up": return "three restarts in a row failed (" + s.WatchWhy + "). Check the server, then host again.";
            case "startup-failed": return "the server could not start (" + s.WatchWhy + "). Choose Back, then Host Co-op to try again.";
            case "stopped": return "the server was stopped.";
            default: return s.WatchWhy ?? "the watchdog ended.";
        }
    }

    // chosen: the server state P1 chose on. The command is written only if the server is still that process with that
    // profile (the poll timer replaces last every second, also while a question is open).
    bool Send(HostCoop.Snapshot chosen, string file, string text, string done)
    {
        try { HostCoop.SendTo(config, watchdog, chosen, file, text); mod.Text = done; return true; }
        catch (Exception ex) { MessageBox.Show(form, ex.Message, "Little Noah Co-op"); return false; }
    }

    // The game decides where Save & Quit and Give Up are offered (an uncleared fight, early in a new game). When it
    // refuses, the server says why in NoahServer-stop-refused.txt; the launcher shows it instead of waiting in silence.
    async Task ShowRefusal(string name, string before)
    {
        for (int i = 0; i < 60; i++)
        {
            await Task.Delay(250);
            var now = HostCoop.Read(config, watchdog);
            if (!now.Hosting || now.Server == "stopped") return;
            if (now.StopRefused != null && now.StopRefused != before)
            {
                var l = Lines(now.StopRefused);
                string why = l.Length > 1 ? string.Join(" ", l, 1, l.Length - 1) : "no reason given";
                mod.Text = name + " was not done: the game does not offer it here.";
                // Titled Stop Hosting: accessibility tools read a title's "&" as a shortcut marker ("Save  Quit"); a
                // message box itself shows "&" as written (checked on screen 19 December 2026).
                MessageBox.Show(form, name + " was not done. " + why + ".\r\n\r\nHosting continues; nothing changed.", "Stop Hosting");
                return;
            }
            if (i >= 40 && now.Server != "ready") return;   // the stop is under way
        }
        var after = HostCoop.Read(config, watchdog);
        if (after.Hosting && after.Server == "ready")
            mod.Text = name + ": the server has not acted on it yet. Check the server's status before trying again.";
    }

    static string[] Lines(string request) { return (request ?? "").Replace("\r", "").Split(new[] { '\n' }, StringSplitOptions.RemoveEmptyEntries); }

    void Approve()
    {
        var chosen = last;
        var lines = Lines(chosen == null ? null : chosen.RollbackRequest);
        if (lines.Length < 2) return;
        if (Ask(string.Join("\r\n", lines, 1, lines.Length - 1) + "\r\n\r\nApprove this rollback?", "Approve rollback"))
            Send(chosen, "NoahServer.rollback", lines[0], "Rollback approval sent to the server.");
        else
            mod.Text = "Rollback not approved; the server keeps waiting for your choice.";
    }

    bool InRun()
    {
        try
        {
            string room = last == null || last.Profile == null ? null : Path.Combine(last.Profile, "NoahServer-room.txt");
            if (room == null || !File.Exists(room)) return false;
            var p = File.ReadAllText(room).Trim().Split(' ');
            return !(p.Length >= 2 && p[0] == "0" && p[1] == "0");
        }
        catch (IOException) { return false; }
    }

    // S25: Save & Quit, Give Up (confirmed), Cancel. Only a server that has no world yet (starting, or waiting for P1
    // to finish the introduction) is stopped outright. Step 13 review: a server holding for P1's choice (blocked:
    // checkpoint recovery, a rollback waiting for approval, an unverified Save & Quit, a blocked initialization; or
    // paused: failed saves, an unknown menu) is ended through its own End command, which keeps every checkpoint and
    // backup and approves nothing.
    async Task StopHosting()
    {
        if (!Hosting) return;
        var chosen = HostCoop.Read(config, watchdog);
        last = chosen;
        string server = string.IsNullOrEmpty(chosen.Server) ? "starting" : chosen.Server;
        if (server == "starting" || server == "waiting")
        {
            // The server itself decides (it stops only while it has no world); the launcher only asks the process P1
            // confirmed, in the state P1 saw. Without a known process there is nothing safe to ask.
            if (chosen.ServerStarted == null)
            {
                MessageBox.Show(form, "The server's process is not known right now (it may be starting or restarting). Nothing was stopped; try again in a moment.", "Stop Hosting");
                return;
            }
            if (!Ask("Stop the server? It is not hosting a world yet (" + server + "), so nothing is lost.", "Stop Hosting")) return;
            string why = await Task.Run(() => HostCoop.StopUnstarted(config, watchdog, chosen));
            Refresh();
            if (why != null) MessageBox.Show(form, why + "\r\n\r\nChoose Stop Hosting again if you still want to stop.", "Stop Hosting");
            return;
        }
        if (server == "blocked" || (server == "paused" && chosen.Step != null && chosen.Step.StartsWith("Waiting for P1:", StringComparison.Ordinal)))
        {
            if (chosen.Profile == null) return;
            string held = chosen.Step ?? server;
            if (Ask(Friend(chosen) + "The server is waiting for your choice: " + held + ".\r\n\r\nEnd hosting at the last valid checkpoint? Everything saved is kept, nothing is approved, and the next start resumes from it. " +
                    "(Retry, or a rollback approval, stays available instead.)", "Stop Hosting"))
            {
                var now = HostCoop.Read(config, watchdog);
                if (now.Step != held) { MessageBox.Show(form, "The server's state changed meanwhile (" + (now.Step ?? now.Server) + "). Nothing was sent; choose Stop Hosting again.", "Stop Hosting"); return; }
                Send(chosen, "NoahServer.end", "", "End sent to the server.");
            }
            return;
        }
        bool run = InRun();
        string choice = null;
        using (var d = new Form { Text = "Stop Hosting", ClientSize = new Size(460, 140), FormBorderStyle = FormBorderStyle.FixedDialog,
            StartPosition = FormStartPosition.CenterParent, MaximizeBox = false, MinimizeBox = false })
        {
            var info = new Label { UseMnemonic = false, Left = 12, Top = 10, Width = 436, Height = 60, Text = run
                ? "Save & Quit keeps the run to resume later (where the game allows it). Give Up ends the run as a defeat."
                : "Save & Quit keeps the session in town to resume later." };
            var save = new Button { Text = "Save && Quit", Left = 12, Top = 88, Width = 130, Height = 36, Name = "SaveQuit" };
            var give = new Button { Text = "Give Up...", Left = 150, Top = 88, Width = 130, Height = 36, Enabled = run, Name = "GiveUp" };
            var cancel = new Button { Text = "Cancel", Left = 360, Top = 88, Width = 88, Height = 36, DialogResult = DialogResult.Cancel, Name = "StopCancel" };
            save.Click += (s, e) => { choice = "suspend"; d.DialogResult = DialogResult.OK; };
            give.Click += (s, e) => { choice = "giveup"; d.DialogResult = DialogResult.OK; };
            d.Controls.AddRange(new Control[] { info, save, give, cancel });
            d.CancelButton = cancel;
            if (LauncherTheme.Show(d, form) != DialogResult.OK) return;
        }
        if (choice == "suspend")
        {
            string friend = Friend(HostCoop.Read(config, watchdog));
            if (friend != "" && !Ask(friend + "Stop hosting anyway?", "Stop Hosting")) { mod.Text = "Nothing was stopped; hosting continues."; return; }
            string before = chosen.StopRefused;
            if (Send(chosen, "NoahServer.suspend", "", "Save & Quit sent to the server.")) await ShowRefusal("Save & Quit", before);
            return;
        }
        // Give Up: the server makes a request naming the run; P1 confirms that request.
        string refusedBefore = chosen.StopRefused;
        if (!Send(chosen, "NoahServer.giveup", "", "Give Up requested.")) return;
        string request = null, refused = null;
        for (int i = 0; i < 40 && request == null && refused == null; i++)
        {
            await Task.Delay(250);
            last = HostCoop.Read(config, watchdog);
            request = last.GiveupRequest;
            if (last.StopRefused != null && last.StopRefused != refusedBefore) refused = last.StopRefused;
        }
        var lines = Lines(request);
        if (lines.Length < 2)
        {
            var r = Lines(refused);
            MessageBox.Show(form, "The server did not accept Give Up here. " + (r.Length > 1 ? string.Join(" ", r, 1, r.Length - 1) : "It gave no answer (no run in progress, or play is not free). Nothing changed."), "Give Up");
            return;
        }
        if (Ask(Friend(last) + string.Join("\r\n", lines, 1, lines.Length - 1) + "\r\n\r\nGive up this run?", "Confirm Give Up"))
        {
            string before = last.StopRefused;
            if (Send(chosen, "NoahServer.giveup", lines[0], "Give Up confirmed.")) await ShowRefusal("Give Up", before);
        }
        else
            Send(chosen, "NoahServer.cancel", "", "Give Up cancelled; the run continues.");
    }

    // v0.5.1-b step 18 (S24): every way to stop is confirmed with this in the question while P2's game is connected. The
    // answer is No unless P1 chooses Yes.
    static string Friend(HostCoop.Snapshot s)
    {
        if (s == null || s.Guest == null || s.Guest == "absent") return "";
        return "Your friend is connected as P2" + (s.Guest == "waiting" ? " and waits to come in" : s.Guest == "lost" ? " (reconnecting at the moment)" : "") + ". Stopping ends the session for your friend too.\r\n\r\n";
    }

    // ---- The tray (S24) ----

    void Closing(object sender, FormClosingEventArgs e)
    {
        var making = HostCoop.TemplateRun;
        if (making != null && !Hosting)
        {
            // Step 13 review: no template run outlives the launcher. Its partial profile is kept; no template is published.
            try { if (!making.HasExited) { making.Kill(); making.WaitForExit(10000); } } catch (InvalidOperationException) { } catch (System.ComponentModel.Win32Exception) { }
            return;
        }
        if (exiting || !Hosting || e.CloseReason != CloseReason.UserClosing) return;
        e.Cancel = true;
        form.Hide();
        tray.Visible = true;
        tray.ShowBalloonTip(3000, "Little Noah Co-op", "Still hosting. The server and its watchdog keep running; open the launcher from here.", ToolTipIcon.Info);
    }

    internal void ShowWindow()
    {
        if (form.IsDisposed) return;
        form.Show();
        if (form.WindowState == FormWindowState.Minimized) form.WindowState = FormWindowState.Normal;
        form.Activate();
        tray.Visible = Hosting && !form.Visible;
    }

    void ExitFromTray()
    {
        if (Hosting)
        {
            ShowWindow();
            MessageBox.Show(form, "The server is still hosting. Use Stop Hosting first; closing the window keeps hosting in the tray.", "Little Noah Co-op");
            return;
        }
        exiting = true;
        tray.Visible = false;
        form.Close();
    }

    internal void Dispose() { tray.Visible = false; tray.Dispose(); }
}
