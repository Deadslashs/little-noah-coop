using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Globalization;
using System.IO;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading;

// Step 13 (S08, S11, S24-25, S37): what Host Co-op does, apart from the window.
//  - The server's own game copy (ServerCopy): game files are hard links to this install, BepInEx is a real copy
//    without P1's own co-op files, and Unity audio is turned off in its globalgamemanagers (as
//    SpacewarTest\New-ServerCopy.ps1 does). Brought up to date before each start; nothing is ever deleted from it.
//  - The isolated template (Template): made once on P1's PC by the server copy itself, the game's own way
//    (-noah-make-template: a new file, the game's own tutorial end, the first save).
//  - One co-op session per save slot (Sessions\slot-N), started through the watchdog (--watchdog), with P1's slot save
//    as the seed and P1's playthrough ID store. P1's choices reach the server as files in its profile.
// Paths and the empty-session timeout come from BepInEx\config\NoahCoop-host.txt (key=value), when present.
internal static class HostCoop
{
    internal sealed class Config
    {
        public string Root, Data, ServerCopy, Sessions, Template, Watch, SaveDir, Store, File;
        public string Timeout = "15";   // minutes, or "unlimited"
        public bool LaunchGame = true;
        public string ExtraArgs = "";   // developer tests only (for example -noah-failure-audit)
        public double Freeze = 60, Startup = 300, Stable = 600;
    }

    internal static Config Load(string root)
    {
        // The launcher's folder ends in a backslash (AppDomain.BaseDirectory); paths below it are cut at Root.Length + 1.
        root = Path.GetFullPath(root).TrimEnd('\\');
        var c = new Config { Root = root };
        c.File = Path.Combine(root, "BepInEx", "config", "NoahCoop-host.txt");
        c.Data = Path.Combine(root, "NoahCoop-Host");
        var d = Fields(c.File) ?? new Dictionary<string, string>();
        Func<string, string, string> get = (k, def) => d.ContainsKey(k) && d[k].Length > 0 ? d[k] : def;
        c.Data = Full(root, get("data", c.Data));
        c.ServerCopy = Full(root, get("serverCopy", Path.Combine(c.Data, "ServerCopy")));
        c.Sessions = Full(root, get("sessions", Path.Combine(c.Data, "Sessions")));
        c.Template = Full(root, get("template", Path.Combine(c.Data, "Template")));
        c.Watch = Full(root, get("watch", Path.Combine(c.Data, "Watch")));
        c.SaveDir = Full(root, get("saves", Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.UserProfile),
            "AppData", "LocalLow", "Cygames, Inc_", "Little Noah_ Scion of Paradise")));
        c.Store = Full(root, get("store", Path.Combine(root, "BepInEx", "config", "NoahCoop-playthroughs.txt")));
        c.Timeout = NormalTimeout(get("emptyTimeout", "15"));
        c.LaunchGame = get("launchGame", "1") != "0";
        c.ExtraArgs = get("extraArgs", "");
        double x;
        if (double.TryParse(get("freeze", ""), NumberStyles.Float, CultureInfo.InvariantCulture, out x)) c.Freeze = x;
        if (double.TryParse(get("startup", ""), NumberStyles.Float, CultureInfo.InvariantCulture, out x)) c.Startup = x;
        if (double.TryParse(get("stable", ""), NumberStyles.Float, CultureInfo.InvariantCulture, out x)) c.Stable = x;
        return c;
    }

    static string Full(string root, string p) { return Path.GetFullPath(Path.IsPathRooted(p) ? p : Path.Combine(root, p)); }

    internal static string NormalTimeout(string v)
    {
        v = (v ?? "").Trim();
        double m;
        if (v.Equals("unlimited", StringComparison.OrdinalIgnoreCase) || v == "0") return "unlimited";
        if (double.TryParse(v, NumberStyles.Float, CultureInfo.InvariantCulture, out m) && m > 0 && m <= 100000) return m.ToString(CultureInfo.InvariantCulture);
        return "15";
    }

    // Saves the empty-session timeout, keeping every other line of the settings file.
    internal static void SaveTimeout(Config c, string value)
    {
        value = NormalTimeout(value);
        var lines = new List<string>();
        if (System.IO.File.Exists(c.File))
            foreach (var l in System.IO.File.ReadAllLines(c.File))
                if (!l.TrimStart().StartsWith("emptyTimeout=", StringComparison.Ordinal)) lines.Add(l);
        lines.Add("emptyTimeout=" + value);
        Directory.CreateDirectory(Path.GetDirectoryName(c.File));
        WriteText(c.File, string.Join(Environment.NewLine, lines) + Environment.NewLine);
        c.Timeout = value;
    }

    internal static Dictionary<string, string> Fields(string file)
    {
        try
        {
            if (!System.IO.File.Exists(file)) return null;
            var d = new Dictionary<string, string>(StringComparer.Ordinal);
            foreach (var line in System.IO.File.ReadAllLines(file))
            {
                int i = line.IndexOf('=');
                if (i > 0) d[line.Substring(0, i).Trim()] = line.Substring(i + 1).Trim();
            }
            return d;
        }
        catch (IOException) { return null; }
        catch (UnauthorizedAccessException) { return null; }
    }

    internal static string Value(Dictionary<string, string> d, string k) { string v; return d != null && d.TryGetValue(k, out v) ? v : null; }

    internal static void WriteText(string path, string text)
    {
        string tmp = path + "." + Guid.NewGuid().ToString("N") + ".tmp";
        System.IO.File.WriteAllText(tmp, text);
        if (System.IO.File.Exists(path)) System.IO.File.Replace(tmp, path, null); else System.IO.File.Move(tmp, path);
    }

    // ---- The server's game copy ----

    [DllImport("kernel32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
    static extern bool CreateHardLink(string newFile, string existing, IntPtr security);

    static readonly string[] Linked = { "LittleNoah.exe", "UnityPlayer.dll", "GameAssembly.dll", "baselib.dll", "UnityCrashHandler64.exe", "LittleNoah_Data" };

    // Brings the server copy up to date; returns a one-line summary. Never deletes anything in it.
    internal static string EnsureServerCopy(Config c, Action<string> progress)
    {
        string root = c.Root, dest = c.ServerCopy;
        if (dest.StartsWith(root + Path.DirectorySeparatorChar, StringComparison.OrdinalIgnoreCase) == false &&
            Path.GetPathRoot(dest).ToUpperInvariant() != Path.GetPathRoot(root).ToUpperInvariant())
            throw new IOException("The server copy must be on the same drive as the game (it links the game's files).");
        Directory.CreateDirectory(dest);
        int linked = 0, copied = 0;
        progress("Preparing the server's game copy...");
        foreach (string item in Linked)
        {
            string src = Path.Combine(root, item);
            var files = Directory.Exists(src) ? Directory.GetFiles(src, "*", SearchOption.AllDirectories) : new[] { src };
            foreach (string f in files)
            {
                string rel = f.Substring(root.Length + 1);
                if (rel.Equals(Path.Combine("LittleNoah_Data", "globalgamemanagers"), StringComparison.OrdinalIgnoreCase)) continue;
                string to = Path.Combine(dest, rel);
                if (SameFile(f, to)) continue;
                Directory.CreateDirectory(Path.GetDirectoryName(to));
                if (System.IO.File.Exists(to)) System.IO.File.Delete(to);   // a stale link from before a game update
                if (!CreateHardLink(to, f, IntPtr.Zero)) throw new IOException("Could not link " + rel + " (error " + Marshal.GetLastWin32Error() + ")");
                linked++;
            }
        }
        // The loader and BepInEx: real copies, without logs, plugins or P1's own co-op files.
        foreach (string item in new[] { "winhttp.dll", "doorstop_config.ini" }) copied += CopyIfChanged(Path.Combine(root, item), Path.Combine(dest, item));
        foreach (string dir in new[] { "dotnet", "BepInEx" })
        {
            string src = Path.Combine(root, dir);
            if (!Directory.Exists(src)) throw new IOException("Missing " + dir + " in the game folder; install BepInEx first.");
            foreach (string f in Directory.GetFiles(src, "*", SearchOption.AllDirectories))
            {
                string rel = f.Substring(root.Length + 1);
                string lower = rel.ToLowerInvariant();
                if (lower.EndsWith(".log") || lower.StartsWith(Path.Combine("bepinex", "plugins") + Path.DirectorySeparatorChar) ||
                    lower.StartsWith(Path.Combine("bepinex", "config", "noahcoop"))) continue;
                copied += CopyIfChanged(f, Path.Combine(dest, rel));
            }
        }
        copied += CopyIfChanged(Path.Combine(root, "BepInEx", "plugins", "NoahCoop", "NoahCoop.dll"), Path.Combine(dest, "BepInEx", "plugins", "NoahCoop", "NoahCoop.dll"));
        // Audio off (S28): Unity 2020.3 cannot turn it off at run time.
        string gg = Path.Combine(dest, "LittleNoah_Data", "globalgamemanagers");
        byte[] b = System.IO.File.ReadAllBytes(Path.Combine(root, "LittleNoah_Data", "globalgamemanagers"));
        int at = FindDisableAudio(b);
        b[at] = 1;
        bool same = System.IO.File.Exists(gg) && Equal(System.IO.File.ReadAllBytes(gg), b);
        if (!same) { if (System.IO.File.Exists(gg)) System.IO.File.Delete(gg); System.IO.File.WriteAllBytes(gg, b); copied++; }
        byte[] check = System.IO.File.ReadAllBytes(gg);
        if (check[FindDisableAudio(check)] != 1) throw new IOException("The server copy's audio setting did not stick.");
        return "Server copy ready (" + linked + " files linked, " + copied + " copied, audio disabled)";
    }

    [DllImport("kernel32.dll", SetLastError = true)]
    static extern bool GetFileInformationByHandle(Microsoft.Win32.SafeHandles.SafeFileHandle h, out FileInfoByHandle info);
    [StructLayout(LayoutKind.Sequential)]
    struct FileInfoByHandle { public uint Attributes; public long Created, Accessed, Written; public uint Volume, SizeHigh, SizeLow, Links, IndexHigh, IndexLow; }

    // True when both paths are the same file on disk (a hard link already in place).
    static bool SameFile(string a, string b)
    {
        if (!System.IO.File.Exists(b)) return false;
        try
        {
            using (var fa = new FileStream(a, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete))
            using (var fb = new FileStream(b, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete))
            {
                FileInfoByHandle ia, ib;
                if (!GetFileInformationByHandle(fa.SafeFileHandle, out ia) || !GetFileInformationByHandle(fb.SafeFileHandle, out ib)) return false;
                return ia.Volume == ib.Volume && ia.IndexHigh == ib.IndexHigh && ia.IndexLow == ib.IndexLow;
            }
        }
        catch (IOException) { return false; }
    }

    static int CopyIfChanged(string from, string to)
    {
        if (!System.IO.File.Exists(from)) throw new IOException("Missing " + from);
        var a = new FileInfo(from); var b = new FileInfo(to);
        if (b.Exists && a.Length == b.Length && a.LastWriteTimeUtc == b.LastWriteTimeUtc) return 0;
        Directory.CreateDirectory(Path.GetDirectoryName(to));
        System.IO.File.Copy(from, to, true);
        System.IO.File.SetLastWriteTimeUtc(to, a.LastWriteTimeUtc);
        return 1;
    }

    static bool Equal(byte[] a, byte[] b)
    {
        if (a.Length != b.Length) return false;
        for (int i = 0; i < a.Length; i++) if (a[i] != b[i]) return false;
        return true;
    }

    static uint BE32(byte[] b, int o) { return ((uint)b[o] << 24) | ((uint)b[o + 1] << 16) | ((uint)b[o + 2] << 8) | b[o + 3]; }

    // Unity's serialized globalgamemanagers (format 22, Unity 2020.3): the offset of AudioManager.m_DisableAudio,
    // checking the fields around it so a different layout is refused (the same reading as New-ServerCopy.ps1).
    internal static int FindDisableAudio(byte[] b)
    {
        if (BE32(b, 8) != 22) throw new IOException("globalgamemanagers format " + BE32(b, 8) + " is not 22: the game was updated. The server copy cannot turn audio off.");
        ulong dataOff = (ulong)BE32(b, 32) * 4294967296UL + BE32(b, 36);
        int o = 48; while (b[o] != 0) o++;
        o += 5;
        if (b[o] != 0) throw new IOException("globalgamemanagers has type trees; layout not handled.");
        o++;
        var types = new List<int>();
        int n = BitConverter.ToInt32(b, o); o += 4;
        for (int i = 0; i < n; i++) { int cid = BitConverter.ToInt32(b, o); o += 7; if (cid == 114) o += 16; o += 16; types.Add(cid); }
        n = BitConverter.ToInt32(b, o); o += 4;
        for (int i = 0; i < n; i++)
        {
            o = (o + 3) & ~3;
            long start = BitConverter.ToInt64(b, o + 8); uint len = BitConverter.ToUInt32(b, o + 16); int cid = types[BitConverter.ToInt32(b, o + 20)]; o += 24;
            if (cid != 11) continue;   // 11 = AudioManager
            int p = (int)(dataOff + (ulong)start);
            if (len != 48 || BitConverter.ToInt32(b, p + 32) != 0 || BitConverter.ToInt32(b, p + 36) != 0) throw new IOException("AudioManager layout unexpected (size " + len + ").");
            return p + 40;
        }
        throw new IOException("AudioManager not found in globalgamemanagers.");
    }

    // ---- The template ----

    internal sealed class Template { public string Folder, Slot, System; }

    internal static Template ReadTemplate(Config c)
    {
        var d = Fields(Path.Combine(c.Template, "template.txt"));
        if (d == null) return null;
        var t = new Template { Folder = c.Template, Slot = Value(d, "slot"), System = Value(d, "system") };
        if (string.IsNullOrEmpty(t.Slot) || string.IsNullOrEmpty(t.System)) return null;
        if (!System.IO.File.Exists(Path.Combine(c.Template, "SaveData00.sav")) || !System.IO.File.Exists(Path.Combine(c.Template, "SystemSave.sav"))) return null;
        return t;
    }

    // Makes the template once, with the server copy (a few minutes). Returns it, or throws with the reason.
    internal static Template MakeTemplate(Config c, Action<string> progress)
    {
        var t = ReadTemplate(c);
        if (t != null) return t;
        if (Directory.Exists(c.Template)) throw new IOException("The template folder " + c.Template + " is incomplete. Move it aside to make a new one.");
        string profile = Path.Combine(c.Data, "TemplateRuns", DateTime.UtcNow.ToString("yyyyMMdd-HHmmss"));
        Directory.CreateDirectory(profile);
        string log = profile + "-unity.log";
        progress("Making the server's world template (one time, a few minutes)...");
        var p = Process.Start(new ProcessStartInfo(Path.Combine(c.ServerCopy, "LittleNoah.exe"),
            "-batchmode -nographics -logFile \"" + log + "\" -noah-server \"" + profile + "\" -noah-make-template \"" + c.Template + "\"")
            { WorkingDirectory = c.ServerCopy, UseShellExecute = false, CreateNoWindow = true });
        if (!p.WaitForExit(20 * 60 * 1000)) { try { p.Kill(); } catch (InvalidOperationException) { } throw new IOException("Making the template took over 20 minutes; see " + log); }
        t = ReadTemplate(c);
        if (p.ExitCode != 0 || t == null)
            throw new IOException("The server copy could not make the template (exit code " + p.ExitCode + "). See " + Path.Combine(c.ServerCopy, "BepInEx", "NoahCoop-server.log"));
        return t;
    }

    // ---- Slots and sessions ----

    internal sealed class SlotInfo
    {
        public int Slot;
        public bool HasSave, HasSession;
        public DateTime Saved;
        public string SaveFile, SessionDir, Summary;
        public Dictionary<string, string> Session, Record;
    }

    internal static SlotInfo[] Slots(Config c)
    {
        var list = new SlotInfo[3];
        for (int i = 1; i <= 3; i++)
        {
            var s = new SlotInfo { Slot = i, SaveFile = Path.Combine(c.SaveDir, "SaveData0" + (i - 1) + ".sav"), SessionDir = Path.Combine(c.Sessions, "slot-" + i) };
            s.HasSave = System.IO.File.Exists(s.SaveFile);
            if (s.HasSave) s.Saved = System.IO.File.GetLastWriteTime(s.SaveFile);
            s.Record = Fields(Path.Combine(s.SessionDir, "session.txt"));
            s.Session = Fields(Path.Combine(s.SessionDir, "current", "NoahServer-session.txt"));
            s.HasSession = s.Record != null && Directory.Exists(Path.Combine(s.SessionDir, "current"));
            s.Summary = "Slot " + i + ": " + (s.HasSave ? "save from " + s.Saved.ToString("d MMM yyyy HH:mm", CultureInfo.CurrentCulture) : "no save yet (new file)") +
                (s.HasSession ? "  |  co-op session: " + Describe(s.Session) : "  |  no co-op session yet");
            list[i - 1] = s;
        }
        return list;
    }

    internal static string Describe(Dictionary<string, string> session)
    {
        if (session == null) return "saved (no summary yet)";
        string state = Value(session, "state");
        string where = Value(session, "where") ?? "?";
        return (state == "suspended" ? "suspended" : state == "town" ? "in town" : state == "run" ? "interrupted run" : state ?? "saved") + (where == "town" ? "" : " in " + where);
    }

    // The S08 recovery prompt's text for a slot with a session.
    internal static string RecoveryText(SlotInfo s)
    {
        var d = s.Session;
        var sb = new StringBuilder();
        sb.AppendLine("This slot has a co-op session.");
        sb.AppendLine();
        sb.AppendLine("Where: " + (d == null ? "unknown (no summary yet)" : Value(d, "where") == "town" ? "town" : Value(d, "where")));
        sb.AppendLine("State: " + Describe(d));
        sb.AppendLine("Difficulty: " + (Value(d, "difficulty") ?? "unknown"));
        string saved = Value(d, "saved");
        DateTime when;
        sb.AppendLine("Checkpoint time: " + (saved != null && DateTime.TryParse(saved, CultureInfo.InvariantCulture, DateTimeStyles.RoundtripKind, out when)
            ? when.ToLocalTime().ToString("d MMM yyyy HH:mm", CultureInfo.CurrentCulture) : saved ?? "unknown"));
        sb.AppendLine("Players: " + (Value(d, "players") ?? "unknown"));
        return sb.ToString();
    }

    // ---- Starting and following the server ----

    internal static string WatchStatusFile(Config c) { return Path.Combine(c.Watch, "watchdog-status.txt"); }
    internal static string WatchStopFile(Config c) { return Path.Combine(c.Watch, "NoahWatchdog.stop"); }
    internal static string WatchPidFile(Config c) { return Path.Combine(c.Watch, "watchdog.pid"); }
    internal static string HeartbeatFile(Config c) { return Path.Combine(c.Watch, "server", "NoahServer-heartbeat.txt"); }

    internal static Process StartWatchdog(Config c, Template t, SlotInfo s, bool fresh, string launcherExe)
    {
        Directory.CreateDirectory(c.Watch);
        Directory.CreateDirectory(c.Sessions);
        string log = Path.Combine(c.Watch, "server-unity.log");
        string args = "-batchmode -nographics -logFile \"" + log + "\" -noah-sessions \"" + c.Sessions + "\" -noah-slot " + s.Slot +
            " -noah-playthrough-store \"" + c.Store + "\" -noah-seed \"" + s.SaveFile + "\" -noah-session-template \"" + t.Folder + "\" -noah-template " + t.Slot +
            " -noah-system-template " + t.System + " -noah-empty-timeout " + c.Timeout + (fresh ? " -noah-fresh-session" : "") +
            (string.IsNullOrEmpty(c.ExtraArgs) ? "" : " " + c.ExtraArgs);
        string settings = Path.Combine(c.Watch, "watchdog.txt");
        WriteText(settings, string.Join(Environment.NewLine, new[]
        {
            "exe=" + Path.Combine(c.ServerCopy, "LittleNoah.exe"), "dir=" + c.ServerCopy, "args=" + args,
            "profile=" + Path.Combine(s.SessionDir, "current"), "log=" + Path.Combine(c.Watch, "watchdog.log"), "status=" + WatchStatusFile(c),
            "keep=" + Path.Combine(c.Watch, "kept"), "logs=" + Path.Combine(c.ServerCopy, "BepInEx", "NoahCoop-server.log") + ";" + Path.Combine(c.ServerCopy, "BepInEx", "LogOutput.log"),
            "freeze=" + c.Freeze.ToString(CultureInfo.InvariantCulture), "startup=" + c.Startup.ToString(CultureInfo.InvariantCulture), "stable=" + c.Stable.ToString(CultureInfo.InvariantCulture)
        }) + Environment.NewLine);
        foreach (string old in new[] { WatchStatusFile(c), WatchStopFile(c) }) if (System.IO.File.Exists(old)) System.IO.File.Delete(old);
        var p = Process.Start(new ProcessStartInfo(launcherExe, "--watchdog \"" + settings + "\"") { UseShellExecute = false, CreateNoWindow = true });
        WriteText(WatchPidFile(c), p.Id + Environment.NewLine + p.StartTime.ToUniversalTime().ToString("O") + Environment.NewLine);
        return p;
    }

    // The watchdog started by this launcher (or an earlier one) that is still running, or null.
    internal static Process RunningWatchdog(Config c)
    {
        try
        {
            if (!System.IO.File.Exists(WatchPidFile(c))) return null;
            var lines = System.IO.File.ReadAllLines(WatchPidFile(c));
            int pid; DateTime started;
            if (lines.Length < 2 || !int.TryParse(lines[0], out pid) || !DateTime.TryParse(lines[1], CultureInfo.InvariantCulture, DateTimeStyles.RoundtripKind, out started)) return null;
            var p = Process.GetProcessById(pid);
            if (p.HasExited || Math.Abs((p.StartTime.ToUniversalTime() - started).TotalSeconds) > 2) return null;
            if (!p.ProcessName.Equals("NoahCoopLauncher", StringComparison.OrdinalIgnoreCase)) return null;
            return p;
        }
        catch (ArgumentException) { return null; }
        catch (InvalidOperationException) { return null; }
        catch (System.ComponentModel.Win32Exception) { return null; }
        catch (IOException) { return null; }
    }

    // What P1 sees: the watchdog's and the server's own status, and the server's current profile.
    internal sealed class Snapshot
    {
        public string Watch, WatchWhy, Server, Step, Profile, SteamId, GiveupRequest, RollbackRequest, StopRefused;
        public int Restarts;
        public bool Hosting;
    }

    internal static Snapshot Read(Config c, Process watchdog)
    {
        var s = new Snapshot();
        var w = Fields(WatchStatusFile(c));
        s.Watch = Value(w, "state") ?? (watchdog != null ? "starting" : "none");
        s.WatchWhy = Value(w, "why");
        int r; if (int.TryParse(Value(w, "restarts"), out r)) s.Restarts = r;
        s.Hosting = watchdog != null && !watchdog.HasExited;
        var beat = Fields(HeartbeatFile(c));
        s.Profile = Value(beat, "profile");
        if (s.Profile != null)
        {
            var st = Fields(Path.Combine(s.Profile, "NoahServer-status.txt"));
            s.Server = Value(st, "state"); s.Step = Value(st, "step");
            try { string id = Path.Combine(s.Profile, "NoahServer-steam.txt"); if (System.IO.File.Exists(id)) s.SteamId = System.IO.File.ReadAllText(id).Trim(); } catch (IOException) { }
            s.GiveupRequest = ReadRequest(Path.Combine(s.Profile, "NoahServer-giveup.txt"));
            s.RollbackRequest = ReadRequest(Path.Combine(s.Profile, "NoahServer-rollback.txt"));
            s.StopRefused = ReadRequest(Path.Combine(s.Profile, "NoahServer-stop-refused.txt"));
        }
        return s;
    }

    static string ReadRequest(string file)
    {
        try { return System.IO.File.Exists(file) ? System.IO.File.ReadAllText(file) : null; } catch (IOException) { return null; }
    }

    // A choice file in the server's profile (NoahServer.start, .suspend, .giveup, .cancel, .retry, .end, .rollback).
    internal static void Send(Snapshot s, string name, string text)
    {
        if (s.Profile == null) throw new InvalidOperationException("The server has no profile yet.");
        WriteText(Path.Combine(s.Profile, name), text ?? "");
    }

    // Stops a server that is not hosting a world yet (starting, waiting for P1's save, blocked): the watchdog stops
    // watching, then the server process is ended and its end verified. Nothing of a session is decided before then.
    internal static void StopUnstarted(Config c, Process watchdog)
    {
        WriteText(WatchStopFile(c), "stop" + Environment.NewLine);
        if (watchdog != null) watchdog.WaitForExit(10000);
        var w = Fields(WatchStatusFile(c));
        int pid;
        if (int.TryParse(Value(w, "pid"), out pid) && pid > 0)
        {
            try
            {
                var p = Process.GetProcessById(pid);
                if (p.ProcessName.Equals("LittleNoah", StringComparison.OrdinalIgnoreCase) && p.MainModule.FileName.StartsWith(c.ServerCopy, StringComparison.OrdinalIgnoreCase))
                {
                    p.Kill();
                    if (!p.WaitForExit(20000)) throw new IOException("The server process did not end.");
                }
            }
            catch (ArgumentException) { }
        }
    }
}
