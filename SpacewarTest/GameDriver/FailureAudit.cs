using System;
using System.Diagnostics;
using System.IO;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading;
using Game;
using Game.Core;
using HarmonyLib;
using UnityEngine;

// Step 03 (S10), isolated failure-injection controls for v0.5.0-b server acceptance checks.
// Enabled ONLY inside SpacewarTest\Dual\Server for a profile under Profiles\failure-*\...
// started with both -noah-failure-audit and NOAH_FAILURE_AUDIT=1. Disabled in normal play.
internal static class FailureAudit
{
    const string SteamDll = "steam_api64";
    [DllImport(SteamDll)] static extern IntPtr SteamAPI_SteamGameServer_v013();
    [DllImport(SteamDll)] [return: MarshalAs(UnmanagedType.I1)] static extern bool SteamAPI_ISteamGameServer_BLoggedOn(IntPtr s);
    [DllImport(SteamDll)] static extern ulong SteamAPI_ISteamGameServer_GetSteamID(IntPtr s);
    [DllImport(SteamDll)] static extern void SteamAPI_ISteamGameServer_LogOff(IntPtr s);

    internal static bool Enabled { get; private set; }
    // v0.5.1-b step 06: the same commands in the launcher tests' own disposable server copy (RouteAudit checks that it is one).
    internal static void EnableInLauncherCopy() { Enabled = launcherCopy = true; }
    static bool launcherCopy;
    static int refuseRemaining;
    static bool crashBetween;
    // Step 09: faults inside the server's own checkpoint writes (patched into NoahCoop when first armed).
    static int stageFailRemaining;
    static bool crashPublish, checkpointPatched;

    static void PatchCheckpoints()
    {
        if (checkpointPatched) return;
        var type = Type.GetType("NoahCoop.ServerMode, NoahCoop", true);
        var h = new Harmony("noah.test.checkpoints");
        h.Patch(AccessTools.Method(type, "WriteGeneration"), prefix: new HarmonyMethod(typeof(FailureAudit), nameof(WriteGenerationPrefix)));
        h.Patch(AccessTools.Method(type, "PublishManifest"), prefix: new HarmonyMethod(typeof(FailureAudit), nameof(PublishManifestPrefix)));
        checkpointPatched = true;
    }

    // Step 11: a story scene that stands still. "hold" stops the server pressing next page, as if the scene waited
    // on something no press can give; "noskip" also uses the scene's own SetTempDisableSkip, as a scene that forbids skipping.
    static bool storyHold, storyNoSkip, storyPatched;
    static void PatchStory()
    {
        if (storyPatched) return;
        var type = Type.GetType("NoahCoop.ServerMode, NoahCoop", true);
        new Harmony("noah.test.story").Patch(AccessTools.Method(type, "PressStory"), prefix: new HarmonyMethod(typeof(FailureAudit), nameof(PressStoryPrefix)));
        storyPatched = true;
    }
    static int storyHeld, storyTryFrames;
    static string storyTry;
    static bool PressStoryPrefix()
    {
        if (!storyHold) return true;
        var d = AccessTools.Field(Type.GetType("NoahCoop.ServerMode, NoahCoop", true), "story").GetValue(null) as Game.Gameplay.EventDialog;
        if (d == null || d.WasCollected) return false;
        if (storyNoSkip && !d.mTempDisableSkip) { d.SetTempDisableSkip(true); DriverLoop.Log($"FAILAUDIT story: the scene's own SetTempDisableSkip(true) {Where()}"); }
        if (storyHeld++ == 0) DriverLoop.Log($"FAILAUDIT story: holding the scene (no next page pressed){(storyNoSkip ? ", skipping disabled" : "")} {Where()}");
        // Native investigation: how the skip button reaches the box.
        if (storyTry != null)
        {
            var b = d.SkipButtonIcon;
            if (storyTry == "hold" && b != null) b.mHold = true;
            if (storyTry == "skip") d.mSkip = true;
            if (storyTry == "nodes") d.mSkipNodes = true;
            if (storyTry == "max" && b != null && storyTryFrames == 0) b.Max();
            if (storyTry == "update" && b != null) { b.mHold = true; b.UpdateHold(); }
            if (storyTry.StartsWith("play") && b != null && storyTryFrames == 0) b.Play();
            if (storyTry == "playhold" && b != null) b.mHold = true;
            if (storyTry == "playupdate" && b != null) { b.mHold = true; b.UpdateHold(); }
            if (storyTryFrames++ % 30 == 0 && storyTryFrames < 400)
                DriverLoop.Log($"FAILAUDIT story probe {storyTry} f{storyTryFrames}: state {d.mState}/{d.mMessageState} page {d.mCurrentPageIndex} skip {d.mSkip} nodes {d.mSkipNodes} enable {d.mEnableSkip} input {d.mEnableSkipButtonInput}; " +
                    (b == null ? "no button" : $"button hold {b.mHold} isHold {b.IsHold()} time {b.mTime:F2}/{b.mTimeMax:F2} holdTime {b.HoldTime:F2} max {b.bMax}/{b.IsMax()} close {b.bClose} disabled {b.mDisableControl} type {b.HoldButtonType} active {b.gameObject.activeInHierarchy} enabled {b.enabled}"));
        }
        return false;
    }

    static void WriteGenerationPrefix(string name)
    {
        if (crashCommit)
        {
            crashCommit = false;
            DriverLoop.Log($"FAILAUDIT terminating before a checkpoint copy is written ({name}): the slot is saved, nothing is recorded {Where()}");
            Process.GetCurrentProcess().Kill();
        }
        if (name != "stage" || stageFailRemaining <= 0) return;
        stageFailRemaining--;
        DriverLoop.Log($"FAILAUDIT refusing the stage backup write (remaining={stageFailRemaining}) {Where()}");
        throw new System.IO.IOException("test: the stage backup write was refused");
    }

    static void PublishManifestPrefix(string txt)
    {
        if (!crashPublish) return;
        crashPublish = false;
        DriverLoop.Log($"FAILAUDIT terminating after a checkpoint save was published, before its manifest ({System.IO.Path.GetFileName(txt)}) {Where()}");
        Process.GetCurrentProcess().Kill();
    }
    static bool crashCommit;
    static int delayWrite;

    // Step 14 review: faults in the server's repair of a late checkpoint write. "late-room-fail N" lets the next N
    // repairs put the slot back but fails their room record write (an unfinished repair); "late-crash" terminates the
    // server the moment it starts the next repair, leaving the late write in the slot and its marker for startup.
    static int lateRoomFail; static bool lateCrash, latePatched, inLateRepair;
    // Step 14 audit: the startup repair of a late write (launch options, since it runs before any command): terminate
    // as it starts (-noah-fail-late-startup-crash) or after the slot is put back, before the room record is written
    // (-noah-fail-late-startup-room-crash).
    static bool startupCrash, startupRoomCrash, inStartupLate;
    static void PatchLateRepair()
    {
        if (latePatched) return;
        var type = Type.GetType("NoahCoop.ServerMode, NoahCoop", true);
        var h = new Harmony("noah.test.laterepair");
        h.Patch(AccessTools.Method(type, "Restore"), prefix: new HarmonyMethod(typeof(FailureAudit), nameof(RestorePrefix)),
            finalizer: new HarmonyMethod(typeof(FailureAudit), nameof(RestoreFinalizer)));
        h.Patch(AccessTools.Method(type, "WriteRoomRecord"), prefix: new HarmonyMethod(typeof(FailureAudit), nameof(WriteRoomRecordPrefix)));
        latePatched = true;
    }
    static void RestorePrefix(string reason)
    {
        inStartupLate = reason != null && reason.Contains("landed after the checkpoint was verified");
        if (inStartupLate && startupCrash)
        {
            startupCrash = false;
            DriverLoop.Log($"FAILAUDIT terminating as startup starts repairing a late checkpoint write: the slot and markers are unchanged {Where()}");
            Process.GetCurrentProcess().Kill();
        }
        inLateRepair = reason != null && reason.Contains("earlier save request");
        if (!inLateRepair || !lateCrash) return;
        lateCrash = false;
        DriverLoop.Log($"FAILAUDIT terminating as the server starts repairing a late checkpoint write: the late write and its marker stay for startup {Where()}");
        Process.GetCurrentProcess().Kill();
    }
    static Exception RestoreFinalizer(Exception __exception) { inLateRepair = false; inStartupLate = false; return __exception; }
    static void WriteRoomRecordPrefix(string line)
    {
        if (inStartupLate && startupRoomCrash)
        {
            startupRoomCrash = false;
            DriverLoop.Log($"FAILAUDIT terminating during the startup repair of a late write: the slot is put back, the room record is not written {Where()}");
            Process.GetCurrentProcess().Kill();
        }
        if (!inLateRepair || lateRoomFail <= 0) return;
        lateRoomFail--;
        // As a write cut off halfway: half the record reaches the disk, then the write fails.
        var room = (string)AccessTools.Property(Type.GetType("NoahCoop.ServerMode, NoahCoop", true), "RoomFile").GetValue(null);
        File.WriteAllText(room, line.Substring(0, line.Length / 2));
        DriverLoop.Log($"FAILAUDIT cutting off the room record write of a late-write repair after its slot was put back: half written (remaining={lateRoomFail}) {Where()}");
        throw new IOException("test: the room record write of the repair was refused");
    }

    // Step 10 review: a save that lands late. The game writes the slot as usual; the moment the file changes, the
    // previous bytes are put back, as if the write had not reached the disk yet, and the new save is put in place
    // after the given seconds. Runs on its own thread so the game's frames are not held.
    static void DelayWrite(int slot, int seconds)
    {
        delayWrite = 0;
        string path = Path.Combine(SaveSystemWindows.PersistentDataPath, $"SaveData0{slot}.sav");
        byte[] old = File.Exists(path) ? File.ReadAllBytes(path) : null;
        if (old == null) { DriverLoop.Log("FAILAUDIT delay-write: no slot file to hold back " + path); return; }
        new System.Threading.Thread(() =>
        {
            string note;
            try
            {
                byte[] now = null;
                var until = DateTime.UtcNow.AddSeconds(15);
                while (DateTime.UtcNow < until)
                {
                    try { now = File.ReadAllBytes(path); } catch (IOException) { now = null; }
                    if (now != null && !now.AsSpan().SequenceEqual(old)) break;
                    now = null;
                    System.Threading.Thread.Sleep(2);
                }
                if (now == null) { Note("FAILAUDIT delay-write: the slot did not change in 15 s"); return; }
                System.Threading.Thread.Sleep(20);   // the write is complete once it stops changing
                now = File.ReadAllBytes(path);
                File.WriteAllBytes(path, old);
                Note($"FAILAUDIT delay-write: held back the new save ({now.Length} bytes); the slot shows the previous one for {seconds} s");
                System.Threading.Thread.Sleep(seconds * 1000);
                File.WriteAllBytes(path, now);
                note = "FAILAUDIT delay-write: the held-back save is now in the slot";
            }
            catch (Exception e) { note = "FAILAUDIT delay-write failed: " + e.Message; }
            Note(note);
        }) { IsBackground = true }.Start();
    }

    // Step 14 review: an earlier attempt's write that lands while the retry is verified. The first save is held back
    // (the slot shows the previous one); when the next save's request is done, before the server reads the slot, the
    // held first save is put in the slot, and the next save itself lands the given seconds later.
    static int swapWrite, swapStage; static byte[] swapOld, swapFirst; static bool swapPatched; static string swapPath;
    static void SwapFirst(int slot)
    {
        swapStage = 1;
        string path = Path.Combine(SaveSystemWindows.PersistentDataPath, $"SaveData0{slot}.sav");
        swapPath = path;
        swapOld = File.Exists(path) ? File.ReadAllBytes(path) : null;
        if (swapOld == null) { DriverLoop.Log("FAILAUDIT swap-write: no slot file " + path); swapStage = 0; return; }
        new System.Threading.Thread(() =>
        {
            try
            {
                byte[] now = null;
                var until = DateTime.UtcNow.AddSeconds(15);
                while (DateTime.UtcNow < until)
                {
                    try { now = File.ReadAllBytes(path); } catch (IOException) { now = null; }
                    if (now != null && !now.AsSpan().SequenceEqual(swapOld)) break;
                    now = null;
                    System.Threading.Thread.Sleep(2);
                }
                if (now == null) { Note("FAILAUDIT swap-write: the slot did not change in 15 s"); swapStage = 0; return; }
                System.Threading.Thread.Sleep(20);
                swapFirst = File.ReadAllBytes(path);
                File.WriteAllBytes(path, swapOld);
                swapStage = 2;
                Note($"FAILAUDIT swap-write: held back the first save ({swapFirst.Length} bytes); it lands as the next save's request is done");
            }
            catch (Exception e) { Note("FAILAUDIT swap-write failed: " + e.Message); swapStage = 0; }
        }) { IsBackground = true }.Start();
    }
    static bool holdStart, holdPatched;
    // While held, the server's town step runs as usual until it is in town, initialized and has recorded the run's end
    // (townSince, which the run-end recording relies on, is set by then); after that it returns before starting a run.
    static bool EnterDungeonPrefix()
    {
        if (!holdStart) return true;
        var t = Traverse.Create(Type.GetType("NoahCoop.ServerMode, NoahCoop", true));
        bool held = t.Field("townSince").GetValue<float>() != 0 && t.Field("initialized").GetValue<bool>() && !t.Field("runEnding").GetValue<bool>();
        return !held;
    }

    static void PollSavePrefix(SaveDataManager saves)
    {
        if (swapStage != 2 || saves == null) return;
        var req = saves.mSaveRequest;
        if (req != null && !req.IsInvalid() && !req.IsDone()) return;
        string path = swapPath;
        byte[] second;
        try { second = File.ReadAllBytes(path); } catch (IOException) { return; }
        if (second.AsSpan().SequenceEqual(swapOld) || second.AsSpan().SequenceEqual(swapFirst)) return;
        swapStage = 0;
        File.WriteAllBytes(path, swapFirst);
        int seconds = swapWrite; swapWrite = 0;
        DriverLoop.Log($"FAILAUDIT swap-write: the first save landed as the next save's request is done; that save ({second.Length} bytes) lands in {seconds} s {Where()}");
        new System.Threading.Thread(() =>
        {
            System.Threading.Thread.Sleep(seconds * 1000);
            try { File.WriteAllBytes(path, second); Note("FAILAUDIT swap-write: the next save is now in the slot"); }
            catch (Exception e) { Note("FAILAUDIT swap-write failed: " + e.Message); }
        }) { IsBackground = true }.Start();
    }

    static readonly object noteGate = new();
    static void Note(string s) { lock (noteGate) { for (int i = 0; i < 5; i++) { try { DriverLoop.Log(s); return; } catch (IOException) { System.Threading.Thread.Sleep(10); } } } }
    static int totalSaveCalls;
    static int refusedSaveCalls;
    static bool suppressNetwork, networkPatched;
    // Step 12: the server's next logon attempts that are refused (Steam kept away while the process runs).
    static int refuseLogons; static bool logonPatched;
    static bool LogOnPrefix(ref bool __result)
    {
        if (refuseLogons <= 0) return true;
        refuseLogons--;
        DriverLoop.Log($"failsteam: logon attempt refused ({refuseLogons} more to refuse)");
        __result = false;
        return false;
    }
    static bool PollNetworkPrefix(ref bool __result)
    {
        if (!suppressNetwork) return true;
        __result = false;
        return false;
    }

    // v0.5.1-b step 03 (S09): makes one readiness condition fail while the others hold. Steam, networking and an unknown
    // menu have their own commands (failsteam, failtutorial).
    //   world: the server's world initialization in town does not run
    //   noah:  the server Noah's colliders are switched on and the pass that switches them off does not run
    //   saves: the game's save path points to a folder outside the server's profile
    static bool holdWorld, holdNoah, gatePatched;
    static bool WorldPrefix() => !holdWorld;
    static bool NoahTickPrefix()
    {
        if (!holdNoah) return true;
        var me = DriverLoop.Gm?.GetPlayerCtrl()?.Character;
        if (me != null) foreach (var c in me.GetComponentsInChildren<Collider2D>(true)) c.enabled = true;
        AccessTools.Property(Type.GetType("NoahCoop.ServerNoah, NoahCoop", true), "KeptOut").SetValue(null, false);
        return false;
    }
    static void Gate(string what)
    {
        var mode = Type.GetType("NoahCoop.ServerMode, NoahCoop", true);
        var noah = Type.GetType("NoahCoop.ServerNoah, NoahCoop", true);
        var steam = Type.GetType("NoahCoop.ServerSteam, NoahCoop", true);
        if (!gatePatched)
        {
            var h = new Harmony("noah.test.gate");
            h.Patch(AccessTools.Method(mode, "InitializeInTown"), prefix: new HarmonyMethod(typeof(FailureAudit), nameof(WorldPrefix)));
            h.Patch(AccessTools.Method(noah, "Tick"), prefix: new HarmonyMethod(typeof(FailureAudit), nameof(NoahTickPrefix)));
            gatePatched = true;
        }
        object F(string n) => AccessTools.Field(mode, n).GetValue(null);
        object P(Type t, string n) => AccessTools.Property(t, n).GetValue(null);
        string profile = (string)F("profile");
        bool on = what.EndsWith(" on", StringComparison.Ordinal);
        if (what.StartsWith("world ", StringComparison.Ordinal)) holdWorld = on;
        // The world of a server that was ready counts as not initialized; "off" gives its verified state back unchanged.
        else if (what.StartsWith("unready ", StringComparison.Ordinal)) { holdWorld = on; AccessTools.Field(mode, "initialized").SetValue(null, !on); }
        else if (what.StartsWith("noah ", StringComparison.Ordinal)) holdNoah = on;
        else if (what.StartsWith("saves ", StringComparison.Ordinal))
        {
            string away = Path.Combine(Path.GetDirectoryName(profile), "saves-away");
            Directory.CreateDirectory(away);
            SaveSystemWindows.PersistentDataPath = on ? away : profile;
        }
        else if (what != "status") { DriverLoop.Log("failgate: unknown " + what); return; }
        var failing = new System.Collections.Generic.List<string>();
        if (!(bool)F("profileVerified") || !string.Equals(SaveSystemWindows.PersistentDataPath, profile, StringComparison.OrdinalIgnoreCase)) failing.Add("saves");
        if (!(bool)F("initialized") || (bool)F("awaitingRoom") || !(bool)F("reachedTown")) failing.Add("world");
        if (!(bool)P(noah, "KeptOut")) failing.Add("noah");
        if (F("pausedMenu") != null || DriverLoop.Gm?.mState?.state == GameStateType.Menu) failing.Add("menu");
        if (!(bool)P(steam, "LoggedOn") || !(bool)P(steam, "IdPublished")) failing.Add("steam");
        if (!(bool)P(steam, "NetworkAvailable")) failing.Add("network");
        DriverLoop.Log($"failgate: {what}; failing=[{string.Join(",", failing)}] ready={P(mode, "Ready")} everReady={F("everReady")} declined={AccessTools.Field(steam, "declined").GetValue(null)} answered={AccessTools.Field(steam, "answered").GetValue(null)} status=\"{P(mode, "StatusStep")}\" {Where()}");
    }

    static string MaskSteamId(ulong id) => id == 0 ? "0" : $"type {(id >> 52) & 0xF}, ...{id % 10000:D4}";

    internal static bool Enable()
    {
        if (Environment.GetEnvironmentVariable("NOAH_FAILURE_AUDIT") != "1") return false;
        var args = Environment.GetCommandLineArgs();
        int index = Array.IndexOf(args, "-noah-server");
        if (index < 0) index = Array.IndexOf(args, "-noah-sessions");   // a slot session's root, checked the same way below
        if (index < 0 || index + 1 >= args.Length || Array.IndexOf(args, "-noah-failure-audit") < 0) return false;
        var root = Path.TrimEndingDirectorySeparator(Path.GetFullPath(BepInEx.Paths.GameRootPath));
        var profile = new DirectoryInfo(Path.GetFullPath(args[index + 1]));
        var expectedProfilesRoot = Path.Combine(root, "Profiles");
        if (!root.EndsWith(Path.DirectorySeparatorChar + Path.Combine("SpacewarTest", "Dual", "Server"), StringComparison.OrdinalIgnoreCase))
            return false;

        // Accept either Profiles\failure-<stamp> directly or Profiles\failure-<stamp>\<subprofile>.
        DirectoryInfo cursor = profile;
        bool validProfile = false;
        while (cursor != null && cursor.Parent != null)
        {
            // Step 10 review: the save audit's isolated profile (save-<stamp>), for tests that need both audits.
            if ((cursor.Name.StartsWith("failure-", StringComparison.Ordinal) || cursor.Name.StartsWith("save-", StringComparison.Ordinal)) &&
                string.Equals(cursor.Parent.FullName, expectedProfilesRoot, StringComparison.OrdinalIgnoreCase))
            {
                validProfile = true;
                break;
            }
            cursor = cursor.Parent;
        }
        if (!validProfile) return false;

        Enabled = true;
        DriverLoop.Log("FAILAUDIT enabled");
        // Step 12 review: refuse the server's first logon attempts from its start (a restart while Steam stays away).
        int refuseAt = Array.IndexOf(args, "-noah-fail-steam-refuse");
        if (refuseAt >= 0 && refuseAt + 1 < args.Length) Handle("failsteam refuse " + int.Parse(args[refuseAt + 1]));
        if (Array.IndexOf(args, "-noah-fail-world-hold") >= 0) Handle("failgate world on");
        startupCrash = Array.IndexOf(args, "-noah-fail-late-startup-crash") >= 0;
        startupRoomCrash = Array.IndexOf(args, "-noah-fail-late-startup-room-crash") >= 0;
        if (startupCrash || startupRoomCrash)
        {
            PatchLateRepair();
            DriverLoop.Log($"FAILAUDIT armed: terminate in the startup repair of a late write ({(startupCrash ? "as it starts" : "after the slot, before the room record")})");
        }
        return true;
    }

    static string Where()
    {
        try
        {
            var gm = DriverLoop.Gm;
            var st = gm?.GetStageMng();
            return $"state={gm?.mState?.state} room={st?.GetStageId()}/{st?.GetCurrentMapId()} free={gm?.IsFreePlay()}";
        }
        catch { return "state=?"; }
    }

    static bool InterceptSavePrefix(int slot, ref bool __result)
    {
        totalSaveCalls++;
        if (refuseRemaining > 0)
        {
            refuseRemaining--;
            refusedSaveCalls++;
            __result = false;
            DriverLoop.Log($"FAILAUDIT SaveGame(slot {slot + 1}) refused (remaining={refuseRemaining}, totalRefused={refusedSaveCalls}) {Where()}");
            return false;
        }
        DriverLoop.Log($"FAILAUDIT SaveGame(slot {slot + 1}) allowed (call={totalSaveCalls}, crashBetween={crashBetween}) {Where()}");
        if (delayWrite > 0) DelayWrite(slot, delayWrite);
        else if (swapWrite > 0 && swapStage == 0) SwapFirst(slot);
        return true;
    }

    static void InterceptSavePostfix(int slot, bool __result)
    {
        if (crashBetween)
        {
            crashBetween = false;
            DriverLoop.Log($"FAILAUDIT terminating after SaveGame(slot {slot + 1}) before room metadata replacement (nativeResult={__result}) {Where()}");
            Process.GetCurrentProcess().Kill();
        }
    }

    // Step 06 diagnostic: every state change the game reserves (room jumps, item gets, events), with where the
    // server Noah stands, so a change caused by its position shows in the trace.
    [HarmonyPrefix, HarmonyPatch(typeof(GameStateTarget), nameof(GameStateTarget.Reserve))]
    static void LogReserve(BaseStateTarget __0)
    {
        try
        {
            var me = DriverLoop.Gm?.GetPlayerCtrl()?.Character;
            DriverLoop.Log($"failreserve: {__0?.GetIl2CppType().Name} noah at {me?.transform.position.ToString("F1")} {Where()}");
            var g = __0?.TryCast<GetTarget>();
            if (g != null)
            {
                var smn = new System.Collections.Generic.List<string>();
                if (g.SmnIds != null) foreach (var id in g.SmnIds) smn.Add(id.ToString());
                DriverLoop.Log($"failreserve:   get placement {g.PlacementId} auto={g.bAutoSetting} interact={g.bInteract} summons [{string.Join(",", smn)}] id {g.Id} priority {g.Priority}");
                foreach (var p in UnityEngine.Object.FindObjectsOfType<PlacementObjectBehavior>())
                    if (p != null) DriverLoop.Log($"failreserve:   placement {p.name} {p.GetTargetId()} {p.GetObjectType()}/{p.GetTargetType()} active={p.gameObject.activeInHierarchy} at {p.transform.position.ToString("F1")}");
                DriverLoop.Log("failreserve:   get stack " + Environment.StackTrace.Replace(Environment.NewLine, " | "));
            }
        }
        catch { }
    }

    [HarmonyPrefix, HarmonyPatch(typeof(GameUtility), nameof(GameUtility.ReserveItemGet))]
    static void LogItemGet(GR.IntKey128 __0, GR.IntKey128 __1, bool __2, bool __3)
    {
        try
        {
            var me = DriverLoop.Gm?.GetPlayerCtrl()?.Character;
            DriverLoop.Log($"failreserve: ItemGet item {__0} from {__1} ({__2}/{__3}) noah at {me?.transform.position.ToString("F1")} {Where()}");
            DriverLoop.Log("failreserve: ItemGet stack " + Environment.StackTrace.Replace(Environment.NewLine, " | "));
        }
        catch { }
    }

    [HarmonyPrefix, HarmonyPatch(typeof(GameUtility), nameof(GameUtility.ReserveSmnGet), new[] { typeof(GR.IntKey128), typeof(GR.IntKey128), typeof(bool), typeof(bool) })]
    static void LogSmnGet(GR.IntKey128 __0, GR.IntKey128 __1)
    {
        try { DriverLoop.Log($"failreserve: SmnGet {__0} from {__1} noah at {DriverLoop.Gm?.GetPlayerCtrl()?.Character?.transform.position.ToString("F1")} {Where()}"); } catch { }
    }
    [HarmonyPrefix, HarmonyPatch(typeof(GameTrigger), nameof(GameTrigger.RunTigger))]
    static void LogRunTrigger(TriggerTargetType __0, GR.IntKey128 __1, GR.IntKey128 __2)
    {
        try
        {
            var me = DriverLoop.Gm?.GetPlayerCtrl()?.Character;
            DriverLoop.Log($"failreserve: trigger {__0} {__1}/{__2} noah at {me?.transform.position.ToString("F2")} {Where()}");
            if (__0 == TriggerTargetType.FuncitonPointIn)
            {
                foreach (var go in UnityEngine.Object.FindObjectsOfType<Transform>())
                    if (go != null && go.name.Contains(__1.ToString())) DriverLoop.Log($"failreserve:   named {go.name} at {go.position.ToString("F2")} parent {go.parent?.name} comps {string.Join(",", System.Linq.Enumerable.Select(go.GetComponents<Component>(), c => c.GetIl2CppType().Name))}");
            }
        }
        catch (Exception e) { DriverLoop.Log("failreserve: trigger log failed " + e.Message); }
    }

    [HarmonyPrefix, HarmonyPatch(typeof(GetState), nameof(GetState.Enter))]
    static void LogGetEnter()
    {
        try
        {
            var gm = DriverLoop.Gm;
            DriverLoop.Log($"failreserve: GetState entered {Where()}");
            foreach (var m in UnityEngine.Object.FindObjectsOfType<BaseMenu>()) if (m != null && m.state != BaseMenu.State.Closed) DriverLoop.Log($"failreserve:   open menu {m.GetIl2CppType().Name} {m.state}");
        }
        catch (Exception e) { DriverLoop.Log("failreserve: GetState log failed " + e.Message); }
    }

    [HarmonyPrefix, HarmonyPatch(typeof(SaveDataManager), nameof(SaveDataManager.SaveGame), new[] { typeof(int) })]
    static bool SaveGame1Prefix(int __0, ref bool __result) => InterceptSavePrefix(__0, ref __result);

    [HarmonyPostfix, HarmonyPatch(typeof(SaveDataManager), nameof(SaveDataManager.SaveGame), new[] { typeof(int) })]
    static void SaveGame1Postfix(int __0, bool __result) => InterceptSavePostfix(__0, __result);

    [HarmonyPrefix, HarmonyPatch(typeof(SaveDataManager), nameof(SaveDataManager.SaveGame), new[] { typeof(int), typeof(ulong) })]
    static bool SaveGame2Prefix(int __0, ref bool __result) => InterceptSavePrefix(__0, ref __result);

    [HarmonyPostfix, HarmonyPatch(typeof(SaveDataManager), nameof(SaveDataManager.SaveGame), new[] { typeof(int), typeof(ulong) })]
    static void SaveGame2Postfix(int __0, bool __result) => InterceptSavePostfix(__0, __result);

    static SystemMenu FindSystemMenu()
    {
        foreach (var m in Resources.FindObjectsOfTypeAll<SystemMenu>())
            if (m != null) return m;
        return null;
    }

    static DialogMenu FindDialogMenu()
    {
        foreach (var m in Resources.FindObjectsOfTypeAll<DialogMenu>())
            if (m != null) return m;
        return null;
    }

    // Step 06 (S09): the server's own Noah must not affect play. These commands aim the game's own paths at
    // it: a hit through its public hit entry, gold dropped on it through the game's spawner, and the Noah
    // moved onto every item, chest, door and enemy in the room. "status" reports what changed.
    static readonly System.Collections.Generic.List<(string what, Vector3 at)> noahTargets = new();
    static Vector3 noahHome; static bool haveHome;

    static bool watching;
    static void NoahAudit(string sub)
    {
        var gm = DriverLoop.Gm;
        var me = gm?.GetPlayerCtrl()?.Character;
        if (me == null) { DriverLoop.Log("failnoah: no server Noah"); return; }
        var parts = sub.Split(' ');
        switch (parts[0])
        {
            case "status":
            {
                int cols = 0, colsOn = 0, bodies = 0, bodiesOn = 0;
                foreach (var c in me.GetComponentsInChildren<Collider2D>(true)) { cols++; if (c.enabled) colsOn++; }
                foreach (var b in me.GetComponentsInChildren<Rigidbody2D>(true)) { bodies++; if (b.simulated) bodiesOn++; }
                int items = 0, itemsActive = 0, doors = 0, enemies = 0;
                foreach (var p in UnityEngine.Object.FindObjectsOfType<PlacementObjectBehavior>()) { items++; if (p.gameObject.activeInHierarchy) itemsActive++; }
                foreach (var d in UnityEngine.Object.FindObjectsOfType<DoorObjectBehavior>()) doors++;
                foreach (var e in UnityEngine.Object.FindObjectsOfType<BattleCharaData>())
                    if (e != null && e.Pointer != me.Pointer && !e.IsDeath() && e.gameObject.activeInHierarchy) enemies++;
                float nearestDoor = float.MaxValue; int doorways = 0;
                foreach (var p in UnityEngine.Object.FindObjectsOfType<PlacementObjectBehavior>())
                    if (p != null && p.gameObject.activeInHierarchy && p.GetTargetId().ToString().StartsWith("door")) { doorways++; nearestDoor = Math.Min(nearestDoor, Math.Max(0, Math.Abs(me.transform.position.x - p.transform.position.x) - Math.Max(0.5f, p.GetWidth() / 2))); }
                foreach (var d in UnityEngine.Object.FindObjectsOfType<DoorObjectBehavior>())
                    if (d != null && d.gameObject.activeInHierarchy) { doorways++; nearestDoor = Math.Min(nearestDoor, Math.Max(0, Math.Abs(me.transform.position.x - d.transform.position.x) - Math.Max(0.5f, d.GetWidth() / 2))); }
                foreach (var p in UnityEngine.Object.FindObjectsOfType<FunctionPointBehavior>())
                    if (p != null && p.gameObject.activeInHierarchy && p.GetTargetId().ToString().StartsWith("door")) { doorways++; nearestDoor = Math.Min(nearestDoor, Math.Max(0, Math.Abs(me.transform.position.x - p.transform.position.x) - Math.Max(0.5f, p.GetWidth() / 2))); }
                foreach (var p in UnityEngine.Object.FindObjectsOfType<MapFunctionPointBehavior>())
                    if (p != null && p.gameObject.activeInHierarchy && p.GetTargetId().ToString().StartsWith("door")) { doorways++; nearestDoor = Math.Min(nearestDoor, Math.Max(0, Math.Abs(me.transform.position.x - p.transform.position.x) - Math.Max(0.5f, p.GetWidth() / 2))); }
                var hp = me.Parameter; var st = GameMain.GetCurrent()?.GetGameStatus();
                var sn = Type.GetType("NoahCoop.ServerNoah, NoahCoop"); var sm = Type.GetType("NoahCoop.ServerMode, NoahCoop");
                const System.Reflection.BindingFlags F = System.Reflection.BindingFlags.Static | System.Reflection.BindingFlags.Public | System.Reflection.BindingFlags.NonPublic;
                DriverLoop.Log($"failnoah: status colliders on {colsOn}/{cols} bodies simulated {bodiesOn}/{bodies} hp {hp?.GetHp()}/{hp?.GetMaxHp()} " +
                    $"dead={me.IsDeath()} gold={st?.BtlDataStatus?.Gold} pos={me.transform.position.ToString("F1")} items {itemsActive}/{items} active doors {doors} others alive {enemies} " +
                    $"doorways {doorways} nearest door {(doorways > 0 ? nearestDoor.ToString("F1") : "none")} pin={(sn?.GetProperty("Pin", F)?.GetValue(null) is Vector3 pv ? pv.ToString("F1") : "none")} " +
                    $"clear={gm.GetStageMng()?.IsClearContent()} keptOut={sn?.GetProperty("KeptOut", F)?.GetValue(null)} ready={sm?.GetProperty("Ready", F)?.GetValue(null)} " +
                    $"counters [{sn?.GetProperty("Summary", F)?.GetValue(null)}] {Where()}");
                break;
            }
            case "hit":
            {
                var hit = new BattleCharaData.HitData();
                hit.Value = float.Parse(parts.Length > 1 ? parts[1] : "50", System.Globalization.CultureInfo.InvariantCulture);
                hit.AttackCharaType = BattleCharaData.CharaType.Enemy;
                var before = me.Parameter?.GetHp();
                me.OnHit(hit);
                DriverLoop.Log($"failnoah: hit {hit.Value} sent through the public hit entry at hp {before} {Where()}");
                break;
            }
            case "gold":
            {
                int amount = parts.Length > 1 ? int.Parse(parts[1]) : 50;
                BattleUtil.SpawnGold(me.transform.position, amount, true);
                DriverLoop.Log($"failnoah: {amount} gold dropped on the server Noah at {me.transform.position.ToString("F1")} {Where()}");
                break;
            }
            case "targets":
            {
                noahTargets.Clear();
                if (!haveHome) { noahHome = me.transform.position; haveHome = true; }
                foreach (var p in UnityEngine.Object.FindObjectsOfType<PlacementObjectBehavior>())
                    if (p != null && p.gameObject.activeInHierarchy && !p.GetTargetId().ToString().StartsWith("door")) noahTargets.Add(($"item {p.name} [{p.GetObjectType()}/{p.GetTargetType()}/{p.GetTargetId()}]", p.transform.position));
                foreach (var e in UnityEngine.Object.FindObjectsOfType<BattleCharaData>())
                    if (e != null && e.Pointer != me.Pointer && !e.IsDeath() && e.gameObject.activeInHierarchy) noahTargets.Add(("chara " + e.name, e.transform.position));
                var mapId = gm.GetStageMng()?.GetCurrentMapId();
                var trig = GameDataManager.GetCurrent()?.MapTriggerData?.Rows;
                if (trig != null && mapId != null) foreach (var r in trig)
                    if (r != null && r.MapId == mapId.Value)
                        DriverLoop.Log($"failnoah: map trigger {r.ID} target {r.TargetType} {r.TargetId}/{r.TargetIdSub} once={r.bOnce} cond {r.Condition} {r.ConditionTarget} run {r.RunType} {r.RunId}/{r.RunIdSub} {r.RunParameter}");
                foreach (var fp in UnityEngine.Object.FindObjectsOfType<FunctionPointBehavior>())
                    if (fp != null) DriverLoop.Log($"failnoah: function point {fp.name} id {fp.GetTargetId()} type {fp.GetTargetType()} way {fp.GetWay()} enabled={fp.IsEnable()}/{fp.gameObject.activeInHierarchy} at {fp.transform.position.ToString("F2")} size {fp.GetWidth():F2}x{fp.GetHeight():F2} offset side {fp.GetOffsetSide():F2} height {fp.GetOffsetHeight():F2}");
                foreach (var fp in UnityEngine.Object.FindObjectsOfType<MapFunctionPointBehavior>())
                    if (fp != null) DriverLoop.Log($"failnoah: map function point {fp.name} id {fp.GetTargetId()} type {fp.GetTargetType()} enabled={fp.IsEnable()}/{fp.gameObject.activeInHierarchy} at {fp.transform.position.ToString("F2")} size {fp.GetWidth():F2}x{fp.GetHeight():F2} offset side {fp.GetOffsetSide():F2} height {fp.GetOffsetHeight():F2}");
                foreach (var o in UnityEngine.Object.FindObjectsOfType<MapObjectBehavior>())
                    if (o != null && o.gameObject.activeInHierarchy)
                        DriverLoop.Log($"failnoah: map object {o.name} id {o.GetTargetId()} type {o.GetTargetType()}/{o.GetObjectType()} at {o.transform.position.ToString("F1")} size {o.GetWidth():F1}x{o.GetHeight():F1}");
                foreach (var o in UnityEngine.Object.FindObjectsOfType<BattleObjectBehaviour>())
                    if (o != null && o.gameObject.activeInHierarchy && o.TryCast<PlacementObjectBehavior>() == null && o.TryCast<DoorObjectBehavior>() == null)
                        DriverLoop.Log($"failnoah: other object {o.GetIl2CppType().Name} {o.name} at {o.transform.position.ToString("F1")}");
                DriverLoop.Log($"failnoah: targets {noahTargets.Count}: {string.Join("; ", noahTargets.ConvertAll(x => x.what + " " + x.at.ToString("F1")))} {Where()}");
                break;
            }
            case "near":
            {
                float cx = float.Parse(parts.Length > 1 ? parts[1] : "0.5", System.Globalization.CultureInfo.InvariantCulture);
                int shown = 0;
                foreach (var b in UnityEngine.Object.FindObjectsOfType<MonoBehaviour>())
                {
                    if (b == null || !b.isActiveAndEnabled) continue;
                    var p = b.transform.position;
                    if (Math.Abs(p.x - cx) > 3 || Math.Abs(p.y) > 4) continue;
                    var n = b.GetIl2CppType().FullName;
                    if (n.StartsWith("UnityEngine.") || n.StartsWith("TMPro.")) continue;
                    DriverLoop.Log($"failnoah: near {n} on {b.name} at {p.ToString("F2")} parent {b.transform.parent?.name}");
                    if (++shown >= 80) break;
                }
                DriverLoop.Log($"failnoah: near done {shown} {Where()}");
                break;
            }
            case "goto":
            {
                int i = int.Parse(parts[1]);
                if (i < 0 || i >= noahTargets.Count) { DriverLoop.Log($"failnoah: no target {i}"); break; }
                me.transform.position = noahTargets[i].at;
                DriverLoop.Log($"failnoah: moved onto target {i} ({noahTargets[i].what}) at {noahTargets[i].at.ToString("F1")} {Where()}");
                break;
            }
            case "watch":
            {
                // The state log of the failure audit, also for a server the launcher started.
                if (launcherCopy && !watching)
                {
                    watching = true;
                    var h = new Harmony("noah.test.reserve");
                    h.Patch(AccessTools.Method(typeof(GameStateTarget), nameof(GameStateTarget.Reserve)), prefix: new HarmonyMethod(typeof(FailureAudit), nameof(LogReserve)));
                    h.Patch(AccessTools.Method(typeof(GameTrigger), nameof(GameTrigger.RunTigger)), prefix: new HarmonyMethod(typeof(FailureAudit), nameof(LogRunTrigger)));
                }
                DriverLoop.Log("failnoah: watching what the game asks for"); break;
            }
            case "onto":
            {
                // Through the game's own warp, so the game itself holds the new position until the mod undoes it. A doorway is left out: the
                // game moves whoever stands in one to the next room in the same frame.
                int i = int.Parse(parts[1]);
                if (i < 0 || i >= noahTargets.Count) { DriverLoop.Log($"failnoah: no target {i}"); break; }
                var to = noahTargets[i].at; float door = float.MaxValue;
                foreach (var p in UnityEngine.Object.FindObjectsOfType<FunctionPointBehavior>()) if (p != null && p.GetTargetId().ToString().StartsWith("door")) door = Math.Min(door, Math.Abs(to.x - p.transform.position.x));
                foreach (var p in UnityEngine.Object.FindObjectsOfType<MapFunctionPointBehavior>()) if (p != null && p.GetTargetId().ToString().StartsWith("door")) door = Math.Min(door, Math.Abs(to.x - p.transform.position.x));
                if (door < 1.5f) { DriverLoop.Log($"failnoah: onto target {i} left out, a doorway is {door:F1} away"); break; }
                gm.GetPlayerCtrl().Warp(to, false);
                DriverLoop.Log($"failnoah: onto target {i} ({noahTargets[i].what}) warped to {me.transform.position.ToString("F1")} {Where()}");
                break;
            }
            case "nudge":
            {
                var from = me.transform.position;
                // Through the game's own warp, so the game itself holds the new position.
                gm.GetPlayerCtrl().Warp(from + new Vector3(float.Parse(parts.Length > 1 ? parts[1] : "1.5", System.Globalization.CultureInfo.InvariantCulture), 0, 0), false);
                DriverLoop.Log($"failnoah: warped from {from.ToString("F1")} to {me.transform.position.ToString("F1")} {Where()}");
                break;
            }
            case "home":
                if (haveHome) me.transform.position = noahHome;
                DriverLoop.Log($"failnoah: moved home to {noahHome.ToString("F1")} {Where()}");
                break;
            default:
                DriverLoop.Log("failnoah: unknown " + sub);
                break;
        }
    }

    internal static bool Handle(string cmd)
    {
        if (!cmd.StartsWith("fail", StringComparison.Ordinal)) return false;
        if (!Enabled)
        {
            DriverLoop.Log("fail commands refused outside the isolated failure audit");
            return true;
        }

        try
        {
            if (cmd == "failsave status")
            {
                DriverLoop.Log($"failsave: calls={totalSaveCalls} refused={refusedSaveCalls} refuseRemaining={refuseRemaining} crashBetween={crashBetween} {Where()}");
            }
            else if (cmd == "failsave off")
            {
                refuseRemaining = 0;
                crashBetween = false; lateRoomFail = 0; lateCrash = false;
                DriverLoop.Log($"failsave: cleared all save fault injections; {Where()}");
            }
            else if (cmd.StartsWith("failsave refuse ", StringComparison.Ordinal))
            {
                string arg = cmd.Substring(16).Trim();
                refuseRemaining = string.Equals(arg, "always", StringComparison.OrdinalIgnoreCase) ? 9999 : Math.Max(0, int.Parse(arg));
                DriverLoop.Log($"failsave: armed refuse count={refuseRemaining}; {Where()}");
            }
            else if (cmd.StartsWith("failcheckpoint stage-fail ", StringComparison.Ordinal))
            {
                PatchCheckpoints();
                stageFailRemaining = Math.Max(0, int.Parse(cmd.Substring(26).Trim()));
                DriverLoop.Log($"failcheckpoint: armed stage backup refusals={stageFailRemaining}; {Where()}");
            }
            else if (cmd.StartsWith("failsave swap-write ", StringComparison.Ordinal))
            {
                if (!swapPatched)
                {
                    var type = Type.GetType("NoahCoop.ServerMode, NoahCoop", true);
                    new Harmony("noah.test.swapwrite").Patch(AccessTools.Method(type, "PollSave"), prefix: new HarmonyMethod(typeof(FailureAudit), nameof(PollSavePrefix)));
                    swapPatched = true;
                }
                swapWrite = Math.Max(1, int.Parse(cmd.Substring(20).Trim())); swapStage = 0;
                DriverLoop.Log($"failsave: armed an earlier write landing as the retry's request is done (the retry's own save lands {swapWrite} s later); {Where()}");
            }
            else if (cmd == "failsave hold-start on" || cmd == "failsave hold-start off")
            {
                // Test only: keeps the developer test's automatic next run from starting, so a test can read the slot
                // and room record the server left in town. The server's own code and timing are unchanged.
                if (!holdPatched)
                {
                    var type = Type.GetType("NoahCoop.ServerMode, NoahCoop", true);
                    new Harmony("noah.test.holdstart").Patch(AccessTools.Method(type, "EnterDungeon"), prefix: new HarmonyMethod(typeof(FailureAudit), nameof(EnterDungeonPrefix)));
                    holdPatched = true;
                }
                holdStart = cmd.EndsWith(" on", StringComparison.Ordinal);
                DriverLoop.Log($"failsave hold-start: {(holdStart ? "the next run is held in town" : "released")}; {Where()}");
            }
            else if (cmd.StartsWith("failsave delay-write ", StringComparison.Ordinal))
            {
                delayWrite = Math.Max(1, int.Parse(cmd.Substring(21).Trim()));
                DriverLoop.Log($"failsave: armed a late write of the next save ({delayWrite} s); {Where()}");
            }
            else if (cmd.StartsWith("failsave late-room-fail ", StringComparison.Ordinal))
            {
                PatchLateRepair();
                lateRoomFail = Math.Max(0, int.Parse(cmd.Substring(24).Trim()));
                DriverLoop.Log($"failsave: armed room record refusals in late-write repairs={lateRoomFail}; {Where()}");
            }
            else if (cmd == "failsave late-crash")
            {
                PatchLateRepair();
                lateCrash = true;
                DriverLoop.Log($"failsave: armed termination at the next late-write repair; {Where()}");
            }
            else if (cmd == "failcheckpoint crash-commit")
            {
                PatchCheckpoints();
                crashCommit = true;
                DriverLoop.Log($"failcheckpoint: armed termination before the next checkpoint copy; {Where()}");
            }
            else if (cmd == "failcheckpoint crash-publish")
            {
                PatchCheckpoints();
                crashPublish = true;
                DriverLoop.Log($"failcheckpoint: armed termination between a checkpoint save and its manifest; {Where()}");
            }
            else if (cmd == "failsave crash-between")
            {
                crashBetween = true;
                DriverLoop.Log($"failsave: armed termination right after SaveGame before metadata write; {Where()}");
            }
            else if (cmd == "failmenu unknown")
            {
                var m = FindSystemMenu();
                if (m == null) { DriverLoop.Log("failmenu: no SystemMenu loaded"); return true; }
                // Opening the view directly leaves gameplay in Main and never exercises ClosePrompts.
                GameUtility.ReserveMenu(m.MenuId, default, false);
                DriverLoop.Log($"failmenu: reserved SystemMenu id={m.MenuId} {Where()}");
            }
            else if (cmd == "failmenu status")
            {
                var m = FindSystemMenu();
                if (m == null) { DriverLoop.Log("failmenu: no SystemMenu loaded"); return true; }
                DriverLoop.Log($"failmenu: SystemMenu view={m.state} {Where()}");
            }
            else if (cmd.StartsWith("faildialog open", StringComparison.Ordinal))
            {
                string prompt = cmd.Length > 16 ? cmd.Substring(16).Trim() : "UNVERIFIED DESTRUCTIVE TEST PROMPT";
                var d = FindDialogMenu();
                if (d == null) { DriverLoop.Log("faildialog: no DialogMenu loaded"); return true; }
                bool opened = GameMain.GetCurrent().GetMenuMng().Open(d.MenuId);
                if (d.MessageText != null) d.MessageText.text = prompt;
                DriverLoop.Log($"faildialog: opened DialogMenu id={d.MenuId} -> {opened} state={d.state} text='{prompt}' {Where()}");
            }
            else if (cmd.StartsWith("faildialog close", StringComparison.Ordinal) || cmd == "failmenu close")
            {
                // Stands in for P1 resolving a paused menu: closes it through the game's own menu manager.
                BaseMenu m = cmd == "failmenu close" ? FindSystemMenu() : FindDialogMenu();
                if (m == null) { DriverLoop.Log(cmd + ": no menu loaded"); return true; }
                GameMain.GetCurrent().GetMenuMng().Close(m.MenuId, false);
                DriverLoop.Log($"{cmd}: closed {m.GetIl2CppType().Name} id={m.MenuId} -> state={m.state} {Where()}");
            }
            else if (cmd.StartsWith("failtutorial ", StringComparison.Ordinal))
            {
                // Step 06 (S17): the game's own tutorial window, opened through its menu manager as the game
                // does, with either one of the game's tutorial entries or an ID the game does not have.
                TutorialMenu t = null;
                foreach (var m in Resources.FindObjectsOfTypeAll<TutorialMenu>()) if (m != null) { t = m; break; }
                if (t == null) { DriverLoop.Log("failtutorial: no TutorialMenu loaded"); return true; }
                var arg = cmd.Substring(13).Trim(); if (arg.StartsWith("open ")) arg = arg.Substring(5).Trim();
                if (arg == "close")
                {
                    GameMain.GetCurrent().GetMenuMng().Close(t.MenuId, false);
                    DriverLoop.Log($"failtutorial: closed id={t.MenuId} -> state={t.state} {Where()}");
                    return true;
                }
                var db = GameDataManager.GetCurrent();
                // The game's own tutorial triggers: which run types open tutorials, and with which IDs.
                string firstWindow = null;
                foreach (var tbl in new[] { "map", "common", "phase" })
                {
                    System.Collections.IEnumerable src = tbl == "map" ? (System.Collections.IEnumerable)db?.MapTriggerData?.Rows : tbl == "common" ? db?.CommonTriggerData?.Rows : db?.PhaseTriggerData?.Rows;
                    if (src == null) continue;
                    int shown = 0;
                    foreach (var o in src)
                    {
                        string run = null, rid = null, rsub = null, rpar = null, id = null;
                        if (o is Game.Database.MapTriggerData m) { run = m.RunType.ToString(); rid = m.RunId.ToString(); rsub = m.RunIdSub.ToString(); rpar = m.RunParameter.ToString(); id = m.ID.ToString(); }
                        else if (o is Game.Database.CommonTriggerData c) { run = c.RunType.ToString(); rid = c.RunId.ToString(); rsub = c.RunIdSub.ToString(); rpar = c.RunParameter.ToString(); id = c.ID.ToString(); }
                        else if (o is Game.Database.PhaseTriggerData p) { run = p.RunType.ToString(); rid = p.RunId.ToString(); rsub = p.RunIdSub.ToString(); rpar = p.RunParameter.ToString(); id = p.ID.ToString(); }
                        if (run == null || !run.StartsWith("Tutorial")) continue;
                        if (run == "TutorialWindow" && firstWindow == null) firstWindow = rid;
                        if (arg == "rows" && shown++ < 12) DriverLoop.Log($"failtutorial: {tbl} trigger {id} run {run} {rid}/{rsub} {rpar}");
                    }
                }
                int wins = 0; string firstWin = null;
                if (db?.TutorialWindowData?.Rows != null) foreach (var w in db.TutorialWindowData.Rows) { if (w == null) continue; wins++; firstWin ??= w.ID.ToString(); }
                int tuts = 0; string firstTut = null;
                if (db?.TutorialData?.Rows != null) foreach (var r in db.TutorialData.Rows) { if (r == null) continue; tuts++; firstTut ??= r.ID.ToString(); }
                DriverLoop.Log($"failtutorial: tables: tutorial {tuts} (first {firstTut}), window {wins} (first {firstWin}); first TutorialWindow trigger opens {firstWindow}");
                if (arg == "rows") return true;
                string content = arg == "known" ? (firstWindow ?? firstWin) : "tut_not_in_game";
                var target = new MenuTarget(t.MenuId);
                target.ContentId = new GR.IntKey128(content);
                DriverLoop.Gm?.GetStateTarget()?.Reserve(target);
                DriverLoop.Log($"failtutorial: reserved the tutorial menu with content {content} ({arg}) {Where()}");
            }            else if (cmd == "failquit")
            {
                // Step 06 (S23): the game's own quit, the path any later stop command ends with.
                DriverLoop.Log($"failquit: asking the game to quit {Where()}");
                UnityEngine.Application.Quit();
            }
            else if (cmd.StartsWith("failnoah ", StringComparison.Ordinal))
            {
                NoahAudit(cmd.Substring(9).Trim());
            }
            else if (cmd.StartsWith("failgate ", StringComparison.Ordinal)) Gate(cmd.Substring(9).Trim());
            else if (cmd.StartsWith("failstory try ", StringComparison.Ordinal))
            {
                storyTry = cmd.Substring(14).Trim(); storyTryFrames = 0;
                DriverLoop.Log($"failstory: trying {storyTry} {Where()}");
            }
            else if (cmd is "failstory hold" or "failstory hold noskip" or "failstory off")
            {
                PatchStory();
                storyHold = cmd != "failstory off"; storyNoSkip = cmd.EndsWith("noskip"); storyHeld = 0;
                DriverLoop.Log($"failstory: hold={storyHold} noskip={storyNoSkip} {Where()}");
            }
            else if (cmd.StartsWith("failstall ", StringComparison.Ordinal))
            {
                int ms = Math.Clamp(int.Parse(cmd.Substring(10).Trim()), 100, 15000);
                DriverLoop.Log($"failstall: blocking main thread for {ms}ms {Where()}");
                Thread.Sleep(ms);
                DriverLoop.Log($"failstall: resumed after {ms}ms {Where()}");
            }
            else if (cmd is "failsteam network-off" or "failsteam network-on")
            {
                // Withhold the callback pump without logging the Steam account off.
                if (!networkPatched)
                {
                    var type = Type.GetType("NoahCoop.ServerSteam, NoahCoop", true);
                    new Harmony("noah.test.network").Patch(AccessTools.Method(type, "PollNetwork"),
                        prefix: new HarmonyMethod(typeof(FailureAudit), nameof(PollNetworkPrefix)));
                    networkPatched = true;
                }
                suppressNetwork = cmd.EndsWith("-off", StringComparison.Ordinal);
                DriverLoop.Log($"failsteam: network suppressed={suppressNetwork}");
            }
            else if (cmd.StartsWith("failsteam refuse ", StringComparison.Ordinal))
            {
                if (!logonPatched)
                {
                    var type = Type.GetType("NoahCoop.ServerSteam, NoahCoop", true);
                    new Harmony("noah.test.logon").Patch(AccessTools.Method(type, "LogOn"),
                        prefix: new HarmonyMethod(typeof(FailureAudit), nameof(LogOnPrefix)));
                    logonPatched = true;
                }
                refuseLogons = int.Parse(cmd.Substring(17).Trim());
                DriverLoop.Log($"failsteam: refusing the next {refuseLogons} logon attempt(s)");
            }
            else if (cmd.StartsWith("failsteam lockid ", StringComparison.Ordinal))
            {
                // Holds the server's Steam ID file open with no sharing, so the server can neither remove nor replace it.
                int seconds = Math.Clamp(int.Parse(cmd.Substring(17).Trim()), 1, 120);
                var type = Type.GetType("NoahCoop.ServerMode, NoahCoop", true);
                string file = Path.Combine((string)AccessTools.Property(type, "Profile").GetValue(null), "NoahServer-steam.txt");
                bool existed = File.Exists(file);
                var fs = new FileStream(file, FileMode.OpenOrCreate, FileAccess.ReadWrite, FileShare.None);
                if (!existed) { var b = System.Text.Encoding.ASCII.GetBytes("locked-by-test\n"); fs.Write(b, 0, b.Length); fs.Flush(); }
                DriverLoop.Log($"failsteam: NoahServer-steam.txt locked for {seconds} s (it existed: {existed}) {Where()}");
                new Thread(() =>
                {
                    Thread.Sleep(seconds * 1000);
                    fs.Dispose();
                    Note($"failsteam: NoahServer-steam.txt unlocked after {seconds} s");
                }) { IsBackground = true }.Start();
            }
            else if (cmd == "failsteam playeraway")
            {
                // What Steam tells a server about a player whose own Steam went away: result 1, for the account and nothing else.
                var access = Type.GetType("NoahCoop.ServerAccess, NoahCoop", true);
                var sessions = (System.Collections.Generic.Dictionary<ulong, ulong>)AccessTools.Field(access, "sessions").GetValue(null);
                var data = Marshal.AllocHGlobal(24);
                try
                {
                    foreach (var player in System.Linq.Enumerable.ToArray(sessions.Keys)) { Marshal.WriteInt64(data, (long)player); Marshal.WriteInt32(data, 8, 1); AccessTools.Method(access, "Confirmed").Invoke(null, new object[] { data }); }
                }
                finally { Marshal.FreeHGlobal(data); }
                DriverLoop.Log($"failsteam: told the server that {sessions.Count} account(s) are not connected to Steam");
            }
            else if (cmd == "failsteam status")
            {
                IntPtr gs = SteamAPI_SteamGameServer_v013();
                bool on = gs != IntPtr.Zero && SteamAPI_ISteamGameServer_BLoggedOn(gs);
                ulong id = gs != IntPtr.Zero ? SteamAPI_ISteamGameServer_GetSteamID(gs) : 0;
                DriverLoop.Log($"failsteam: gs={gs != IntPtr.Zero} loggedOn={on} id=({MaskSteamId(id)}) {Where()}");
            }
            else if (cmd == "failsteam logoff")
            {
                IntPtr gs = SteamAPI_SteamGameServer_v013();
                bool wasOn = gs != IntPtr.Zero && SteamAPI_ISteamGameServer_BLoggedOn(gs);
                ulong beforeId = gs != IntPtr.Zero ? SteamAPI_ISteamGameServer_GetSteamID(gs) : 0;
                if (gs != IntPtr.Zero) SteamAPI_ISteamGameServer_LogOff(gs);
                DriverLoop.Log($"failsteam: LogOff requested (wasLoggedOn={wasOn}, beforeId=({MaskSteamId(beforeId)})) {Where()}");
            }
            else
            {
                DriverLoop.Log("fail: unknown command " + cmd);
            }
        }
        catch (Exception e)
        {
            DriverLoop.Log($"{cmd}: failed {e.GetType().Name}: {e.Message}");
        }
        return true;
    }
}
