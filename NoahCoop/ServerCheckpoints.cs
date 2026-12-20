using System;
using System.IO;
using System.Linq;
using System.Text;
using Game;
using GR;
using UnityEngine;

namespace NoahCoop
{
    // Step 09 (S06, S07, S20, S36, S44): protected checkpoints.
    //
    // Native evidence (2026-12-18, Probe-NativeSave): the game writes SaveData00.sav in place, with no temporary file
    // or backup; the slot reads 0 bytes for about 2 ms before the new data lands, so a stop inside that window leaves
    // an empty or partial slot. With the slot held open against writing, SaveGame still returned true, nothing was
    // written, and the server advanced its room record anyway. So a room checkpoint counts only once the server has
    // checked the write itself:
    //  - the native request finished and did not report failure, and the slot on disk changed, reads back whole,
    //    decodes as a save and was saved in the current stage;
    //  - only then is the pair (save bytes, room record) copied into the older of two rotating checkpoints (A, B),
    //    each written to a temporary file, read back and replaced whole; the first checkpoint of a stage is also kept
    //    as the stage backup (only the first: S20's backup is the stage start); and only then does the room record
    //    advance. Each manifest carries a checksum over its own lines, and its room record must parse and name the
    //    stage its save was made in.
    // A failed save is retried in place every 2 seconds, three times. After that the server pauses at the last valid
    // checkpoint until P1 retries (NoahServer.retry) or ends hosting there (NoahServer.end).
    //
    // At startup the live slot and room record must match the newest valid rotating checkpoint. If they do not (a
    // stop inside a write, a damaged slot, a record that moved without its save), that checkpoint is restored and the
    // replaced files are kept. If neither rotating checkpoint is valid, restoring the stage backup is a major
    // rollback: it waits for P1's approval for this request (S44); a restart or timeout never approves it. If nothing
    // is valid, everything is kept and the server waits for Retry or Cancel (S20).
    internal static partial class ServerMode
    {
        static string CheckpointDir => Path.Combine(profile, "NoahServer-checkpoints");
        static string EndFile => Path.Combine(profile, "NoahServer.end");
        static string RollbackFile => Path.Combine(profile, "NoahServer.rollback");
        static string RollbackRequest => Path.Combine(profile, "NoahServer-rollback.txt");

        sealed class Generation
        {
            public string Name, Kind, SaveHash, Room, Written;   // Written: when the checkpoint was made (its manifest)
            public long Number;
            public byte[] Bytes;
            public string Describe() => $"{Name} generation {Number}, room {RoomName(Room)}";
        }

        // In-flight room save.
        static bool saveInFlight, savePaused;
        static int saveAttempts;
        static float saveStarted, saveRetryAt;
        static IntKey128 pendingRoom, pendingStage;
        static string pendingLine, pendingName, beforeHash;
        static IntPtr pendingRequest;
        // Startup recovery hold: a reason while the server waits for P1 (approval, retry or cancel).
        static string holdReason, rollbackToken, lastCheckpointAt;
        static Generation stageBackupWaiting;
        // Set by a restore: the load menu reads the slot's header again before loading it.
        static bool slotRestored;

        static string RoomName(string line)
        {
            var p = line?.Split(' ');
            return p == null || p.Length < 13 ? "?" : $"stage {p[3]} {p[4]} map {p[11]} {p[12]} seed {p[2]}";
        }
        // Dungeon, seed and stage: a new stage (or a new run) starts a new stage backup.
        static string StagePart(string line) => string.Join(' ', (line ?? "").Split(' ').Take(5));

        // First line of a message, without the exception type the game's runtime puts in front of it.
        static string Plain(Exception e) =>
            System.Text.RegularExpressions.Regex.Replace(e.Message.Split('\n')[0].Trim(), @"^([\w.]+(Exception|Error):\s*)+", "").TrimEnd('.');

        static void WriteDurable(string path, byte[] bytes)
        {
            using var file = new FileStream(path, FileMode.Create, FileAccess.Write, FileShare.None);
            file.Write(bytes);
            file.Flush(true);
        }

        static Generation ReadGeneration(string name, out string problem)
        {
            problem = null;
            string sav = Path.Combine(CheckpointDir, name + ".sav"), txt = Path.Combine(CheckpointDir, name + ".txt");
            try
            {
                if (!File.Exists(txt) && !File.Exists(sav)) { problem = "absent"; return null; }
                var text = File.ReadAllText(txt);
                var version = text.Split('\n')[0];
                if (version == "NoahCheckpoint 2")
                {
                    // The checksum covers every line before it: the room record, generation and kind as well as the save hash.
                    int at = text.LastIndexOf("\ncheck=", StringComparison.Ordinal);
                    if (at < 0) throw new InvalidDataException("its manifest has no checksum");
                    if (Hash(Encoding.UTF8.GetBytes(text[..(at + 1)])) != text[(at + 7)..].Trim()) throw new InvalidDataException("its manifest does not match its checksum");
                }
                else if (version != "NoahCheckpoint 1") throw new InvalidDataException("unknown manifest");
                var fields = text.Split('\n').Where(l => l.Contains('=')).ToDictionary(l => l[..l.IndexOf('=')], l => l[(l.IndexOf('=') + 1)..]);
                var g = new Generation { Name = name, Kind = fields["kind"], SaveHash = fields["save"], Room = fields["room"], Number = long.Parse(fields["generation"]),
                                            Written = fields.TryGetValue("written", out var w) ? w.Trim() : null };
                g.Bytes = Snapshot(sav);
                if (Hash(g.Bytes) != g.SaveHash) throw new InvalidDataException("its save does not match its manifest");
                CheckRoom(g.Room, Decode(g.Bytes));
                return g;
            }
            catch (Exception e) { problem = Plain(e); return null; }
        }

        // The room record is checked on its own, not only through the manifest: 13 fields of the right kinds (dungeon,
        // seed, stage, room, position, facing, map), and the stage it names must be the stage its save was made in.
        static void CheckRoom(string room, SaveData save)
        {
            var p = room.Split(' ');
            if (p.Length != 13) throw new InvalidDataException("its room record is incomplete");
            var inv = System.Globalization.CultureInfo.InvariantCulture;
            var whole = System.Globalization.NumberStyles.None;
            var signed = System.Globalization.NumberStyles.AllowLeadingSign;
            bool ok = new[] { 0, 1, 3, 4, 5, 6, 11, 12 }.All(i => ulong.TryParse(p[i], whole, inv, out _))
                && int.TryParse(p[2], signed, inv, out _) && int.TryParse(p[10], signed, inv, out _)
                && new[] { 7, 8, 9 }.All(i => float.TryParse(p[i], System.Globalization.NumberStyles.Float, inv, out var f) && float.IsFinite(f));
            if (!ok) throw new InvalidDataException("its room record is malformed");
            if (Key(save.Header.StageId) != $"{p[3]} {p[4]}") throw new InvalidDataException("its room record names another stage than its save");
        }

        static long ManifestNumber(string name)
        {
            try
            {
                var line = File.ReadLines(Path.Combine(CheckpointDir, name + ".txt")).FirstOrDefault(l => l.StartsWith("generation=", StringComparison.Ordinal));
                return line != null && long.TryParse(line[11..], out var n) ? n : 0;
            }
            catch { return 0; }
        }

        [System.Runtime.CompilerServices.MethodImpl(System.Runtime.CompilerServices.MethodImplOptions.NoInlining)]
        static void WriteGeneration(string name, long number, string kind, byte[] bytes, string hash, string room)
        {
            string sav = Path.Combine(CheckpointDir, name + ".sav"), txt = Path.Combine(CheckpointDir, name + ".txt");
            WriteDurable(sav + ".tmp", bytes);
            if (Hash(Snapshot(sav + ".tmp")) != hash) throw new InvalidDataException($"checkpoint {name} failed readback");
            string at = DateTime.UtcNow.ToString("O");
            if (name != "stage") lastCheckpointAt = at;   // the room checkpoint's own time, for the session summary
            var body = $"NoahCheckpoint 2\ngeneration={number}\nkind={kind}\nsave={hash}\nbytes={bytes.Length}\nroom={room}\nwritten={at}\n";
            WriteDurable(txt + ".tmp", Encoding.UTF8.GetBytes(body + "check=" + Hash(Encoding.UTF8.GetBytes(body)) + "\n"));
            // Save first, manifest second: a stop between the two leaves this copy invalid and the other one intact.
            File.Move(sav + ".tmp", sav, true);
            PublishManifest(txt);
        }

        // Separate so the failure-audit driver can stop the process between the two moves (Test-Checkpoints).
        [System.Runtime.CompilerServices.MethodImpl(System.Runtime.CompilerServices.MethodImplOptions.NoInlining)]
        static void PublishManifest(string txt) => File.Move(txt + ".tmp", txt, true);

        static void WriteRoomRecord(string line)
        {
            WriteDurable(RoomFile + ".tmp", Encoding.UTF8.GetBytes(line));
            File.Move(RoomFile + ".tmp", RoomFile, true);   // replaced whole, so a crash never leaves half a record
        }

        // ---- Room saves ----

        static void RoomSave(GameManager gm, StageManager stage, IntKey128 key, Vector3 at, int way, float now)
        {
            if (savePaused) return;
            var saves = SaveDataManager.GetCurrent();
            if (saves == null) return;
            if (saveInFlight) { PollSave(saves, now); return; }
            if (now < saveRetryAt || saves.IsSaving()) return;
            // On reload the native save parameters can still point at town. Refresh
            // them as the native suspend action does before re-saving a cleared room.
            if (expectExisting && runsStarted == 0 && !haveSavedRoom && File.Exists(RoomFile) && stage.IsClearContent())
                gm.UpdateSaveParam(SaveType.Any, false);
            var inv = System.Globalization.CultureInfo.InvariantCulture;
            pendingRoom = key;
            pendingStage = stage.GetStageId();
            pendingName = $"{stage.GetStageId()}/{stage.GetCurrentMapId()}";
            pendingLine = $"{Key(stage.GetDungeonId())} {stage.GetDungeonSeed()} {Key(stage.GetStageId())} {Key(key)} " +
                          string.Format(inv, "{0} {1} {2} {3}", at.x, at.y, at.z, way) + $" {Key(stage.GetCurrentMapId())}";
            try { beforeHash = File.Exists(Slot) ? Hash(File.ReadAllBytes(Slot)) : null; } catch { beforeHash = null; }
            saveAttempts++;
            bool accepted = saves.SaveGame(slotIndex);
            if (!accepted) { SaveFailed("the game refused the save request", now); return; }
            pendingRequest = saves.mSaveRequest?.Pointer ?? IntPtr.Zero;
            saveInFlight = true;
            saveStarted = now;
        }

        static void PollSave(SaveDataManager saves, float now)
        {
            var req = saves.mSaveRequest;
            bool same = req != null && pendingRequest != IntPtr.Zero && req.Pointer == pendingRequest;
            bool? result = null;
            if (same)
            {
                if (!req.IsInvalid() && !req.IsDone())
                {
                    if (now - saveStarted > 15) { saveInFlight = false; SaveFailed("the native write did not finish in 15 seconds", now); }
                    return;
                }
                if (!req.IsInvalid()) result = req.GetResult();
            }
            else if (saves.IsSaving()) return;
            saveInFlight = false;
            if (result == false) { SaveFailed("the game reported that the write failed", now); return; }
            byte[] bytes;
            try { bytes = Snapshot(Slot); }
            catch (Exception e) { SaveFailed("the slot cannot be read back (" + Plain(e) + ")", now); return; }
            string hash = Hash(bytes);
            if (hash == beforeHash) { SaveFailed("the slot on disk did not change", now); return; }
            SaveData data;
            try { data = Decode(bytes); }
            catch (Exception e) { SaveFailed("the slot on disk is not a complete save (" + Plain(e) + ")", now); return; }
            if (data.Header.StageId != pendingStage) { SaveFailed($"the slot on disk was saved in another stage ({data.Header.StageId})", now); return; }
            string kept;
            try { kept = Commit(bytes, hash, pendingLine); }
            catch (Exception e) { SaveFailed("the checkpoint copy failed (" + Plain(e) + ")", now); return; }
            savedRoom = pendingRoom; savedStage = pendingStage; haveSavedRoom = true;
            lastCommittedLine = pendingLine;
            WriteSession(IsTownLine(pendingLine) ? "town" : "run", pendingLine, data, kept, lastCheckpointAt);
            int attempts = saveAttempts;
            saveAttempts = 0; saveRetryAt = 0;
            Say($"Room checkpoint: {pendingName} saved to slot {slotIndex + 1}: True; verified {bytes.Length} bytes, {kept}" +
                (attempts > 1 ? $", after {attempts} attempts" : "") + $"; {ServerNoah.Summary}");
            var stage = ProbeBehaviour.Manager?.GetStageMng();
            if (stage != null) Say($"Next routes: {NextRoutes(stage)}");
        }

        // The verified pair goes into the older rotating checkpoint, then (first room of a stage) the stage backup, then
        // the room record. Returns what was kept.
        static string Commit(byte[] bytes, string hash, string line)
        {
            Directory.CreateDirectory(CheckpointDir);
            var a = ReadGeneration("A", out _);
            var b = ReadGeneration("B", out _);
            var newest = new[] { a, b }.Where(g => g != null).OrderByDescending(g => g.Number).FirstOrDefault();
            string target = newest?.Name == "A" ? "B" : "A";
            // Numbers keep rising past any copy, valid or damaged, so the newest generation is always the highest.
            long number = new[] { "A", "B", "stage" }.Max(ManifestNumber) + 1;
            WriteGeneration(target, number, "room", bytes, hash, line);
            string kept = $"checkpoint {target} generation {number}";
            // The stage backup is checked against itself, not the rotating copies: if writing it failed after the
            // rotating copy succeeded, the retry (the same room) still sees no backup for this stage and writes it.
            // S20 keeps a stage-start backup: it is written only in the stage's first room. A backup lost or damaged
            // later in the stage is not replaced by a later room; the damaged files stay, and the next stage starts a
            // new backup (the unusable files are kept aside first).
            var backup = ReadGeneration("stage", out var backupProblem);
            if (backup == null || StagePart(backup.Room) != StagePart(line))
            {
                if (StageStart(line, a, b))
                {
                    if (backup == null && backupProblem != "absent") KeepUnusableStage();
                    WriteGeneration("stage", number, "stage", bytes, hash, line);
                    kept += ", stage backup";
                }
                else
                    kept += ", no stage backup for this stage (" + (backup != null ? "the kept one is from an earlier stage" :
                        backupProblem == "absent" ? "it is missing" : "it is unusable: " + backupProblem) +
                        "); a stage-start backup cannot be made in the middle of a stage, so the next stage starts one and the kept files stay as they are";
            }
            WriteRoomRecord(line);
            return kept;
        }

        // Dungeon, seed, stage and room.
        static string RoomPart(string line) => string.Join(' ', (line ?? "").Split(' ').Take(7));

        // The stage's first room: no rotating checkpoint and not the room record already holds another room of this stage.
        static bool StageStart(string line, Generation a, Generation b)
        {
            string record = null;
            try { if (File.Exists(RoomFile)) record = File.ReadAllText(RoomFile).Trim(); } catch { }
            return !new[] { a?.Room, b?.Room, record }.Any(r => r != null && StagePart(r) == StagePart(line) && RoomPart(r) != RoomPart(line));
        }

        static void KeepUnusableStage()
        {
            var keep = Path.Combine(CheckpointDir, "unusable-stage-" + DateTime.UtcNow.ToString("yyyyMMdd-HHmmss-fff"));
            Directory.CreateDirectory(keep);
            foreach (var f in new[] { "stage.sav", "stage.txt" })
                if (File.Exists(Path.Combine(CheckpointDir, f))) File.Copy(Path.Combine(CheckpointDir, f), Path.Combine(keep, f));
            Say($"The unusable stage backup is kept in {keep} before the new stage's backup replaces it");
        }

        static void SaveFailed(string reason, float now)
        {
            saveInFlight = false;
            var newest = new[] { ReadGeneration("A", out _), ReadGeneration("B", out _) }.Where(g => g != null).OrderByDescending(g => g.Number).FirstOrDefault();
            string last = newest == null ? "none yet" : newest.Describe();
            if (saveAttempts < 4)
            {
                saveRetryAt = now + 2;
                Say($"Room checkpoint failed in {pendingName} (attempt {saveAttempts} of 4): {reason}. Retrying in 2 seconds; the room record and the last valid checkpoint ({last}) are kept");
                return;
            }
            savePaused = true;
            Say($"Room checkpoint failed in {pendingName} 4 times: {reason}. Paused at the last valid checkpoint ({last}). " +
                "P1 can retry (NoahServer.retry) or end hosting at that checkpoint (NoahServer.end)");
        }

        // ---- P1's choices and the startup hold ----

        static bool TakeFile(string path)
        {
            try
            {
                if (!File.Exists(path)) return false;
                File.Delete(path);
                return true;
            }
            catch (Exception e) when (e is IOException or UnauthorizedAccessException) { return false; }
        }

        // Called every frame after the start-command screen. True while the startup hold stops everything else.
        static bool CheckpointChoices()
        {
            if (profile == null || !profileVerified || AwaitingHost) return false;
            if (File.Exists(EndFile) && TakeFile(EndFile))
            {
                // Step 13 review: End also ends a blocked world initialization and play held by a menu the server does
                // not know (S17). Neither has committed anything since the last valid checkpoint, which the next start
                // resumes from.
                if (savePaused || holdReason != null || blocked || pausedMenu != null)
                {
                    Say(savePaused ? "P1 ended hosting at the last valid checkpoint after the failed saves. The server quits without saving"
                        : holdReason != null ? "P1 cancelled checkpoint recovery. Everything is kept as it was; the server quits"
                        : blocked ? "P1 ended hosting while world initialization was blocked. Nothing was changed; the server quits"
                        : $"P1 ended hosting while an unknown menu held play ({pausedMenu}). The server quits without saving; the next start resumes from the last valid checkpoint");
                    SetStatus("stopped", "Ended by P1 at the last valid checkpoint");
                    MarkExit("stopped", "P1 ended hosting while recovery waited");
                    Application.Quit();
                    return true;
                }
                Say("End command ignored: nothing is waiting for P1's choice");
            }
            if (savePaused && blocked == false && File.Exists(RetryFile) && TakeFile(RetryFile))
            {
                savePaused = false;
                saveAttempts = 0;
                saveRetryAt = 0;
                Say("P1 asked to retry the room checkpoint");
            }
            if (holdReason == null) return false;
            if (File.Exists(RetryFile) && TakeFile(RetryFile))
            {
                Say("P1 asked to retry checkpoint recovery");
                // The hold stays until recovery succeeds: a failure leaves it in place with the new reason.
                var held = holdReason;
                stageBackupWaiting = null;
                holdReason = null;
                try { RecoverCheckpoints(); }
                catch (Exception e) { holdReason = "Checkpoint recovery failed: " + Plain(e); Say(holdReason + ". Everything is kept; still waiting for P1"); }
                if (holdReason == null) { awaitingRoom = expectExisting && RecordedRunRoom(); Say("Checkpoint recovery succeeded after P1's retry"); }
                return holdReason != null;
            }
            if (stageBackupWaiting != null && File.Exists(RollbackFile))
            {
                string answer;
                try { answer = File.ReadAllText(RollbackFile).Trim(); } catch { return true; }
                if (!TakeFile(RollbackFile)) return true;
                if (answer != rollbackToken)
                {
                    Say("Ignored a rollback approval that does not name this request");
                    return true;
                }
                var backup = stageBackupWaiting;
                stageBackupWaiting = null;
                holdReason = null;
                try
                {
                    Restore(backup, "P1 approved restoring the stage backup (major rollback, S44)");
                    try { File.Delete(RollbackRequest); } catch { }
                    awaitingRoom = expectExisting && RecordedRunRoom();
                }
                catch (Exception e) { holdReason = "Restoring the stage backup failed: " + Plain(e); Say(holdReason); }
            }
            return holdReason != null;
        }

        // ---- Startup ----

        // Before the game reads the slot: the live slot and room record must match the newest valid checkpoint.
        static void RecoverCheckpoints()
        {
            foreach (var stale in new[] { EndFile, RollbackFile })
                if (File.Exists(stale) && TakeFile(stale)) Say($"Discarded {Path.GetFileName(stale)} left in the profile from before");
            if (!Directory.Exists(CheckpointDir))
            {
                if (File.Exists(RoomFile)) Say("No protected checkpoints in this profile yet (written by an earlier build); the room record is used as it is");
                return;
            }
            var a = ReadGeneration("A", out var pa);
            var b = ReadGeneration("B", out var pb);
            var stage = ReadGeneration("stage", out var ps);
            Say($"Checkpoints: A {(a != null ? $"generation {a.Number}" : pa)}; B {(b != null ? $"generation {b.Number}" : pb)}; " +
                $"stage backup {(stage != null ? $"generation {stage.Number}" : ps)}");
            var newest = new[] { a, b }.Where(g => g != null).OrderByDescending(g => g.Number).FirstOrDefault();
            string live = LiveProblem(newest);
            if (newest != null)
            {
                if (live == null) { Say($"Checkpoint verified at startup: the slot and room record match {newest.Describe()}"); SessionFrom(newest, null); return; }
                if (live == "") return;
                Restore(newest, "the " + live);
                return;
            }
            if (stage != null)
            {
                stageBackupWaiting = stage;
                rollbackToken = Guid.NewGuid().ToString("N");
                File.WriteAllText(RollbackRequest, $"{rollbackToken}{Environment.NewLine}Restore the stage backup: {stage.Describe()}{Environment.NewLine}" +
                    $"Reason: both room checkpoints are unusable (A: {pa}; B: {pb}){Environment.NewLine}");
                holdReason = "Waiting for P1's approval to restore the stage backup (major rollback)";
                Say($"Both room checkpoints are unusable (A: {pa}; B: {pb}). Restoring the stage backup ({stage.Describe()}) is a major rollback and " +
                    "needs P1's approval: write the token from NoahServer-rollback.txt into NoahServer.rollback. Nothing is changed or discarded until then. " +
                    "P1 can also retry (NoahServer.retry) or cancel (NoahServer.end)");
                return;
            }
            holdReason = "No valid checkpoint or stage backup: waiting for P1 to retry or cancel";
            Say($"No valid room checkpoint or stage backup (A: {pa}; B: {pb}; stage: {ps}); the {(string.IsNullOrEmpty(live) ? "slot reads as a save but nothing pairs it with its room record" : live)}. " +
                "Everything is kept. P1 can retry (NoahServer.retry), cancel (NoahServer.end) or start a confirmed fresh session");
        }

        // Null when the live slot and room record are the given checkpoint's pair; empty when the slot is a valid save the
        // checkpoint cannot explain (left to the existing guards). Otherwise why the checkpoint must be restored:
        //  - the slot cannot be read or is not a complete save (an interrupted in-place write);
        //  - the slot is a later save of the checkpoint's own stage (the game saved the next room or the stage again, and
        //    the server stopped before it verified and recorded that save);
        //  - the slot is the checkpoint's save but the room record moved without it.
        // A valid save from another stage or town, or an older one, is not repaired here: it can be the game's own save
        // after a run ended (step 10) or a substituted file, and the step 06 guards block it instead of reviving a run.
        static string LiveProblem(Generation newest)
        {
            byte[] slot;
            try { slot = Snapshot(Slot); }
            catch (Exception e) { return "slot cannot be read (" + Plain(e) + ")"; }
            SaveData live;
            try { live = Decode(slot); }
            catch (Exception e) { return "slot is not a complete save (" + Plain(e) + ")"; }
            if (newest == null) return null;
            string room = File.Exists(RoomFile) ? File.ReadAllText(RoomFile).Trim() : null;
            if (Hash(slot) == newest.SaveHash)
                return room == newest.Room ? null : room == null ? "room record is missing" : "room record moved without its save";
            var kept = Decode(newest.Bytes);
            // Step 10: the run ended (the game saved its results) after the last checkpoint. That is the game's own end of
            // the run, not a lost room save: kept, so the game shows the results and returns to town, which is recorded.
            if (live.Header.StageId == kept.Header.StageId && live.Header.SaveTime > kept.Header.SaveTime &&
                live.SaveType is (int)SaveType.ResultDead or (int)SaveType.ResultClear)
            {
                Say($"The slot holds the end of the run after {newest.Describe()} (results saved, {(SaveType)live.SaveType}). It is kept: the game shows the results and returns to town");
                return "";
            }
            if (live.Header.StageId == kept.Header.StageId && live.Header.SaveTime > kept.Header.SaveTime)
                return "slot is a later save of the same stage that was never verified or recorded";
            if (StartupRunEnd(newest, live, kept, room)) return "";
            Say($"The slot is a valid save that {newest.Describe()} does not explain (" +
                (live.Header.StageId != kept.Header.StageId ? $"saved in {live.Header.StageId}, not {kept.Header.StageId}" : "saved before it") +
                "). It is not replaced; the existing checks decide");
            return "";
        }

        static void Restore(Generation g, string reason)
        {
            var keep = Path.Combine(CheckpointDir, "replaced-" + DateTime.UtcNow.ToString("yyyyMMdd-HHmmss-fff"));
            Directory.CreateDirectory(keep);
            if (File.Exists(Slot)) File.Copy(Slot, Path.Combine(keep, Path.GetFileName(Slot)));
            if (File.Exists(RoomFile)) File.Copy(RoomFile, Path.Combine(keep, Path.GetFileName(RoomFile)));
            WriteDurable(Slot + ".restore", g.Bytes);
            if (Hash(Snapshot(Slot + ".restore")) != g.SaveHash) throw new InvalidDataException("restored slot failed readback");
            File.Move(Slot + ".restore", Slot, true);
            WriteRoomRecord(g.Room);
            slotRestored = true;
            Say($"Restored {g.Describe()}: {reason}. The replaced slot and room record are kept in {keep}");
            SessionFrom(g, "restored");
        }
    }
}
