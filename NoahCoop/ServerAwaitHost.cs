using System;
using System.IO;
using System.Linq;
using Game;
using Game.Core;
using UnityEngine;

namespace NoahCoop
{
    // Step 07 (S18-19): wait for P1's valid save.
    //
    // The game decides that the introduction is over by its own phase table: a new file plays the introduction in
    // the table's first phase (10010, row ph0001), whose advance flag is the town arrival scene sev0030. When that
    // scene ends, the game moves to the next phase (10020) and writes the slot's first save; before that it writes
    // no slot save at all (2026-12-17, v0.5.0-b-intro-probe: the opening, the tutorial dungeon and the town scene
    // left only SystemSave.sav). So P1 has finished the introduction when P1's own save is past the first phase
    // and has that flag on. The server reads only P1's save for this. Its own world's tutorial display flags
    // (ServerMode.MarkTutorialsSeen) never count: they decide only which tutorial windows the server shows.
    //
    // While P1's slot has no save, the server runs on a disposable template copy (SlotSessions.WaitingProfile),
    // stays unready and watches P1's slot. Once a stable save past the introduction and P1's playthrough ID are
    // there, it selects the slot session as any fresh start would, moves its save path to the session's profile
    // and initializes the world from that save, without restarting.
    internal static partial class ServerMode
    {
        static string[] awaitArgs;
        static bool AwaitingHost => awaitArgs != null;
        static string awaitReason = "Waiting for P1 to finish the introduction", awaitHash, awaitNote;
        static float awaitNext, awaitSince;

        // The game's own rule, applied to a save. Returns null when the introduction is finished, else the reason.
        internal static string IntroductionUnfinished(SaveData save)
        {
            var rows = GameDataManager.GetCurrent()?.PhaseData?.Rows;
            if (rows == null || rows.Length == 0) return "the game's phase table is not loaded";
            var first = rows.First(r => r != null);
            int index = Array.FindIndex(rows.ToArray(), r => r != null && r.Phase == save.Phase);
            bool seen = false;
            var bits = save.GlobalBitFlag.Cast<Il2CppSystem.Array>();
            for (int i = 0; i < bits.Length; i++)
            {
                var f = bits.GetValue(i).Unbox<BitFlagData.Flag>();
                if (f.Id == first.Flg) { seen = f.Enable; break; }
            }
            if (index < 0) return $"story phase {save.Phase} is not in the game's phase table";
            if (save.Phase == first.Phase || !seen)
                return $"story phase {save.Phase} (introduction phase {first.Phase}), introduction end {first.Flg} {(seen ? "seen" : "not seen")}";
            return null;
        }

        static void Note(string text)
        {
            if (text == awaitNote) return;
            awaitNote = text;
            Say(text);
        }

        // Called before anything reads the world. True once the server no longer waits for P1.
        static bool AwaitHost()
        {
            if (!AwaitingHost) return true;
            if (blocked) return false;
            float now = Time.realtimeSinceStartup;
            if (now < awaitNext) return false;
            awaitNext = now + 2;
            if (GameDataManager.GetCurrent()?.PhaseData?.Rows is not { Length: > 0 }) return false;
            try
            {
                // Second review: P1's save file must be the one the game itself uses for the requested slot, so the
                // ID looked up for that slot belongs to this file. The game names its slot files (GetSlotName).
                int requested = int.Parse(Arg(awaitArgs, "-noah-slot"));
                var saves = SaveDataManager.GetCurrent();
                if (saves == null) return false;
                var native = new SaveDescriptor(saves.GetSlotName(requested - 1), requested - 1, false);
                var nativeName = Path.GetFileName(SaveSystemWindows.GetSaveDataPath(ref native));
                if (!string.Equals(Path.GetFileName(seedFile), nativeName, StringComparison.OrdinalIgnoreCase))
                    throw new InvalidDataException($"P1's save {Path.GetFileName(seedFile)} is not the game's file for slot {requested} ({nativeName}). Check the slot and save given to the server");
                if (!File.Exists(seedFile))
                {
                    awaitHash = null;   // a save that disappears starts its stability period again
                    awaitReason = "Waiting for P1 to finish the introduction: P1's slot has no save yet";
                    Note(awaitReason);
                    return false;
                }
                byte[] bytes;
                try { bytes = Snapshot(seedFile); }
                catch (Exception e) when (e is IOException or UnauthorizedAccessException)
                {
                    // Being written, locked or briefly unreadable: start the stability period again and say so.
                    awaitHash = null;
                    awaitReason = "Waiting for P1's save: it cannot be opened right now (" + e.Message.TrimEnd('.') + ")";
                    Note(awaitReason);
                    return false;
                }
                var hash = Hash(bytes);
                // Read only a save that has stayed the same for a few seconds.
                if (hash != awaitHash) { awaitHash = hash; awaitSince = now; return false; }
                if (now - awaitSince < 3) return false;
                // A save that stays unchanged and still cannot be decoded is damaged, not being written (S05: stop, explain, Retry).
                SaveData save;
                try { save = Decode(bytes); }
                catch (InvalidDataException) { throw; }
                catch (Exception) { throw new InvalidDataException("P1's save cannot be read: it is damaged or incomplete"); }
                var unfinished = IntroductionUnfinished(save);
                if (unfinished != null)
                {
                    awaitReason = "Waiting for P1 to finish the introduction: " + unfinished;
                    Note($"P1's save is not past the introduction ({unfinished}). Waiting.");
                    return false;
                }
                var dir = Path.GetDirectoryName(seedFile);
                int slot = int.Parse(Arg(awaitArgs, "-noah-slot"));
                if (Playthroughs.GetFrom(Arg(awaitArgs, "-noah-playthrough-store"), dir, slot) == null)
                {
                    awaitReason = "Waiting for P1's game to record a playthrough ID for the new save";
                    Note(awaitReason);
                    return false;
                }
                Say($"P1 finished the introduction: their save is at story phase {save.Phase} with the introduction end seen");
                requiredSeedHash = hash;
                try { MoveToSession(); }
                catch (SeedChangedException)
                {
                    requiredSeedHash = null; awaitHash = null;
                    Note("P1's save changed after it was checked: checking it again before selecting the session");
                    return false;
                }
                return !blocked;
            }
            catch (Exception e)
            {
                awaitHash = null; awaitNote = null;   // after Retry, the save is checked and reported again from the start
                BlockWorld("While waiting for P1's save: " + e.Message.Split('\n')[0].Trim());
                return false;
            }
        }

        // Select the slot session from P1's new save and move the save path from the waiting copy to it.
        static void MoveToSession()
        {
            var waiting = profile;
            // The game read the waiting copy at startup; its bytes must still be the template's.
            if (Hash(Snapshot(Slot)) != templateHash || Hash(Snapshot(SystemSlot)) != systemHash)
                throw new InvalidDataException("The waiting profile changed while the server waited");
            var args = awaitArgs;
            string next = ResolveSession(args);
            awaitArgs = null;
            next = Path.TrimEndingDirectorySeparator(Path.GetFullPath(next));
            CheckProfileFolder(next);
            profile = next;
            marker = Path.Combine(profile, "NoahServer.txt");
            awaitingRoom = expectExisting && RecordedRunRoom();
            SaveSystemWindows.PersistentDataPath = profile;
            var probe = new SaveDescriptor("NoahServerProbe.sav", 0, false);
            string path = Path.GetFullPath(SaveSystemWindows.GetSaveDataPath(ref probe));
            profileVerified = path.StartsWith(profile + Path.DirectorySeparatorChar, StringComparison.OrdinalIgnoreCase);
            Say($"Save path moved to the slot session, verified={profileVerified}: {path}");
            if (!profileVerified) throw new InvalidDataException("Saves would leave the session profile");
            WriteLockRecord();
            DiscardStaleStart();
            if (profile != null) DiscardStaleStop();
            // The Steam ID file follows the profile: the slot session gets the current ID, or loses one left there
            // by a killed process if the server is not logged on (ServerSteam retries until the file is right).
            try { File.Delete(Path.Combine(waiting, "NoahServer-steam.txt")); } catch { }
            ServerSteam.WriteId();
            try
            {
                File.WriteAllText(Path.Combine(waiting, "NoahServer-status.txt"),
                    $"state=moved{Environment.NewLine}step=Moved to {profile}{Environment.NewLine}since={DateTime.UtcNow:O}{Environment.NewLine}");
            }
            catch (Exception e) { Say("Could not mark the waiting profile as moved: " + e.Message); }
            Say($"Continuing in {profile} without restarting");
        }
    }
}
