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
                if (!File.Exists(seedFile))
                {
                    awaitReason = "Waiting for P1 to finish the introduction: P1's slot has no save yet";
                    Note(awaitReason);
                    return false;
                }
                byte[] bytes;
                try { bytes = Snapshot(seedFile); }
                catch (IOException) { return false; }   // the game is still writing it
                var hash = Hash(bytes);
                // Read only a save that has stayed the same for a few seconds.
                if (hash != awaitHash) { awaitHash = hash; awaitSince = now; return false; }
                if (now - awaitSince < 3) return false;
                SaveData save;
                try { save = Decode(bytes); }
                catch (InvalidDataException e) { Note("P1's save cannot be read yet: " + e.Message); return false; }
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
                MoveToSession();
                return !blocked;
            }
            catch (Exception e) { BlockWorld("Waiting for P1 failed: " + e.Message); return false; }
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
            awaitingRoom = expectExisting && File.Exists(RoomFile);
            SaveSystemWindows.PersistentDataPath = profile;
            var probe = new SaveDescriptor("NoahServerProbe.sav", 0, false);
            string path = Path.GetFullPath(SaveSystemWindows.GetSaveDataPath(ref probe));
            profileVerified = path.StartsWith(profile + Path.DirectorySeparatorChar, StringComparison.OrdinalIgnoreCase);
            Say($"Save path moved to the slot session, verified={profileVerified}: {path}");
            if (!profileVerified) throw new InvalidDataException("Saves would leave the session profile");
            WriteLockRecord();
            // The Steam ID file follows the profile (ServerSteam writes it at logon).
            if (ServerSteam.LoggedOn)
            {
                try { File.Delete(Path.Combine(waiting, "NoahServer-steam.txt")); } catch { }
                ServerSteam.WriteId();
            }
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
