using System;
using System.IO;
using System.Linq;
using Game;
using GR;
using UnityEngine;

namespace NoahCoop
{
    // Step 10 (S08, S25-27): suspend or end a run, through the game's own menu.
    //
    // Native evidence (2026-12-18, Probe-RunEnd; step 02 for Save & Quit):
    //  - The system menu offers Save & Quit and Give Up in a cleared room, Give Up only in an uncleared fight (the game
    //    sets bDisableSuspend and shows the disabled view), and Save & Quit only in town (no Give Up button there).
    //  - Each choice asks for confirmation in the game's own one-button dialog: its button is Yes, Back is No. A declined
    //    Give Up saves nothing and leaves the menu open.
    //  - Save & Quit: UpdateSaveParam(Any) and SaveGame in the same frame, then the title about 1 s later. The save
    //    records the room and position (step 02).
    //  - Give Up: UpdateSaveParam(ResultDead) and SaveGame in the same frame, then the results screen. After its button
    //    the system menu is left open in its Exit state; once it is closed (as Back does) the game returns to town,
    //    where it saves again (UpdateSaveParam(Free) and SaveGame).
    //
    // P1's choices are files in the server's profile (the launcher's Stop Hosting writes them from step 13):
    //  - NoahServer.suspend: Save & Quit. Refused, with nothing changed, where the game has disabled it (S26 is
    //    provisional: no queued suspension yet). Otherwise the server presses the game's own menu and confirmation,
    //    verifies the save, keeps it as a checkpoint with the room record, and stops (an intentional exit).
    //  - NoahServer.giveup: Give Up, which needs P1's confirmation. The server writes NoahServer-giveup.txt with a new
    //    request token and keeps the run going; NoahServer.giveup naming that token confirms it, NoahServer.cancel
    //    cancels it. A confirmed Give Up runs the game's own Give Up, its results and the way back to town, records the
    //    town save, and stops hosting.
    // Any run end (Give Up, or the party defeated) shows the results screen. The server presses it as a known
    // one-button notice (S17), closes the menu the game leaves open, and records the town save as the session's
    // checkpoint, so the room record no longer points into the finished run.
    internal static partial class ServerMode
    {
        enum StopStep { None, Opening, Asking, Confirming, Saving }
        static StopStep stopStep;
        static string stopReason;   // Step 13: "timeout" when the empty session's timeout asked for Save & Quit
        static string stopKind, giveupToken, giveupRun, endBeforeHash, suspendLine, townLine, lastCommittedLine, suspendHold;
        static IntKey128 suspendStage;
        static float stopAt;
        static bool runEnding, stopAfterTown, quitting;
        // Step 14 review: the game's save counter when the run's end began; the game's own requests after it (its
        // arrival save in town) are recorded as earlier requests of the town checkpoint.
        static ulong endCounter;
        static int resultPresses;
        static string SuspendFile => Path.Combine(profile, "NoahServer.suspend");
        static string GiveupFile => Path.Combine(profile, "NoahServer.giveup");
        static string CancelFile => Path.Combine(profile, "NoahServer.cancel");
        static string GiveupRequest => Path.Combine(profile, "NoahServer-giveup.txt");
        // Step 13: why the last Save & Quit or Give Up did not run (time, then the reason), for the launcher to show P1.
        static string StopRefusedFile => Path.Combine(profile, "NoahServer-stop-refused.txt");
        static string SessionFile => Path.Combine(profile, "NoahServer-session.txt");
        static string RunEndFile => Path.Combine(profile, "NoahServer-runend.txt");
        static string RunEndSave => Path.Combine(profile, "NoahServer-runend.sav");   // the results save it names

        // A Give Up request belongs to the run it was made in: dungeon, seed and the run's number in this server.
        static string RunId(GameManager gm) =>
            gm.GetStageMng() is { } st && st.GetDungeonId().IsValid() ? $"{Key(st.GetDungeonId())}/{st.GetDungeonSeed()}/{runsStarted}" : null;

        static void ExpireGiveup(string why)
        {
            if (giveupToken == null) return;
            giveupToken = null; giveupRun = null;
            try { File.Delete(GiveupRequest); } catch { }
            Say($"The Give Up request is void: {why}. A confirmation naming it no longer counts");
        }

        // A room record is a run's room unless it is the town record written at the end of a run.
        static bool RecordedRunRoom()
        {
            if (runEnding) return false;   // the run has ended; its room is no longer the place to return to
            try { return File.Exists(RoomFile) && !IsTownLine(File.ReadAllText(RoomFile).Trim()); } catch { return File.Exists(RoomFile); }
        }
        static bool IsTownLine(string line) { var p = (line ?? "").Split(' '); return p.Length >= 2 && p[0] == "0" && p[1] == "0"; }

        // Choices left in the profile from before this server started are never used.
        static void DiscardStaleStop()
        {
            foreach (var f in new[] { SuspendFile, GiveupFile, CancelFile, GiveupRequest, StopRefusedFile })
                if (File.Exists(f) && TakeFile(f)) Say($"Discarded {Path.GetFileName(f)} left in the profile from before");
        }

        // Resources.FindObjectsOfTypeAll also returns copies that are in no scene (a loaded prefab), whose switches
        // are their defaults. The menu the game opens is the one in a scene: prefer it, an opened one first.
        static int menuCopiesSeen = -1;
        static SystemMenu FindSystemMenu()
        {
            SystemMenu best = null; int bestScore = -1, copies = 0;
            foreach (var m in Resources.FindObjectsOfTypeAll<SystemMenu>())
            {
                if (m == null) continue;
                copies++;
                int score = (m.gameObject.scene.IsValid() ? 2 : 0) + (m.state == BaseMenu.State.Opened ? 1 : 0);
                if (score > bestScore) { best = m; bestScore = score; }
            }
            if (copies != menuCopiesSeen)
            {
                menuCopiesSeen = copies;
                Say($"The game's system menu: {copies} cop{(copies == 1 ? "y" : "ies")} loaded; using the one {(bestScore >= 2 ? "in the scene" : "in no scene")}");
            }
            return best;
        }

        static string RoomLine(StageManager stage, IntKey128 key, Vector3 at, int way)
        {
            var inv = System.Globalization.CultureInfo.InvariantCulture;
            return $"{Key(stage.GetDungeonId())} {stage.GetDungeonSeed()} {Key(stage.GetStageId())} {Key(key)} " +
                   string.Format(inv, "{0} {1} {2} {3}", at.x, at.y, at.z, way) + $" {Key(stage.GetCurrentMapId())}";
        }

        static string CurrentLine(GameManager gm)
        {
            var stage = gm.GetStageMng();
            var me = gm.GetPlayerCtrl()?.Character;
            if (stage == null || me == null) return null;
            return RoomLine(stage, stage.GetCurrentMapKey(), me.transform.position, (int)me.Character.GetCharaWay());
        }

        static string SlotHash() { try { return File.Exists(Slot) ? Hash(File.ReadAllBytes(Slot)) : null; } catch { return null; } }

        // Why a choice cannot start now, or null.
        static string NotNow(GameManager gm, bool needRun)
        {
            var stage = gm.GetStageMng();
            bool inRun = stage != null && stage.GetDungeonId().IsValid();
            if (needRun && !inRun) return "no run is in progress";
            if (runEnding) return "the run is already ending";
            if (saveInFlight || savePaused) return "a room checkpoint is being saved";
            if (awaitingRoom) return "the server is still returning to its recorded room";
            return NotFree(gm);
        }

        static string NotFree(GameManager gm)
        {
            if (gm.IsLoading() || !gm.IsGameStarted() || gm.mState.state != GameStateType.Main || !gm.IsFreePlay() || gm.IsEventState() || gm.GetStateTarget().IsReserve())
                return $"play is not free ({gm.mState.state}{(gm.IsEventState() ? ", a scene is playing" : "")}{(gm.IsLoading() ? ", loading" : "")})";
            return null;
        }

        // Called from Tick before prompts are handled. True while the server's own Stop Hosting flow owns the menus.
        static bool StopChoices(GameManager gm, float now)
        {
            if (!initialized || holdReason != null || suspendHold != null) return false;
            if (LiftForStop(gm, now)) return true;
            if (giveupToken != null && (runEnding || RunId(gm) != giveupRun)) ExpireGiveup(runEnding || RunId(gm) == null ? "its run has ended" : "its run is no longer the one in progress");
            if (File.Exists(CancelFile) && TakeFile(CancelFile))
            {
                if (giveupToken != null)
                {
                    giveupToken = null; giveupRun = null;
                    try { File.Delete(GiveupRequest); } catch { }
                    Say("P1 cancelled Give Up. Nothing changed; the run continues");
                }
                else Say("Cancel ignored: no Give Up is waiting for P1's confirmation");
            }
            if (File.Exists(SuspendFile) && TakeFile(SuspendFile))
            {
                string why = stopStep != StopStep.None ? "another Stop Hosting choice is in progress" : NotNow(gm, false);
                if (why == null && giveupToken != null) why = "a Give Up is waiting for P1's confirmation; cancel it first";
                if (why != null) TellRefused($"Save & Quit refused: {why}. Nothing changed");
                else Begin("suspend", now);
            }
            if (File.Exists(GiveupFile))
            {
                string answer;
                try { answer = File.ReadAllText(GiveupFile).Trim(); } catch { answer = null; }
                if (answer != null && TakeFile(GiveupFile))
                {
                    string why = stopStep != StopStep.None ? "another Stop Hosting choice is in progress" : NotNow(gm, true);
                    if (giveupToken == null && answer.Length > 0)
                        TellRefused("Ignored a Give Up confirmation: no Give Up request is waiting (one made in an earlier run ended with it). Nothing changed");
                    else if (giveupToken == null)
                    {
                        if (why != null) TellRefused($"Give Up refused: {why}. Nothing changed");
                        else
                        {
                            giveupToken = Guid.NewGuid().ToString("N");
                            giveupRun = RunId(gm);
                            string where = $"{gm.GetStageMng().GetStageId()}/{gm.GetStageMng().GetCurrentMapId()}";
                            File.WriteAllText(GiveupRequest, $"{giveupToken}{Environment.NewLine}Give Up the run in {where}{Environment.NewLine}" +
                                $"The game ends the run as a defeat: run items (Lilliputs and accessories) are lost, and hosting stops once the server is back in town{Environment.NewLine}");
                            Say($"P1 asked to Give Up in {where}. Confirm by writing the token from NoahServer-giveup.txt into NoahServer.giveup, " +
                                "or cancel with NoahServer.cancel. The run continues meanwhile");
                        }
                    }
                    else if (answer != giveupToken) TellRefused("Ignored a Give Up confirmation that does not name this request. Nothing changed");
                    else if (why != null) TellRefused($"Give Up confirmation not used yet: {why}. The request stays; confirm again once play is free");
                    else
                    {
                        giveupToken = null; giveupRun = null;
                        try { File.Delete(GiveupRequest); } catch { }
                        Say("P1 confirmed Give Up");
                        Begin("giveup", now);
                    }
                }
            }
            if (stopStep == StopStep.None) return false;
            StopStepTick(gm, now);
            return stopStep != StopStep.None || quitting;   // quitting: nothing else acts in this update either
        }

        // Step 13 review: every Stop Hosting choice the server does not carry out is logged and written to
        // NoahServer-stop-refused.txt (time, then the reason), so the launcher can show P1 why.
        static void TellRefused(string why)
        {
            Say(why);
            try { File.WriteAllText(StopRefusedFile, DateTime.UtcNow.ToString("O") + Environment.NewLine + why + Environment.NewLine); }
            catch (Exception e) { Say("Could not tell the launcher why: " + Plain(e)); }
        }

        static void Begin(string kind, float now)
        {
            stopKind = kind; stopStep = StopStep.Opening; stopAt = now;
        }

        static void AbandonStop(string why, SystemMenu m)
        {
            if (stopReason == "timeout") { stopStep = StopStep.None; StopAtCheckpoint("the empty session timed out, but its Save & Quit could not run: " + why, null); return; }
            TellRefused(why);
            try { if (m != null && m.state == BaseMenu.State.Opened) GameMain.GetCurrent().GetMenuMng().Close(m.MenuId, false); } catch { }
            stopStep = StopStep.None;
        }

        static void StopStepTick(GameManager gm, float now)
        {
            var m = FindSystemMenu();
            string name = stopKind == "suspend" ? "Save & Quit" : "Give Up";
            switch (stopStep)
            {
                case StopStep.Opening:
                {
                    string why = NotNow(gm, stopKind == "giveup");
                    if (why != null) { AbandonStop($"{name} stopped before the menu opened: {why}. Nothing changed", null); return; }
                    if (m == null) { AbandonStop($"{name} failed: the game's system menu is not loaded. Nothing changed", null); return; }
                    bool opened = GameMain.GetCurrent().GetMenuMng().Open(m.MenuId);
                    Say($"{name}: opening the game's system menu ({opened}; Save & Quit disabled {m.bDisableSuspend}, Give Up disabled {m.DisableGiveup}, " +
                        $"the play status's Give Up disabled {GameMain.GetCurrent()?.GetGameStatus()?.PlaydataStatus?.IsDisbleGiveup()})");
                    stopStep = StopStep.Asking; stopAt = now;
                    return;
                }
                case StopStep.Asking:
                {
                    if (m == null || m.state != BaseMenu.State.Opened)
                    {
                        if (now - stopAt > 5) AbandonStop($"{name} failed: the system menu did not open. Nothing changed", m);
                        return;
                    }
                    bool off = stopKind == "suspend"
                        ? m.bDisableSuspend || m.Suspend == null || m.Suspend.bDisableSubmit || m.Suspend.DisableObject?.activeInHierarchy == true || !m.Suspend.gameObject.activeInHierarchy
                        : m.DisableGiveup || m.Giveup == null || m.Giveup.bDisableSubmit || m.Giveup.DisableObject?.activeInHierarchy == true || !m.Giveup.gameObject.activeInHierarchy;
                    if (off && stopKind == "suspend" && !gm.GetStageMng().GetDungeonId().IsValid())
                    {
                        // Step 13: the game turns Save & Quit off in a town it was loaded into (seen 19 December 2026
                        // in a session resumed in town; after a run's end it offers it, step 10). There the town save
                        // already is the session's checkpoint and nothing has changed since, so hosting stops keeping it.
                        try { if (m.state == BaseMenu.State.Opened) GameMain.GetCurrent().GetMenuMng().Close(m.MenuId, false); } catch { }
                        stopStep = StopStep.None;
                        StopAtCheckpoint($"the game does not offer Save & Quit in this town ({Where}); its town save is the session's checkpoint", stopReason == "timeout" ? null : "P1");
                        return;
                    }
                    if (off)
                    {
                        AbandonStop(stopKind == "suspend"
                            ? $"Save & Quit refused: the game has disabled it here ({Where}, uncleared fight: S26). The run continues; ask again in a cleared room or in town, or give up"
                            : $"Give Up refused: the game has disabled it here ({Where}). The run continues", m);
                        return;
                    }
                    var stage = gm.GetStageMng();
                    suspendStage = stage.GetStageId();
                    suspendLine = CurrentLine(gm);
                    endBeforeHash = SlotHash();
                    if (stopKind == "suspend") m.OnClickSuspend(); else m.OnClickGiveup();
                    Say($"{name}: pressed in the game's menu ({Where})");
                    stopStep = StopStep.Confirming; stopAt = now;
                    return;
                }
                case StopStep.Confirming:
                {
                    DialogMenu dialog = null;
                    foreach (var d in UnityEngine.Object.FindObjectsOfType<DialogMenu>())
                        if (d != null && d.state == BaseMenu.State.Opened && d.mHandler != null && m != null && d.mHandler.Pointer == m.Pointer) dialog = d;
                    if (dialog == null)
                    {
                        if (now - stopAt > 5) AbandonStop($"{name} failed: the game's confirmation did not open. Nothing changed", m);
                        return;
                    }
                    string text = $"\"{Text(dialog.TitleText)}\": \"{Text(dialog.MessageText)}\"";
                    if (stopKind == "giveup") stopAfterTown = true;
                    dialog.OnClick();
                    Say($"{name}: pressed Yes on the game's confirmation {text}");
                    stopStep = stopKind == "suspend" ? StopStep.Saving : StopStep.None;   // Give Up continues as a run end
                    stopAt = now;
                    if (stopKind == "suspend") quitting = true;   // the game returns to the title: do not load again
                    return;
                }
                case StopStep.Saving:
                {
                    var saves = SaveDataManager.GetCurrent();
                    string hash = SlotHash();
                    bool written = hash != null && hash != endBeforeHash && saves != null && !saves.IsSaving();
                    if (!written && now - stopAt < 15) return;
                    stopStep = StopStep.None;
                    try { if (!written) throw new InvalidDataException("the slot on disk did not change in 15 seconds"); SuspendVerified(CommitSuspend()); }
                    catch (Exception e) { HoldSuspend(Plain(e)); }
                    return;
                }
            }
        }

        static void SuspendVerified(string kept)
        {
            suspendHold = null;
            quitting = true;
            Say($"Save & Quit: the game's save is verified and kept ({kept}). " +
                (IsTownLine(suspendLine) ? "The session is suspended in town" : $"The run is suspended in {RoomName(suspendLine)}"));
            if (stopReason == "timeout")
            {
                SetStatus("stopped", "Stopped: the empty session timed out (Save & Quit)");
                MarkExit("timeout", "the empty session timed out; suspended with Save & Quit");
            }
            else
            {
                SetStatus("stopped", "Suspended by P1 (Save & Quit)");
                MarkExit("suspended", "Save & Quit by P1");
            }
            Application.Quit();
        }

        // The game has gone to its title, but its save could not be verified. Nothing is committed: the last valid
        // checkpoint and room record stay as they were (the step 09 startup check repairs the slot from them on the next
        // start). The server waits for P1, as for a failed room checkpoint: NoahServer.retry checks the slot again (a
        // late write is kept as the suspension), NoahServer.end stops hosting at the last valid checkpoint.
        static void HoldSuspend(string why)
        {
            if (stopReason == "timeout")
            {
                // Step 13 review (S11): nobody is there to choose. The game has already gone to its title and nothing
                // was recorded from its save, so the server stops at the last valid checkpoint (the next start repairs
                // the slot from it, as after P1's End) with the deliberate exit the watchdog does not restart.
                StopAtCheckpoint($"the empty session timed out and Save & Quit's save was not verified ({why}); nothing was recorded from it", null);
                return;
            }
            var newest = new[] { ReadGeneration("A", out _), ReadGeneration("B", out _) }.Where(g => g != null).OrderByDescending(g => g.Number).FirstOrDefault();
            string last = newest == null ? "none" : newest.Describe();
            suspendHold = $"Save & Quit's save was not verified ({why}). Waiting for P1: the last valid checkpoint is kept";
            Say($"Save & Quit's save could not be verified: {why}. Nothing was recorded from it; the last valid checkpoint ({last}) and its room record are kept, " +
                "and the next start resumes from them. P1 can check the save again (NoahServer.retry) or stop hosting at that checkpoint (NoahServer.end)");
        }

        // Called every frame while a Save & Quit is held. True while it holds.
        static bool SuspendChoices()
        {
            if (suspendHold == null) return false;
            if (File.Exists(RetryFile) && TakeFile(RetryFile))
            {
                Say("P1 asked to check Save & Quit's save again");
                try { SuspendVerified(CommitSuspend()); }
                catch (Exception e) { HoldSuspend(Plain(e)); }
            }
            else if (File.Exists(EndFile) && TakeFile(EndFile))
            {
                Say("P1 stopped hosting at the last valid checkpoint after Save & Quit's save was not verified. The server quits; the next start resumes from that checkpoint");
                SetStatus("stopped", "Stopped by P1 at the last valid checkpoint (Save & Quit not verified)");
                MarkExit("stopped", "P1 stopped hosting after an unverified Save & Quit");
                suspendHold = null;
                Application.Quit();
            }
            return true;
        }

        static string CommitSuspend()
        {
            var bytes = Snapshot(Slot);
            if (Hash(bytes) == endBeforeHash) throw new InvalidDataException("the slot still holds the save from before Save & Quit");
            var data = Decode(bytes);
            if (data.SaveType != (int)SaveType.Any) throw new InvalidDataException($"the slot holds save type {(SaveType)data.SaveType}, not Save & Quit's");
            if (data.Header.StageId != suspendStage) throw new InvalidDataException($"the slot was saved in {data.Header.StageId}, not {suspendStage}");
            string kept = Commit(bytes, Hash(bytes), suspendLine);
            WriteSession("suspended", suspendLine, data, kept, lastCheckpointAt);
            return kept;
        }

        // At startup the summary follows the checkpoint actually in use: the verified one keeps its state (a suspended
        // session stays suspended until play moves on), a restored one says so.
        static void SessionFrom(Generation g, string state)
        {
            try
            {
                if (state == null)
                {
                    string old = File.Exists(SessionFile) ? File.ReadAllText(SessionFile) : "";
                    state = old.Contains("state=suspended") ? "suspended" : IsTownLine(g.Room) ? "town" : "run";
                }
                WriteSession(state, g.Room, Decode(g.Bytes), $"{g.Name} generation {g.Number}", g.Written);
            }
            catch (Exception e) { Say("Could not write the session summary: " + Plain(e)); }
        }

        // The session summary the launcher shows on a manual relaunch (S08): where, difficulty, when, players.
        // saved: when that checkpoint was made, from its manifest; never the time of a later restart or restore.
        // Step 13 (S08): the stage and room by name for P1's prompt. The room record holds the game's keys; the names
        // come from the game while the server is in that room, or from the earlier summary of the same room.
        static string FriendlyRoom(string line)
        {
            try
            {
                var gm = ProbeBehaviour.Manager;
                var p = line.Split(' ');
                var here = gm != null && !gm.WasCollected ? CurrentLine(gm)?.Split(' ') : null;
                if (here != null && p.Length >= 13 && here.Length >= 13 && here[3] == p[3] && here[4] == p[4] && here[11] == p[11] && here[12] == p[12])
                {
                    var st = gm.GetStageMng();
                    return $"{st.GetStageId()} / {st.GetCurrentMapId()}";
                }
                if (File.Exists(SessionFile))
                {
                    string old = File.ReadAllText(SessionFile), where = null, room = null;
                    foreach (var l in old.Split('\n'))
                    {
                        var s = l.TrimEnd('\r');
                        if (s.StartsWith("where=")) where = s.Substring(6);
                        if (s.StartsWith("room=")) room = s.Substring(5);
                    }
                    if (room == line && where != null && !where.StartsWith("stage ")) return where;
                }
            }
            catch { }
            return RoomName(line);
        }

        static void WriteSession(string state, string line, SaveData data, string checkpoint, string saved)
        {
            try
            {
                string where = IsTownLine(line) ? "town" : FriendlyRoom(line);
                string text = $"state={state}{Environment.NewLine}where={where}{Environment.NewLine}room={line}{Environment.NewLine}difficulty={data.Difficulty}{Environment.NewLine}" +
                              $"checkpoint={checkpoint}{Environment.NewLine}saved={saved ?? "unknown"}{Environment.NewLine}players=none yet (players join from v0.5.1-b){Environment.NewLine}";
                var temp = SessionFile + ".tmp";
                WriteDurable(temp, System.Text.Encoding.UTF8.GetBytes(text));
                File.Move(temp, SessionFile, true);
            }
            catch (Exception e) { Say("Could not write the session summary: " + Plain(e)); }
        }

        // ---- The end of a run ----

        // Written durably when the results show, before the game goes back to town: the run's room record and the
        // checkpoint it belongs to. If the server stops after the game's town save but before the server records it,
        // this is what lets the next start keep that town save (StartupRunEnd) instead of blocking it as a town save
        // under a run's room record (step 06). Removed once town is recorded.
        static void MarkRunEnd()
        {
            try
            {
                string room = File.Exists(RoomFile) ? File.ReadAllText(RoomFile).Trim() : "";
                // The last save of the run, as the results show: the game's results save after its own Give Up
                // (ResultDead, step 10 probe), or the last room checkpoint when the run ended without one. Kept, so the
                // town save found after a stop can be checked against the very save it must follow.
                var results = Snapshot(Slot);
                var data = Decode(results);
                WriteDurable(RunEndSave + ".tmp", results);
                File.Move(RunEndSave + ".tmp", RunEndSave, true);
                string text = $"NoahRunEnd 2{Environment.NewLine}room={room}{Environment.NewLine}results={Hash(results)}{Environment.NewLine}" +
                              $"type={(SaveType)data.SaveType}{Environment.NewLine}giveup={(stopAfterTown ? 1 : 0)}{Environment.NewLine}at={DateTime.UtcNow:O}{Environment.NewLine}";
                WriteDurable(RunEndFile + ".tmp", System.Text.Encoding.UTF8.GetBytes(text));
                File.Move(RunEndFile + ".tmp", RunEndFile, true);
            }
            catch (Exception e) { Say("Could not record the run's end before town (" + Plain(e) + "); a stop before town is recorded would need P1's check"); }
        }

        // From the startup check, for a valid slot that the newest checkpoint does not explain. True when it is the game's
        // own town save after the run that checkpoint belongs to ended: the server recorded that run's end, the room
        // record is still that run's room (unchanged since), the slot is a later town save (SaveType Free, another stage
        // than the run's) at the same difficulty. Anything else is left to the step 06 guards.
        static bool StartupRunEnd(Generation newest, SaveData live, SaveData kept, string room)
        {
            if (!File.Exists(RunEndFile)) return false;
            string marked = null;
            SaveData results;
            bool resultsIsCheckpoint;
            try
            {
                var lines = File.ReadAllLines(RunEndFile);
                if (lines.Length < 3 || lines[0] != "NoahRunEnd 2") throw new InvalidDataException("not a run-end record");
                marked = lines.FirstOrDefault(l => l.StartsWith("room="))?.Substring(5);
                string resultsHash = lines.FirstOrDefault(l => l.StartsWith("results="))?.Substring(8);
                var bytes = Snapshot(RunEndSave);
                if (Hash(bytes) != resultsHash) throw new InvalidDataException("its results save does not match it");
                results = Decode(bytes);
                resultsIsCheckpoint = resultsHash == newest.SaveHash;
            }
            catch (Exception e) { Say("The run-end record cannot be read (" + Plain(e) + "); it is not used"); return false; }
            // The town save must follow that results save in the same playthrough: saved after it, at the same difficulty,
            // with play time continuing from it. The way from the results to town takes seconds; 10 minutes is generous.
            float played = live.PlayTime - results.PlayTime;
            string why =
                room == null || marked != room ? "the room record changed since the run ended" :
                newest.Room != room ? "the newest checkpoint is not the run's last room" :
                !resultsIsCheckpoint && (results.Header.StageId != kept.Header.StageId || !(results.Header.SaveTime > kept.Header.SaveTime)) ? "the save it kept is neither the run's last checkpoint nor a later save of its stage" :
                live.SaveType != (int)SaveType.Free ? $"the slot's save type is {(SaveType)live.SaveType}, not a town save" :
                live.Header.StageId == kept.Header.StageId ? "the slot was saved in the run's own stage" :
                !(live.Header.SaveTime > results.Header.SaveTime) ? "the slot was saved before the run ended" :
                live.Difficulty != results.Difficulty ? $"the slot's difficulty {live.Difficulty} is not the run's {results.Difficulty}" :
                !(played >= 0 && played <= 600) ? $"the slot's play time ({live.PlayTime:F1} s) does not continue from the run's end ({results.PlayTime:F1} s)" : null;
            if (why != null) { Say($"The run-end record does not explain the slot: {why}. It is not used"); return false; }
            runEnding = true;
            endCounter = SaveDataManager.GetCurrent()?.mSaveID ?? 0;
            Say($"The slot holds the game's town save after the run ended ({newest.Describe()} was its last room; the run's end was recorded when the results showed). " +
                "It is kept, and town is recorded as the session's checkpoint");
            return true;
        }

        // From ClosePrompts: the results screen and the menu the game leaves open after Give Up are known here.
        static bool RunEndMenu(BaseMenu m) =>
            m.TryCast<ResultMenu>() != null ||
            (m.TryCast<SystemMenu>() is { } s && (runEnding || stopAfterTown) && s.mState is SystemMenu.SystemState.Giveup or SystemMenu.SystemState.FadingGiveup or SystemMenu.SystemState.Exit);

        static void PressRunEnd(System.Collections.Generic.List<BaseMenu> open, float now)
        {
            foreach (var m in open)
            {
                if (m.TryCast<ResultMenu>() is { } r && r.state == BaseMenu.State.Opened)
                {
                    if (!runEnding)
                    {
                        runEnding = true;
                        endBeforeHash = SlotHash();
                        endCounter = SaveDataManager.GetCurrent()?.mSaveID ?? 0;
                        resultPresses = 0;
                        MarkRunEnd();
                        Say($"The run has ended: the game shows its results{(stopAfterTown ? " after P1's Give Up" : "")}. Pressing through to town");
                    }
                    resultPresses++;
                    r.OnClick();
                    if (resultPresses <= 3 || resultPresses % 10 == 0) Say($"Results screen: pressed its button (press {resultPresses})");
                    menuSince = now + 1.5f;
                    return;
                }
            }
            foreach (var m in open)
            {
                if (m.TryCast<SystemMenu>() is { } s && s.state == BaseMenu.State.Opened && s.mState == SystemMenu.SystemState.Exit)
                {
                    GameMain.GetCurrent().GetMenuMng().Close(s.MenuId, false);
                    Say("Closed the system menu the game left open after the results (as Back does)");
                    menuSince = now + 1.5f;
                    return;
                }
            }
        }

        // In town after a run end: the game's own town save is verified and recorded as the session's checkpoint; if
        // the game did not save, the server saves (retried and paused as any room checkpoint).
        static void TownRecord(GameManager gm, float now)
        {
            if (!runEnding || !initialized) return;
            var saves = SaveDataManager.GetCurrent();
            if (saves == null) return;
            if (saveInFlight) { PollSave(saves, now); Finish(); return; }
            if (savePaused || now < saveRetryAt || saves.IsSaving()) return;
            if (townSince == 0 || now - townSince < 2) return;
            var stage = gm.GetStageMng();
            townLine = CurrentLine(gm);
            if (townLine == null) return;
            pendingRoom = stage.GetCurrentMapKey();
            pendingStage = stage.GetStageId();
            pendingName = $"town {stage.GetCurrentMapId()}";
            pendingLine = townLine;
            saveAttempts++;
            if (saveAttempts == 1)
            {
                // The game saved on arrival: verify that save (the slot changed since the results). The game's own
                // requests since the run's end began each numbered one save; they are recorded as this checkpoint's
                // earlier requests, so the newest of them must be the save in the slot, and if one lands after a server
                // retry is verified, the late-write watch knows it. With none, no number is known and the check is skipped.
                beforeHash = endBeforeHash;
                pendingRequest = IntPtr.Zero;
                pendingCounters.Clear();
                for (ulong id = endCounter + 1; id <= saves.mSaveID && id > endCounter; id++) pendingCounters.Add((id - 1, id));
                // No lower bound yet: the previous checkpoint's is not this town save's. The first server request
                // takes its own below.
                pendingFloor = null; pendingFloorKnown = false;
            }
            else
            {
                beforeHash = SlotHash();
                if (saveAttempts == 2)
                {
                    // The lower bound for a late write of this town save: the slot before the server's first request
                    // (attempt 1 is the game's own arrival save, whose requests may already be recorded above).
                    try { pendingFloor = File.Exists(Slot) ? File.ReadAllBytes(Slot) : null; pendingFloorKnown = true; }
                    catch { pendingFloor = null; pendingFloorKnown = false; }
                }
                ulong counterBefore = saves.mSaveID;
                if (!saves.SaveGame(slotIndex)) { SaveFailed("the game refused the save request", now); return; }
                pendingCounters.Add((counterBefore, saves.mSaveID));
                pendingRequest = saves.mSaveRequest?.Pointer ?? IntPtr.Zero;
            }
            saveInFlight = true;
            saveStarted = now;

            void Finish()
            {
                if (saveInFlight || lastCommittedLine != townLine) return;
                runEnding = false;
                awaitingRoom = false;
                haveSavedRoom = false;
                try { File.Delete(RunEndFile); File.Delete(RunEndSave); } catch { }
                Say("The run's end is recorded: the town save is the session's checkpoint and the room record points to town");
                if (!stopAfterTown) return;
                SetStatus("stopped", "Ended by P1 (Give Up)");
                MarkExit("abandoned", "Give Up by P1");
                Say("Hosting stops after P1's Give Up");
                quitting = true;
                Application.Quit();
            }
        }
    }
}
