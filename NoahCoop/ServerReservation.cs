using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Text;

namespace NoahCoop
{
    // v0.5.1-b step 08 (S16, S34): whose run it is, kept across a server restart.
    // NoahServer-slots.txt in the session's profile names the two Steam accounts of a run, by the run's dungeon and seed:
    //   NoahSlots 1
    //   <dungeon> <dungeon> <seed> <P1's account> <P2's account, or 0>
    //   check=<checksum of the lines above>
    // It is written when P1's start command is taken, before the run exists. After a stop the world comes back at its last
    // checkpoint, which need not be the newest run: a run that ended is still there until town is saved some seconds later. So
    // the end of a run leaves its line in place, a new run is added next to the run of the last checkpoint, and a run that
    // comes back takes its own line only.
    // Identity only: characters, items and progress come back in v0.5.3-b.
    internal static partial class ServerMode
    {
        static string SlotsFile => Path.Combine(profile, "NoahServer-slots.txt");
        // "dungeon dungeon seed" of a room record, or null for none and for town.
        static string RunOf(string room)
        {
            var p = (room ?? "").Split(' ');
            return p.Length < 3 || IsTownLine(room) ? null : string.Join(' ', p.Take(3));
        }
        // Throws while the file cannot be read: the callers try again rather than lose or mistake a run.
        static string CheckpointRun() => File.Exists(RoomFile) ? RunOf(File.ReadAllText(RoomFile).Trim()) : null;

        static List<string> ReadSlots()
        {
            if (!File.Exists(SlotsFile)) return new List<string>();
            string text = File.ReadAllText(SlotsFile);
            int at = text.LastIndexOf("check=", StringComparison.Ordinal);
            if (!text.StartsWith("NoahSlots 1\n", StringComparison.Ordinal) || at < 0 || Hash(Encoding.UTF8.GetBytes(text[..at])) != text[(at + 6)..].Trim())
                throw new InvalidDataException("it is damaged or from another version");
            var lines = text[..at].Split('\n', StringSplitOptions.RemoveEmptyEntries).Skip(1).ToList();
            if (lines.Any(l => l.Split(' ') is not { Length: 5 } p || p.Any(x => !ulong.TryParse(x, out _)))) throw new InvalidDataException("a line is not a run and two accounts");
            return lines;
        }

        // An unreadable record is never overwritten.
        static void KeepDamagedSlots(string why)
        {
            string keep = Path.Combine(profile, $"NoahServer-slots.damaged-{DateTime.UtcNow:yyyyMMdd-HHmmss}.txt");
            File.Move(SlotsFile, keep);
            Say($"Slots: the record of who plays cannot be used ({why}); kept as {Path.GetFileName(keep)}");
        }

        internal static string RecordSlots(string run, ulong host, ulong guest)
        {
            try
            {
                List<string> old;
                try { old = ReadSlots(); }
                catch (InvalidDataException e) { KeepDamagedSlots(e.Message); old = new List<string>(); }
                string saved = CheckpointRun();
                var lines = new List<string> { $"{run} {host} {guest}" };
                lines.AddRange(old.Where(l => saved != null && saved != run && RunOf(l) == saved).Take(1));
                string text = "NoahSlots 1\n" + string.Join("\n", lines) + "\n";
                WriteDurable(SlotsFile + ".tmp", Encoding.UTF8.GetBytes(text + "check=" + Hash(Encoding.UTF8.GetBytes(text)) + "\n"));
                File.Move(SlotsFile + ".tmp", SlotsFile, true);
                return null;
            }
            catch (Exception e) when (e is IOException or UnauthorizedAccessException) { return Plain(e); }
        }

        // The accounts of the run the server came back in. False when no line names it.
        internal static bool RecordedSlots(out ulong host, out ulong guest)
        {
            host = guest = 0;
            string run = CheckpointRun();
            if (run == null) { Say("Slots: the server is in a run without a room record; its players are not known"); return false; }
            List<string> lines;
            try { lines = ReadSlots(); }
            catch (InvalidDataException e) { KeepDamagedSlots(e.Message); lines = new List<string>(); }
            if (lines.FirstOrDefault(l => RunOf(l) == run) is not { } line) return false;
            var p = line.Split(' ');
            host = ulong.Parse(p[3]); guest = ulong.Parse(p[4]);
            return true;
        }
    }

    internal static partial class ServerSlots
    {
        static float heldUntil;
        static bool looked;           // whether this server has looked for the players of the run it came back in

        // S16: this account belongs to the run that is on. It needs no invitation again, and none that P1 takes back meanwhile
        // puts it out (S34); in town P1's friends list and invitations decide once more, so P1 can change guests between runs.
        internal static bool Reserved(ulong player) => run && player != 0 && slots.Any(s => s.Player == player);

        // The start command is taken. Whose run it is goes to disk first: without that record a crash would lose the players,
        // so no run begins until it is there (ServerStartCommand.Begin). Returns the problem, or null once the run has begun
        // for the slots. It belongs to P1, even while P1 is away, and to the guest who is in at this moment. A guest of the
        // run before who is still waiting to come in is not: P1 starts this one without that player.
        internal static string RunStarts(string id)
        {
            ulong host = slots[0].Player != 0 ? slots[0].Player : ServerAccess.Host(), guest = slots[1].Connected ? slots[1].Player : 0;
            string problem = ServerMode.RecordSlots(id, host, guest);
            if (problem != null) return problem;
            if (slots[1].Player != guest) ServerMode.Log("Slots: P2 was not back in when P1 started the run; the run begins without that player");
            slots[0].Player = host; slots[1].Player = guest;
            ServerMode.Log($"Slots: this run belongs to P1{(guest != 0 ? " and P2" : " alone")}; recorded");
            looked = run = true; runSeen = false; idleSince = 0; slots[1].Ready = false;
            ClearCharacters("a run starts");
            TellAll();
            return null;
        }
        // The server came back inside a run: its slots go to the accounts that began it, and to nobody else.
        static void Recall()
        {
            if (looked) return;
            try
            {
                bool known = ServerMode.RecordedSlots(out ulong host, out ulong guest);
                looked = true;
                if (!known) { ServerMode.Log("Slots: no record names the players of this run. Nobody comes in before the world is back in town"); return; }
                slots[0].Player = host; slots[1].Player = guest;
                ServerMode.Log($"Slots: the run this server came back in belongs to P1{(guest != 0 ? " and P2" : " alone")}; their slots are reserved");
            }
            catch (Exception e) when (e is IOException or UnauthorizedAccessException) { }   // locked for a moment: read again next frame
        }

        // Back in town a player of the run who is waiting to come in goes before anyone else, for as long as that takes:
        // 15 s once the server lets players in. One who is not here, or whom P1 no longer invites, has no claim to the slot.
        static bool Held(Slot s, float now)
        {
            if (!ServerMode.Ready) heldUntil = now + 15;
            return now < heldUntil && ServerAccess.Waiting(s.Player);
        }
    }
}