using System;
using System.IO;
using System.Threading;

namespace NoahCoop
{
    // Finds where a game hangs. The main thread marks each part of the mod it enters; a background
    // thread notices when the game stops ticking for 5 seconds and writes, to its own file (the
    // BepInEx log may not get flushed from a hung game), which part was running: one of the mod's
    // or "game" (the game's own code between the mod's calls).
    internal static class Watchdog
    {
        static volatile string where = "start", last = "start";
        static long tick, reported;
        static string file;
        static Thread thread;

        internal static void At(string part) { last = where; where = part; }
        internal static void Beat() { Interlocked.Increment(ref tick); where = "game"; }

        internal static void Start(string bepinexDir)
        {
            if (thread != null) return;
            file = Path.Combine(bepinexDir, "NoahCoop-hang.log");
            try { File.WriteAllText(file, $"{DateTime.Now:HH:mm:ss} watchdog started{Environment.NewLine}"); } catch { }
            thread = new Thread(Run) { IsBackground = true, Name = "NoahCoop watchdog" };
            thread.Start();
        }

        static void Run()
        {
            long seen = -1; DateTime since = DateTime.Now;
            while (true)
            {
                Thread.Sleep(1000);
                long now = Interlocked.Read(ref tick);
                if (now != seen) { seen = now; since = DateTime.Now; continue; }
                double stuck = (DateTime.Now - since).TotalSeconds;
                if (stuck < 5 || reported == now) continue;
                reported = now;
                try
                {
                    File.AppendAllText(file, $"{DateTime.Now:HH:mm:ss} HANG: no frame for {stuck:0}s after frame {now}. " +
                        $"Main thread is in: {where} (entered after: {last}){Environment.NewLine}");
                }
                catch { }
            }
        }
    }
}
