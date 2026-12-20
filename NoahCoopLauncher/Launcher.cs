using System;
using System.Diagnostics;
using System.Drawing;
using System.IO;
using System.Windows.Forms;

internal static class Launcher
{
    static Image Artwork(string folder, string name)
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

    static void ShowLauncher(string root, bool development)
    {
        var form = new Form { Text = "Little Noah: Scion of Paradise | Co-op", ClientSize = new Size(650, 438),
            StartPosition = FormStartPosition.CenterScreen, FormBorderStyle = FormBorderStyle.FixedDialog,
            MaximizeBox = false, BackColor = Color.FromArgb(33, 45, 65), ForeColor = Color.Ivory,
            Font = new Font("Segoe UI", 11) };
        var banner = new Panel { Dock = DockStyle.Top, Height = 206, BackColor = Color.FromArgb(44, 72, 99) };
        string steam = Microsoft.Win32.Registry.GetValue(@"HKEY_CURRENT_USER\Software\Valve\Steam","SteamPath","") as string;
        string art = Path.Combine(steam ?? "", "appcache", "librarycache", "1883260");
        var hero = Artwork(art, "library_hero.jpg");
        var logo = Artwork(art, "logo.png");
        banner.Paint += (sender, args) =>
        {
            var g = args.Graphics;
            if (hero != null)
            {
                float zoom = Math.Max((float)banner.Width / hero.Width, (float)banner.Height / hero.Height);
                float width = hero.Width * zoom, height = hero.Height * zoom;
                g.DrawImage(hero, (banner.Width-width)/2, (banner.Height-height)/2, width, height);
            }
            using (var shade = new System.Drawing.Drawing2D.LinearGradientBrush(banner.ClientRectangle,
                Color.FromArgb(190, 15, 25, 38), Color.FromArgb(12, 15, 25, 38), 0f))
                g.FillRectangle(shade, banner.ClientRectangle);
            if (logo != null)
            {
                float fit = Math.Min(325f / logo.Width, 165f / logo.Height);
                g.DrawImage(logo, 22, (banner.Height-logo.Height*fit)/2, logo.Width*fit, logo.Height*fit);
            }
            else using (var font = new Font("Georgia", 30, FontStyle.Bold))
                g.DrawString("Little Noah", font, Brushes.Wheat, 22, 65);
            using (var rule = new Pen(Color.Wheat, 3)) g.DrawLine(rule, 0, banner.Height-2, banner.Width, banner.Height-2);
        };
        var title = new Label {Text = "Steam Co-op", Left = 24, Top = 218, AutoSize = true,
            ForeColor = Color.Wheat, Font = new Font("Georgia", 20, FontStyle.Bold)};
        var label = new Label {Text = "Host's lobby ID", Left = 26, Top = 264, AutoSize = true};
        var id = new TextBox { Left = 28, Top = 290, Width = 594, MaxLength = 22, Font = new Font("Segoe UI", 13) };
        var join = new Button {Text = "Join friend", Left = 28, Top = 337, Width = 290, Height = 48,
            BackColor = Color.Wheat, ForeColor = Color.FromArgb(31,44,62), FlatStyle = FlatStyle.Flat };
        var host = new Button {Text = "Host Co-op", Left = 332, Top = 337, Width = 290, Height = 48,
            BackColor = Color.FromArgb(46,68,88), ForeColor = Color.Ivory, FlatStyle = FlatStyle.Flat };
        host.FlatAppearance.BorderColor = Color.Wheat;
        form.Controls.Add(banner);
        var updates = new LinkLabel { Text = "Checking for updates...", Left = 391, Top = 232, Width = 232,
            TextAlign = ContentAlignment.MiddleRight, LinkColor = Color.Wheat, ActiveLinkColor = Color.White };
        form.Controls.Add(updates);
        form.Text += development ? " (Development)" : " (Release)";
        if (development) { updates.Enabled = false; updates.Text = "Local build | Updates off"; }
        var mod = new Label { UseMnemonic = false, Left = 28, Top = 394, Width = 594, Height = 32 };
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
        var hosting = new HostUi(form, root, development, new Control[] { label, id, join, host }, host, mod, prepare);
        if (showRequest != null)
            System.Threading.ThreadPool.RegisterWaitForSingleObject(showRequest, (state, timedOut) =>
            {
                try { if (!form.IsDisposed) form.BeginInvoke(new Action(hosting.ShowWindow)); } catch (InvalidOperationException) { }
            }, null, -1, false);
        form.FormClosed += (sender, args) => hosting.Dispose();
        Action launch = async () =>
        {
            string temp = null;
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
                string dir = Path.Combine(root, "BepInEx", "config");
                Directory.CreateDirectory(dir);
                string dest = Path.Combine(dir, "NoahCoop.launch");
                temp = Path.Combine(dir, Guid.NewGuid().ToString("N") + ".tmp");
                File.WriteAllText(temp, request);
                if (File.Exists(dest)) File.Replace(temp, dest, null); else File.Move(temp, dest);
                Process.Start(new ProcessStartInfo("steam://rungameid/1883260") {UseShellExecute = true});
                installing = false;
                form.Close();
            }
            catch (Exception ex) { MessageBox.Show(form, ex.Message, "Little Noah Co-op"); }
            finally
            {
                if (temp != null && File.Exists(temp)) File.Delete(temp);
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


