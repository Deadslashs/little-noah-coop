using System;
using System.IO;
using UnityEngine;

namespace NoahCoop
{
    // Step 13 review: P1's Stop Hosting before a world is hosted. The launcher no longer ends the process itself; it
    // asks this server, by process id, through NoahServer.stopstartup in the watchdog's folder (written while P1's
    // confirmed server is still starting or waiting for P1's save). The server decides from its own state:
    //  - another process's request (a server that was replaced meanwhile) is ignored and removed;
    //  - while starting or waiting (no world yet, nothing of the session decided) it stops with a deliberate exit, so the
    //    watchdog does not restart it;
    //  - once it is ready, holding for P1, paused or stopping, it refuses, says why in
    //    NoahServer-startstop-refused.txt (and the profile's refusal file), and goes on.
    internal static partial class ServerMode
    {
        static string StartupStopFile => watchDir == null ? null : Path.Combine(watchDir, "NoahServer.stopstartup");
        static string StartupStopRefusedFile => Path.Combine(watchDir, "NoahServer-startstop-refused.txt");

        // Called every frame right after the heartbeat. True when the server is quitting on P1's request.
        static bool StartupStopChoice()
        {
            var file = StartupStopFile;
            if (file == null || !File.Exists(file)) return false;
            string text;
            try { text = File.ReadAllText(file).Trim(); } catch (IOException) { return false; }
            if (!TakeFile(file)) return false;
            string pid = text.StartsWith("pid=", StringComparison.Ordinal) ? text.Substring(4).Trim() : text;
            if (pid != myPid.ToString(System.Globalization.CultureInfo.InvariantCulture))
            {
                Say($"Ignored a startup stop request for another server process ({pid}); this one is {myPid}");
                return false;
            }
            string state = statusLine == null ? "starting" : statusLine.Split('|')[0];
            string why = quitting || stopStep != StopStep.None ? "the server is already stopping"
                : Ready ? "the server is now hosting a world (ready)"
                : state != "starting" && state != "waiting" ? $"the server is now {StatusStep}"
                : null;
            if (why != null)
            {
                Say($"Startup stop refused: {why}. Nothing changed; use Stop Hosting again");
                try { File.WriteAllText(StartupStopRefusedFile, DateTime.UtcNow.ToString("O") + Environment.NewLine + why + Environment.NewLine); }
                catch (Exception e) { Say("Could not tell the launcher why: " + Plain(e)); }
                if (profile != null && profileVerified) TellRefused($"Stop refused: {why}. Nothing changed");
                return false;
            }
            Say($"P1 stopped the server before it hosted a world ({StatusStep}). Nothing of the session was decided; the server quits");
            SetStatus("stopped", "Stopped by P1 before hosting a world");
            MarkExit("stopped", "Stopped by P1 before hosting a world");
            quitting = true;
            Application.Quit();
            return true;
        }
    }
}
