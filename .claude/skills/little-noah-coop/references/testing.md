# Running and reading tests

## The setup in five lines

- `SpacewarTest/Dual/Host` is P1, `Guest` is P2, `Server` and `LauncherServer` are the server: full game copies with their own saves. Tests never touch the installed game's plugins or the personal saves.
- A run swaps its own `NoahCoop.dll` and `NoahTestDriver.dll` into the copies and puts the originals back. The candidates live in `NoahCoopLauncher/obj/launcher-tests`.
- The **mod** is `NoahCoop/`. The **test driver** is `SpacewarTest/GameDriver/`, only in the copies: bots, developer commands, recorders.
- Each run writes `SpacewarTest/Evidence/<category>/<UTC stamp>/` with `steps.log`, `summary.json`, the three processes' logs and `combat.log` records. Stamps are UTC, the user's clock is not: give them local times, never a stamp as if it were a time.
- Before a run the DualSense must be off: no `HID\...054C...0CE6` device under `Get-PnpDevice -PresentOnly -Class HIDClass`. A game that sees it often crashes while starting. DS4Windows' virtual Xbox controller does not hide it: with both connected four of five starts crashed (v0.5.2-b step 07). `run-test.ps1` refuses while it is connected; `-DirectPad` overrides.
- One run at a time, for everyone: other sessions and agents use the same copies.

## Starting one

`run-test.ps1` checks that nothing runs, the copies are restored and the GPU has room, rebuilds the driver if its sources changed, starts the script on a **hidden Windows desktop** and prints the report at the end.

- The parts of `Test-LauncherHosting.ps1` are listed at the top of that file, the sandbox's cases at the top of `CombatSandbox.ps1`. `NOAH_SANDBOX_SEED` and `NOAH_SANDBOX_ROOM` pick the world. Seed 796719460 with room `ma_0101_C_02_01` is one the bot can clear; 632533828 has the climbing room it cannot.
- Without `-RebuildMod`, a change in `NoahCoop/` is **not** in the run. The tool warns; the report names the builds. Check that they are the ones you mean.
- The older two-game scripts (`Test-Spawns`, `Test-RoomClear`, `Test-Events` and so on) leave their games open, their builds in the copies, and no evidence folder or verdict; read their output. Started through `run-test.ps1` they are closed and the copies restored. Started directly they also open windows on the user's screen.
- Real keyboard or controller input does not reach the hidden desktop.
- Offline checkers need no game at all. Use them for every change that touches only the judging: `Assert-CombatFight.ps1` (a fight), `Assert-CombatTrace.ps1` (a record), `Test-Spawns.ps1 -Records <folder> -Label <name> [-Controls]` (enemy lists), `Compare-Combat.ps1` (solo against co-op).

## Which tests a change needs

Follow the code, then say in the notes what you left out and why.

| Changed | Run |
| --- | --- |
| Only a checker or a script's judging | The checker offline on recorded runs: ones that must pass and ones that must fail |
| `GameDriver/` | The part that uses that command or recorder. If the bot's movement or fighting changed, a strict fight too |
| `RunStart.cs`, `LinkHold.cs`, `ExitHold.cs` | Parts Start, Move, Link, Exit and `Test-StartCommand.ps1` |
| `Server*.cs` | The part named after the subject (Slots, Access, Reserve, Empty, Pause, Steam, Decide) and `Test-StageRun.ps1` if rooms or saving are involved |
| `ServerEnemyAi.cs` (`Choose`, `Pull`) | Sandbox case k (`NOAH_TARGET_PARTS`: pull, near, moving, chase, attacks, gone), case i with `NOAH_HIT_PARTS=fight` (both players on the same enemies, with explosions and fire), case h |
| `ServerEnemies.cs` | Sandbox case g (`NOAH_SPAWN_PARTS`: waves1, waves2, switch1, switch2, solo), then c, d and e, and parts Encounter, Link and Exit. Case e runs on its own |
| `EnemySpawns.cs`, `WorldSync.cs`, `HitOwnership.cs` | First see which hosting mode reaches the changed line (`SteamLobby.PlayingOnline` guards the older one): as of v0.5.2-b step 03 `WorldSync.Tick` runs only there, so `Test-Spawns.ps1` and `Test-RoomClear.ps1` with two games are the real test. Sandbox cases c (fight) and d (lists) and part Encounter then only show that the server mode did not break. `Test-WorldSyncIds.ps1` offline runs a **copy** of the ID logic: put the change into the copy too, or it passes or fails on the old code |
| `NoahCoopLauncher/` | `Test-LauncherUnits.ps1`, `Test-Launcher.ps1`, part Hosting |

Run sandbox cases c and d separately (`-Cases c`, then `-Cases d`): c clears the room that d needs, so together d times out waiting for P1's enemies.

## Reading a result

- `run-report.ps1` first. **VERIFIED** means the script's checks passed; **FAIL** may be one unrelated check; **LOST** means the graphics driver ended it, and says nothing about the mod. **NOT EVIDENCE** means somebody found the run worthless and left a note in its folder. Do the same (`NOT-EVIDENCE.txt`, one paragraph why) when you find one: the next reader sees only VERIFIED otherwise.
- For a failure, decide whose it is before changing anything: the game, the mod, the test, the bot, or load. The answer is nearly always in the logs already. No second run until you can say what it would tell you.
- **Graphics driver errors** (`nvlddmkm` 13 or 153) freeze or crash a game on both PCs and on several driver versions. Cause unknown. A lost run counts neither way; repeat only the lost part. Three in a row on one item: do something else and tell the user. A crash without such an event is a real finding: look at the crash address in the Windows Application log. Of 25 separate driver-error moments in the 14 days to 2026-12-27, 6 had a ComfyUI output file within 10 minutes and 19 had none (ComfyUI jobs that saved no file are not seen); a 26th, at 09:50:44 that day, came with ComfyUI open. The cause stays unknown and other programs are no reason to wait.
- **The bot** climbs badly and cannot drop from a ledge. A room it cannot clear proves nothing about the mod.
- **Other GPU use** by the user is fine. Judge a run by its recorded frame times (`gpu.csv`), not by the fact that something else was running.
- Never loosen a limit or drop a check to get a pass.

## What step 05 taught

- A small method may be inlined into its callers in IL2CPP or .NET: a driver hook on it then does nothing. Count that the hook fired before judging what follows (`ServerSteam.Send` carries `NoInlining` for this).
- In a record line `at=` comes before the event's own fields; read the last one. Search logs with the fields in any order.
- Windows time sync can step the clock during a run (System log, Kernel-General 1). A gap in all three records at once is that.
- Do not stage hits of both players on one enemy: each swing walks the character about 0.3 units forward, so after three or four it has passed the enemy. Two runs were lost to that. The fight of case i brings every such situation by itself.
- End a case in a cleared room: Save & Quit is refused in an uncleared fight (S26) and the run fails at the stop.

## Developer commands

Written to a copy's `SpacewarTest/GameDriver/command.txt`, answered in `trace.log`. The table is in `docs/TESTING.md` under "Developer commands". `dev ...` needs an empty `combat-dev.txt` beside it. Every forced action marks the record: a death or clear after it is not natural and cannot count as one.

## When the user plays

1. Ask whether they are at the PC. Tell them what to do, what to watch for and about how long.
2. Do all the setup: server up, both players joined, in the right room. The bot plays P2.
3. Two equally large windows side by side, P1 on the left, P2 quiet (`NOAH_SANDBOX_HANDOVER=<folder>`, `NOAH_WINDOWS_ON_SCREEN=1` after their yes).
4. The room is frozen until they say go, and **the freeze also stops their Noah**. Tell them nothing will respond until then, or they will think the controller is broken.
5. No short time limit. Afterwards say when the screen is theirs again.

## Before a restart, or when stopping midway

Let the run finish through its own cleanup, check `status.ps1` (nothing running, copies restored), move anything needed out of temporary folders, and leave a `RESUME.md` in the step's evidence folder: proven with stamps, not proven, next command, state of each uncommitted file.
