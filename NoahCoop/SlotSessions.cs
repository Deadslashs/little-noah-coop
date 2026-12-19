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
    //   <sessions>\slot-<n>\archive\<id> sessions of replaced playthroughs, never deleted automatically
    // Started with -noah-sessions <root> -noah-slot <1-3> -noah-playthrough <id> -noah-seed <P1's slot save>
    // [-noah-session-template <folder with the isolated slot and system save>]
    // [-noah-fresh-session | -noah-restore-archive <id>].
    internal static partial class ServerMode
    {
        // The server's own record format (marker and room file). Raise it when either changes.
        internal const string RecordFormat = "NoahServer v2";

        internal static string SessionSlotDir { get; private set; }

        sealed class Manifest
        {
            public string Playthrough, Created, LastStart, Game, Mod, Record, Generation;
            public int Slot, SaveFormat, Challenges;
            public double PlayTime;

            public static Manifest Read(string path, int slot)
            {
                var kv = File.ReadAllLines(path).Select(l => l.Split('=', 2)).Where(p => p.Length == 2)
                    .ToDictionary(p => p[0].Trim(), p => p[1].Trim());
                string S(string k) => kv.TryGetValue(k, out var v) ? v : "";
                var m = new Manifest
                {
                    Generation = S("generation"), Playthrough = S("playthrough"), Created = S("created"), LastStart = S("lastStart"),
                    Game = S("game"), Mod = S("mod"), Record = S("record"),
                    Slot = int.TryParse(S("slot"), out var s) ? s : 0,
                    SaveFormat = int.TryParse(S("saveFormat"), out var f) ? f : -1,
                    Challenges = int.TryParse(S("challenges"), out var c) ? c : -1,
                    PlayTime = double.TryParse(S("playTime"), NumberStyles.Float, CultureInfo.InvariantCulture, out var t) ? t : -1,
                };
                if (m.Slot != slot || !ValidId(m.Playthrough) || m.Challenges < 0 ||
                    !double.IsFinite(m.PlayTime) || m.PlayTime < 0 || m.SaveFormat < 1 ||
                    m.Game.Length == 0 || m.Mod.Length == 0 || m.Record.Length == 0 ||
                    !DateTime.TryParseExact(m.Created, "O", CultureInfo.InvariantCulture, DateTimeStyles.RoundtripKind, out _) ||
                    !DateTime.TryParseExact(m.LastStart, "O", CultureInfo.InvariantCulture, DateTimeStyles.RoundtripKind, out _) ||
                    (m.Generation.Length != 0 && !Guid.TryParseExact(m.Generation, "N", out _)))
                    throw new InvalidDataException("Invalid or mismatched slot record. Preserve it for recovery.");
                return m;
            }

            public void Write(string path)
            {
                var lines = new[]
                {
                    "playthrough=" + Playthrough, "slot=" + Slot, "created=" + Created, "lastStart=" + LastStart,
                    "playTime=" + PlayTime.ToString("R", CultureInfo.InvariantCulture), "challenges=" + Challenges,
                    "generation=" + Generation, "game=" + Game, "mod=" + Mod, "saveFormat=" + SaveFormat, "record=" + Record,
                };
                var temp = path + "." + Guid.NewGuid().ToString("N") + ".tmp";
                File.WriteAllLines(temp, lines);
                File.Move(temp, path, true);
            }
        }

        // P1's play time, run count and save format, read natively without the game database (not loaded yet).
        static (double playTime, int challenges, int format) ReadAnchors(byte[] bytes)
        {

            if (BitConverter.ToInt32(bytes, 0) != SaveDataHeader.FormatVersion)
                throw new InvalidDataException("P1's save has an unsupported format");
            var stream = new Il2CppSystem.IO.MemoryStream(bytes);
            var save = new SaveData();
            save.Serialize(new Il2CppSystem.IO.BinaryReader(stream));
            if (stream.Position != bytes.Length) throw new InvalidDataException("P1's save could not be read completely");
            if (!double.IsFinite(save.PlayTime) || save.PlayTime < 0 || save.Header.ChallengeNum < 0)
                throw new InvalidDataException("Invalid host progression data");
            return (save.PlayTime, save.Header.ChallengeNum, save.Header.Format);
        }

        static (byte[] slot, byte[] system) ReadTemplate(string[] args, string root, string personal)
        {
            var template = Path.GetFullPath(Arg(args, "-noah-session-template") ?? throw new InvalidDataException("Missing isolated template"));
            if (Under(template, root) || Under(template, personal)) throw new InvalidDataException("Unsafe template directory");
            CheckTree(template);
            var slotBytes = Snapshot(Path.Combine(template, "SaveData00.sav"));
            var systemBytes = Snapshot(Path.Combine(template, "SystemSave.sav"));
            if (Hash(slotBytes) != Arg(args, "-noah-template") || Hash(systemBytes) != Arg(args, "-noah-system-template"))
                throw new InvalidDataException("Isolated template hash mismatch");
            return (slotBytes, systemBytes);
        }

        // Step 07 (S19): P1's slot has no save yet. The server starts on a disposable copy of the isolated template in
        // slot-N\waiting and touches nothing else in the slot: no record, current profile or archive changes until
        // P1's first save is read (ServerAwaitHost). Only a fresh session can wait; an archive restore needs a save.
        static string WaitingProfile(string[] args, string root, string personal, int slot)
        {
            var (slotBytes, systemBytes) = ReadTemplate(args, root, personal);
            var waiting = Path.Combine(SessionSlotDir, "waiting");
            if (Directory.Exists(waiting))
            {
                foreach (var entry in new DirectoryInfo(waiting).EnumerateFileSystemInfos())
                    if (entry is DirectoryInfo || !(entry.Name is "SaveData00.sav" or "SystemSave.sav" ||
                        entry.Name.StartsWith("NoahServer-status.txt", StringComparison.Ordinal) ||
                        entry.Name.StartsWith("NoahServer-steam.txt", StringComparison.Ordinal) ||
                        entry.Name.StartsWith("NoahServer-heartbeat.txt", StringComparison.Ordinal) ||
                        entry.Name.StartsWith("NoahServer-exit.txt", StringComparison.Ordinal) || entry.Name == "NoahServer.start"))
                        throw new InvalidDataException("Unexpected data in the waiting profile. Preserve it");
                Directory.Delete(waiting, true);
            }
            Directory.CreateDirectory(waiting);
            File.WriteAllBytes(Path.Combine(waiting, "SaveData00.sav"), slotBytes);
            File.WriteAllBytes(Path.Combine(waiting, "SystemSave.sav"), systemBytes);
            awaitArgs = args;
            Say($"Slot {slot}: waiting until P1's save is checked before selecting the slot session. The slot's session, record and archive are unchanged.");
            return waiting;
        }

        static Manifest pendingSession;
        static string hostSnapshotHash, requiredSeedHash;
        sealed class SeedChangedException : Exception { public SeedChangedException() : base("P1's save changed after it was checked") { } }
        static bool expectExisting;
        static string SlotRecord => Path.Combine(SessionSlotDir, "session.txt");
        static string PendingSwap => Path.Combine(SessionSlotDir, "pending-swap.txt");
        static string BlockNotice => Path.Combine(SessionSlotDir, "NoahServer-blocked.txt");
        static bool ValidId(string id) => !string.IsNullOrWhiteSpace(id) && id.All(char.IsLetterOrDigit);

        static bool Under(string path, string parent) =>
            path.Equals(parent, StringComparison.OrdinalIgnoreCase) ||
            path.StartsWith(parent + Path.DirectorySeparatorChar, StringComparison.OrdinalIgnoreCase);

        // Check every component before creating a directory, following a link or writing a notice.
        static void CheckPath(string path)
        {
            for (var p = path; p != null; p = Path.GetDirectoryName(p))
            {
                try
                {
                    if ((File.GetAttributes(p) & FileAttributes.ReparsePoint) != 0)
                        throw new InvalidDataException("A session path contains a filesystem link");
                }
                catch (FileNotFoundException) { }
                catch (DirectoryNotFoundException) { }
            }
        }

        static void CheckTree(string dir)
        {
            CheckPath(dir);
            if (!Directory.Exists(dir)) return;
            foreach (var entry in new DirectoryInfo(dir).EnumerateFileSystemInfos())
            {
                if ((entry.Attributes & FileAttributes.ReparsePoint) != 0)
                    throw new InvalidDataException("A session entry is a filesystem link");
                if (entry is DirectoryInfo folder) CheckTree(folder.FullName);
            }
        }

        static void CopyProfile(string source, string destination)
        {
            Directory.CreateDirectory(destination);
            foreach (var file in Directory.GetFiles(source))
            {
                // Step 08 (S02): a start command kept in an archive is never restored into a session.
                if (Path.GetFileName(file) == "NoahServer.start") { Say("Left out a start command found in the archive. It is not restored"); continue; }
                File.Copy(file, Path.Combine(destination, Path.GetFileName(file)), false);
            }
            foreach (var dir in Directory.GetDirectories(source))
                CopyProfile(dir, Path.Combine(destination, Path.GetFileName(dir)));
        }

        // The old record stays in place until Step 04 has validated the new world.
        // The generation in the atomically replaced record is the commit point. If the
        // process stops earlier, restore the prior directory and retain any partial work.
        static void RecoverSwap(int slot, string current)
        {
            if (!File.Exists(PendingSwap)) return;
            var token = File.ReadAllText(PendingSwap);
            if (!Guid.TryParseExact(token, "N", out _)) throw new InvalidDataException("Invalid pending session swap");
            var dir = Path.Combine(SessionSlotDir, "archive", token);
            var old = Path.Combine(dir, "current");
            var savedRecord = Path.Combine(dir, "session.txt");
            if (!Directory.Exists(dir) && File.Exists(SlotRecord) && Manifest.Read(SlotRecord, slot).Generation != token)
                throw new InvalidDataException("Missing pending session archive");
            var record = File.Exists(SlotRecord) ? Manifest.Read(SlotRecord, slot) : null;
            if (record?.Generation != token)
            {
                if (File.Exists(savedRecord))
                {
                    if (record == null || !File.ReadAllBytes(SlotRecord).SequenceEqual(File.ReadAllBytes(savedRecord)))
                        throw new InvalidDataException("Session changed during interrupted archive");
                    if (Directory.Exists(old))
                    {
                        if (Directory.Exists(current)) Directory.Move(current, Path.Combine(dir, "incomplete"));
                        Directory.Move(old, current);
                    }
                    if (!Directory.Exists(current)) throw new InvalidDataException("Missing original session");
                }
                else if (record != null) throw new InvalidDataException("Missing original session record");
                else if (Directory.Exists(current)) Directory.Move(current, Path.Combine(SessionSlotDir, "incomplete-" + token));
                Say("Recovered interrupted slot replacement before startup");
            }
            File.Delete(PendingSwap);
        }

        static void CommitSession()
        {
            if (pendingSession == null) return;
            pendingSession.LastStart = DateTime.UtcNow.ToString("O");
            pendingSession.Write(SlotRecord);
            pendingSession = null;
            try
            {
                File.Delete(PendingSwap);
                File.Delete(BlockNotice);
            }
            catch (IOException e) { Say("Session committed. Cleanup deferred: " + e.Message); }
            catch (UnauthorizedAccessException e) { Say("Session committed. Cleanup deferred: " + e.Message); }
            Say("Slot session committed after world validation");
        }

        static string Compatibility(Manifest m, string current, string game, int format)
        {
            var problems = new List<string>();
            if (m.Game != game) problems.Add($"game version {m.Game} -> {game}");
            if (m.SaveFormat != format) problems.Add($"save format {m.SaveFormat} -> {format}");
            if (m.Record != RecordFormat) problems.Add($"server record format {m.Record} -> {RecordFormat}");
            // Step 09: the slot may be missing, empty or cut short (the game rewrites it in place). Its format is then
            // read from a checkpoint whose save matches its manifest, and checkpoint recovery repairs the slot later.
            var (written, source) = SlotFormat(current);
            if (written == null)
                Say($"The slot in {current} cannot be read and no checkpoint holds a readable save; checkpoint recovery decides");
            else if (written != SaveDataHeader.FormatVersion)
                problems.Add($"{source ?? "checkpoint"} file format {written}, this game reads {SaveDataHeader.FormatVersion}");
            else if (source != null) Say($"The slot in {current} cannot be read; its format was taken from {source}, and checkpoint recovery will restore it");
            return string.Join("; ", problems);
        }

        static int? FormatOf(string path)
        {
            try
            {
                using var stream = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite);
                if (stream.Length < 4) return null;
                return new BinaryReader(stream).ReadInt32();
            }
            catch (Exception e) when (e is IOException or UnauthorizedAccessException) { return null; }
        }

        static (int?, string) SlotFormat(string current)
        {
            var slot = FormatOf(Path.Combine(current, "SaveData00.sav"));
            if (slot != null) return (slot, null);
            var dir = Path.Combine(current, "NoahServer-checkpoints");
            foreach (var name in new[] { "A", "B", "stage" }
                .Select(n => (n, number: GenerationNumber(Path.Combine(dir, n + ".txt"))))
                .OrderByDescending(x => x.number).Select(x => x.n))
            {
                try
                {
                    string sav = Path.Combine(dir, name + ".sav"), txt = Path.Combine(dir, name + ".txt");
                    if (!File.Exists(sav) || !File.Exists(txt)) continue;
                    var hash = File.ReadLines(txt).FirstOrDefault(l => l.StartsWith("save=", StringComparison.Ordinal))?[5..];
                    if (hash == null || Hash(Snapshot(sav)) != hash) continue;
                    var format = FormatOf(sav);
                    if (format != null) return (format, $"checkpoint {name}");
                }
                catch (Exception e) when (e is IOException or UnauthorizedAccessException) { }
            }
            return (null, null);
        }

        static long GenerationNumber(string txt)
        {
            try
            {
                var line = File.ReadLines(txt).FirstOrDefault(l => l.StartsWith("generation=", StringComparison.Ordinal));
                return line != null && long.TryParse(line[11..], out var n) ? n : 0;
            }
            catch { return 0; }
        }

        static string ResolveSession(string[] args)
        {
            try { return SelectSession(args); }
            catch (Exception e) { Say("Slot selection stopped: " + e.Message); throw; }
        }

        static string SelectSession(string[] args)
        {
            var root = Path.TrimEndingDirectorySeparator(Path.GetFullPath(Arg(args, "-noah-sessions")));
            if (!int.TryParse(Arg(args, "-noah-slot"), out int slot) || slot < 1 || slot > 3)
                throw new InvalidOperationException("Slot sessions need -noah-slot 1, 2 or 3.");
            var id = Arg(args, "-noah-playthrough");
            var seed = Path.GetFullPath(Arg(args, "-noah-seed") ?? throw new InvalidOperationException("Missing host save"));
            // Step 07 (S19): with -noah-playthrough-store (P1's own ID store), the ID comes from P1's game, and a slot
            // that has no save yet (a new file still in the introduction) starts the server waiting for P1.
            var store = Arg(args, "-noah-playthrough-store");
            if (store != null && id != null) throw new InvalidOperationException("Give either -noah-playthrough or -noah-playthrough-store, not both.");
            // Step 07 review: with the store, nothing about the slot session is decided at startup. The server waits
            // (ServerAwaitHost) until P1's save is stable, past the introduction and has an ID from P1's game; only
            // then does it come back here, so no session is resumed, archived or replaced for an ineligible save.
            if (store != null && requiredSeedHash != null)
            {
                id = Playthroughs.GetFrom(store, Path.GetDirectoryName(seed), slot);
                if (id == null) throw new InvalidDataException($"P1's game has no playthrough ID for slot {slot}");
            }
            else if (store == null && !ValidId(id)) throw new InvalidOperationException("Slot sessions need a playthrough ID.");
            if (id != null && !ValidId(id)) throw new InvalidOperationException("Invalid playthrough ID.");
            var restore = Arg(args, "-noah-restore-archive");
            bool fresh = args.Contains("-noah-fresh-session");
            if (args.Contains("-noah-restore-archive") && (fresh || restore == null ||
                !System.Text.RegularExpressions.Regex.IsMatch(restore, @"\A(?:[0-9]{8}-[0-9]{6}|[a-f0-9]{32})\z")))
                throw new InvalidDataException("Invalid archive selection");

            var personal = Path.TrimEndingDirectorySeparator(Path.GetFullPath(UnityEngine.Application.persistentDataPath));
            SessionSlotDir = Path.Combine(root, "slot-" + slot);
            if (Under(root, personal) || Under(personal, SessionSlotDir) || Under(seed, root))
                throw new InvalidDataException("Session storage must be separate from personal saves");
            CheckTree(SessionSlotDir);
            CheckPath(seed);
            if (store != null) CheckPath(Path.GetFullPath(store));
            if (store != null && requiredSeedHash == null) return WaitingProfile(args, root, personal, slot);
            var current = Path.Combine(SessionSlotDir, "current");
            var bytes = Snapshot(seed);
            var (playTime, challenges, format) = ReadAnchors(bytes);
            hostSnapshotHash = Hash(bytes);
            // The save the server checked while waiting must be the one the session is selected from.
            if (requiredSeedHash != null && hostSnapshotHash != requiredSeedHash) throw new SeedChangedException();
            string game = UnityEngine.Application.version, mod = Plugin.Version;
            Say($"Slot {slot} session: P1 playthrough {id}, play time {playTime:F1}, runs {challenges}, save format {format}, game {game}, mod {mod}");
            RecoverSwap(slot, current);
            if (File.Exists(SlotRecord) != Directory.Exists(current))
                throw new InvalidDataException("Missing slot record or current profile. Preserve the session.");
            var previous = File.Exists(SlotRecord) ? Manifest.Read(SlotRecord, slot) : null;
            string Replaced(Manifest m) => m.Playthrough != id ? $"P1's slot {slot} has another playthrough ID ({m.Playthrough} -> {id})"
                : playTime < m.PlayTime ? $"P1's play time went down ({m.PlayTime:F1} -> {playTime:F1})"
                : challenges < m.Challenges ? $"P1's run count went down ({m.Challenges} -> {challenges})" : null;
            var replaced = previous == null ? null : Replaced(previous);
            var reason = replaced != null ? "replaced playthrough: " + replaced : "fresh session confirmed";
            var archiveRoot = Path.Combine(SessionSlotDir, "archive");
            string restoredProfile = null;
            Manifest selected = null;
            if (restore != null)
            {
                var selectedDir = Path.Combine(archiveRoot, restore);
                selected = Manifest.Read(Path.Combine(selectedDir, "session.txt"), slot);
                restoredProfile = Path.Combine(selectedDir, "current");
                if (Replaced(selected) != null || Compatibility(selected, restoredProfile, game, format) != "")
                    throw new InvalidDataException("Archive identity, progression or version mismatch");
                reason = "explicit archive restoration " + restore;
            }
            else if (previous != null && replaced == null)
            {
                var problems = Compatibility(previous, current, game, format);
                if (problems.Length != 0)
                {
                    reason = "incompatible suspended session: " + problems;
                    if (!fresh)
                    {
                        File.WriteAllText(BlockNotice, reason + Environment.NewLine +
                            "Cancel to keep it, or start again with -noah-fresh-session to archive it and begin a fresh session." + Environment.NewLine);
                        Say($"Session blocked: {reason}. Nothing was changed.");
                        throw new InvalidOperationException($"Slot {slot} session blocked: {reason}. It was left unchanged.");
                    }
                    reason += " (fresh session confirmed)";
                }
                if (!fresh)
                {
                    if (previous.Mod != mod) Say($"Mod version changed ({previous.Mod} -> {mod}); formats match, so the session continues.");
                    previous.PlayTime = playTime; previous.Challenges = challenges; previous.Mod = mod;
                    pendingSession = previous;
                    expectExisting = true;
                    Say($"Resuming slot {slot} session from {current}");
                    return current;
                }
            }

            byte[] slotBytes = null, systemBytes = null;
            if (restoredProfile == null) (slotBytes, systemBytes) = ReadTemplate(args, root, personal);

            var token = Guid.NewGuid().ToString("N");
            var archive = Path.Combine(archiveRoot, token);
            Directory.CreateDirectory(SessionSlotDir);
            if (previous != null)
            {
                Directory.CreateDirectory(archive);
                File.Copy(SlotRecord, Path.Combine(archive, "session.txt"));
                File.WriteAllText(Path.Combine(archive, "reason.txt"), reason + Environment.NewLine);
            }
            File.WriteAllText(PendingSwap + ".tmp", token);
            File.Move(PendingSwap + ".tmp", PendingSwap);
            try
            {
                if (previous != null)
                {
                    Directory.Move(current, Path.Combine(archive, "current"));
                    Say($"Session archived to {archive}: {reason}");
                }
                if (restoredProfile != null)
                {
                    CopyProfile(restoredProfile, current);
                    expectExisting = true;
                    Say("Restoring matching archived playthrough " + restore);
                }
                else
                {
                    Directory.CreateDirectory(current);
                    File.WriteAllBytes(Path.Combine(current, "SaveData00.sav"), slotBytes);
                    File.WriteAllBytes(Path.Combine(current, "SystemSave.sav"), systemBytes);
                }
            }
            catch { RecoverSwap(slot, current); throw; }
            pendingSession = new Manifest
            {
                Generation = token, Playthrough = id, Slot = slot, Created = selected?.Created ?? DateTime.UtcNow.ToString("O"),
                PlayTime = playTime, Challenges = challenges, Game = game, Mod = mod, SaveFormat = format, Record = RecordFormat
            };
            Say($"New slot {slot} session in {current}");
            return current;
        }
    }
}
