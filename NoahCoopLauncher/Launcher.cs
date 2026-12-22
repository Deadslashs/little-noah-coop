using System;
using System.Diagnostics;
using System.Drawing;
using System.IO;
using System.Windows.Forms;

internal static class Launcher
{
    internal static Image Artwork(string folder, string name)
    {
        try
        {
            string path = Path.Combine(folder, name);
            if (File.Exists(path)) using (var original = Image.FromFile(path)) return new Bitmap(original);
        }
        catch (ArgumentException) { }
        catch (IOException) { }
        return null;
    }

    [STAThread]
    static void Main(string[] args)
    {
        Application.EnableVisualStyles();
        string root = AppDomain.CurrentDomain.BaseDirectory;
        int parent;
        if (args.Length == 2 && (args[0] == "--apply" || args[0] == "--recover") && int.TryParse(args[1], out parent))
        { Updates.RunHelper(args[0], parent); return; }
        if (args.Length == 2 && args[0] == "--watchdog")
        {
            // Step 11: the server watchdog runs on its own, without the launcher window.
            try { Environment.Exit(ServerWatchdog.Run(Path.GetFullPath(args[1]))); }
            catch (Exception ex)
            {
                try { File.AppendAllText(Path.GetFullPath(args[1]) + ".error.txt", DateTime.UtcNow.ToString("O") + " " + ex + Environment.NewLine); } catch { }
                Environment.Exit(4);
            }
        }
        bool development = args.Length >= 1 && args[0] == "--dev";
        // Step 13 tests: development mode may run from a test copy of the game (--test-root), never in release mode.
        if (development && args.Length == 3 && args[1] == "--test-root")
        {
            root = Path.GetFullPath(args[2]).TrimEnd('\\') + "\\";
            ModInstall.TestRoot = true;
        }
        else if (args.Length > 1) development = false;
        if (!development && args.Length != 0)
        { MessageBox.Show("Run without arguments for release mode or use --dev for development."); return; }
        using (var gate = new System.Threading.Mutex(false, Updates.MutexName(root)))
        using (var show = new System.Threading.EventWaitHandle(false, System.Threading.EventResetMode.AutoReset, Updates.MutexName(root) + ".show"))
        {
            bool acquired;
            try { acquired = gate.WaitOne(0); } catch (System.Threading.AbandonedMutexException) { acquired = true; }
            // Step 13 (S24): a launcher hidden in the tray while hosting is brought back instead of opening a second one.
            if (!acquired) { show.Set(); return; }
            showRequest = show;
            try
            {
                if (File.Exists(Path.Combine(Updates.Stage(root), "installing")))
                {
                    if (development) throw new IOException("Unfinished release update. Back up your local build before recovering in release mode.");
                    Updates.StartHelper(root, true); return;
                }
                ShowLauncher(root, development);
            }
            catch (Exception ex) { MessageBox.Show(ex.Message, "Little Noah Co-op"); }
            finally { gate.ReleaseMutex(); }
        }
    }
    static System.Threading.EventWaitHandle showRequest;

    // The one request P1's game reads when it starts: the lobby to join. Null removes a request no game has read, so
    // Host Co-op never carries out an earlier Join (v0.5.1-b step 02).
    internal static void SetJoinRequest(string root, string lobby)
    {
        string dest = Path.Combine(root, "BepInEx", "config", "NoahCoop.launch");
        if (lobby != null)
        {
            Directory.CreateDirectory(Path.GetDirectoryName(dest));
            HostCoop.WriteText(dest, lobby);
        }
        else if (File.Exists(dest)) File.Delete(dest);
    }

    // Opens P1's game through Steam. A test root opens its own copy instead, and only with an isolated profile
    // (NOAH_TEST_GAME, name=value pairs separated by semicolons), so a test never reaches P1's real saves.
    internal static void StartGame(string root, bool development)
    {
        if (development && Environment.GetEnvironmentVariable("NOAH_TEST_LAUNCH_FAIL") == "1") throw new InvalidOperationException("test: the game launch was made to fail");
        if (!ModInstall.TestRoot)
        {
            Process.Start(new ProcessStartInfo("steam://rungameid/1883260") { UseShellExecute = true });
            return;
        }
        string profile = Environment.GetEnvironmentVariable("NOAH_TEST_GAME");
        if (string.IsNullOrEmpty(profile) || !profile.Contains("NOAH_SESSION=")) throw new InvalidOperationException("The test root has no isolated game profile.");
        var info = new ProcessStartInfo(Path.Combine(root, "LittleNoah.exe"), "-screen-fullscreen 0 -screen-width 640 -screen-height 360")
            { UseShellExecute = false, WorkingDirectory = root };
        foreach (string pair in profile.Split(';'))
        {
            int at = pair.IndexOf('=');
            if (at > 0) info.EnvironmentVariables[pair.Substring(0, at)] = pair.Substring(at + 1);
        }
        Process.Start(info);
    }

    static string DevelopmentBuildLabel()
    {
        const string separator = " \u00b7 ";
        string milestone = BuildInfo.DevelopmentMilestone;
        int step = BuildInfo.DevelopmentStep;
        string source = BuildInfo.RoadmapSource;
        string commit = BuildInfo.GitCommit;
        bool complete = BuildInfo.DevelopmentComplete;
        string progress = milestone.Length == 0 ? "Roadmap unknown" : milestone + separator +
            (complete ? "Complete" : step == 0 ? "No completed steps" : "Step " + step.ToString("00"));
        if (source == "local snapshot") progress += " (local snapshot)";
        string revision = commit.Length == 0 ? "commit unknown" : commit.Substring(0, 8);
        return progress + separator + revision + (BuildInfo.GitTrackedChanges ? "+" : "");
    }

    static void ShowLauncher(string root, bool development)
    {
        var form = new Form { Text = "Little Noah: Scion of Paradise | Co-op", ClientSize = new Size(730, 540),
            StartPosition = FormStartPosition.CenterScreen, FormBorderStyle = FormBorderStyle.FixedDialog,
            MaximizeBox = false };
        var theme = new LauncherTheme(form, root);
        var title = new Label { UseCompatibleTextRendering = true, Text = "Steam Co-op", Left = 52, Top = 199, AutoSize = true,
            BackColor = Color.Transparent, Font = theme.Title };
        var label = new Label { UseCompatibleTextRendering = true, Text = "Host's lobby ID", Left = 54, Top = 253, AutoSize = true, BackColor = Color.Transparent };
        var id = new TextBox { Left = 69, Top = 291, Width = 590, MaxLength = 22, BackColor = LauncherTheme.Paper,
            ForeColor = LauncherTheme.Ink, BorderStyle = BorderStyle.None, Font = new Font("Segoe UI", 19, GraphicsUnit.Pixel) };
        var join = theme.ActionButton("Join friend", "JoinFriend", 54, 342, 300, 56, false);
        var host = theme.ActionButton("Host Co-op", "HostCoop", 376, 342, 300, 56, true);
        var updates = new LinkLabel { UseCompatibleTextRendering = true, Text = "Checking for updates...", Left = 363, Top = 201, Width = 311, Height = 30,
            BackColor = Color.Transparent, TextAlign = ContentAlignment.MiddleRight, LinkColor = LauncherTheme.Link,
            ActiveLinkColor = Color.Maroon, DisabledLinkColor = LauncherTheme.Ink };
        form.Controls.Add(updates);
        form.Text += development ? " (Development: " + DevelopmentBuildLabel() + ")" : " (Release)";
        if (development) { updates.Enabled = false; updates.Text = "Local build | Updates off"; }
        var mod = new Label { UseCompatibleTextRendering = true, AutoEllipsis = true, UseMnemonic = false, Left = 56, Top = 424, Width = 618, Height = 58, BackColor = Color.Transparent, TextAlign = ContentAlignment.TopCenter };
        form.Controls.Add(mod);
        Action inspect = () =>
        {
            ModInstall.CheckGameFolder(root);
            var installed = ModInstall.Inspect(root, development);
            mod.Text = "Installed mod: " + installed.Version + (installed.Extra.Count > 0 ? " (extra copies found)" : "")
                + (installed.Healthy ? "" : development ? "  |  Check local build" : "  |  Will repair before play")
                + (BepRuntime.IsReady(root) ? "" : "  |  BepInEx 793 required");
        };
        Updates.Release latest = null;
        Updates.Asset asset = null;
        bool installing = false;
        Func<bool, System.Threading.Tasks.Task> check = async manual =>
        {
            updates.Enabled = false;
            try
            {
                latest = await System.Threading.Tasks.Task.Run(() => Updates.Latest());
                if (form.IsDisposed) return;
                asset = Updates.NewAsset(latest);
                updates.Text = asset == null ? "Launcher v" + Updates.Current : "Install update  " + latest.tag_name;
            }
            catch (Exception ex)
            {
                if (form.IsDisposed) return;
                asset = null; updates.Text = "Retry update check";
                if (manual) MessageBox.Show(form, ex.Message, "Update check failed");
            }
            finally { if (!form.IsDisposed && !installing) updates.Enabled = true; }
        };
        form.Shown += async (sender,args) =>
        {
            try { inspect(); }
            catch (Exception ex) { mod.Text = ex.Message; }
            if (!development) await check(false);
        };
        updates.LinkClicked += async (sender,args) =>
        {
            if (development) return;
            if (asset == null) { await check(true); return; }
            installing = true;
            updates.Enabled = join.Enabled = host.Enabled = false;
            try
            {
                Updates.EnsureGameClosed();
                updates.Text = "Downloading " + latest.tag_name;
                await System.Threading.Tasks.Task.Run(() => Updates.Download(root, latest, asset));
                Updates.StartHelper(root, false);
                installing = false; form.Close();
            }
            catch (Exception ex)
            {
                installing = false; updates.Text = "Retry update  " + latest.tag_name;
                updates.Enabled = join.Enabled = host.Enabled = true;
                MessageBox.Show(form, ex.Message, "Update failed");
            }
        };
        form.FormClosing += (sender,args) => { if (installing) args.Cancel = true; };
        // Step 13 (S37): Host Co-op starts the server and its watchdog; joining a friend starts no local server.
        Func<System.Threading.Tasks.Task> prepare = async () =>
        {
            ModInstall.CheckGameFolder(root);
            mod.Text = "Checking BepInEx and installing build 793 if needed...";
            await System.Threading.Tasks.Task.Run(() => BepRuntime.Ensure(root));
            var version = ModInstall.Inspect(root, development).Prepare(root);
            ModInstall.CheckRunningGame(root, version, HostCoop.Load(root).ServerCopy);
        };
        var hosting = new HostUi(form, theme, root, development, new Control[] { label, id, join, host }, host, mod, prepare);
        if (showRequest != null)
            System.Threading.ThreadPool.RegisterWaitForSingleObject(showRequest, (state, timedOut) =>
            {
                try { if (!form.IsDisposed) form.BeginInvoke(new Action(hosting.ShowWindow)); } catch (InvalidOperationException) { }
            }, null, -1, false);
        form.FormClosed += (sender, args) => hosting.Dispose();
        Action launch = async () =>
        {
            try
            {
                ulong value;
                string request = id.Text.Trim();
                if (!ulong.TryParse(request, out value) || ((value >> 52) & 15) != 8 || ((value >> 32) & 0x40000) == 0 || (uint)value == 0)
                    throw new InvalidOperationException("Paste the full numeric Steam lobby ID from the host.");
                ModInstall.CheckGameFolder(root);
                installing = true;
                updates.Enabled = join.Enabled = host.Enabled = false;
                mod.Text = "Checking BepInEx and installing build 793 if needed...";
                await System.Threading.Tasks.Task.Run(() => BepRuntime.Ensure(root));
                var version = ModInstall.Inspect(root, development).Prepare(root);
                ModInstall.CheckRunningGame(root, version, HostCoop.Load(root).ServerCopy);
                SetJoinRequest(root, request);
                StartGame(root, development);
                installing = false;
                form.Close();
            }
            catch (Exception ex) { MessageBox.Show(form, ex.Message, "Little Noah Co-op"); }
            finally
            {
                installing = false;
                if (!form.IsDisposed)
                {
                    updates.Enabled = !development;
                    join.Enabled = host.Enabled = true;
                    try { inspect(); } catch (Exception ex) { mod.Text = ex.Message; }
                }
            }
        };
        join.Click += (sender, args) => launch();
        form.AcceptButton = join;
        form.Controls.AddRange(new Control[] {title, label, id, join, host});
        form.Shown += (sender, args) => id.Focus();
        Application.Run(form);
    }
}


