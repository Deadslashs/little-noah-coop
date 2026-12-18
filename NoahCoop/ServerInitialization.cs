using System;
using System.IO;
using System.Linq;
using System.Security.Cryptography;
using Game;
using Game.Core;

namespace NoahCoop
{
    internal static partial class ServerMode
    {
        static bool prepared, initialized, blocked, reference, checkpointsChecked;
        static string templateHash, systemHash;
        static SaveData candidate;
        static string Slot => Path.Combine(profile, "SaveData00.sav");
        static string SystemSlot => Path.Combine(profile, "SystemSave.sav");
        static string RetryFile => Path.Combine(profile, "NoahServer.retry");
        static string Hash(byte[] bytes) => Convert.ToHexString(SHA256.HashData(bytes));
        // Save time, SaveID and world progress change on native saves. Bind the marker
        // to the isolated profile, slot and ordered native flag schema instead.
        static string Certificate(SaveData save)
        {
            var schema = new System.Text.StringBuilder(profile.ToUpperInvariant());
            schema.Append('|').Append(save.Header.Format);
            var bits = save.GlobalBitFlag.Cast<Il2CppSystem.Array>();
            var values = save.GlobalByteFlag.Cast<Il2CppSystem.Array>();
            for (int i = 0; i < bits.Length; i++)
                schema.Append('|').Append(Key(bits.GetValue(i).Unbox<BitFlagData.Flag>().Id));
            for (int i = 0; i < values.Length; i++)
                schema.Append('|').Append(Key(values.GetValue(i).Unbox<ByteFlagData.Flag>().Id));
            return "NoahServer v2 slot 1 " + Hash(System.Text.Encoding.UTF8.GetBytes(schema.ToString()));
        }

        static void ConfigureWorld(string[] args)
        {
            templateHash = Arg(args, "-noah-template");
            systemHash = Arg(args, "-noah-system-template");
            reference = args.Contains("-noah-test-reference") && !args.Contains("-noah-seed") &&
                profile.StartsWith(Path.Combine(BepInEx.Paths.GameRootPath, "Profiles") + Path.DirectorySeparatorChar,
                    StringComparison.OrdinalIgnoreCase);
        }

        static void BlockWorld(string reason)
        {
            blocked = true;
            Say($"Initialization blocked: {reason.TrimEnd('.')}. Retry by creating NoahServer.retry in the server profile.");
        }

        // Read under a deny-write handle. Never parse a partially filled buffer or a changing source.
        static byte[] Snapshot(string path)
        {
            using var file = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.Read);
            if (file.Length < 64 || file.Length > 16 * 1024 * 1024)
                throw new InvalidDataException("Invalid save size");
            byte[] bytes = new byte[file.Length];
            int read = 0;
            while (read < bytes.Length)
            {
                int count = file.Read(bytes, read, bytes.Length - read);
                if (count == 0) throw new EndOfStreamException();
                read += count;
            }
            return bytes;
        }

        static SaveData Decode(byte[] bytes)
        {
            if (BitConverter.ToInt32(bytes, 0) != SaveDataHeader.FormatVersion)
                throw new InvalidDataException("Unsupported save format");
            var stream = new Il2CppSystem.IO.MemoryStream(bytes);
            var save = new SaveData();
            save.Serialize(new Il2CppSystem.IO.BinaryReader(stream));
            var db = GameDataManager.GetCurrent();
            if (stream.Position != bytes.Length || save.GlobalBitFlag == null || save.GlobalByteFlag == null ||
                save.GlobalBitFlag.Length == 0 || save.GlobalByteFlag.Length == 0 ||
                save.Difficulty < 0 || save.Difficulty >= (int)Difficulty.Max ||
                !db.PhaseData.Rows.Any(row => row != null && row.Phase == save.Phase))
                throw new InvalidDataException($"Invalid native world fields (phase {save.Phase}, difficulty {save.Difficulty}, flags {save.GlobalBitFlag?.Length}/{save.GlobalByteFlag?.Length}, bytes {stream.Position}/{bytes.Length})");
            return save;
        }

        static byte[] Encode(SaveData data)
        {
            var stream = new Il2CppSystem.IO.MemoryStream();
            var writer = new Il2CppSystem.IO.BinaryWriter(stream);
            data.Serialize(writer);
            writer.Flush();
            return stream.ToArray();
        }

        // Installed campaign event groups and world counters. Keep menu, tutorial, animation,
        // character and boss-mode unlock flags at their isolated template values.
        static bool WorldBit(string id) =>
            id is "ph10165_end" or "reserve_t0040" ||
            id.StartsWith("game_clear", StringComparison.Ordinal) ||
            id.StartsWith("first_btl_", StringComparison.Ordinal) ||
            id.StartsWith("first_dead_", StringComparison.Ordinal) ||
            id.StartsWith("ev_", StringComparison.Ordinal) || id.StartsWith("evs_", StringComparison.Ordinal) ||
            (id.Length == 7 && id.Substring(0, 3) is "sev" or "aev" or "dev" or "rev" && int.TryParse(id.Substring(3), out _));

        static SaveData ProjectWorld(SaveData source, SaveData target)
        {
            if (source.GlobalBitFlag.Length != target.GlobalBitFlag.Length ||
                source.GlobalByteFlag.Length != target.GlobalByteFlag.Length)
                throw new InvalidDataException("Host and isolated flag schemas differ");
            int bits = 0, values = 0, tutorials = 0;
            var header = target.Header;
            header.Difficulty = target.Difficulty = source.Difficulty;
            target.Header = header;
            target.Phase = source.Phase;

            // Ask IL2CPP to index and copy its own structs. The managed array view uses
            // a different stride where the native flag includes trailing padding.
            var flags = target.GlobalBitFlag.Cast<Il2CppSystem.Array>();
            var sourceFlags = source.GlobalBitFlag.Cast<Il2CppSystem.Array>();
            var counters = target.GlobalByteFlag.Cast<Il2CppSystem.Array>();
            var sourceCounters = source.GlobalByteFlag.Cast<Il2CppSystem.Array>();
            for (int i = 0; i < flags.Length; i++)
            {
                var f = sourceFlags.GetValue(i).Unbox<BitFlagData.Flag>();
                if (f.Id != flags.GetValue(i).Unbox<BitFlagData.Flag>().Id) throw new InvalidDataException($"Unexpected global flag at {i}");
                string id = f.Id.ToString();
                if (id.StartsWith("m_tutorial", StringComparison.Ordinal)) tutorials++;
                if (WorldBit(id)) { Il2CppSystem.Array.Copy(sourceFlags, i, flags, i, 1); bits++; }
            }
            for (int i = 0; i < counters.Length; i++)
            {
                var f = sourceCounters.GetValue(i).Unbox<ByteFlagData.Flag>();
                if (f.Id != counters.GetValue(i).Unbox<ByteFlagData.Flag>().Id || f.Val < 0) throw new InvalidDataException($"Invalid world counter at {i}");
                string id = f.Id.ToString();
                if (id.StartsWith("Clear_", StringComparison.Ordinal) || id.StartsWith("Chal_", StringComparison.Ordinal) || id == "game_clear_num")
                { Il2CppSystem.Array.Copy(sourceCounters, i, counters, i, 1); values++; }
            }
            Say($"World projection: {bits}/{flags.Length} event flags, {values}/{counters.Length} counters, {tutorials} tutorial flags excluded. Personal mana {source.Mana} -> {target.Mana}, gold {source.Gold} -> {target.Gold}, deaths {source.DeadNum} -> {target.DeadNum}.");
            return target;
        }

        static bool WorldAvailable()
        {
            if (blocked)
            {
                if (!File.Exists(RetryFile)) return false;
                try { File.Delete(RetryFile); }
                catch (Exception e) when (e is IOException or UnauthorizedAccessException) { return false; }
                blocked = prepared = initialized = false;
                loadSince = 0;
                Say("Retry requested for world initialization");
            }
            if (!AwaitHost()) return false;
            if (!checkpointsChecked)
            {
                // Step 09: once the game's tables are loaded and before the title is pressed (the load menu then reads
                // the slot again), the slot and room record must match their newest valid checkpoint.
                var tables = GameDataManager.GetCurrent()?.PhaseData?.Rows;
                if (tables == null || tables.Length == 0) return false;
                checkpointsChecked = true;
                try { RecoverCheckpoints(); }
                catch (Exception e) { holdReason = "Checkpoint recovery failed: " + Plain(e); Say(holdReason + ". Everything is kept"); }
                awaitingRoom = expectExisting && File.Exists(RoomFile);
                if (holdReason != null) return false;
            }
            if (prepared) return true;
            try
            {
                var phases = GameDataManager.GetCurrent()?.PhaseData?.Rows;
                if (phases == null || phases.Length == 0) return false;
                if (reference) { prepared = initialized = true; return true; }
                if (Directory.GetFiles(profile, "SaveData*.sav").Length != 1)
                    throw new InvalidDataException("Expected only the isolated slot 1");
                var slot = Snapshot(Slot);
                var system = Snapshot(SystemSlot);
                var template = Decode(slot);
                if (File.Exists(marker))
                {
                    if (File.ReadAllText(marker) != Certificate(template))
                        throw new InvalidDataException("Unrecognized initialization marker. Preserve the existing world");
                    // Step 07 review (S18): resuming also needs P1's own save past the introduction.
                    // A resume does not need the seed (Step 04 restarts without it); when P1's save is there, it must qualify.
                    if (!string.IsNullOrWhiteSpace(seedFile) && File.Exists(seedFile))
                    {
                        var hostBytes = Snapshot(seedFile);
                        // Second review: the save checked at session selection must be the one resumed against.
                        if (hostSnapshotHash != null && Hash(hostBytes) != hostSnapshotHash)
                            throw new InvalidDataException("Host save changed during session selection. Restart with a stable copy. The session is kept unchanged");
                        var unfinishedHost = IntroductionUnfinished(Decode(hostBytes));
                        if (unfinishedHost != null) throw new InvalidDataException("P1's save is not past the introduction: " + unfinishedHost + ". The session is kept unchanged");
                    }
                    CommitSession();
                    Say($"Validated existing world: slot 1 phase {template.Phase}, difficulty {template.Difficulty}");
                    initialized = true;
                }
                else
                {
                    if (expectExisting) throw new InvalidDataException("Missing existing session marker");
                    if (Hash(slot) != templateHash || Hash(system) != systemHash ||
                        Directory.GetFiles(profile, "NoahServer-room*").Length != 0 || Directory.Exists(CheckpointDir) ||
                        File.Exists(marker + ".pending") || File.Exists(Slot + ".original") || File.Exists(Slot + ".pending"))
                        throw new InvalidDataException("Unmarked existing world or recovery data. Preserve the profile");
                    if (string.IsNullOrWhiteSpace(seedFile)) throw new InvalidDataException("Missing host seed");
                    if (Path.GetFullPath(seedFile).StartsWith(profile + Path.DirectorySeparatorChar, StringComparison.OrdinalIgnoreCase))
                        throw new InvalidDataException("Host seed must be outside the isolated profile");
                    var bytes = Snapshot(seedFile);
                    if (hostSnapshotHash != null && Hash(bytes) != hostSnapshotHash)
                        throw new InvalidDataException("Host save changed during session selection. Restart with a stable copy");
                    Say($"Seed: reading P1's save ({bytes.Length} bytes)");
                    var host = Decode(bytes);
                    // Step 07 (S18): only a save past the game's own introduction phase can seed a world.
                    var unfinished = IntroductionUnfinished(host);
                    if (unfinished != null) throw new InvalidDataException("P1's save is not past the introduction: " + unfinished);
                    Say($"P1's save is past the introduction: story phase {host.Phase}, introduction end seen (read from P1's save only)");
                    candidate = ProjectWorld(host, template);
                }
                prepared = true;
                return true;
            }
            catch (Exception e) { BlockWorld(e.Message); return false; }
        }

        // Restore only the permitted fields on a detached readback and compare the
        // entire native serialization. Any other difference includes personal data.
        static void VerifyIsolation(byte[] installed, SaveData original)
        {
            var check = Decode(installed);
            check.Phase = original.Phase;
            check.Difficulty = original.Difficulty;
            var header = check.Header;
            header.Difficulty = original.Header.Difficulty;
            check.Header = header;
            var bits = check.GlobalBitFlag.Cast<Il2CppSystem.Array>();
            var before = original.GlobalBitFlag.Cast<Il2CppSystem.Array>();
            for (int i = 0; i < bits.Length; i++)
                if (WorldBit(before.GetValue(i).Unbox<BitFlagData.Flag>().Id.ToString()))
                    Il2CppSystem.Array.Copy(before, i, bits, i, 1);
            check.GlobalByteFlag = original.GlobalByteFlag;
            if (!Encode(check).SequenceEqual(Encode(original)))
                throw new InvalidDataException("Non-world fields changed in the isolated copy");
            Say("Isolation verified: all non-world fields and tutorial flags match the template");
        }

        static void ApplyWorld(GameStatus status, SaveData copy)
        {
            // Keep Step 01's native phase row and active trigger list in sync.
            var phase = status.PhaseStatus;
            phase.Deserialize(ref copy);
            status.PhaseStatus = phase;
            ProbeBehaviour.Manager.GetTrigger().UpdatePhaseTrigger(phase.GetPhase());
            var play = status.PlaydataStatus;
            play.Difficulty = (Difficulty)copy.Difficulty;
            status.PlaydataStatus = play;
            var flags = status.FlagStatus;
            flags.GlobalBitFlag.Deserialize(copy.GlobalBitFlag);
            flags.GlobalByteFlag.Deserialize(copy.GlobalByteFlag);
            status.FlagStatus = flags;
            if (phase.GetPhase() != copy.Phase || (int)play.Difficulty != copy.Difficulty)
                throw new InvalidDataException("Live phase or difficulty mismatch");
        }

        // Publish only a verified native serialization of the isolated template. Keep the
        // initial slot through marker publication so a failed commit can be rolled back.
        static void InitializeInTown(GameStatus status)
        {
            string staging = Slot + ".pending", backup = Slot + ".original", pending = marker + ".pending";
            bool swapped = false, staged = false, cert = false, applied = false;
            SaveData original = null;
            try
            {
                var bytes = Encode(candidate);
                using (var file = new FileStream(staging, FileMode.CreateNew, FileAccess.Write))
                {
                    staged = true;
                    file.Write(bytes);
                    file.Flush(true);
                }
                var readback = Snapshot(staging);
                var copy = Decode(readback);
                if (!readback.SequenceEqual(bytes) || !Encode(copy).SequenceEqual(bytes)) throw new InvalidDataException("Native copy failed readback");
                var slot = Snapshot(Slot);
                if (Hash(slot) != templateHash || File.Exists(RoomFile) || File.Exists(backup) || File.Exists(marker))
                    throw new InvalidDataException("Isolated slot changed during initialization");
                original = Decode(slot);
                VerifyIsolation(readback, original);
                using (var file = new FileStream(pending, FileMode.CreateNew, FileAccess.Write))
                {
                    cert = true;
                    file.Write(System.Text.Encoding.UTF8.GetBytes(Certificate(copy)));
                    file.Flush(true);
                }
                applied = true;
                ApplyWorld(status, copy);
                File.Replace(staging, Slot, backup);
                swapped = true;
                if (!Snapshot(Slot).SequenceEqual(bytes)) throw new InvalidDataException("Installed slot mismatch");
                File.Move(pending, marker);
                try { CommitSession(); }
                catch { File.Delete(marker); throw; }
                initialized = true;
                Say($"Seeded from P1's world data: story phase {copy.Phase}, difficulty {(Difficulty)copy.Difficulty}");
                Say("Initialization verified: native slot 1 readback and marker committed");
                candidate = null;
            }
            catch (Exception e)
            {
                BlockWorld(e.Message);
                if (swapped && !initialized) File.Replace(backup, Slot, null);
                if (applied && !initialized) ApplyWorld(status, original);
            }
            finally
            {
                if (staged && File.Exists(staging)) File.Delete(staging);
                if (cert && File.Exists(pending)) File.Delete(pending);
                if (initialized && swapped) File.Delete(backup);
            }
        }
    }
}
