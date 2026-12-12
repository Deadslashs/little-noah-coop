using System;
using System.Diagnostics;
using System.Drawing;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Text;
using System.Windows.Forms;

internal sealed class P2Monitor : Form
{
    private static readonly string Root = Directory.GetParent(Application.StartupPath).FullName;
    private static readonly Color Gold = Color.FromArgb(248, 221, 165);
    private static readonly Color Sky = Color.FromArgb(165, 219, 236);
    private readonly Timer timer = new Timer { Interval = 500 };
    private readonly Label state, sample, session;
    private readonly TextBox server, client;
    private DateTime lastTraceWrite;
    private string lastSample = "Waiting for the first P2 movement sample.";

    protected override bool ShowWithoutActivation { get { return true; } }

    [STAThread]
    private static void Main()
    {
        Application.EnableVisualStyles();
        Application.SetCompatibleTextRenderingDefault(false);
        Application.Run(new P2Monitor());
    }

    private P2Monitor()
    {
        Text = "Little Noah | P2 Steam Monitor";
        ShowInTaskbar = true;
        BackColor = Color.FromArgb(29, 42, 63);
        ForeColor = Color.White;
        Font = new Font("Segoe UI", 10);
        ClientSize = new Size(660, 486);
        MinimumSize = Size;
        StartPosition = FormStartPosition.Manual;
        Rectangle desktop = Screen.PrimaryScreen.WorkingArea;
        Location = new Point(Math.Max(desktop.Left, desktop.Right - Width - 28), desktop.Top + 48);
        string game = Path.Combine(Root, "..", "LittleNoah.exe");
        if (File.Exists(game)) Icon = Icon.ExtractAssociatedIcon(game);

        var layout = new TableLayoutPanel { Dock = DockStyle.Fill, ColumnCount = 1,
            RowCount = 8, Padding = new Padding(19, 12, 19, 12) };
        Controls.Add(layout);
        layout.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 100));
        foreach (int height in new[] { 43, 28, 52, 31, 0, 31, 0, 30 })
            layout.RowStyles.Add(height == 0 ? new RowStyle(SizeType.Percent, 50)
                                            : new RowStyle(SizeType.Absolute, height));
        layout.Controls.Add(Caption("Little Noah   /   Player 2", Gold, 18, "Georgia"));
        state = Caption("", Sky, 11);
        sample = Caption("", Color.White, 10);
        layout.Controls.Add(state);
        layout.Controls.Add(sample);
        layout.Controls.Add(Caption("Anonymous Steam server", Gold, 11));
        server = LogBox();
        layout.Controls.Add(server);
        layout.Controls.Add(Caption("Steam client", Gold, 11));
        client = LogBox();
        layout.Controls.Add(client);
        session = Caption("", Sky, 9);
        layout.Controls.Add(session);
        timer.Tick += delegate { RefreshLogs(); };
        Shown += delegate { RefreshLogs(); timer.Start(); };
        FormClosed += delegate { timer.Dispose(); };
    }

    private static Label Caption(string text, Color color, int size, string family = "Segoe UI")
    {
        return new Label { Text = text, ForeColor = color, Dock = DockStyle.Fill,
            TextAlign = ContentAlignment.MiddleLeft, UseMnemonic = false,
            Font = new Font(family, size, size > 10 ? FontStyle.Bold : FontStyle.Regular) };
    }

    private static TextBox LogBox()
    {
        return new TextBox { Dock = DockStyle.Fill, ReadOnly = true, Multiline = true,
            BackColor = Color.FromArgb(17, 30, 49), ForeColor = Color.WhiteSmoke,
            BorderStyle = BorderStyle.None, ScrollBars = ScrollBars.Vertical,
            Font = new Font("Consolas", 10), TabStop = false };
    }

    private static string[] Tail(string path)
    {
        if (!File.Exists(path)) return new string[0];
        using (var file = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete))
        using (var reader = new StreamReader(file, Encoding.UTF8))
        {
            if (file.Length > 65536)
            {
                file.Seek(-65536, SeekOrigin.End);
                reader.ReadLine();
            }
            return reader.ReadToEnd().Split(new[] { '\r', '\n' }, StringSplitOptions.RemoveEmptyEntries);
        }
    }

    private static void UpdateBox(TextBox box, string path)
    {
        string[] lines = Tail(path).Where(s => !s.StartsWith("SteamInternal_") &&
            !s.StartsWith("Setting breakpad")).ToArray();
        string text = string.Join(Environment.NewLine, lines.Skip(Math.Max(0, lines.Length - 40)));
        if (box.Text == text) return;
        box.Text = text;
        box.SelectionStart = text.Length;
        box.ScrollToCaret();
    }

    private void RefreshLogs()
    {
        try
        {
            var probes = Process.GetProcessesByName("AnonymousProbe");
            state.Text = probes.Length >= 2 ? "Steam test processes running" : "Steam test offline   /   Showing last session";
            foreach (var process in probes) process.Dispose();
            string trace = Path.Combine(Root, "GameDriver", "trace.log");
            DateTime written = File.GetLastWriteTimeUtc(trace);
            if (written != lastTraceWrite)
            {
                string line = Tail(trace).LastOrDefault(s => s.Contains(" remote=("));
                DateTime timestamp;
                if (line != null && DateTime.TryParse(line.Split(' ')[0], CultureInfo.InvariantCulture,
                    DateTimeStyles.RoundtripKind, out timestamp))
                    lastSample = "Last P2 sample   " + timestamp.ToLocalTime().ToString("yyyy-MM-dd HH:mm:ss.fff") +
                        " local" + Environment.NewLine + line.Substring(line.IndexOf(" remote=", StringComparison.Ordinal) + 8);
                lastTraceWrite = written;
            }
            sample.Text = lastSample;
            var runs = new DirectoryInfo(Path.Combine(Root, "runs"));
            DirectoryInfo run = runs.Exists ? runs.GetDirectories().OrderByDescending(d => d.Name).FirstOrDefault() : null;
            if (run == null) { session.Text = "Waiting for Steam logs"; return; }
            session.Text = "Session   " + run.Name;
            UpdateBox(server, Path.Combine(run.FullName, "server.log"));
            UpdateBox(client, Path.Combine(run.FullName, "client.log"));
        }
        catch (IOException) { state.Text = "Waiting for log files"; }
        catch (UnauthorizedAccessException) { state.Text = "Unable to read test logs"; }
    }
}
