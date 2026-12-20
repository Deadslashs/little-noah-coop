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
    // Only these count toward a stable recovery. Paused and blocked are protected waits for P1 (S44): never
    // restarted, but a server held there has not shown that its restart succeeded.
    static readonly string[] Healthy = { "ready", "waiting" };
    // One-time choices of P1's launch: a restart resumes the session they produced and never repeats them.
    static readonly string[] OneTimeFlags = { "-noah-fresh-session" };
    static readonly string[] OneTimeValues = { "-noah-restore-archive" };

    class Settings
    {
        public string Exe, Dir, Args, RestartArgs, Profile, Log, Status, Keep, Watch;
        public string[] Logs = new string[0];
        public double Freeze = 60, Startup = 300, Stable = 600;
    }

    static Settings settings;
    static readonly object logLock = new object();
    // Lines and status the watchdog could not write yet (a locked or briefly unavailable file): kept and retried,
    // so a file problem never ends the supervision of a running server.
    static readonly List<string> unwritten = new List<string>();
    static string pendingStatus;
    static bool fileTrouble;
    // The profile the server reports in its heartbeat: it moves from the waiting copy to the slot session (step 07).
    static string liveProfile;

    internal static int Run(string file)
    {
        settings = Read(file);
        Directory.CreateDirectory(Path.GetDirectoryName(settings.Status));
        Directory.CreateDirectory(settings.Watch);
        liveProfile = settings.Profile;
        Log("Watchdog started for " + settings.Exe + " (profile " + settings.Profile + "); freeze " + settings.Freeze +
            " s, startup " + settings.Startup + " s, stable " + settings.Stable + " s, at most " + MaxFailedRestarts + " failed restarts in a row; heartbeat in " + settings.Watch);
        if (settings.RestartArgs != settings.Args)
            Log("Restarts leave out P1's one-time choices (" + Removed(settings.Args, settings.RestartArgs) + "): a restart resumes the session they produced");
        string stopFile = Path.Combine(Path.GetDirectoryName(settings.Status), "NoahWatchdog.stop");
        if (File.Exists(stopFile)) File.Delete(stopFile);
        int restarts = 0, failed = 0, run = 0;
        bool restarted = false;
        while (true)
        {
            run++;
            Process server = Start(run, restarted);
            if (server == null)
            {
                if (!restarted)
                {
                    Status("startup-failed", 0, restarts, failed, "the server could not be started");
                    return 1;
                }
                failed++;
                if (failed >= MaxFailedRestarts)
                {
                    Log(MaxFailedRestarts + " restarts in a row failed: hosting stops and waits for P1 (S21-22). Last: the server could not be started");
                    Status("gave-up", 0, restarts, failed, "the server could not be started");
                    return 3;
                }
                restarts++;
                Log("Restart " + restarts + " (failed restarts in a row: " + failed + "): the server could not be started, trying again");
                Status("restarting", 0, restarts, failed, "the server could not be started");
                Thread.Sleep(5000);
                continue;
            }
            DateTime started = DateTime.UtcNow, lastBeat = started;
            DateTime? holdSince = null, healthySince = null;
            long lastFrame = -1;
            double longestGap = 0;
            string state = "starting", reason = null;
            bool stableRun = false;
            Status("watching", server.Id, restarts, failed, restarted ? "restarted" : "started");
            while (reason == null)
            {
                Thread.Sleep(250);
                Flush();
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
                    if (long.TryParse(Value(beat, "frame"), out frame) && frame != lastFrame)
                    {
                        if (lastFrame >= 0) longestGap = Math.Max(longestGap, (now - lastBeat).TotalSeconds);
                        lastFrame = frame; lastBeat = now;
                    }
                    string where = Value(beat, "profile");
                    if (!string.IsNullOrEmpty(where) && where != liveProfile) { Log("Server profile: " + where); liveProfile = where; }
                    string s = Value(beat, "state") ?? state;
                    if (s != state) { Log("Server state: " + s + " (longest heartbeat gap so far " + longestGap.ToString("0.0", CultureInfo.InvariantCulture) + " s)"); state = s; }
                    string stuck = Value(beat, "stuck");
                    if (!string.IsNullOrEmpty(stuck) && stuck != "none") { reason = "reported itself stuck: " + stuck; break; }
                }
                if (holdSince == null && Array.IndexOf(Holds, state) >= 0)
                {
                    holdSince = now;
                    Log("Server reached " + state + " " + (now - started).TotalSeconds.ToString("0") + " s after its start");
                }
                // Stability is continuous healthy time; leaving it (a pause, a block, a stall) starts it again.
                // It is measured up to the last heartbeat, not the clock: a freeze keeps the last state but proves
                // nothing, so time without a heartbeat never counts toward a stable restart.
                if (Array.IndexOf(Healthy, state) >= 0) { if (healthySince == null) healthySince = lastBeat; }
                else healthySince = null;
                if (!stableRun && healthySince != null && (lastBeat - healthySince.Value).TotalSeconds >= settings.Stable)
                {
                    stableRun = true;
                    if (failed > 0)
                    {
                        Log("Stable for " + settings.Stable + " s since the restart: the failed-restart count (" + failed + ") is reset");
                        failed = 0;
                        Status("watching", server.Id, restarts, failed, "stable");
                    }
                }
                if (lastFrame >= 0 && (now - lastBeat).TotalSeconds > settings.Freeze)
                    reason = "froze: no heartbeat for " + (now - lastBeat).TotalSeconds.ToString("0") + " s (last state " + state + ")";
                else if (lastFrame < 0 && (now - started).TotalSeconds > settings.Startup)
                    reason = "wrote no heartbeat within " + settings.Startup + " s of its start";
                else if (holdSince == null && restarted && (now - started).TotalSeconds > settings.Startup)
                    reason = "did not become ready within " + settings.Startup + " s of its restart (state " + state + ")";
            }

            Log("The server (pid " + server.Id + ") " + reason + "; longest heartbeat gap before that " + longestGap.ToString("0.0", CultureInfo.InvariantCulture) + " s");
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

    static Process Start(int run, bool restart)
    {
        // A restart never repeats P1's one-time choices; every start names the watchdog's folder, which stays put
        // while the server's profile moves.
        string args = (restart ? settings.RestartArgs : settings.Args) + " -noah-watch \"" + settings.Watch + "\"";
        try
        {
            var stale = Path.Combine(settings.Watch, "NoahServer-exit.txt");
            if (File.Exists(stale)) File.Delete(stale);
            var info = new ProcessStartInfo(settings.Exe, args)
            { WorkingDirectory = settings.Dir, UseShellExecute = true, WindowStyle = ProcessWindowStyle.Hidden }; // hidden: no game or BepInEx console window
            var p = Process.Start(info);
            Log("Run " + run + ": server started, pid " + p.Id + (restart ? " (restart arguments)" : ""));
            return p;
        }
        catch (Exception e)
        {
            Log("Run " + run + ": the server could not be started: " + e.Message);
            return null;
        }
    }

    // The arguments without the one-time choices. Quoted values stay whole. Names are compared as the game
    // receives them: Windows removes the quote marks, so "-noah-fresh-session" is the same choice.
    internal static string WithoutOneTime(string args)
    {
        var kept = new List<string>();
        var tokens = Tokens(args);
        for (int i = 0; i < tokens.Count; i++)
        {
            string name = tokens[i].Replace("\"", "");
            if (Array.IndexOf(OneTimeFlags, name) >= 0) continue;
            if (Array.IndexOf(OneTimeValues, name) >= 0) { i++; continue; }
            kept.Add(tokens[i]);
        }
        return string.Join(" ", kept.ToArray());
    }

    static List<string> Tokens(string args)
    {
        var list = new List<string>();
        int i = 0;
        while (i < args.Length)
        {
            while (i < args.Length && char.IsWhiteSpace(args[i])) i++;
            if (i >= args.Length) break;
            int start = i; bool quoted = false;
            while (i < args.Length && (quoted || !char.IsWhiteSpace(args[i]))) { if (args[i] == '"') quoted = !quoted; i++; }
            list.Add(args.Substring(start, i - start));
        }
        return list;
    }

    static string Removed(string all, string kept)
    {
        var k = Tokens(kept); var gone = new List<string>();
        foreach (var t in Tokens(all)) if (!k.Remove(t)) gone.Add(t);
        return string.Join(" ", gone.ToArray());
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
        var exit = ReadFields(Path.Combine(settings.Watch, "NoahServer-exit.txt"));
        if (exit != null && Value(exit, "pid") == pid.ToString(CultureInfo.InvariantCulture))
            return Value(exit, "kind") + ": " + Value(exit, "why");
        // If the record could not be written, the published status of this run still names P1's choice.
        var status = ReadFields(Path.Combine(liveProfile, "NoahServer-status.txt"));
        DateTime since;
        if (status != null && Value(status, "state") == "stopped" && ((Value(status, "step") ?? "").Contains(" by P1") || (Value(status, "step") ?? "").StartsWith("Stopped: the empty session timed out", StringComparison.Ordinal)) &&
            DateTime.TryParse(Value(status, "since"), CultureInfo.InvariantCulture, DateTimeStyles.RoundtripKind, out since) &&
            since.ToUniversalTime() > started)
            return "status: " + Value(status, "step");
        return null;
    }

    static Dictionary<string, string> Heartbeat(int pid)
    {
        var beat = ReadFields(Path.Combine(settings.Watch, "NoahServer-heartbeat.txt"));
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
        s.RestartArgs = WithoutOneTime(s.Args);
        if (s.Args.IndexOf("-noah-watch", StringComparison.Ordinal) >= 0)
            throw new IOException("The watchdog names its own heartbeat folder (-noah-watch)");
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
        s.Watch = Path.Combine(Path.GetDirectoryName(Path.GetFullPath(s.Status)), "server");
        return s;
    }

    static void Log(string line)
    {
        lock (logLock)
        {
            unwritten.Add(DateTime.UtcNow.ToString("O") + " " + line);
            Flush();
        }
    }

    static void Status(string state, int pid, int restarts, int failed, string why)
    {
        pendingStatus = "state=" + state + Environment.NewLine + "pid=" + pid + Environment.NewLine + "restarts=" + restarts + Environment.NewLine +
                        "failed=" + failed + Environment.NewLine + "why=" + why + Environment.NewLine + "at=" + DateTime.UtcNow.ToString("O") + Environment.NewLine;
        Flush();
    }

    // Writes what is waiting; on failure keeps it for the next try, and notes the trouble once it is written.
    static void Flush()
    {
        lock (logLock)
        {
            string error = null;
            if (unwritten.Count > 0)
            {
                try
                {
                    File.AppendAllText(settings.Log, string.Join(Environment.NewLine, unwritten.ToArray()) + Environment.NewLine);
                    unwritten.Clear();
                }
                catch (Exception e) { error = "log: " + e.Message; }
            }
            if (pendingStatus != null)
            {
                try
                {
                    string temp = settings.Status + ".tmp";
                    File.WriteAllText(temp, pendingStatus);
                    if (File.Exists(settings.Status)) File.Replace(temp, settings.Status, null); else File.Move(temp, settings.Status);
                    pendingStatus = null;
                }
                catch (Exception e) { error = (error == null ? "" : error + "; ") + "status: " + e.Message; }
            }
            if (error != null && !fileTrouble)
            {
                fileTrouble = true;
                unwritten.Add(DateTime.UtcNow.ToString("O") + " Could not write the watchdog's files (" + error + "): kept and retried; watching continues");
            }
            else if (error == null && fileTrouble)
            {
                fileTrouble = false;
                try { File.AppendAllText(settings.Log, DateTime.UtcNow.ToString("O") + " The watchdog's files are written again; nothing was lost" + Environment.NewLine); } catch { fileTrouble = true; }
            }
        }
    }
}
