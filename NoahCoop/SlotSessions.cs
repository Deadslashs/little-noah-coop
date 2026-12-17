using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Linq;
using Game;

namespace NoahCoop
{
    // Step 05 (S29–31): one co-op session per native save slot of P1, kept in its own folder:
    //   <sessions>\slot-<n>\current        the server profile of the active or suspended session
    //   <sessions>\slot-<n>\session.txt    playthrough ID, P1's play time and run count at the last start, versions
    //   <sessions>\slot-<n>\archive\<time> sessions of replaced playthroughs, never deleted automatically
    // Started with -noah-sessions <root> -noah-slot <1-3> -noah-playthrough <id> -noah-seed <P1's slot save>
    // [-noah-session-template <folder with the isolated slot and system save>] [-noah-fresh-session].
    internal static partial class ServerMode
    {
        // The server's own record format (marker and room file). Raise it when either changes.
        internal const string RecordFormat = "NoahServer v2";

        internal static string SessionSlotDir { get; private set; }

        sealed class Manifest
        {
            public string Playthrough, Created, LastStart, Game, Mod, Record;
            public int Slot, SaveFormat, Challenges;
            public double PlayTime;

            public static Manifest Read(string path)
            {
                var kv = File.ReadAllLines(path).Select(l => l.Split('=', 2)).Where(p => p.Length == 2)
                    .ToDictionary(p => p[0].Trim(), p => p[1].Trim());
                string S(string k) => kv.TryGetValue(k, out var v) ? v : "";
                return new Manifest
                {
                    Playthrough = S("playthrough"), Created = S("created"), LastStart = S("lastStart"),
                    Game = S("game"), Mod = S("mod"), Record = S("record"),
                    Slot = int.TryParse(S("slot"), out var s) ? s : 0,
                    SaveFormat = int.TryParse(S("saveFormat"), out var f) ? f : -1,
                    Challenges = int.TryParse(S("challenges"), out var c) ? c : -1,
                    PlayTime = double.TryParse(S("playTime"), NumberStyles.Float, CultureInfo.InvariantCulture, out var t) ? t : -1,
                };
            }

            public void Write(string path)
            {
                var lines = new[]
                {
                    "playthrough=" + Playthrough, "slot=" + Slot, "created=" + Created, "lastStart=" + LastStart,
                    "playTime=" + PlayTime.ToString("R", CultureInfo.InvariantCulture), "challenges=" + Challenges,
                    "game=" + Game, "mod=" + Mod, "saveFormat=" + SaveFormat, "record=" + Record,
                };
                var temp = path + ".tmp";
                File.WriteAllLines(temp, lines);
                File.Move(temp, path, true);
            }
        }

        // P1's play time, run count and save format, read natively without the game database (not loaded yet).
        static (double playTime, int challenges, int format) ReadAnchors(string p1Save)
        {
            var bytes = Snapshot(p1Save);
            if (BitConverter.ToInt32(bytes, 0) != SaveDataHeader.FormatVersion)
                throw new InvalidDataException("P1's save has an unsupported format");
            var stream = new Il2CppSystem.IO.MemoryStream(bytes);
            var save = new SaveData();
            save.Serialize(new Il2CppSystem.IO.BinaryReader(stream));
            if (stream.Position != bytes.Length) throw new InvalidDataException("P1's save could not be read completely");
            return (save.PlayTime, save.Header.ChallengeNum, save.Header.Format);
        }

        static void Archive(string slotDir, string current, string manifestPath, string reason)
        {
            var archive = Path.Combine(slotDir, "archive", DateTime.UtcNow.ToString("yyyyMMdd-HHmmss", CultureInfo.InvariantCulture));
            Directory.CreateDirectory(archive);
            if (Directory.Exists(current)) Directory.Move(current, Path.Combine(archive, "current"));
            if (File.Exists(manifestPath)) File.Move(manifestPath, Path.Combine(archive, "session.txt"));
            File.WriteAllText(Path.Combine(archive, "reason.txt"), reason + Environment.NewLine);
            Say($"Session archived to {archive}: {reason}");
        }

        // Returns the server profile for P1's slot. Throws (the server quits) when the session cannot be used.
        static string ResolveSession(string[] args)
        {
            var root = Path.TrimEndingDirectorySeparator(Path.GetFullPath(Arg(args, "-noah-sessions")));
            if (!int.TryParse(Arg(args, "-noah-slot"), out int slot) || slot < 1 || slot > 3)
                throw new InvalidOperationException("Slot sessions need -noah-slot 1, 2 or 3.");
            var id = Arg(args, "-noah-playthrough");
            if (string.IsNullOrWhiteSpace(id) || id.Any(c => !char.IsLetterOrDigit(c)))
                throw new InvalidOperationException("Slot sessions need P1's playthrough ID (-noah-playthrough).");
            var p1 = Arg(args, "-noah-seed") ?? throw new InvalidOperationException("Slot sessions need P1's slot save (-noah-seed).");
            var template = Arg(args, "-noah-session-template");
            bool fresh = args.Contains("-noah-fresh-session");

            var slotDir = Path.Combine(root, "slot-" + slot);
            var current = Path.Combine(slotDir, "current");
            var manifestPath = Path.Combine(slotDir, "session.txt");
            var blockedPath = Path.Combine(slotDir, "NoahServer-blocked.txt");
            Directory.CreateDirectory(slotDir);
            SessionSlotDir = slotDir;

            var (playTime, challenges, format) = ReadAnchors(p1);
            string game = UnityEngine.Application.version, mod = Plugin.Version;
            Say($"Slot {slot} session: P1 playthrough {id}, play time {playTime:F1}, runs {challenges}, save format {format}, game {game}, mod {mod}");

            if (File.Exists(manifestPath))
            {
                var m = Manifest.Read(manifestPath);
                string replaced = m.Playthrough != id ? $"P1's slot {slot} has another playthrough ID ({m.Playthrough} -> {id})"
                    : playTime < m.PlayTime ? $"P1's play time went down ({m.PlayTime:F1} -> {playTime:F1})"
                    : challenges < m.Challenges ? $"P1's run count went down ({m.Challenges} -> {challenges})"
                    : null;
                if (replaced != null) Archive(slotDir, current, manifestPath, "replaced playthrough: " + replaced);
                else
                {
                    var problems = new List<string>();
                    if (m.Game != game) problems.Add($"game version {m.Game} -> {game}");
                    if (m.SaveFormat != format) problems.Add($"save format {m.SaveFormat} -> {format}");
                    if (m.Record != RecordFormat) problems.Add($"server record format {m.Record} -> {RecordFormat}");
                    var checkpoint = Path.Combine(current, "SaveData00.sav");
                    if (File.Exists(checkpoint))
                    {
                        // The checkpoint must be in the format this game build reads.
                        var head = new byte[4];
                        using (var s = new FileStream(checkpoint, FileMode.Open, FileAccess.Read, FileShare.Read)) s.Read(head, 0, 4);
                        int written = BitConverter.ToInt32(head, 0);
                        if (written != SaveDataHeader.FormatVersion) problems.Add($"checkpoint file format {written}, this game reads {SaveDataHeader.FormatVersion}");
                    }
                    if (problems.Count > 0)
                    {
                        // No verified migration exists yet: keep the session untouched and offer Cancel or a fresh session.
                        var reason = "incompatible suspended session: " + string.Join("; ", problems);
                        if (!fresh)
                        {
                            File.WriteAllText(blockedPath, reason + Environment.NewLine +
                                "Cancel to keep it, or start again with -noah-fresh-session to archive it and begin a fresh session." + Environment.NewLine);
                            Say($"Session blocked: {reason}. Nothing was changed.");
                            throw new InvalidOperationException($"Slot {slot} session blocked: {reason}. It was left unchanged.");
                        }
                        Archive(slotDir, current, manifestPath, reason + " (fresh session confirmed)");
                    }
                    else if (fresh) Archive(slotDir, current, manifestPath, "fresh session confirmed");
                    else
                    {
                        if (m.Mod != mod) Say($"Mod version changed ({m.Mod} -> {mod}); formats match, so the session continues.");
                        m.PlayTime = playTime; m.Challenges = challenges; m.Mod = mod;
                        m.LastStart = DateTime.UtcNow.ToString("O");
                        m.Write(manifestPath);
                        if (File.Exists(blockedPath)) File.Delete(blockedPath);
                        Say($"Resuming slot {slot} session from {current}");
                        return current;
                    }
                }
            }
            else if (Directory.Exists(current) && Directory.EnumerateFileSystemEntries(current).Any())
                Archive(slotDir, current, manifestPath, "profile without a session record");

            // A fresh session: an empty profile, filled from the isolated template when one is given.
            Directory.CreateDirectory(current);
            if (template != null)
                foreach (var name in new[] { "SaveData00.sav", "SystemSave.sav" })
                    File.Copy(Path.Combine(template, name), Path.Combine(current, name), false);
            var now = DateTime.UtcNow.ToString("O");
            new Manifest
            {
                Playthrough = id, Slot = slot, Created = now, LastStart = now, PlayTime = playTime, Challenges = challenges,
                Game = game, Mod = mod, SaveFormat = format, Record = RecordFormat,
            }.Write(manifestPath);
            if (File.Exists(blockedPath)) File.Delete(blockedPath);
            Say($"New slot {slot} session in {current}");
            return current;
        }
    }
}
