using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Globalization;
using System.IO;
using System.Threading;

// Step 11 (S21-23): the server's watchdog, outside the game so a frozen or crashed server cannot hide from it.
// It starts one headless server, reads the heartbeat the server writes from its main thread every second, and
// recovers unexpected failures during hosting: a crash, a freeze, or a stuck state the server reports itself.
// It never restarts after a deliberate exit (Save & Quit, Give Up, P1's end), never restarts a first start that
// failed (startup offers its own retry), verifies the old process has ended before starting again, and stops
// after three consecutive failed restarts. Intended holds (waiting, paused, blocked) keep their heartbeat and are
// left alone: a restart never answers a prompt or approves a rollback (S44).
// Launcher mode: NoahCoopLauncher.exe --watchdog <settings file>. Host Co-op (step 13) writes the same settings.
internal static class ServerWatchdog
{
    const int MaxFailedRestarts = 3;   // S21
    static readonly string[] Holds = { "ready", "waiting", "paused", "blocked" };

    class Settings
    {
        public string Exe, Dir, Args, Profile, Log, Status, Keep;
        public string[] Logs = new string[0];
        public double Freeze = 60, Startup = 300, Stable = 600;
    }

    static Settings settings;
    static readonly object logLock = new object();

    internal static int Run(string file)
    {
        settings = Read(file);
        Directory.CreateDirectory(Path.GetDirectoryName(settings.Status));
        Log("Watchdog started for " + settings.Exe + " (profile " + settings.Profile + "); freeze " + settings.Freeze +
            " s, startup " + settings.Startup + " s, stable " + settings.Stable + " s, at most " + MaxFailedRestarts + " failed restarts in a row");
        string stopFile = Path.Combine(Path.GetDirectoryName(settings.Status), "NoahWatchdog.stop");
        if (File.Exists(stopFile)) File.Delete(stopFile);
        int restarts = 0, failed = 0, run = 0;
        bool restarted = false;
        while (true)
        {
            run++;
            Process server = Start(run);
            DateTime started = DateTime.UtcNow, lastBeat = started;
            DateTime? holdSince = null;
            long lastFrame = -1;
            string state = "starting", reason = null;
            bool reset = false;
            Status("watching", server.Id, restarts, failed, restarted ? "restarted" : "started");
            while (reason == null)
            {
                Thread.Sleep(250);
                if (File.Exists(stopFile))
                {
                    Log("Stop requested: watching ends; the server (pid " + server.Id + ") is left as it is");
                    Status("stopped", server.Id, restarts, failed, "watching stopped on request");
                    return 0;
                }
                if (server.HasExited)
                {
                    string deliberate = Deliberate(server.Id, started);
                    if (deliberate != null)
                    {
                        Log("The server ended deliberately (" + deliberate + "): no restart (S22)");
                        Status("finished", server.Id, restarts, failed, deliberate);
                        return 0;
                    }
                    reason = "exited unexpectedly (code " + ExitCode(server) + ")";
                    break;
                }
                var beat = Heartbeat(server.Id);
                DateTime now = DateTime.UtcNow;
                if (beat != null)
                {
                    long frame;
                    if (long.TryParse(Value(beat, "frame"), out frame) && frame != lastFrame) { lastFrame = frame; lastBeat = now; }
                    string s = Value(beat, "state") ?? state;
                    if (s != state) { Log("Server state: " + s); state = s; }
                    string stuck = Value(beat, "stuck");
                    if (!string.IsNullOrEmpty(stuck) && stuck != "none") { reason = "reported itself stuck: " + stuck; break; }
                }
                if (holdSince == null && Array.IndexOf(Holds, state) >= 0)
                {
                    holdSince = now;
                    Log("Server reached " + state + " " + (now - started).TotalSeconds.ToString("0") + " s after its start");
                }
                if (!reset && holdSince != null && failed > 0 && (now - holdSince.Value).TotalSeconds >= settings.Stable)
                {
                    reset = true;
                    Log("Stable for " + settings.Stable + " s since the restart: the failed-restart count (" + failed + ") is reset");
                    failed = 0;
                    Status("watching", server.Id, restarts, failed, "stable");
                }
                if (lastFrame >= 0 && (now - lastBeat).TotalSeconds > settings.Freeze)
                    reason = "froze: no heartbeat for " + (now - lastBeat).TotalSeconds.ToString("0") + " s (last state " + state + ")";
                else if (lastFrame < 0 && (now - started).TotalSeconds > settings.Startup)
                    reason = "wrote no heartbeat within " + settings.Startup + " s of its start";
                else if (holdSince == null && restarted && (now - started).TotalSeconds > settings.Startup)
                    reason = "did not become ready within " + settings.Startup + " s of its restart (state " + state + ")";
            }

            Log("The server (pid " + server.Id + ") " + reason);
            if (!Terminate(server))
            {
                Log("The server process did not end: no restart while it may still run (S23). Hosting needs P1");
                Status("gave-up", server.Id, restarts, failed, "the failed server could not be stopped: " + reason);
                return 2;
            }
            Keep(run);
            if (!restarted && holdSince == null)
            {
                Log("The first start failed before hosting began: no automatic restart (startup offers its own retry)");
                Status("startup-failed", server.Id, restarts, failed, reason);
                return 1;
            }
            bool stableRun = holdSince != null && (DateTime.UtcNow - holdSince.Value).TotalSeconds >= settings.Stable;
            if (restarted && !stableRun) failed++;
            if (failed >= MaxFailedRestarts)
            {
                Log(MaxFailedRestarts + " restarts in a row failed: hosting stops and waits for P1 (S21-22). Last: " + reason);
                Status("gave-up", server.Id, restarts, failed, reason);
                return 3;
            }
            restarts++;
            restarted = true;
            Log("Restart " + restarts + " (failed restarts in a row: " + failed + "): the server resumes from its last checkpoint");
            Status("restarting", server.Id, restarts, failed, reason);
        }
    }

    static Process Start(int run)
    {
        var info = new ProcessStartInfo(settings.Exe, settings.Args)
        { WorkingDirectory = settings.Dir, UseShellExecute = true, WindowStyle = ProcessWindowStyle.Hidden }; // hidden: no game or BepInEx console window
        var p = Process.Start(info);
        Log("Run " + run + ": server started, pid " + p.Id);
        return p;
    }

    // Verify the old server is gone before any restart (S23). Its host lock is a system mutex that Windows
    // releases with the process, so an ended process leaves no lock behind.
    static bool Terminate(Process p)
    {
        try { if (!p.HasExited) { p.Kill(); Log("Stopped the server process " + p.Id); } } catch (Exception e) { Log("Stopping the server failed: " + e.Message); }
        try { if (!p.WaitForExit(20000)) return false; } catch { }
        if (!p.HasExited) return false;
        Log("The old server has ended (code " + ExitCode(p) + ")");
        return true;
    }

    static string Deliberate(int pid, DateTime started)
    {
        var exit = ReadFields(Path.Combine(settings.Profile, "NoahServer-exit.txt"));
        if (exit != null && Value(exit, "pid") == pid.ToString(CultureInfo.InvariantCulture))
            return Value(exit, "kind") + ": " + Value(exit, "why");
        // If the record could not be written, the published status of this run still names P1's choice.
        var status = ReadFields(Path.Combine(settings.Profile, "NoahServer-status.txt"));
        DateTime since;
        if (status != null && Value(status, "state") == "stopped" && (Value(status, "step") ?? "").Contains(" by P1") &&
            DateTime.TryParse(Value(status, "since"), CultureInfo.InvariantCulture, DateTimeStyles.RoundtripKind, out since) &&
            since.ToUniversalTime() > started)
            return "status: " + Value(status, "step");
        return null;
    }

    static Dictionary<string, string> Heartbeat(int pid)
    {
        var beat = ReadFields(Path.Combine(settings.Profile, "NoahServer-heartbeat.txt"));
        return beat != null && Value(beat, "pid") == pid.ToString(CultureInfo.InvariantCulture) ? beat : null;
    }

    // Keeps the failed run's logs beside the watchdog's own, since the next start overwrites them.
    static void Keep(int run)
    {
        if (string.IsNullOrEmpty(settings.Keep)) return;
        try
        {
            Directory.CreateDirectory(settings.Keep);
            foreach (var f in settings.Logs)
                if (File.Exists(f)) File.Copy(f, Path.Combine(settings.Keep, "run" + run + "-" + Path.GetFileName(f)), true);
        }
        catch (Exception e) { Log("Could not keep the failed run's logs: " + e.Message); }
    }

    static string ExitCode(Process p) { try { return p.ExitCode.ToString(CultureInfo.InvariantCulture); } catch { return "unknown"; } }

    static Dictionary<string, string> ReadFields(string path)
    {
        try
        {
            if (!File.Exists(path)) return null;
            var d = new Dictionary<string, string>();
            foreach (var line in File.ReadAllLines(path))
            {
                int eq = line.IndexOf('=');
                if (eq > 0) d[line.Substring(0, eq).Trim()] = line.Substring(eq + 1).Trim();
            }
            return d;
        }
        catch (IOException) { return null; }
        catch (UnauthorizedAccessException) { return null; }
    }

    static string Value(Dictionary<string, string> d, string key) { string v; return d != null && d.TryGetValue(key, out v) ? v : null; }

    static Settings Read(string file)
    {
        var d = ReadFields(file);
        if (d == null) throw new IOException("Watchdog settings not found: " + file);
        var s = new Settings
        {
            Exe = Value(d, "exe"), Dir = Value(d, "dir"), Args = Value(d, "args") ?? "", Profile = Value(d, "profile"),
            Log = Value(d, "log"), Status = Value(d, "status"), Keep = Value(d, "keep")
        };
        if (!string.IsNullOrEmpty(Value(d, "logs"))) s.Logs = Value(d, "logs").Split(';');
        double x;
        if (double.TryParse(Value(d, "freeze"), NumberStyles.Float, CultureInfo.InvariantCulture, out x) && x >= 5) s.Freeze = x;
        if (double.TryParse(Value(d, "startup"), NumberStyles.Float, CultureInfo.InvariantCulture, out x) && x >= 30) s.Startup = x;
        if (double.TryParse(Value(d, "stable"), NumberStyles.Float, CultureInfo.InvariantCulture, out x) && x >= 10) s.Stable = x;
        // Only a headless server copy is ever managed: never a player's game (S23).
        if (s.Exe == null || !File.Exists(s.Exe) || !string.Equals(Path.GetFileName(s.Exe), "LittleNoah.exe", StringComparison.OrdinalIgnoreCase))
            throw new IOException("The watchdog runs only a LittleNoah.exe server copy");
        if (s.Args.IndexOf("-batchmode", StringComparison.Ordinal) < 0 ||
            (s.Args.IndexOf("-noah-server ", StringComparison.Ordinal) < 0 && s.Args.IndexOf("-noah-sessions ", StringComparison.Ordinal) < 0))
            throw new IOException("The watchdog runs only a headless server (-batchmode with -noah-server or -noah-sessions)");
        if (string.IsNullOrEmpty(s.Profile) || string.IsNullOrEmpty(s.Log) || string.IsNullOrEmpty(s.Status))
            throw new IOException("Watchdog settings need profile, log and status");
        if (string.IsNullOrEmpty(s.Dir)) s.Dir = Path.GetDirectoryName(s.Exe);
        return s;
    }

    static void Log(string line)
    {
        lock (logLock)
            File.AppendAllText(settings.Log, DateTime.UtcNow.ToString("O") + " " + line + Environment.NewLine);
    }

    static void Status(string state, int pid, int restarts, int failed, string why)
    {
        string text = "state=" + state + Environment.NewLine + "pid=" + pid + Environment.NewLine + "restarts=" + restarts + Environment.NewLine +
                      "failed=" + failed + Environment.NewLine + "why=" + why + Environment.NewLine + "at=" + DateTime.UtcNow.ToString("O") + Environment.NewLine;
        string temp = settings.Status + ".tmp";
        File.WriteAllText(temp, text);
        if (File.Exists(settings.Status)) File.Replace(temp, settings.Status, null); else File.Move(temp, settings.Status);
    }
}
