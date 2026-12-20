using System;
using System.Diagnostics;
using System.IO;
using UnityEngine;

namespace NoahCoop
{
    // Step 11 (S21-23): what the external watchdog (the launcher's --watchdog mode) reads.
    // NoahServer-heartbeat.txt is written from the main thread once a second, so it stops when the game freezes;
    // it also carries the server's state and any stuck state the server found itself. NoahServer-exit.txt is written
    // only before a deliberate exit (Save & Quit, Give Up, P1's end), so the watchdog never restarts one (S22).
    internal static partial class ServerMode
    {
        // Under the watchdog both files go to its own folder (-noah-watch), which stays put while the profile moves
        // from the waiting copy to the slot session (step 07). Without it they sit in the profile.
        static string watchDir;
        static string HeartbeatFile => Path.Combine(watchDir ?? profile, "NoahServer-heartbeat.txt");
        static string ExitFile => Path.Combine(watchDir ?? profile, "NoahServer-exit.txt");
        static float heartbeatNext;
        static long heartbeatFrames;
        static int myPid;
        // Set when the server finds itself stuck where it cannot recover alone; the watchdog restarts it.
        static string stuck;
        // How long a story scene may go without any step before the server checks its own skip (-noah-scene-timeout).
        static float sceneTimeout = 120;

        static void ConfigureHeartbeat(string[] args)
        {
            using (var me = Process.GetCurrentProcess()) myPid = me.Id;
            var watch = Arg(args, "-noah-watch");
            if (!string.IsNullOrEmpty(watch))
            {
                watchDir = Path.TrimEndingDirectorySeparator(Path.GetFullPath(watch));
                Directory.CreateDirectory(watchDir);
            }
            if (float.TryParse(Arg(args, "-noah-scene-timeout"), System.Globalization.NumberStyles.Float,
                    System.Globalization.CultureInfo.InvariantCulture, out var s) && s >= 5) sceneTimeout = s;
            // An exit record belongs to the process that wrote it; a new start never inherits one.
            try { if (File.Exists(ExitFile)) File.Delete(ExitFile); } catch (Exception e) { Say("Could not clear the old exit record: " + e.Message); }
            Say($"Watchdog heartbeat: {HeartbeatFile}, story scenes may stand still {sceneTimeout:0}s");
        }

        static void Heartbeat()
        {
            heartbeatFrames++;
            if (!profileVerified) return;
            float now = Time.realtimeSinceStartup;
            if (now < heartbeatNext) return;
            heartbeatNext = now + 1;
            string state = "starting";
            if (statusLine != null) { int bar = statusLine.IndexOf('|'); state = bar < 0 ? statusLine : statusLine.Substring(0, bar); }
            string text = $"pid={myPid}{Environment.NewLine}frame={heartbeatFrames}{Environment.NewLine}at={DateTime.UtcNow:O}{Environment.NewLine}" +
                          $"state={state}{Environment.NewLine}stuck={stuck ?? "none"}{Environment.NewLine}profile={profile}{Environment.NewLine}";
            try
            {
                var temp = HeartbeatFile + "." + Guid.NewGuid().ToString("N") + ".tmp";
                File.WriteAllText(temp, text);
                File.Move(temp, HeartbeatFile, true);
            }
            catch (Exception e) { if (heartbeatFrames % 600 == 0) Say("Could not write the heartbeat: " + e.Message); }
        }

        static void Stuck(string why)
        {
            if (stuck != null) return;
            stuck = why;
            Say("Stuck: " + why + ". The watchdog restarts the server from its last checkpoint");
            heartbeatNext = 0;
        }


        // The game's own skip conditions: the scene data and the box can each forbid it, and a scene can
        // disable it for a while (SetTempDisableSkip).
        static bool SkipAllowed(Game.Gameplay.EventDialog d, out string flags)
        {
            bool button = d.SkipButton != null && d.SkipButton.activeInHierarchy;
            flags = $"skip flags: disabled {d.bDisableSkip}, enabled {d.mEnableSkip}, temporarily disabled {d.mTempDisableSkip}, button input {d.mEnableSkipButtonInput}, button shown {button}";
            return !d.bDisableSkip && d.mEnableSkip && !d.mTempDisableSkip;
        }

        static void NativeSkip(Game.Gameplay.EventDialog d)
        {
            // Native investigation (Probe-StorySkip, 19 December 2026): the skip button is a hold button that stays
            // closed until shown. Showing it (Play), as the game does when a player reaches for Skip, lets its own
            // timer fill and the box skips the scene by itself, with no page pressed. Setting the box's mSkip directly
            // (the old fallback) left the scene open for good, even once pages were pressed again.
            try
            {
                if (d.SkipButtonIcon == null) { Say("Story scene: it has no skip button"); return; }
                d.SkipButtonIcon.Play();
                Say($"Story scene: showed its own skip button (closed {d.SkipButtonIcon.IsClose()}, hold time {d.SkipButtonIcon.HoldTime:F1}s)");
            }
            catch (Exception e) { Say("Story scene: showing the skip button failed: " + e.Message); }
        }
        // Before every deliberate exit. Durable, so a power cut right after cannot turn it into a crash.
        internal static void MarkExit(string kind, string why)
        {
            if (watchDir == null && (profile == null || !profileVerified)) return;   // the watchdog's own folder is always right
            try
            {
                string text = $"pid={myPid}{Environment.NewLine}kind={kind}{Environment.NewLine}why={why}{Environment.NewLine}at={DateTime.UtcNow:O}{Environment.NewLine}";
                var temp = ExitFile + ".tmp";
                using (var f = new FileStream(temp, FileMode.Create, FileAccess.Write, FileShare.None))
                {
                    var bytes = System.Text.Encoding.UTF8.GetBytes(text);
                    f.Write(bytes, 0, bytes.Length);
                    f.Flush(true);
                }
                File.Move(temp, ExitFile, true);
                Say($"Deliberate exit recorded ({kind}): {why}");
            }
            catch (Exception e) { Say("Could not record the deliberate exit: " + e.Message); }
        }
    }
}
