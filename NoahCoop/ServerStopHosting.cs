using System;
using System.IO;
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
        static string stopKind, giveupToken, endBeforeHash, suspendLine, townLine, lastCommittedLine;
        static IntKey128 suspendStage;
        static float stopAt;
        static bool runEnding, stopAfterTown, quitting;
        static int resultPresses;
        static string SuspendFile => Path.Combine(profile, "NoahServer.suspend");
        static string GiveupFile => Path.Combine(profile, "NoahServer.giveup");
        static string CancelFile => Path.Combine(profile, "NoahServer.cancel");
        static string GiveupRequest => Path.Combine(profile, "NoahServer-giveup.txt");
        static string SessionFile => Path.Combine(profile, "NoahServer-session.txt");

        // A room record is a run's room unless it is the town record written at the end of a run.
        static bool RecordedRunRoom()
        {
            try { return File.Exists(RoomFile) && !IsTownLine(File.ReadAllText(RoomFile).Trim()); } catch { return File.Exists(RoomFile); }
        }
        static bool IsTownLine(string line) { var p = (line ?? "").Split(' '); return p.Length >= 2 && p[0] == "0" && p[1] == "0"; }

        // Choices left in the profile from before this server started are never used.
        static void DiscardStaleStop()
        {
            foreach (var f in new[] { SuspendFile, GiveupFile, CancelFile, GiveupRequest })
                if (File.Exists(f) && TakeFile(f)) Say($"Discarded {Path.GetFileName(f)} left in the profile from before");
        }

        static SystemMenu FindSystemMenu()
        {
            foreach (var m in Resources.FindObjectsOfTypeAll<SystemMenu>()) if (m != null) return m;
            return null;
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
            if (gm.IsLoading() || !gm.IsGameStarted() || gm.mState.state != GameStateType.Main || !gm.IsFreePlay() || gm.IsEventState() || gm.GetStateTarget().IsReserve())
                return $"play is not free ({gm.mState.state}{(gm.IsEventState() ? ", a scene is playing" : "")}{(gm.IsLoading() ? ", loading" : "")})";
            return null;
        }

        // Called from Tick before prompts are handled. True while the server's own Stop Hosting flow owns the menus.
        static bool StopChoices(GameManager gm, float now)
        {
            if (!initialized || holdReason != null) return false;
            if (File.Exists(CancelFile) && TakeFile(CancelFile))
            {
                if (giveupToken != null)
                {
                    giveupToken = null;
                    try { File.Delete(GiveupRequest); } catch { }
                    Say("P1 cancelled Give Up. Nothing changed; the run continues");
                }
                else Say("Cancel ignored: no Give Up is waiting for P1's confirmation");
            }
            if (File.Exists(SuspendFile) && TakeFile(SuspendFile))
            {
                string why = stopStep != StopStep.None ? "another Stop Hosting choice is in progress" : NotNow(gm, false);
                if (why == null && giveupToken != null) why = "a Give Up is waiting for P1's confirmation; cancel it first";
                if (why != null) Say($"Save & Quit refused: {why}. Nothing changed");
                else Begin("suspend", now);
            }
            if (File.Exists(GiveupFile))
            {
                string answer;
                try { answer = File.ReadAllText(GiveupFile).Trim(); } catch { answer = null; }
                if (answer != null && TakeFile(GiveupFile))
                {
                    string why = stopStep != StopStep.None ? "another Stop Hosting choice is in progress" : NotNow(gm, true);
                    if (giveupToken == null)
                    {
                        if (why != null) Say($"Give Up refused: {why}. Nothing changed");
                        else
                        {
                            giveupToken = Guid.NewGuid().ToString("N");
                            string where = $"{gm.GetStageMng().GetStageId()}/{gm.GetStageMng().GetCurrentMapId()}";
                            File.WriteAllText(GiveupRequest, $"{giveupToken}{Environment.NewLine}Give Up the run in {where}{Environment.NewLine}" +
                                $"The game ends the run as a defeat: run items (Lilliputs and accessories) are lost, and hosting stops once the server is back in town{Environment.NewLine}");
                            Say($"P1 asked to Give Up in {where}. Confirm by writing the token from NoahServer-giveup.txt into NoahServer.giveup, " +
                                "or cancel with NoahServer.cancel. The run continues meanwhile");
                        }
                    }
                    else if (answer != giveupToken) Say("Ignored a Give Up confirmation that does not name this request");
                    else if (why != null) Say($"Give Up confirmation not used yet: {why}. The request stays; confirm again once play is free");
                    else
                    {
                        giveupToken = null;
                        try { File.Delete(GiveupRequest); } catch { }
                        Say("P1 confirmed Give Up");
                        Begin("giveup", now);
                    }
                }
            }
            if (stopStep == StopStep.None) return false;
            StopStepTick(gm, now);
            return stopStep != StopStep.None;
        }

        static void Begin(string kind, float now)
        {
            stopKind = kind; stopStep = StopStep.Opening; stopAt = now;
        }

        static void AbandonStop(string why, SystemMenu m)
        {
            Say(why);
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
                    Say($"{name}: opening the game's system menu ({opened})");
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
                    string kept;
                    try { kept = written ? CommitSuspend() : throw new InvalidDataException("the slot on disk did not change in 15 seconds"); }
                    catch (Exception e)
                    {
                        kept = null;
                        Say($"Save & Quit's save could not be verified ({Plain(e)}). The last valid checkpoint and room record are kept; the startup check decides on the next start");
                    }
                    if (kept != null) Say($"Save & Quit: the game's save is verified and kept ({kept}). The run is suspended in {RoomName(suspendLine)}");
                    stopStep = StopStep.None;
                    SetStatus("stopped", kept != null ? "Suspended by P1 (Save & Quit)" : "Stopped by P1 (Save & Quit); its save was not verified");
                    Application.Quit();
                    return;
                }
            }
        }

        static string CommitSuspend()
        {
            var bytes = Snapshot(Slot);
            var data = Decode(bytes);
            if (data.SaveType != (int)SaveType.Any) throw new InvalidDataException($"the slot holds save type {(SaveType)data.SaveType}, not Save & Quit's");
            if (data.Header.StageId != suspendStage) throw new InvalidDataException($"the slot was saved in {data.Header.StageId}, not {suspendStage}");
            string kept = Commit(bytes, Hash(bytes), suspendLine);
            WriteSession("suspended", suspendLine, data);
            return kept;
        }

        // The session summary the launcher shows on a manual relaunch (S08): where, difficulty, when, players.
        static void WriteSession(string state, string line, SaveData data)
        {
            try
            {
                string where = IsTownLine(line) ? "town" : RoomName(line);
                string text = $"state={state}{Environment.NewLine}where={where}{Environment.NewLine}difficulty={data.Difficulty}{Environment.NewLine}" +
                              $"checkpoint={DateTime.UtcNow:O}{Environment.NewLine}players=none yet (players join from v0.5.1-b){Environment.NewLine}";
                var temp = SessionFile + ".tmp";
                WriteDurable(temp, System.Text.Encoding.UTF8.GetBytes(text));
                File.Move(temp, SessionFile, true);
            }
            catch (Exception e) { Say("Could not write the session summary: " + Plain(e)); }
        }

        // ---- The end of a run ----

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
                        resultPresses = 0;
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
            if (!runEnding) return;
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
                // The game saved on arrival: verify that save (the slot changed since the results).
                beforeHash = endBeforeHash;
                pendingRequest = IntPtr.Zero;
            }
            else
            {
                beforeHash = SlotHash();
                if (!saves.SaveGame(slotIndex)) { SaveFailed("the game refused the save request", now); return; }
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
                Say("The run's end is recorded: the town save is the session's checkpoint and the room record points to town");
                if (!stopAfterTown) return;
                SetStatus("stopped", "Ended by P1 (Give Up)");
                Say("Hosting stops after P1's Give Up");
                quitting = true;
                Application.Quit();
            }
        }
    }
}
