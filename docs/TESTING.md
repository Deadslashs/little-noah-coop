# Testing the co-op mod on one PC

How the mod is tested: copies of the game on one PC, played by bots, filmed and logged. Everything here is **for testing only**.

**Current track.** Follow the [published roadmap](https://deadslashs.github.io/little-noah-coop-roadmap/#plan) and [third-instance design](PERSISTENT-SESSION.md#third-instance-v05x-b). The [v0.5.0-b checks](#server-acceptance-v050-b) use an isolated headless server and optional network stand-ins for server probes. Playable integration uses the [three-process setup](#three-process-setup) starting in v0.5.1-b. Older two-game tests used P1 as the world authority. Their evidence remains historical. Test drivers, bots, profiles and developer commands stay out of the release.

## Launcher package checks

From the game root in PowerShell 7, with the game closed, run the following after BepInEx has generated its interop assemblies. These checks require the .NET SDK with .NET 6 targeting support and the Windows .NET Framework 4.x compiler.

```powershell
./NoahCoopLauncher/Build.ps1
./NoahCoopLauncher/Test-Package.ps1
```

The build writes the launcher and `NoahCoop-<version>-Windows-x64.zip` under `NoahCoopLauncher/bin`. The check extracts the ZIP under `obj`, compares the generated version and SHA-256, checks a changed DLL with the same version and a different local version, then tests missing, duplicate and invalid files. It leaves the installed game alone.

For a separate Steam smoke test, follow the [local launcher setup](../README.md). Confirm the Development title, local version and disabled updates with `--dev`. Host or join and check the DLL hash is unchanged. Back up local work and close the game before testing normal release repair. Verify the restored hash against the package. The two-copy sandbox below uses its own start script and does not exercise the launcher UI.

## The setup

| Part | Where | What it does |
| --- | --- | --- |
| Two game copies | `SpacewarTest/Dual/Host` and `SpacewarTest/Dual/Guest` (full game copies, not in git) | Run side by side as player 1 (host) and player 2 (guest). |
| Launcher | `SpacewarTest/Start-Dual.ps1` | Installs the mod and the test driver into the copies, starts both games (and the server with `-Server`) and places the windows side by side. |
| Test driver | `SpacewarTest/GameDriver/` (`NoahTestDriver.dll`, a separate BepInEx plugin) | Gets both games into play, runs the bots and the test commands, writes `trace.log`. Only in the test copies. |
| Connection | `SpacewarTest/GameDriver/DualTransport.cs` | The two games talk over UDP on the PC itself (`127.0.0.1`, a random port), carrying the same messages as Steam would. `-SteamBridge` sends them through a Steam relay instead. |
| Fresh save | `SpacewarTest/FreshSave` (not in git) | The save both games start from. See [The fresh save](#the-fresh-save). |
| Server copy | `SpacewarTest/Dual/Server` | Created by `SpacewarTest/New-ServerCopy.ps1` for isolated headless tests. The earlier `Test-ServerSave.ps1` used the Host copy. Also the server in the [three-process setup](#three-process-setup). |

### Three-process setup

v0.5.1-b step 01. One command starts the server and both players' games, each from its own copy (`Dual/Server`, `Dual/Host`, `Dual/Guest`) with its own profile, save folder and logs. The code is in `SpacewarTest/ThreeGames.ps1`.

```powershell
pwsh -NoProfile -File SpacewarTest\Start-Dual.ps1 -Server -Candidate
```

It prints the run's session ID. Stop that run with:

```powershell
pwsh -NoProfile -File SpacewarTest\Start-Dual.ps1 -Stop <session>
```

| Option (with `-Server`) | Effect |
| --- | --- |
| none | Both players start from `-SeedSave` (default `FreshSave`). The server starts first from P1's save, and both games start once it reports ready. |
| `-Tutorial` | P1 starts a new file while the server waits for it. P2 is held until the server is ready, then starts from the seed save. The command keeps waiting while P1 plays (`-ReadyTimeout <seconds>`, default 1800). |
| `-EarlyJoin` | P2 starts before the server is ready, for rejection tests. It still waits for the server's Steam login: a game started before that can keep the server out. |
| `-FailLaunch Server\|Host\|Guest` | Makes that launch fail. The server gets a wrong template hash; a player's process is closed as it starts. |
| `-Session <guid>` | Choose the session ID, for scripts. |

- **The run's record.** `SpacewarTest/runs/three-<session>/` (not in git) holds `run.json` (processes, builds, startup order, save hashes), `events.log`, and after the stop each game's logs and a copy of its saves. The record is updated after every step, so `-Stop` also works if the launch command was killed.
- **Cleanup.** A failed launch and `-Stop` stop only the processes recorded for that run, matched by process ID and exact start time. The logs and saves are captured first, then the run's test profiles and playthrough ID are removed.
- **Save folders.** A player's game must confirm its own save folder before the launch goes on. Otherwise the run is stopped.
- **Not connected yet.** The players' games do not talk to the server until steps 04-06. They still use the prototype's direct link to each other.

`EnemyReplication.ps1` compares the server with each player's game since [v0.5.2-b step 02](#v052-b-step-02-compare-the-three-enemy-lists). Still to do in v0.5.2-b: run `Test-Pose.ps1` and `Test-Events.ps1` through the server (see [Animation, facing and visibility](#animation-facing-and-visibility-v052-b)).
### Testing the launcher

Run `Test-LauncherUnits.ps1`, `Test-Launcher.ps1` and `Test-Watchdog.ps1` from `SpacewarTest/Scenarios` without a build path to rebuild the redesigned launcher from the checkout. The UI and watchdog scenarios stage the launcher, plugin and test driver together in `NoahCoopLauncher/obj/launcher-tests`. The offline checks use the package build directly. Run the offline checks with Windows PowerShell 5.1.

The scenarios reject the installed launcher and builds without the roadmap theme. For a specific candidate, pass `-BuildDirectory` with the required files. The three-process startup scenario still launches the games directly.

Every launcher build reads the published roadmap. The development title shows the active milestone, the last consecutive step at 100% (or Complete), and the Git revision. A plus sign indicates tracked local changes. Offline builds identify the local roadmap snapshot or report unknown progress. Rebuild after publishing a step. The release updater and package filenames keep the numeric plugin version.

The launcher reads eight images and two fonts from the installed Steam game’s UI bundle. It checks the bundle before decoding and stores only the required data under `%LOCALAPPDATA%\NoahCoop\Menu`. A damaged cache is rebuilt. The package contains no game assets. An unsupported game build without a valid cache uses Steam artwork and system fonts. After building, run `SpacewarTest/Scenarios/Test-LauncherTheme.ps1` in Windows PowerShell to check the installed bundle, cache recovery, pixel hashes, font families and version parser without starting a game.

### Launcher options

```powershell
pwsh -NoProfile -File SpacewarTest\Start-Dual.ps1 -Restart -Candidate -God -SeedSave SpacewarTest\FreshSave
```

| Option | Effect |
| --- | --- |
| `-Candidate` | Use the mod just built (`NoahCoop\bin\Release\net6.0`) instead of the installed one. |
| `-Restart` | Close test games that are already running first. |
| `-SeedSave <folder>` | Copy that folder's `.sav` files into this session's save folder and load them. Without it, both games start a new file (tutorial). |
| `-God` | Both Noahs are healed back to full every frame, so long tests don't end in death. |
| `-SteamBridge` | Route messages through Steam instead of the local UDP link. |
| `-ArrangeOnly` | Only put the running windows side by side again. |

Each launch is a new session: a new session id, its own save folder `Dual/<Role>/TestSaves/<session>`, and the same dungeon seed in both games.

### Building

The .NET 8 SDK builds both plugins. `-p:SkipDeploy=true` keeps the build out of the installed game.

```powershell
dotnet build NoahCoop\NoahCoop.csproj -c Release -p:SkipDeploy=true
```

```powershell
dotnet build SpacewarTest\GameDriver\NoahTestDriver.csproj -c Release -p:SkipDeploy=true
```

Then launch with `-Candidate`.

## The real save is never touched

The test games save only into `Dual/<Role>/TestSaves/<session>`: the driver points the game's save folder there before the game reads it. The real save in `%USERPROFILE%\AppData\LocalLow\Cygames, Inc_\Little Noah_ Scion of Paradise` is only ever copied from, never written. After installing a new mod build, the real save's file hashes are compared with a stored list to confirm nothing changed.

## The fresh save

Both games start from `SpacewarTest/FreshSave`, so both players are equal and nothing extra affects a test: level 1, no passives, no skills, no Lilliputs, no gold, no town upgrades. The summon stone story and its first Lilliputs are already done.

How it was made: a new game, played through the tutorial and the summon stone dialog (no scripted skipping: it jammed the dialog), then the driver's `town` command to end the tutorial the game's own way, then saved in town.

On this file the airship isn't repaired. A run starts from the stone platform to the right of the town start: walk right, press A at the platform to open the world map, then right to Floating Ruins.

## Talking to a running game

Each game reads commands from `Dual/<Role>/SpacewarTest/GameDriver/command.txt`, checked every 0.2 s; the file is deleted once read. Everything the driver does or reports goes to `trace.log` in the same folder.

### Driving a Noah

| Command | What it does |
| --- | --- |
| `pad x y ms [buttons]` | Hold a stick direction (`-1`, `0`, `1`) and buttons for a time. Buttons: `A B X Y L1 R1 L2 R2 DPadDown Plus Minus`. |
| `seq x y ms [buttons]; x y ms [buttons]; ...` | Several pad steps back to back, frame-accurate. Example: `seq 1 0 14000; 0 0 300 A` walks right for 14 s, then presses A. |
| `follow <seconds>` | Bot: follow the other Noah, jumping and double-jumping over gaps and up ledges. |
| `clear <seconds> [stay\|assist]` | Bot: fight every enemy in the room. `stay` keeps to the current spot, `assist` stays near the other Noah. |
| `pull` | Move every live enemy in the room next to my Noah (for enemies the bot can't reach). |
| `drop` | Put my Noah 20 units below where it stands, as if it fell out of the room (tests the fall rescue). |

### Moving through the game

| Command | What it does |
| --- | --- |
| `start`, `new`, `difficulty`, `hard`, `notice` | Title menu, save slot, difficulty and autosave notice. The driver runs these by itself at startup. |
| `town` | End the tutorial the game's own way, landing in town. |
| `nextroom` | Ask the game for a normal room change to the next room of the stage, as a door would. |

### Reports (written to `trace.log`)

| Command | Reports |
| --- | --- |
| `status` | The other Noah's position, facing and animation, and game timing. |
| `players` | Every player controller and character, the game's and the mod's. |
| `enemies` | Enemy and boss objects with their 128-bit sync ID, position, HP and death flags. The driver uses WorldSync.HandleKey on the current character handle. A dash means no binding was found. |
| `items` | Every object in the room: chests, items, gimmicks, with their state. |
| `breakables` | Breakable objects in the room. |
| `cleared` | Whether the room is cleared and its challenge done. |
| `gold` | Gold and the town chicken's state. |
| `coins` | Which Noah collects coins. |
| `pose` | My Noah's and the other Noah's model tree and facing. |
| `skin`, `skin <id>` | The skin worn; or put on a skin (unlocking it in this test copy). |
| `starters` | The game's table of starting Lilliputs. |
| `passivedata` | The game's values for loot, gold, mana and potion passives, and the perks that grant them. |
| `ui`, `fonts` | Every visible text, and the fonts it uses. |
| `frame` | Save a screenshot from inside the game as `current.png`. |

### Debugging

| Command | What it does |
| --- | --- |
| `spawngold me\|remote <amount>` | Drop coins at a Noah through the game's own coin spawner. |
| `cutin <text>`, `msgwin <text>` | Show text in the game's info banner or message window. |
| `deathtest <mode>` | Run the game's death action on enemies stuck dead but still moving. |

More commands are planned: see [Speeding up development](#speeding-up-development).

## How a test runs

A test is a PowerShell script that launches both games, sends commands to each, and watches the result.

1. **Launch** from the fresh save, usually with `-Candidate -God`.
2. **Drive:** send `seq` steps to walk to the run, then `follow` and `clear` to let the bots play through rooms.
3. **Film both windows** through every event: side-by-side captures 4 to 6 times a second (PrintWindow, so the windows don't need to be in front). Each capture first checks that both games are still responding, and stops the test if one froze.
4. **Compare both games** at intervals: the same room, the same live enemies (by sync id) and the same chests. A difference triggers extra pictures.
5. **Read the results:** the frames in order, not only the logs. Logs miss things that are plain on screen, such as a chest that is visible but shouldn't be.

### Logs to read afterwards

| Log | Where | Contains |
| --- | --- | --- |
| Mod log | `Dual/<Role>/BepInEx/LogOutput.log` | The mod's own lines: `[world]`, `[spawn]`, `[loot]`, `[show]` and so on, and any exceptions. |
| Driver log | `Dual/<Role>/SpacewarTest/GameDriver/trace.log` | Commands received and their reports. |
| Unity log | `Dual/<Role>/Player-<Role>.log` | The game's own log, including crashes. |

A test passes only with **0 exceptions** in every mod log: both games', and the server's on the third copy.

### Test scripts

The test scripts are in `SpacewarTest/Scenarios/`. Each one launches both games from the fresh save and walks into a run (unless given `-NoLaunch`), then prints what it found. Pictures and copied logs go to `SpacewarTest/Results/<test>` (not in git).

Every script except the v0.5.0-b ones was written for two games, with P1's game running the world. Their results describe that setup. On the third copy each must be rerun through the server, using the [three-process setup](#three-process-setup).

```powershell
pwsh -NoProfile -File SpacewarTest\Scenarios\Test-Spawns.ps1 -Seconds 150
```

| Script | Checks |
| --- | --- |
| `Test-Spawns.ps1` | Bots clear rooms while the script compares live enemy IDs, names, HP and chests. Flagged snapshots are diagnostic because the games are sampled in sequence. Use the controlled checks below for server-only spawning. |
| `Test-RoomClear.ps1` | Both games agree on when a room is cleared, and on its chest. |
| `Test-Leave.ps1` | Leaving a room together: the guest follows, the host walks to the exit. Filmed. |
| `Test-Events.ps1` | The summon stone from each side, facing, attacks both ways, and the "gather together" banner. Filmed. |
| `Test-Effects.ps1` | Effects of the summon stone and of each Noah's swings show in both games. Filmed. |
| `Test-Pose.ps1` | Both Noahs facing each way, running, jumping and attacking, with model-tree reports. |
| `Test-Fliers.ps1` | Every live enemy's position in both games every 2 s, to spot enemies stuck in walls or ledges. |
| `Test-Stages.ps1` | A long play-through (up to 35 minutes): stage, room, kills, gold, refused exits and fall rescues every 30 s. |
| `Test-SteamServer.ps1` | v0.5.0-b: the server's anonymous Steam login next to P1's signed-in client under Little Noah's App ID, with messages both ways, in both startup orders; the server stays signed in after P1's client closes. Evidence in `SpacewarTest/Evidence/v0.5.0-b-steam/` (Steam IDs masked). |
| `Test-ServerSaves.ps1` | v0.5.0-b: for an early save (`SpacewarTest/FreshSave`) and P1's current save, the server loaded with the whole save and the server seeded from it must log the same world report (`NoahCoop/ServerWorld.cs`: story phase, the stages each step of each world-map dungeon offers or locks, the triggers the world allows). Then the seeded server crosses `-Stages` stage ends (the driver's `nextstage`, standing in for the players choosing a route; up to the final stage), each must settle with a room checkpoint, story scenes must pass with nobody at the controls, and after a stop as in a crash it must come back in the stage and room it reached with the same next routes. Checks P1's real save unchanged and 0 exceptions. `-Save early|p1|both`. Evidence in `SpacewarTest/Evidence/v0.5.0-b-saves/` (logs only). |
| `Test-LobbyServer.ps1` | v0.5.0-b: the real server (as in `Test-HeadlessServer.ps1`, no seed) and two stand-ins from `SpacewarTest/SteamServerTest`. `lobby` stands in for P1's game: a friends-only lobby with 2 slots, pointed at the Steam ID the server writes to `NoahServer-steam.txt` in its profile. `join` stands in for P2: it knows only the lobby ID, finds the server through the lobby and must get the server's answer. The server is then stopped as in a crash and started again; it must come back with a new Steam ID, the lobby must be pointed at it, and a second join must reach it. Checks that the server is never a lobby member and a slot stays free for P2, P1's real save unchanged, 0 exceptions. On one PC both stand-ins use P1's account. Evidence in `SpacewarTest/Evidence/v0.5.0-b-lobby/` (Steam IDs masked to their last 4 digits). |
| `Test-ThreeGames.ps1` | v0.5.1-b step 01: the [three-process setup](#three-process-setup). Forced launch failures next to an unrelated process, an early join, a seeded run and a tutorial run. `-Part Failures,Early,Seeded,Tutorial`. Evidence in `SpacewarTest/Evidence/v0.5.1-b-setup/` (logs only). |
| `Test-LauncherHosting.ps1` | v0.5.1-b: Join friend and Host Co-op from the real launcher window, with P1's game opened by it; repeated clicks, a failed start and an occupied session. Evidence in `SpacewarTest/Evidence/v0.5.1-b-hosting/`; pictures in the ignored `SpacewarTest/runs/`. `-Part Tutorial` hosts while P1 is already playing the introduction; evidence in `SpacewarTest/Evidence/v0.5.1-b-tutorial/`. `-Part Lobby` leads P1's lobby to the server and lets a second game find it; evidence in `SpacewarTest/Evidence/v0.5.1-b-lobby/`. `-Part Access` checks who the server lets in; evidence in `SpacewarTest/Evidence/v0.5.1-b-access/`. `-Part Slots` brings both games into the world; evidence in `SpacewarTest/Evidence/v0.5.1-b-slots/`. `-Part Start` checks that only P1 starts runs; evidence in `SpacewarTest/Evidence/v0.5.1-b-start/`. |
| `Test-LobbyPanel.ps1` | v0.5.1-b: pictures of the in-game lobby panel in one real game, without asking Steam for anything. `-Art <regex>` lists the game's menu sprites in memory. |
| `Test-Readiness.ps1` | v0.5.1-b step 03: each readiness condition fails alone, before the first ready and after it. The server must stay unready and answer no hello. Evidence in `SpacewarTest/Evidence/v0.5.1-b-readiness/`. |
| `Test-ServerSave.ps1` | v0.5.0-b: one copy without graphics, from the fresh profile, to town and the first dungeon, stopped as in a crash, then reloaded from its own save; checks the stage and room match and P1's real save is unchanged. Evidence in `SpacewarTest/Evidence/v0.5.0-b-save/`. |
| `Test-HeadlessServer.ps1` | v0.5.0-b: the mod's server mode (`-noah-server`) in the server's own copy (`SpacewarTest/New-ServerCopy.ps1`, Unity audio disabled). Run 1: a fresh profile seeded with P1's world data only, then town and Floating Ruins with no test commands, one room change (the driver's `nextroom`, standing in for a player), stopped as in a crash. Run 2: same command line; must load its own save, not seed again, and return to the room it reached. Checks no audio session or Windows audio library in the server process, P1's real save unchanged, P1's personal data not copied, 0 exceptions. Also checks, in both runs, the anonymous Steam game-server login (its own ID, account type 4); that the dungeon started is one the world progress opened (`d0001`); that the next route choices are the same after the restart; and that the server's Noah has its colliders off. The recorded prototype run marked tutorials seen in its isolated world to suppress prompts. Retain that suppression for the isolated server. Test each player’s native completion separately under S18–19. `-Tour` then visits every other room of the stage (the rooms that would show tutorials included), and each must settle and get a room checkpoint. `-NoSeed` skips the seed. Evidence in `SpacewarTest/Evidence/v0.5.0-b-server/` (logs only, no saves). |

Building blocks:

| Script | Does |
| --- | --- |
| `Start-Run.ps1` | Launch both games from the fresh save and walk the host into Floating Ruins. |
| `Send-Command.ps1 -Role Host\|Guest -Action '<command>'` | Send one driver command. `-Frame` saves a screenshot from inside the game. |
| `EnemyReplication.ps1` | Compares the enemy reports of two games from the same room (IDs, names, HP, missing or extra enemies), and the server's list with both players' (v0.5.2-b step 02). Used by `Test-Spawns.ps1` and the combat sandbox. |
| `Common.ps1` | Shared helpers: send commands, read logs, wait for a phase, film both windows, stop on a frozen game. |

One-off repros for bugs that are already fixed (early gold experiments, a skin bug, the original fall) were not kept.

## Speeding up development

Most of a test's time goes into getting to the right spot: walking to a run, finding the right room, waiting for the right enemy. The aim is to cut that down to commands.

**Already saving time**

| Tool | Saves |
| --- | --- |
| Fresh save | No new game or tutorial before each test; both players start equal. |
| `-God` | Tests don't end early in a death. |
| `nextroom` | Room changes without walking to a door. |
| `pull` | No chasing enemies around ledges the bots can't reach. |
| `follow` and `clear` bots | A whole room played with no one at the controls. |
| Comparing both games by script | Differences found and photographed automatically instead of watched for. |
| `-Candidate` with `SkipDeploy` | Test a new build without touching the installed mod. |
| [Test scripts](#test-scripts) | Rerun any past test with one command after a change. |

**Planned**

| Tool | Saves |
| --- | --- |
| Jump to any room | Go straight to a boss, a shop or a problem room instead of playing up to it. |
| Spawn chosen enemies | Repeat an enemy bug (a flier in a ledge, a fast enemy) on demand. |
| Give passives, items or gold, and `passives` | Gold and passive tests without playing until a passive drops. |
| Freeze or clear a room | Hold a moment still to inspect it, or skip a fight. |
| Lag and message loss on the local link | Test bad connections without a second PC. |
| A short check run after every build | Launch, play a few rooms, compare both games, report pass or fail, so a regression shows up straight away. |
| [Three-process setup](#three-process-setup) | Run every test through the server with one command, instead of the two-copy rig. |

## Limits of the one-PC test

- Both games are on one PC, so the connection is near-instant. Lag and lost messages need a real two-PC session, or the planned lag option above.
- The bots are slower and clumsier than people: they take longer to close a gap, and some ledges need `pull`.
- Each game has its own camera, so the same moment can look different in the two windows even when both games agree.
- A playable integration sandbox from v0.5.1-b runs three copies of the game on one PC (two players and the server). That is heavier than the real setup, where P2's copy runs on another PC, so judge CPU, memory and frame times on the real setup too.

## Before each milestone is done

**Sandbox verification completes each development milestone.** Use only its own prerequisites and earlier work. The server milestone uses one isolated game with controlled inputs and server probes. Playable integration from v0.5.1-b uses P1, P2 and the server on separate profiles. A second physical PC is optional during development and required before release.

| Status | Evidence |
| --- | --- |
| Planned | Work is queued. |
| In development | Implementation is underway. |
| Implemented | The code is in place. Verification is pending. |
| Sandbox verified | The milestone passed its [acceptance criteria](PERSISTENT-SESSION.md#8-milestones) in its assigned setup. Development can proceed. |
| Real-world verified | Two people on separate PCs also confirmed the behavior on the recorded build. |

Record build, date, startup order, scenario, expected and actual results, evidence and coverage gaps. Compare relevant logs and save hashes. For playable integration, inspect both windows and all three logs. Include simulated latency settings when applicable. A clean exception count alone cannot establish a pass.

For playable integration, a room change needs the same remote Noah to stay through a full stage, with no despawn or respawn, on both players' screens. Check the actor logs as well as the visuals. A single successful transition is insufficient.

A feature that passed before 2026-12-14 on two games ("Earlier prototype" on the road map) counts only after it passes again through the server. Apply the [third-copy checks](#third-copy-checks-v05x-b) as each feature becomes available.

## Third-copy checks (v0.5.x-b)

Record the build, startup order, participating processes and save integrity. Use the isolated server, controlled inputs and server probes for v0.5.0-b. Record all three processes and compare all three saves for playable integration.

### Server acceptance (v0.5.0-b)

Follow the [17 steps in Now](https://deadslashs.github.io/little-noah-coop-roadmap/#plan). Record prototype passes separately and keep any failed or unverified behavior visible. Network stand-ins may probe server readiness, login and transport. Playable admission, participant lifecycle, multiplayer pauses and combat, story synchronization, payouts and live re-entry have their own milestones.

| Area | Required evidence |
| --- | --- |
| Native behavior (S01–03, S10, S26–27) | Compare isolated native Save & Quit, Give Up and direct server saves. Check the native save-parameter update, allowed locations, room and seed, position, gear, HP, potions, unopened and opened chests, uncollected drops, enemies and bosses. Record restrictions and outstanding interactions before settling suspension timing. |
| Startup (S02, S04–05, S09, S17–19, S23, S37) | Test fresh and existing profiles, unreadable or corrupt seeds, tutorial waiting, a missing Steam dependency and unknown dialogs. Verify the server reports unready and declines probes before readiness. Test duplicate launches, stale locks and restart after verified termination. In normal hosting, keep the server in town until an explicit start command. Test unattended entry separately under S10. |
| Checkpoints (S06–08, S20, S29–31, S36, S44) | Validate room, boss and stage checkpoints, two rotating generations and a stage backup. Force SaveGame failure, verification failure and termination between writes. A new room record must never point at an older world save. Check three retries, approval for stage rollback through the host launcher, recovery prompts and damaged-data retention. Test slot switches, replaced identities, version mismatch and preservation before migration. |
| Process lifecycle (S11, S21–25) | Distinguish intentional waits from hangs. Exercise the empty-session timer with a controlled inactivity signal, including the initial waiting exception, default timeout and unlimited mode. Test automatic recovery, three failed restarts, manual launch, tray behavior and confirmed Stop Hosting. Verify no watchdog relaunch after suspension, abandonment, timeout or normal shutdown. |
| Steam service (S32) | Verify server login, loss of Steam service, automatic server reconnection and the newly reported Steam ID. Use transport probes or stand-ins as needed. Client links, lobby recovery and access policy follow in v0.5.1-b. |
| Independent completion (S03, S10, S28) | Demonstrate one full stage, confirmed boss defeat, next transition, restart and recovery with unchanged original player saves. Controlled inputs are permitted. Route skipping alone fails the boss check. Record CPU, memory and responsiveness at native timing. |

**Rollback authorization (S44).** With two invalid room checkpoints and a valid stage backup, test recovery through the host launcher. Confirm that a restart, timeout or missing approval preserves every recovery file and leaves the backup unapplied. Only explicit P1 approval permits rollback.

**Run starts and tutorial windows (S02, S10, S18–19).** Keep the unattended entry scenario in `Test-HeadlessServer.ps1`. In a separate normal-hosting test, wait past the automatic start window, issue a controlled start, return to town and verify a second command is required in the same world. Verify developer automation cannot start a normal run. Check that suppressing server tutorial windows leaves personal saves unchanged and cannot satisfy the host completion check. Verify guest eligibility in v0.5.1-b.

**Save risks to reproduce.** The reviewed prototype server logs contain 99 room checkpoint entries reporting success. No failed seed read or false save result was recorded in those logs. These entries do not verify the following failure paths.

- **Initialization (S04–05).** Distinguish the in-memory initialization state from the persistent `NoahServer.txt` marker. Try missing, corrupt and unreadable source files. Verify that no dungeon starts, no marker certifies a failed import and no recovery data changes. Retry with a valid source. Restart and confirm the validated world loads without reseeding.
- **Room persistence (S06–07, S36).** Determine what the native `SaveGame` return value guarantees. Force a refusal and an interrupted write separately. Compare the previous and current save, room metadata and in-memory room tracking. Confirm the previous valid pair survives, the same room can retry without a room change and a restart restores the correct seed and location. Verify the replacement before retiring a valid generation.

### Story phase investigation (v0.5.0-b)

**Step 01 · Investigation complete.** The four checks cover menu and trigger inspection, world reports, paired story progression and the native sequence after the boss death handler. Step 06 owns safe handling of unfamiliar prompts and the timeout fallback. Step 14 must demonstrate an uninterrupted stage with a boss defeated by damage. Resolve the S48 scene and credit interaction before implementing it in v0.5.3-b. **Recheck · 16 December 2026.** The route and trigger comparison predated the native phase initialization, so `Test-ServerSaves.ps1 -Save both -Stages 15` was rerun on build 2A4C2D1DF118: whole and seeded world reports matched for both saves (16 steps, 333 triggers), all 15 stage ends crossed, restart in the same room with the same routes, 0 exceptions, original saves unchanged ([evidence](../SpacewarTest/Evidence/v0.5.0-b-saves/20261216-044408/)). The story and boss checks were not rerun: nothing they depend on changed after they passed.

**Step 01 regression.** For both the early and advanced profiles, compare a native load of an isolated full save with server initialization from the same source. Follow the same route through `stg_0102_n` and the relevant area 2 miniboss room. Extend the full-save comparison beyond the initial world report.

Use the prepared server copy with desktop Steam running and all game instances closed. From the repository root, build without deploying to the player's installation. Run each command only after its predecessor succeeds.

```powershell
dotnet build NoahCoop -c Release -p:SkipDeploy=true
dotnet build SpacewarTest/GameDriver -c Release -p:SkipDeploy=true
pwsh -NoProfile -File SpacewarTest/Scenarios/Test-StoryPhase.ps1
```

The [story test](../SpacewarTest/Scenarios/Test-StoryPhase.ps1) uses an isolated game per run. It copies slot 00 and the system save for the full-load control. It seeds a separate early profile from a read-only copy of the same slot. The [test driver](../SpacewarTest/GameDriver/StoryAudit.cs) overrides the proposed dungeon seed only when the story test explicitly requests it in server mode. Read the effective seed in the driver trace. Both paths use route option 0. The script checks source hashes and restores the prior test plugins. Retain only filtered logs in the evidence folder. Never commit copied profiles.

1. At initialization, room entry and each scene boundary, compare current and pending phases, the resolved phase row and its flag, registered trigger IDs, actual event IDs and boss-clear counters. Check whether the resolved row or triggers still belong to the starting profile.
2. Compare the observed 10030 → 10040 and 10100 → 10110 changes against each profile's own native baseline. Trace any discrepancy before proposing a fix. Record whether another native trigger explains the change. Verify the original saves remain unchanged.
3. **S48, native boss defeat and story timing.** On an isolated profile, trace a real boss defeat through the first mandatory scene. Record the order of room clearance, reward generation, boss counters, story flags and scene activation. Determine whether native victory and the scene can be separated safely. Record limitations and preserve the later integration checks.


**2026-12-15 · [Paired sandbox check passed](../SpacewarTest/Evidence/v0.5.0-b-story/20261215-173917/steps.log).** Build 68258659B668 with driver E4230F50CDD4, one headless game at a time. The earlier [baseline](../SpacewarTest/Evidence/v0.5.0-b-story/20261215-173114/steps.log) exposed stale phase triggers on the advanced profile. After native phase initialization, the seeded and full-load sequences matched across all 28 advanced and 30 early samples. Both source profiles retained identical save hashes. No normal game deployment.

| Profile | Expected from full load | Observed after seeding |
| --- | --- | --- |
| Advanced | [No early scene. Play sev0120 in the area 2 miniboss room](../SpacewarTest/Evidence/v0.5.0-b-story/20261215-173917/p1-whole.log#L80) | [25 pages, 10100 → 10110 in the correct room](../SpacewarTest/Evidence/v0.5.0-b-story/20261215-173917/p1-seeded.log#L81) |
| Early | [Play sev0040 in stg_0102_n and sev0050 at the area 1 miniboss](../SpacewarTest/Evidence/v0.5.0-b-story/20261215-173917/early-whole.log#L24) | [17 then 18 pages, 10030 → 10040 → 10050](../SpacewarTest/Evidence/v0.5.0-b-story/20261215-173917/early-seeded.log#L22) |

These runs exercise scene selection on freshly seeded worlds. Existing checkpoints with previously advanced story flags were not migrated. Trace actual post-defeat timing during the controlled stage in step 14. The test does not certify S17 menu safety.

**Counter format.** Story-test logs from before commit 204d5f3 (15 December 2026) list only `Clear_Bos*` counters; later logs list every `Clear_*` counter, including minibosses such as `Clear_Kng0`. The shorter lists in older evidence are a format difference, not missing data.

**15 December 2026 · S48 boss trace.** The [boss scenario](../SpacewarTest/Scenarios/Test-BossDefeat.ps1) runs an isolated whole save with a fixed seed and uses stage jumps to reach the target. The hit entry left HP unchanged. Manually adding incomplete hit data to the queue caused two crashes and was removed. The retained fallback sets HP to zero and calls the native death handler with the server Noah as the source. The following results cover the sequence from that handler onward.

| Boss | Order after the defeat (time from the defeat) | Evidence |
| --- | --- | --- |
| Area 2 miniboss, King (`stg_0203_nb_01`, first mandatory scene after it: `sev0130`) | Boss removed at once; game state `WaitTime` for 3.0 s; scene `sev0130` starts at +3.03 s (32 pages, pressed through in 5.0 s); scene ends at +9.9 to +10.0 s; `PhaseUpdate` 10110 → 10120 within 5 ms; room cleared and `Clear_Kng0` 3 → 4 within 10 ms of that. Same order and times in both runs. | [run 1](../SpacewarTest/Evidence/v0.5.0-b-boss/20261215-181731/steps.log), [run 2](../SpacewarTest/Evidence/v0.5.0-b-boss/20261215-182134/steps.log) |
| Area 1 miniboss, King, first-ever clear (`stg_0103_nb_01`, early save `SpacewarTest/FreshSave` with `-Save early`, story phase 10050, `Clear_Kng0` 0) | Same order: boss removed at once; `WaitTime` 3.0 s; scene `sev0060` starts at +3.03 s (24 pages, pressed through in 5.5 s); the scene's own flag `sev0060` turns on as it ends, at +9.9 to +10.1 s; `PhaseUpdate` 10050 → 10060 within 7 ms; room cleared and `Clear_Kng0` 0 → 1 within 12 ms of that. Same in both runs. | [run 1](../SpacewarTest/Evidence/v0.5.0-b-boss/20261215-200914/steps.log), [run 2](../SpacewarTest/Evidence/v0.5.0-b-boss/20261215-201231/steps.log) |
| Area 2 last boss (`stg_0205_nb_01`, control) | Death animation; boss removed at +3.8 s; room cleared and `Clear_Bos2_5` 0 → 1 in the same 6 ms. No scene, phase unchanged. | [control](../SpacewarTest/Evidence/v0.5.0-b-boss/20261215-180933/steps.log) |

Rewards: the room's chest (a rare chest after the King, a big chest after the last boss) is placed when the room loads, not at the defeat, and stays closed with nobody there. Gold dropped after the defeat and was refused by the server's own Noah (6 to 17 coins per run). Both stages were left with `nextstage 0` and the next stage settled. P1's original saves unchanged, 0 mod errors, no personal data in the evidence.

Findings for S48: natively the story boss's victory is split: the boss is gone at the defeat, but the room clearance, the boss-clear counter and the story phase all change only after the mandatory scene ends. Holding only the scene, as S48 option A plans, would therefore also hold the room's clearance and the boss credit unless the scene is separated from them; the native order offers no point between them. A first-ever clear (early save, counter 0 → 1) follows the same order as a repeat clear. Not traced: a defeat by real damage (step 14), rewards picked up by a player (v0.5.3-b payouts), and the scene's own duration with graphics (pages pressed through here).

**16 December 2026 · Step 01 regression checks.** Run `pwsh -NoProfile -File SpacewarTest/Scenarios/Test-BossTrace.ps1` to replay the five recorded traces and rejection cases without launching a game. For a fresh first-clear run, use the isolated setup above and `pwsh -NoProfile -File SpacewarTest/Scenarios/Test-BossDefeat.ps1 -Save early -Boss stg_0103_nb_`. The other supported cases use `-Save p1` with `-Boss stg_0203_nb_` or `-Boss stg_0205_nb_`. These fixtures require the recorded progression and boss variants.

The driver requires the explicit `-noah-boss-audit` launch option, both story and boss audit flags and a dedicated profile in the isolated server copy. The old enemy environment variable alone has no effect. The driver authorizes enemy turns and `bosshit` together. No player slot is created. The [trace assertions](../SpacewarTest/Scenarios/Assert-BossTrace.ps1) check the target encounter, death, expected event and phase order, counter increment and room clearance before a stage jump. The live script additionally requires save isolation, a successful checkpoint in the following stage, unchanged source saves and clean logs. Inspect loot separately. Earlier trace-only PASS labels describe the historical runner.

**Observed on 16 December.** PowerShell 7 accepted the five historical runs and a synthetic lethal hit, and rejected all 17 altered traces. In the [fresh isolated run](../SpacewarTest/Evidence/v0.5.0-b-boss/20261216-035612/steps.log), the hit left HP unchanged. After the fallback, the [trace](../SpacewarTest/Evidence/v0.5.0-b-boss/20261216-035612/trace.log) showed scene `sev0060`, phase 10050 → 10060 and the first King clear. The [server](../SpacewarTest/Evidence/v0.5.0-b-boss/20261216-035612/server.log) saved a checkpoint in `stg_0104_n`. No mod errors appeared and original save hashes matched.

### Menu inspection (S17, step 01)

| Path | What the evidence supports | What still needs verification |
| --- | --- | --- |
| Title and load | The server advances the title and selects a usable isolated slot. | A fresh-file dialog is clicked by type before difficulty selection. Inspect its identity and choices before approving automatic responses. |
| Tutorial windows | [Room tours](../SpacewarTest/Evidence/v0.5.0-b-server/20261214-034442/server-run1.log) exercised the native tutorial exit handler. Closing a window alone can leave the game in the menu state. | Keep server display suppression separate from actual player completion. Never dismiss a required player interaction on the server's behalf. |
| Notices and generic dialogs | The installed game exposes menu IDs, dialog text and handlers. The prototype calls OnClick for auto-save notices and generic dialogs, and Close on several other recognized classes. | A class name alone cannot authorize an action. Verify the exact prompt and handler. Require a safe wait and host resolution for an unfamiliar prompt. Unknown menu logging currently identifies the room only. |
| Story dialogue | The server advances displayed pages using the native next-page action. | Its 60-second fallback sets the skip flag regardless of whether skipping is allowed. Exclude any run using that fallback from story evidence. |

### Native Save & Quit (S25–27, step 02)

**16 December 2026 · Verification follow-up.** Step 02 investigates what the game saves. It does not certify server recovery. The [live script](../SpacewarTest/Scenarios/Test-SaveQuit.ps1) now checks the isolated path on each launch, backs up sandbox logs, commands and plugins, checks save hashes, and evaluates the evidence with [case-specific assertions](../SpacewarTest/Scenarios/Assert-SaveQuit.ps1). A historical probe PASS only meant that it collected logs. The current driver refuses disabled suspension and has no forced press.

Run `pwsh -NoProfile -File SpacewarTest/Scenarios/Test-SaveQuitTrace.ps1` for offline replay and rejection tests. For fresh tests, build both Release projects with `-p:SkipDeploy=true`, close the game, leave Steam running and run `pwsh -NoProfile -File SpacewarTest/Scenarios/Test-SaveQuit.ps1 -Case Room -Save p1`. Repeat with `-Save early`. Use the isolated server copy only. The default Room case stays in the start room so both profiles can be tested under the same conditions. The older crystal-room sample remains the independent check of non-entrance room identity.

- **VERIFIED** means the case met its specific assertions. Combat requires an actual disabled button in an uncleared fight. A refused press in another case is a failure.
- **SEED_RESET** means the position, facing, accessory and numeric save comparisons succeeded, but both live dungeon seed readings were zero without the room file. This records native behavior for Step 09. It cannot certify recovery of the server seed.
- **RECOVERY_DEFECT** identifies a verified native sequence followed by the known empty direct boss room or a Give Up reload waiting at results. The live command exits nonzero. A changed outcome requires review. Missing evidence, save-integrity failures and unexpected results also fail the command.

**Controlled position and gear test.** The isolated driver inserts an unused accessory from the game's own item table into the battle accessory list. This tests persistence independently of earning a pickup. Moving across the start room in a preliminary trial triggered a summon screen, so the final test stays on the entrance side and requires free play before opening the system menu. Compare the live pose before and after saving with the serialized position, using 0.01 units of tolerance. Compare the dungeon seed and all three numeric components of each listed stage seed across files. Older dumps printed only the type name for those stage seeds.

**Fresh evidence · NoahCoop CCDA552060CD and driver A2187ED3DE0B.** Both [P1](../SpacewarTest/Evidence/v0.5.0-b-savequit/20261216-162800/steps.log) and [early](../SpacewarTest/Evidence/v0.5.0-b-savequit/20261216-163046/steps.log) moved from X = −2 facing right to X = −1.25 facing left with `acc_0010`. Both native reloads restored the changed coordinates, facing and accessory. Both earlier checkpoints restored the original pose and empty accessory list. Each pair of files matched on all 22 stage seeds and the dungeon seed (858560822 on P1, 273336065 on early). Both runs reported SEED_RESET. The [early combat rerun](../SpacewarTest/Evidence/v0.5.0-b-savequit/20261216-162954/steps.log) confirmed the disabled button. The [preliminary trial](../SpacewarTest/Evidence/v0.5.0-b-savequit/20261216-162529/steps.log) used driver 602B67525054 and was excluded because it entered the summon screen. The original saves remained unchanged.

**2026-12-16 · Original sandbox probe.** Build 6E707DE76994 with driver 9716C76D7E68. [Test-SaveQuit.ps1](../SpacewarTest/Scenarios/Test-SaveQuit.ps1) runs one headless game on an isolated copy of a whole save (`Profiles\save-*\p1`, `-noah-save-audit`). It opens the game's own system menu and presses Save & Quit and its confirmation through the menu's handlers. It then starts the game fresh on that save and on the server's direct save, each without the server's room checkpoint file. [SaveAudit.cs](../SpacewarTest/GameDriver/SaveAudit.cs) logs each native save call and reads both saves field by field. Original saves were unchanged in every run.

| Run | Save and room | Observed |
| --- | --- | --- |
| [141141](../SpacewarTest/Evidence/v0.5.0-b-savequit/20261216-141141/steps.log) | P1, cleared crystal room `ma_0101_A_cry_3` | Save & Quit restored the same room. The direct save restored the stage's start room. |
| [141715](../SpacewarTest/Evidence/v0.5.0-b-savequit/20261216-141715/steps.log), [141841](../SpacewarTest/Evidence/v0.5.0-b-savequit/20261216-141841/steps.log) | Early and P1, start room | Both saves restored the start room. Same 10 differing fields. |
| [141432](../SpacewarTest/Evidence/v0.5.0-b-savequit/20261216-141432/steps.log), [141534](../SpacewarTest/Evidence/v0.5.0-b-savequit/20261216-141534/steps.log), [141619](../SpacewarTest/Evidence/v0.5.0-b-savequit/20261216-141619/steps.log) | P1, early and P1, uncleared fight rooms | The game disabled Save & Quit when the menu opened. Give Up stayed available. |

- **Native order.** The confirmation calls `UpdateSaveParam(Any, false)`, then `SaveGame` in the same frame, then `ReturnTitle` about 1 s later. Entering a stage calls `UpdateSaveParam(InitDungeon, <stage>, <map key>, door_start)` and saves. The server's room checkpoint calls `SaveGame` alone.
- **What differs.** Out of about 3,100 fields, the two saves differ only in `SaveType` (2 InitDungeon for the direct save, 1 Any for Save & Quit), `Pos` (room, X, Y, facing and door), the `Header` room, the save counter, the time and the play time. HP, potions, keys, gold, items, perks, flags, the story phase, seeds and every room's clear, mission and door state were identical.
- **Consequence for the server.** A direct save keeps the position from stage entry. Without its own room file, the server restarts in the stage's start room. Native Save & Quit records the room and position and restores there. The server currently reaches the right room only through `NoahServer-room.txt`.
- **Combat restriction (S26).** Opening the menu in a room whose fight is not cleared sets `bDisableSuspend` and shows the disabled view on the Save & Quit button. `OnClickSuspend` does not check the flag itself. In [140732](../SpacewarTest/Evidence/v0.5.0-b-savequit/20261216-140732/steps.log), before the driver refused disabled presses, a direct call saved and quit in `ma_0101_A_04_01`, where the game had set `bDisableSuspend`. That run is diagnostic only: a player cannot press it, and server code must not call the handler past the restriction.
**2026-12-16 · Remaining step 02 cases.** Same probe with `-Case`, P1's save, NoahCoop D9FC13235390 and driver 6B32998BA811 (Hurt: NoahCoop 6E707DE76994, driver E65178A7755D). Each case ran once. The test-only controls are refused outside the isolated save audit: `saveconfirm hurt` lowers HP and drinks one potion through the player character's own `RequestPotion` and `UsePotion` in the confirmation frame, because the server refills its Noah's HP every half second. `savekill` runs the native death handler, as the boss audit does. `savechest` lets one call through the server's interaction block (`ServerNoah.SaveAuditOpening`), then fires the chest's own animation events, which the opening animation fires for a player.

| Case | Before Save & Quit or Give Up | Native save, fresh start | Server's direct save, fresh start |
| --- | --- | --- | --- |
| [Hurt](../SpacewarTest/Evidence/v0.5.0-b-savequit/20261216-145012/steps.log) | Start room, HP 30/120, 0 of 1 potions after one native potion use | Saved HP 30, potions 0, potion-use counter +1. The game restored HP 30 and 0 potions before the server refilled HP. | HP 120, 1 potion: the checkpoint predates the change. |
| [Chest](../SpacewarTest/Evidence/v0.5.0-b-savequit/20261216-150935/steps.log) | Cleared room, rare chest opened, its item `idr0004` left on the floor | Same room, chest gone, `idr0004` still on the floor | Start room. The checkpoint was written on room entry, before the fight. |
| [Enemies](../SpacewarTest/Evidence/v0.5.0-b-savequit/20261216-151442/steps.log) | Fight room cleared, 7 enemies defeated | Same room, cleared, 0 enemies. Each enemy's saved HP and state, and the wave's end flag, record the defeat. | Start room. Its record of that room still has 7 living enemies and the room uncleared. |
| [Boss](../SpacewarTest/Evidence/v0.5.0-b-savequit/20261216-152338/steps.log) | Queen miniboss `stg_0203_nb_02` defeated after its scene: `Clear_Qen0` 2 → 3, phase 10110 → 10120, room cleared | Same boss room, cleared, no boss, phase 10120, `Clear_Qen0` 3 | Written after the opening scene and before the defeat: phase 10110, `Clear_Qen0` 2, room uncleared, `SaveType` InitStage, position still in `stg_0202_n`. It restored into `stg_0203_nb_02` with no room (`/`) at (0, 0, 0) and played a 2-page scene. |
| [Give Up](../SpacewarTest/Evidence/v0.5.0-b-savequit/20261216-152041/steps.log) | Start room; Give Up confirmed | Saved at once as `SaveType` 7 (ResultDead) with `DeadCause` stage `stg_0101_n`; the results screen opened. A fresh start reopens `ResultMenu` and waits. After 60 s the server was still on it. | Start room |

- **Give Up order.** The confirmation calls `UpdateSaveParam(ResultDead, false)` and `SaveGame` in the same frame and puts the game in the Dead state, then `ResultMenu` opens. The server's generic prompt closer pressed the follow-up dialog once (`Closing a prompt nobody is there to answer: DialogMenu`). The server has no handler for `ResultMenu`, so a Give Up save leaves it waiting at the results screen. Gold and items were unchanged in the Give Up save itself.
- **Direct saves after progress.** The server's checkpoint is written only on room entry. Any later progress in that room (clear, defeated enemies, opened chests, drops, boss credit, story phase, HP, potions) exists only in a native save. Restoring the direct save from a boss stage gave a stage with no room.
- **Not covered.** Each of these cases ran once on P1's save, and the early save covers only the start-room and combat cases. Uncollected drops were seen only after a chest. Give Up's results screen was not pressed through, so its end-of-run losses and the return to town are not recorded. HP was lowered by a test control, not by an enemy hit, because the server's enemies do not act.

**Step 02 final replay.** The [Queen rerun](../SpacewarTest/Evidence/v0.5.0-b-savequit/20261216-163224/steps.log) again restored the cleared room from the native save and an empty room ID from the direct checkpoint. The live probe reported RECOVERY_DEFECT and exited 1 with zero mod or cleanup errors and unchanged original saves. Steps 09 and 14 own the recovery problem. The offline suite checked 15 records across all seven scenarios (10 VERIFIED, two SEED_RESET, two empty boss rooms and one Give Up wait) and rejected 22 altered records. Hurt, Chest, Enemies and Give Up were replayed from existing evidence only in this follow-up. Step 02 closes the investigation. S26 remains provisional and S27 remains open.

### Step 03 shared testing infrastructure

**16 December 2026 · Infrastructure complete.** All eight failure scenarios have an isolated baseline. One safeguard passed and seven scenarios exposed server defects. A reproduced defect closes only the work of building its test. The responsible server feature still needs a passing retest. No multiplayer or two-PC verification is implied.

[ServerCommon.ps1](../SpacewarTest/Scenarios/ServerCommon.ps1) handles isolated profiles, launch order, process and resource records, log collection, plugin restoration and source-save comparisons. [Assert-ServerEvidence.ps1](../SpacewarTest/Scenarios/Assert-ServerEvidence.ps1) checks the shared evidence contract. [Assert-ServerFailures.ps1](../SpacewarTest/Scenarios/Assert-ServerFailures.ps1) checks scenario outcomes. Each specialized test keeps its own assertions.

Run these commands from the game root with PowerShell 7. The first command only reads recorded evidence and runs disposable offline fixtures. It requires a valid live record for every distinct failure case. The live commands require Steam, the isolated server copy, both Release builds with `SkipDeploy=true`, and no running game. Run live cases one at a time.

```powershell
pwsh -NoProfile -File SpacewarTest/Scenarios/Test-ServerInfrastructure.ps1 -RequireBaseline
pwsh -NoProfile -File SpacewarTest/Scenarios/Test-ServerFailures.ps1 -Case RefusedSave
pwsh -NoProfile -File SpacewarTest/Scenarios/Test-ServerFailures.ps1 -Case All -RecordBaseline
```

By default a known defect exits nonzero. `-RecordBaseline` accepts a documented reproduction as well as a verified safeguard. Missing evidence, failed assertions, isolation violations or cleanup errors remain failures. Inspect each `evidence.json` for the exact build, setup, actions, expectations, observations, failures and save comparison. No raw saves belong in evidence.

| Owning step | Case and latest record | Observed on the isolated server |
| --- | --- | --- |
| [11 · Passing control](https://deadslashs.github.io/little-noah-coop-roadmap/#step-11) | [StallWatchdog](../SpacewarTest/Evidence/v0.5.0-b-failures/StallWatchdog/20261216-203258/evidence.json) | VERIFIED. No earlier hang, one watchdog entry during the 6.5-second stall and a recorded return to execution. |
| [04](https://deadslashs.github.io/little-noah-coop-roadmap/#step-04) | [SeedFailure](../SpacewarTest/Evidence/v0.5.0-b-failures/SeedFailure/20261216-171019/evidence.json) | Earlier baseline. Missing, corrupt and locked inputs each produced a seed error, but the server still entered a dungeon and wrote the marker. |
| [09](https://deadslashs.github.io/little-noah-coop-roadmap/#step-09) | [RefusedSave](../SpacewarTest/Evidence/v0.5.0-b-failures/RefusedSave/20261218-101507/evidence.json) | VERIFIED in step 09. The room record waited for the refused save, the save was retried in the same room and verified, and the restart resumed in the saved room. The earlier baseline ([record](../SpacewarTest/Evidence/v0.5.0-b-failures/RefusedSave/20261216-202421/evidence.json)) advanced the room record with no retry. |
| [09](https://deadslashs.github.io/little-noah-coop-roadmap/#step-09) | [InterruptedWrite](../SpacewarTest/Evidence/v0.5.0-b-failures/InterruptedWrite/20261218-101358/evidence.json) | VERIFIED in step 09. Terminated right after the save call, the room record stayed on the previous room. With the isolated slot then cut to 64 bytes, the restart restored checkpoint A, kept the short slot aside and used no other slot. The earlier baseline ([record](../SpacewarTest/Evidence/v0.5.0-b-failures/InterruptedWrite/20261216-202548/evidence.json)) started a new file in slot 2. |
| [06](https://deadslashs.github.io/little-noah-coop-roadmap/#step-06) | [UnreadyProbe](../SpacewarTest/Evidence/v0.5.0-b-failures/UnreadyProbe/20261216-171557/evidence.json) | The server answered at the title screen before readiness. |
| [06](https://deadslashs.github.io/little-noah-coop-roadmap/#step-06) | [UnknownPrompt](../SpacewarTest/Evidence/v0.5.0-b-failures/UnknownPrompt/20261216-203329/evidence.json) | Native menu entry confirmed. The server logged only the room for SystemMenu and attempted to dismiss a test dialog without verifying identity. The earlier 171613 diagnostic opened views in Main and is preserved as a rejected test. |
| [12](https://deadslashs.github.io/little-noah-coop-roadmap/#step-12) | [SteamDrop](../SpacewarTest/Evidence/v0.5.0-b-failures/SteamDrop/20261216-171653/evidence.json) | The running server noticed the lost login. Automatic reconnection and a new ID were absent during the observation window. |
| [08](https://deadslashs.github.io/little-noah-coop-roadmap/#step-08) | [DriverDisabled](../SpacewarTest/Evidence/v0.5.0-b-failures/DriverDisabled/20261216-171801/evidence.json) | Without the driver the command file stayed unread, but the server still entered a dungeon automatically. Fixed in step 08: [VERIFIED 18 December](../SpacewarTest/Evidence/v0.5.0-b-failures/DriverDisabled/20261217-234423/evidence.json), normal hosting waits for P1's start command. |

**Integration regressions.** The [Step 01 early boss run](../SpacewarTest/Evidence/v0.5.0-b-boss/20261216-203100/evidence.json) passed through the native death handler and next checkpoint. Stage jumps and the death handler cannot certify a continuous damage victory. The [Step 02 early Room run](../SpacewarTest/Evidence/v0.5.0-b-savequit/20261216-202917/evidence.json) again reported SEED_RESET. Both restored the test plugins, recorded no mod or cleanup errors and left source saves unchanged. The baseline spans multiple driver builds recorded per run.

### Step 04 world initialization

**17 December 2026 · Isolated server.** Build `4A61B8DEBBC0`, driver `215C98A4F67C`. [SeedFailure](../SpacewarTest/Evidence/v0.5.0-b-failures/SeedFailure/20261217-014314/evidence.json) returned VERIFIED for six failures, six explicit retries and six restarts with the host source unavailable. The [unmarked world](../SpacewarTest/Evidence/v0.5.0-b-failures/SeedFailure/20261217-014314/unmarked-world-server.log) stayed blocked. All four original save hashes matched. There were zero mod errors, hangs or cleanup errors. The marker obstruction exercised [rollback after staged readback](../SpacewarTest/Evidence/v0.5.0-b-failures/SeedFailure/20261217-014314/marker-blocked-server.log#L17). The [locked destination](../SpacewarTest/Evidence/v0.5.0-b-failures/SeedFailure/20261217-014314/destination-locked-server.log#L11) required a native slot header refresh after Retry.

The [route and restart comparison](../SpacewarTest/Evidence/v0.5.0-b-saves/20261217-015610/evidence.json) matched all 26 report lines per profile, including 16 route steps and 333 triggers. Both profiles crossed 15 stage boundaries and reloaded the same final room and routes. The [paired story comparison](../SpacewarTest/Evidence/v0.5.0-b-story/20261217-014859/steps.log) matched 28 P1 and 30 early samples. Use the driver trace for live phase rows, trigger IDs and counters. The older scene-summary helper can print garbled bit names through the generated array indexer. Step 04 uses native IL2CPP array indexing for the import and readback. The earlier failed development runs remain diagnostics. They do not count as acceptance or replace the Step 03 failure record.

Use the Step 03 isolated server setup and Release builds with deployment disabled. Run one scenario at a time with desktop Steam running. Keep the original Step 03 failures for comparison.

```powershell
pwsh -NoProfile -File SpacewarTest/Scenarios/Test-ServerInfrastructure.ps1 -RequireBaseline
pwsh -NoProfile -File SpacewarTest/Scenarios/Test-ServerFailures.ps1 -Case SeedFailure
pwsh -NoProfile -File SpacewarTest/Scenarios/Test-StoryPhase.ps1 -Save both
pwsh -NoProfile -File SpacewarTest/Scenarios/Test-ServerSaves.ps1 -Save both -Stages 15
```

For new seeded profiles, `ServerCommon.ps1` supplies the SHA-256 hashes of the known early slot and system template with `-noah-template` and `-noah-system-template`. The source is a separate disposable copy. Only native reference runs under the isolated server's Profiles directory use `-noah-test-reference` without a seed. A missing host seed never authorizes a fresh world.

1. Exercise missing, corrupt, exclusively locked and invalid-phase sources, an exclusively locked isolated slot, and a directory obstructing the final marker rename. Require an explanation, a live blocked process, no entry or success marker and identical isolated save hashes. The last case must reach verified native readback and roll back the slot.
2. Repair only the disposable input or obstruction. Create an empty `NoahServer.retry` file in the profile for the server's Retry control. Require the same process to consume it, validate the copy, publish the marker, enter under developer automation and save a room. Native startup can cache an inaccessible slot during the logo. Verify the recovered slot loads without starting another file.
3. Restart with the host source unavailable. Check the marker hash and resumed room. Remove the marker from a disposable initialized world and supply a valid source. Require a safe stop with unchanged saves and room metadata. Preserve old markers and ambiguous profiles for investigation.
4. Compare paired early and P1 story samples and route reports. Keep the native display suppression after the isolated data check. This test cannot establish either player's tutorial completion. Do not count developer route jumps as a boss victory.

### Step 05 slot sessions and versions

**Native SaveID (S31).** [Trace](../SpacewarTest/Evidence/v0.5.0-b-savequit/20261217-021856/steps.log): the game has three slots. Loading P1's slot 1 (header ID 4, format 19) left `SaveDataManager.mSaveID` at 0, and the next save wrote ID 1. Every launch restarts the count, so the native ID only counts saves since launch. The user chose a mod playthrough ID plus a growth check ([design](PERSISTENT-SESSION.md#implementation-boundaries)).

**Running a slot session.** [SlotSessions.cs](../NoahCoop/SlotSessions.cs) accepts `-noah-sessions <root> -noah-slot <1-3> -noah-playthrough <id> -noah-seed <P1 save>`. For fresh creation also supply `-noah-session-template <isolated folder> -noah-template <slot SHA256> -noah-system-template <system SHA256>`. Each slot has its own `current` profile, `session.txt` record and `archive` directory. A changed ID or a decrease in either growth counter archives the prior session. Incompatible game, save, server record or checkpoint formats block resume and write `NoahServer-blocked.txt`. Only use `-noah-fresh-session` after confirmation. A mod version change alone allows resume when formats match.

To recover an archived playthrough, pass `-noah-restore-archive <folder name>` with the original slot, ID and a matching host save. This accepts the original timestamp names and new GUID names. It checks progress and versions before archiving the current session and copying the requested profile. The selected archive stays intact. Read the server log on failure. Keep the complete slot directory, including any `pending-swap.txt`, for recovery. Never manually pair a different profile and record.

**17 December 2026 · [VERIFIED](../SpacewarTest/Evidence/v0.5.0-b-slots/20261217-022748/steps.log).** NoahCoop 59F3C99A6BBA, driver 55A76951B697, one isolated server at a time, read-only copies of P1's and the early save. Run `pwsh -NoProfile -File SpacewarTest/Scenarios/Test-SlotSessions.ps1`. All 18 checks passed and original saves were unchanged. A [second run](../SpacewarTest/Evidence/v0.5.0-b-slots/20261217-023302/steps.log) on the same build added r6b–r6d and passed all 21 checks.

| Runs | Observed |
| --- | --- |
| r1–r3 | Slot 1 (P1) and slot 2 (early) got separate sessions. Each slot's files stayed byte-identical while the other ran. r3 resumed slot 1 from its own checkpoint. |
| r4–r5 | A new ID archived slot 1 with its files unchanged. P1's play time falling from 13810.0 to 155.8 archived it again. |
| r6–r8 | A recorded game version of `0.0.0-test` blocked the start; the server quit by itself after 2 s with only the notice added. In the second run a recorded save format 18, a server record format `NoahServer v1` and a checkpoint file whose first format byte was changed each blocked the same way. `-noah-fresh-session` archived it and started fresh. A changed mod version alone resumed. |
| r9 | Standing in for P1's game, the server got one ID across repeated saves. The game's own slot deletion retired it, and the next save created a new one. |

**17 December 2026 · repeated reload and archive recovery.** In the [failed run](../SpacewarTest/Evidence/v0.5.0-b-slots/20261217-092549/steps.log), [r3](../SpacewarTest/Evidence/v0.5.0-b-slots/20261217-092549/r3-server.log) restored seed 493560355. Loading the archived profile after that save [started a different dungeon seed](../SpacewarTest/Evidence/v0.5.0-b-slots/20261217-092549/restore-server.log) (69731831). On the first cleared-room checkpoint of a resumed slot with room metadata, the server now calls the native `UpdateSaveParam(Any, false)` before saving, following Step 02. If a slot with room metadata initially loads into town, it blocks automatic dungeon entry. No menu button is pressed and combat suspension policy remains open.

**[Sandbox rerun](../SpacewarTest/Evidence/v0.5.0-b-slots/20261217-093640/evidence.json)** on c502c1b with Step 05 changes, NoahCoop 6860A5D59BEF and driver 66D0DBF671ED. [All 62 explicit checks](../SpacewarTest/Evidence/v0.5.0-b-slots/20261217-093640/steps.log) passed across 25 server launches. Original save hashes were unchanged and cleanup reported zero errors.

- All three slots stayed separate. Changing the ID, lowering play time or lowering run count alone each archived the prior session. Invalid slot, play time, run count or ID fields blocked replacement. All four format controls and the mod-only change were repeated.
- The wrong ID and an older backup could not restore the archive. [Matching restoration](../SpacewarTest/Evidence/v0.5.0-b-slots/20261217-093640/restore-server.log) retained seed 421887302 and left the archive unchanged. A [simulated interrupted replacement](../SpacewarTest/Evidence/v0.5.0-b-slots/20261217-093640/interrupted-server.log) recovered the old checkpoint and retained partial files. An invalid world marker left the record unchanged. A directory junction was rejected before writes.
- [Playthroughs.cs](../NoahCoop/Playthroughs.cs) tracks native request completion and file presence. In a disposable server standing in for P1, injected synchronous refusals neither created nor retired an ID. Native deletion retired the ID, a new save created a different ID and restart retained it. The harness restored the prior ID store after the run.

**Limits.** The tests simulated format changes, a journal interruption and immediate refusals. They did not inject a late asynchronous I/O failure, cut power between the native operation and the separate ID store write, or use a personal client. The game and ID store are separate files. Slot identity cannot detect an external replacement with the same ID and equal or higher counters. Launcher wiring and durable checkpoint rotation have their own checks.

**Regression checks on 6860A5D59BEF.** [SeedFailure](../SpacewarTest/Evidence/v0.5.0-b-failures/SeedFailure/20261217-094319/steps.log) verified six failures, Retry, restart without reseeding and protection of an unmarked world. [StoryPhase](../SpacewarTest/Evidence/v0.5.0-b-story/20261217-094913/steps.log) matched 28 P1 and 30 early samples. [ServerSaves](../SpacewarTest/Evidence/v0.5.0-b-saves/20261217-095633/evidence.json) matched both world reports and recovered stage, room and next routes after three crossings per save. These are route checks only. All source hashes matched.

The offline boss trace checks passed. The Step 03 infrastructure replay passed with the ten live records from a315308 across eight cases. The full c502c1b replay also reads a [later failed InterruptedWrite run](../SpacewarTest/Evidence/v0.5.0-b-failures/InterruptedWrite/20261217-042318/steps.log). Its [second launch](../SpacewarTest/Evidence/v0.5.0-b-failures/InterruptedWrite/20261217-042318/run2-server.log) blocked at native slot validation. The evaluator rejected that recording because it did not recognize a load or recovery decision. This failure reproduced using the untouched c502c1b evidence and scripts. It remains separate from the Step 05 slot replacement test.

### Step 06 server startup, readiness and the hidden Noah

**What was built.** [ServerReadiness.cs](../NoahCoop/ServerReadiness.cs) and [ServerNoah.cs](../NoahCoop/ServerNoah.cs), with [Test-ServerStartup.ps1](../SpacewarTest/Scenarios/Test-ServerStartup.ps1):

- **One server per PC (S23).** Before reading any profile, a server takes the system mutex `Global\NoahCoopServer` and writes `BepInEx\NoahCoop-server.lock` (pid, start time, profile). A second start logs the running server's record and exits with code 3 without creating or changing anything. Windows releases the mutex when a process ends however it ends, so a killed server cannot block the next start; the next start reports the stale record and replaces it. A server that quits normally deletes its record and sets its status to `stopped`. A server that fails to start ends its process at once instead of asking Unity to quit, so it never runs even a frame as a player's game with unredirected saves.
- **Progress and readiness (S09).** Each startup step is logged (`Startup: …`) and written to `NoahServer-status.txt` in the profile (`state`, `step`, `since`). The server is ready only when the saves are verified isolated, the world is validated, it has reached town (or its saved room on a resumed world), its Noah is out of play, no unknown menu is open and the anonymous Steam login is up. Until then the Steam ID may exist, but every hello is declined and logged. A paused or blocked server is not ready.
- **Prompts (S17).** Only two prompts are answered automatically: the game's tutorial window (`TutorialMenu`) when the content it was opened with is one of the game's tutorials, and the game's `AutoSaveDialogMenu` notice. The game opens tutorial windows through its menu state with a content ID from its tutorial-window table (`m_tutorialNNNN`, map and common triggers `TutorialWindow` and `TutorialWindowDirect`) or its tutorial table (`tutorialNNNN`, `TutorialOpen`); the window's own `TutorialId` stays empty. The first version checked only `TutorialId`, so a genuine tutorial window paused the server ([probe](../SpacewarTest/Evidence/v0.5.0-b-startup-probe/20261217-100237/run1-mod.log)); the server now reads the content from the game's menu state and checks both tables. Any other open menu, including every `DialogMenu` (the game also uses it to confirm Give Up), pauses the server: the log and status file name each menu (class, menu ID, dialog title, message and handler, tutorial content), nothing is pressed, and play resumes when the menu closes. `TutorialAllMenu`, `UnlockAttrMenu`, `SummonGetMulti`, `CommonWindow` and `MonsterHouseMenu`, once closed blindly but never seen on a server, now pause too.
- **The hidden Noah (S09).** Besides its colliders, hits, enemy targeting, gold and pickups, three native paths were found by moving it around:
  - **Doorways.** The game moves the player character to the next room when it enters a doorway's function point (trigger `FuncitonPointIn door_N`), a zone of the point's width, with every collider off: placed on `door_0` in `ma_0101_C_05_01` and `ma_0101_C_02_01` ([1](../SpacewarTest/Evidence/v0.5.0-b-startup/20261217-031931/steps.log), [2](../SpacewarTest/Evidence/v0.5.0-b-startup/20261217-032207/steps.log)), and warped into `door_1` of `ma_0101_A_gol` (x 5.0, 1.0 wide) at x 5.5 and x 4.5 ([3](../SpacewarTest/Evidence/v0.5.0-b-startup/20261217-101155/run1-trace.log), [4](../SpacewarTest/Evidence/v0.5.0-b-startup/20261217-101815/run1-trace.log)). The room's entry point is beside a doorway, so, as decided on 17 December 2026, the Noah is pinned in the middle of each room: midway between the room's walls (or its static collision in the start room, which has no walls) at its entry height, moved sideways in half-unit steps until at least 1 unit outside every doorway zone (door function points, door placements and stage-exit doors, each at least 0.5 either side). The game's own `PlayerController.Warp` puts it there and back; setting only its transform made the game pull it back every frame ([5](../SpacewarTest/Evidence/v0.5.0-b-startup/20261217-035331/steps.log)). The two failed runs measured doorways as points 3 units away, which left the goal-room pin 0.5 from `door_1`'s zone.
  - **The starting supply.** In the dungeon start room, the game grants the run's starting supply, three summons (`sm_ChrRat0`, `sm_ChrLut0`, `sm_ChrJan0`), to the player character once it passes x 0.5, with no map trigger, menu or placement involved. On the server the get never finished and play stayed in state `Get` ([probe](../SpacewarTest/Evidence/v0.5.0-b-startup-probe/20261217-092322/run1-trace.log), [run](../SpacewarTest/Evidence/v0.5.0-b-startup/20261217-040713/steps.log)). The server now refuses every item and summon get before the game reserves it, so the supply stays for the players.
  - **Coins and mana** fly to the player character as their gatherer. Refusing only the gold still removed the coins from the room, so the Noah reports no gathering position and they stay in the room.

**17 December 2026 · VERIFIED twice ([run 1](../SpacewarTest/Evidence/v0.5.0-b-startup/20261217-104734/steps.log), [run 2](../SpacewarTest/Evidence/v0.5.0-b-startup/20261217-105106/steps.log)).** NoahCoop 907FA4AFC8D3, driver B04C5957AF0B, built from the committed Step 06 sources alone, isolated server copy, early save, `-noah-failure-audit`. All 50 checks passed in both runs and original saves were unchanged:

| Part | Observed |
| --- | --- |
| Startup | Steps logged from `Starting the game` to ready; the status file went from `starting` to `ready`; ready came after the world loaded and the Steam login. |
| Second server | Refused by name of the running server's pid, exit code 3, no profile created; the first server and its lock unaffected. |
| Hidden Noah | In five rooms per run it sat at its pin, 1.0 to 10.5 outside the nearest doorway zone (the goal room at x 2.5 in run 2), a native warp away was undone, and the items, chests and characters it was moved onto changed nothing: no pickup, room change, item-get or other state, enemy or clear state. A hit was ignored, dropped gold was neither gathered nor collected, and the start room's starting supply was refused at x 1.5. |
| Prompts | A tutorial window opened as the game's town trigger opens it (`m_tutorial0140`) was closed as a verified prompt without a pause; one opened with an ID the game does not have paused the server by identity, was not closed, and play resumed with the server ready once it closed. |
| Stale lock | After the server was killed its record remained; the next start reported and replaced it, and reached ready on the resumed world. |
| Normal quit | Through the game's own quit, the server removed its lock record and reported `stopped`; the next start found no stale lock. |

The Step 03 cases this step owns pass on the same build: [UnreadyProbe](../SpacewarTest/Evidence/v0.5.0-b-failures/UnreadyProbe/20261217-105434/evidence.json) (early hello declined while `starting`, then answered from town once ready) and [UnknownPrompt](../SpacewarTest/Evidence/v0.5.0-b-failures/UnknownPrompt/20261217-105518/evidence.json) (both menus named, paused, nothing clicked, resumed when they closed). [Test-SlotSessions](../SpacewarTest/Evidence/v0.5.0-b-slots/20261217-105807/steps.log), as committed with Step 05, stayed VERIFIED on the same build, as did [SeedFailure](../SpacewarTest/Evidence/v0.5.0-b-failures/SeedFailure/20261217-122439/evidence.json) and [StallWatchdog](../SpacewarTest/Evidence/v0.5.0-b-failures/StallWatchdog/20261217-123054/evidence.json).

**Regressions, on an earlier Step 06 build (7FBB5734A042).** All eight Step 03 cases ran (`Test-ServerFailures.ps1 -Case All`): SeedFailure, StallWatchdog, UnreadyProbe and UnknownPrompt VERIFIED; RefusedSave, SteamDrop and DriverDisabled still KNOWN_DEFECT for steps 09, 12 and 08. [InterruptedWrite](../SpacewarTest/Evidence/v0.5.0-b-failures/InterruptedWrite/20261217-042318/steps.log) failed on its own wait: after the truncated save the server blocked initialization ("Native load menu rejected slot 1", Step 04's behavior), but the test still waits for the old "new file in slot" decision. Its only earlier run predates Step 04, so this is a test mismatch for Step 09, not a Step 06 change.

The `v0.5.0-b-startup-probe` folders are diagnostic probes run while finding the supply and tutorial paths; their recorded outcome is a placeholder, not a verification.

**17 December 2026 · Step 06 readiness recheck after d51bf17.** Build the mod and driver in Release with `-p:SkipDeploy=true`. Run `pwsh -NoProfile -File SpacewarTest/Scenarios/Test-ServerStartup.ps1` twice with desktop Steam running. The script builds the Steam probe. On NoahCoop 3B9CDDAAB03D, driver 38960EF47F4F and probe 63AB92F997C1, [run 1](../SpacewarTest/Evidence/v0.5.0-b-startup/20261217-141714/steps.log) and [run 2](../SpacewarTest/Evidence/v0.5.0-b-startup/20261217-142038/steps.log) each passed 54 checks. The original 50 checks included five first-stage rooms in each run. Original save hashes matched.

- The server checks the current game state after pumping Steam callbacks and before processing hellos. On entry to the native menu state it reports unavailable immediately. Prompt identification still has its grace period. The [first run](../SpacewarTest/Evidence/v0.5.0-b-startup/20261217-141714/run1-server.log) declined a hello 1.21 seconds before reporting the unknown tutorial by name. The [second run](../SpacewarTest/Evidence/v0.5.0-b-startup/20261217-142038/run1-server.log) declined one 1.38 seconds before the pause. The monitor sent a hello about every 100 ms for 12 seconds, with replies before and after the menu. The client timing check allows 150 ms for an earlier reply in transit.
- The isolated driver withheld network polling while Steam stayed logged in. The status became unavailable and the [probe received no reply](../SpacewarTest/Evidence/v0.5.0-b-startup/20261217-141714/network-off.log). Restoring polling [restored replies](../SpacewarTest/Evidence/v0.5.0-b-startup/20261217-141714/network-on.log). This exercises the readiness check. Actual Steam logout and automatic reconnection remain Step 12.
- [Test-StartupGuards.ps1](../SpacewarTest/Scenarios/Test-StartupGuards.ps1) uses disposable profiles. The [first run](../SpacewarTest/Evidence/v0.5.0-b-startup-guards/20261217-141548/steps.log) verified that a rejected directory junction received no writes, two near-simultaneous starts produced one ready owner and one refusal, and a slot with dungeon metadata and a town save stayed unavailable. The [blocked resume](../SpacewarTest/Evidence/v0.5.0-b-startup-guards/20261217-141548/session-resume-server.log) preserved the save, marker and room record. The server writes status only after save path verification and records a normal stop before releasing the mutex.
- Run `pwsh -NoProfile -File SpacewarTest/Scenarios/Test-StartupGuards.ps1` for the [expanded 12 checks](../SpacewarTest/Evidence/v0.5.0-b-startup-guards/20261217-143840/steps.log). This run repeated the refusal, race and town tests, then restored the original dungeon save beside the same room record. The [valid slot resume](../SpacewarTest/Evidence/v0.5.0-b-startup-guards/20261217-143840/session-valid-server.log) reached the entrance, moved to the recorded room `ma_0101_A_cry_3` and only then reported ready.

The same build passed [UnreadyProbe](../SpacewarTest/Evidence/v0.5.0-b-failures/UnreadyProbe/20261217-142409/evidence.json), [UnknownPrompt](../SpacewarTest/Evidence/v0.5.0-b-failures/UnknownPrompt/20261217-142435/evidence.json), [StallWatchdog](../SpacewarTest/Evidence/v0.5.0-b-failures/StallWatchdog/20261217-142529/evidence.json), [SeedFailure](../SpacewarTest/Evidence/v0.5.0-b-failures/SeedFailure/20261217-142610/evidence.json) and [62 slot-session checks](../SpacewarTest/Evidence/v0.5.0-b-slots/20261217-143202/steps.log). These are isolated server checks using Steam probes. Playable admission is a later milestone.

**Not covered.** The pin applies only while play is free; scenes and room entry still place the Noah natively. The doorway, supply and gathering paths were found in the first stage's rooms; other stages and boss rooms are covered by the full-stage run in step 14. The server's stop command, the launcher's choices for a running or paused server and its shutdown are step 13; here the normal quit was the game's own quit, called by the test driver. Players never see the server's Noah because no client exists yet; that is a v0.5.1-b check.

### Step 07 waiting for P1's valid save

**What the game does (native first).** Three probes on a new file in the disposable Dual Host copy ([1](../SpacewarTest/Evidence/v0.5.0-b-intro-probe/20261217-150903/steps.log), [2](../SpacewarTest/Evidence/v0.5.0-b-intro-probe/20261217-152636/run1-trace.log), [3](../SpacewarTest/Evidence/v0.5.0-b-intro-probe/20261217-153013/run1-trace.log)):

- The whole introduction runs in the first row of the game's phase table, phase 10010 (`ph0001`), whose advance flag is the town arrival scene `sev0030`. Its phase triggers run the opening scenes, the tutorial dungeon `d_tutorial`, then after the last wave scenes `sev0020` and `sev0025`, `EndDungeon tutorial`, the jump to town and `sev0030`.
- The game writes no slot save during the introduction: in 15 minutes of free play in the first tutorial room, and until the town scene ended, the save folder held only `SystemSave.sav`. When `sev0030` ends, the game moves to phase 10020 and writes the slot's first save (`SaveGame(slot 0)` at phase 10020, save type Free, in `Town0001`).
- So P1 has finished the introduction when P1's own save is past the table's first phase and has its advance flag on. Before that, P1's slot has no save at all, and P1's game has no playthrough ID for it (Step 05: the ID is created by the slot's first save).

**What was built.** [ServerAwaitHost.cs](../NoahCoop/ServerAwaitHost.cs), with changes in [SlotSessions.cs](../NoahCoop/SlotSessions.cs), [ServerInitialization.cs](../NoahCoop/ServerInitialization.cs), [ServerReadiness.cs](../NoahCoop/ServerReadiness.cs) and [Playthroughs.cs](../NoahCoop/Playthroughs.cs):

- **Eligibility (S18).** A save seeds or resumes a world only if it is past the game's first phase and has that phase's advance flag on, both read from P1's save with the game's own decoder and phase table. The server's own world, including the tutorial display flags it turns on before a dungeon (`MarkTutorialsSeen`), is never read for this. A save that fails gives its reason (phase, introduction phase, flag seen or not).
- **Waiting (S19).** A slot session can take `-noah-playthrough-store <P1's ID store>` instead of `-noah-playthrough`; the ID then comes from P1's game. With the store, nothing about the slot session is decided at startup, even when P1's save already exists: the server starts on a disposable copy of the isolated template in `slot-N\waiting` and creates, resumes, archives or replaces nothing. It stays unready with status `waiting` and the reason, declines hellos and loads no world. Every 2 seconds it checks P1's slot. A missing, locked or changed save restarts the 3-second stability period. A save that stays unchanged but cannot be decoded is damaged: the server stops with the reason and waits for Retry (S05). It acts once the save has stayed unchanged for 3 seconds, is past the introduction and P1's game has recorded its ID. Then the same process selects the slot session as any start would. Selection compares P1's save with the exact bytes that were checked and checks again if they differ. Initialization compares them once more. It checks that the waiting copy is still the template byte for byte, moves its save path, lock record and Steam ID file to the session profile, and initializes the world from P1's save. The waiting folder's status reads `moved`.

**17 December 2026 · first build VERIFIED twice ([run 1](../SpacewarTest/Evidence/v0.5.0-b-introduction/20261217-160206/steps.log), [run 2](../SpacewarTest/Evidence/v0.5.0-b-introduction/20261217-160527/steps.log)).** [Test-HostIntroduction.ps1](../SpacewarTest/Scenarios/Test-HostIntroduction.ps1), NoahCoop D90322D287D8, driver 0F4160F54C30, built from the Step 07 sources alone. All 24 checks passed in both runs, original saves unchanged:

| Part | Observed |
| --- | --- |
| Waiting | A server started for a slot with no save explained it, published `waiting`, created no session, record or archive, pressed no title or load menu, and declined a Steam hello. |
| P1's introduction | A second game copy (its own save folder and ID store) started a new file; the opening scenes advanced with the confirm button; during free play in the tutorial there was still no save and the server kept waiting. P1's game then ended the tutorial the game's own way and, after the town scene, wrote its first save at phase 10020 and recorded a playthrough ID; it wrote no save in phase 10010. |
| Initialization | The same server process (one start, same pid) read the save, logged the finished introduction, created the slot 1 session with P1's new ID, moved its save path (verified) and initialized from phase 10020. It reached ready and answered a hello through the Steam ID file in the session profile. P1's save was only read. |
| Never counted | A copy of P1's save put back into phase 10010 with `sev0030` off (a test fixture; the game never writes this state) kept a waiting server waiting with the reason and created no session. A finished save without an ID from P1's game still waited. Given directly with an ID, the same fixture blocked initialization with the reason; nothing was seeded or committed. The server's own template world is past the introduction throughout, and never ended the wait. |

Same build: [Test-ServerStartup](../SpacewarTest/Evidence/v0.5.0-b-startup/20261217-160840/steps.log) (54 checks), [Test-SlotSessions](../SpacewarTest/Evidence/v0.5.0-b-slots/20261217-161213/steps.log) (62 checks), [SeedFailure](../SpacewarTest/Evidence/v0.5.0-b-failures/SeedFailure/20261217-161915/evidence.json), [UnreadyProbe](../SpacewarTest/Evidence/v0.5.0-b-failures/UnreadyProbe/20261217-162529/evidence.json), [UnknownPrompt](../SpacewarTest/Evidence/v0.5.0-b-failures/UnknownPrompt/20261217-162612/evidence.json) and [StallWatchdog](../SpacewarTest/Evidence/v0.5.0-b-failures/StallWatchdog/20261217-162724/evidence.json) all VERIFIED.

**Review fixes · 17 December 2026 · VERIFIED twice ([run 1](../SpacewarTest/Evidence/v0.5.0-b-introduction/20261217-194025/steps.log), [run 2](../SpacewarTest/Evidence/v0.5.0-b-introduction/20261217-194516/steps.log)).** A source review of commit 7f32208 found that a save present at startup without an ID stopped the server, that hosting with an existing save selected, resumed or archived a session before checking the introduction, that resuming never checked P1's save, that a damaged save kept the server waiting without a failure, and that stability was not restarted for a missing or locked save. All five were confirmed in the code and fixed as described above. NoahCoop 856B92470899, driver 61E0FE508F22: the suite grew to 39 checks, all passed in both runs, original saves unchanged. Added cases:

| Case | Observed |
| --- | --- |
| Each condition alone | One waiting server read a save in phase 10010 with `sev0030` seen, then phase 10020 with it unseen, then both: each kept it waiting with its own reason, and no session was created. |
| Unreadable saves | A removed save was reported missing again; a locked save was reported and waited on; a truncated save and then (after Retry) a save with a damaged header stopped the server with their reasons and no session; a valid save and Retry resumed waiting. |
| Stability | With the ID recorded, a save replaced every 1.4 seconds for 14 seconds was never selected; once it settled, slot 2 initialized from it in the same process. |
| ID after startup | A server started for slot 3 while a finished save existed without an ID waited instead of failing, and initialized once the ID was recorded. |
| Suspended session | With slot 1's session suspended, an introduction-phase save left its record, world, marker and archives unchanged and nothing was resumed. With P1's valid save back, the same process resumed the session without archiving it. |
| Developer path (S10) | Given an ID directly, resuming slot 1 from an introduction-phase save was refused with the session unchanged; a fresh seed from one seeded nothing. |

Same final build: [Test-ServerStartup](../SpacewarTest/Evidence/v0.5.0-b-startup/20261217-195021/steps.log) (54 checks), [Test-SlotSessions](../SpacewarTest/Evidence/v0.5.0-b-slots/20261217-195356/steps.log) (62 checks), [SeedFailure](../SpacewarTest/Evidence/v0.5.0-b-failures/SeedFailure/20261217-200058/evidence.json), [UnreadyProbe](../SpacewarTest/Evidence/v0.5.0-b-failures/UnreadyProbe/20261217-200712/evidence.json), [UnknownPrompt](../SpacewarTest/Evidence/v0.5.0-b-failures/UnknownPrompt/20261217-200756/evidence.json) and [StallWatchdog](../SpacewarTest/Evidence/v0.5.0-b-failures/StallWatchdog/20261217-200908/evidence.json) all VERIFIED. SeedFailure restarts an existing world while its seed is unavailable, so a resume checks P1's save whenever it exists, and does not require it.

**Second review · 17 December 2026 · VERIFIED twice ([run 1](../SpacewarTest/Evidence/v0.5.0-b-introduction/20261217-224651/steps.log), [run 2](../SpacewarTest/Evidence/v0.5.0-b-introduction/20261217-225234/steps.log)).** A second source review found two gaps. A resume reread P1's save without comparing it with the bytes checked at session selection, and the store path looked up the ID for the requested slot without checking that the save file belonged to that slot. Both are fixed: a resume now refuses a save that differs from the selected one, and keeps the session unchanged. With the store, P1's save must be the file the game itself names for the requested slot (`SaveDataManager.GetSlotName`: `SaveData00.sav`, `SaveData01.sav` and `SaveData02.sav` for slots 1 to 3). NoahCoop D9CD4D0A3969, driver 1F3010F0AD52: 44 checks, all passed in both runs, original saves unchanged. Added: a slot 1 save given for slot 2 was refused with both file names, and slot 2's session was unchanged; a different finished save swapped in right after a resume was selected was refused, with the session unchanged; a different save swapped in right after a fresh session was selected seeded nothing. Same build: [Test-ServerStartup](../SpacewarTest/Evidence/v0.5.0-b-startup/20261217-225737/steps.log) (54 checks), [Test-SlotSessions](../SpacewarTest/Evidence/v0.5.0-b-slots/20261217-230118/steps.log) (62 checks), [SeedFailure](../SpacewarTest/Evidence/v0.5.0-b-failures/SeedFailure/20261217-230820/evidence.json), [UnreadyProbe](../SpacewarTest/Evidence/v0.5.0-b-failures/UnreadyProbe/20261217-231437/evidence.json), [UnknownPrompt](../SpacewarTest/Evidence/v0.5.0-b-failures/UnknownPrompt/20261217-231521/evidence.json) and [StallWatchdog](../SpacewarTest/Evidence/v0.5.0-b-failures/StallWatchdog/20261217-231634/evidence.json) all VERIFIED.

**Not covered.** The tutorial rooms themselves were not played: the QA bot cannot leave the first tutorial room, so P1's game ended the tutorial with `EndDungeonTarget(Tutorial)`, the action its last tutorial trigger runs, skipping the last wave and scenes `sev0020` and `sev0025`. The phase change and first save still came from the game. The tutorial display flags the server turns on are set before a dungeon; this test reached ready in town and checked that eligibility reads only P1's save. Only native slot 1 was played by P1's game; slots 2 and 3 used copies of that save under the game's own file names. The swaps were timed on the developer path (S10), where session selection happens at startup and leaves seconds before the world check. On the store path, selection and the world check are milliseconds apart, so no swap was timed there; it goes through the same comparisons. A save given directly with an ID (S10) is not bound to its slot's file name, because the developer supplies the ID. On the developer path (S10) a new ID given directly still archives the previous session before the world check refuses an ineligible seed; that replacement stays uncommitted, and the Step 05 recovery restores it at the next start. Passing `-noah-playthrough-store` and the slot from P1's game is the launcher's job (step 13). Checking both players' tutorials before P2 joins is v0.5.1-b (S18).

### Step 08 runs start on command

**What was built.** [ServerStartCommand.cs](../NoahCoop/ServerStartCommand.cs), with changes in [ServerMode.cs](../NoahCoop/ServerMode.cs), [ServerReadiness.cs](../NoahCoop/ServerReadiness.cs) and [ServerAwaitHost.cs](../NoahCoop/ServerAwaitHost.cs):

- **Normal hosting (S02).** The server never starts a dungeon by itself. Once ready in town, its status reads `Ready: waiting in town for P1's start command`. The command is the file `NoahServer.start` in the server's profile, written the way `NoahServer.retry` is; the launcher sends it in step 13. One command starts one run and is used up. A command left from before the server reached its profile, or given while it waits for P1's save, is blocked, has not reached town, or is in a run, is discarded with the reason. So a command can never start a later run.
- **Test automation (S10).** In normal hosting, any other request to enter a dungeon from town is refused at the game's own state request, `GameStateTarget.Reserve`. The mod already refuses a guest's jump at the same point. This covers the test driver and anything else that would start a run. Loading a save suspended inside a dungeon also asks for `EnterDungeon`, but from the title screen before the game has started, so it is not affected; the slot-session and startup-guard resumes below confirm it.
- **Developer tests (S10).** `-noah-dev-autostart` keeps automatic entry 4 seconds after reaching town, and again 30 seconds after each return. The launcher never passes it. The shared test launcher (`Start-IsolatedServerProcess`), Test-SlotSessions, Test-StartupGuards and Test-ServerStartup's second server pass it; `-NormalHosting` leaves it out.
- **Checkpoint fix found by the second run.** A second run in the same process starts in the same first room as the first. The room checkpoint skipped a room equal to the last one saved, so the new run's first room was never checkpointed, and the room record kept the previous run's seed. Starting a run now forgets the previous run's saved room.

**18 December 2026 · VERIFIED twice ([run 1](../SpacewarTest/Evidence/v0.5.0-b-start/20261217-233917/steps.log), [run 2](../SpacewarTest/Evidence/v0.5.0-b-start/20261217-234156/steps.log)).** [Test-StartCommand.ps1](../SpacewarTest/Scenarios/Test-StartCommand.ps1), NoahCoop F881B21CC5F2, driver 3746BD9AA704. One normal-hosting server with the test driver loaded, a fresh world seeded from FreshSave. All 14 checks passed in both runs, original saves unchanged:

| Part | Observed |
| --- | --- |
| Before the command | A start file placed in the profile before launch was discarded at startup. Once ready, the status said it waited for P1's start command, and 25 seconds later no run had started. |
| Test automation | The driver asked the game to enter d0001 through `GameUtility.ReserveDungeon`, the call the server itself uses. It was refused, nothing was reserved and the server stayed in town. |
| First run | P1's start command started run 1 and was used up; one dungeon entry, first room checkpointed. A command written during the run was discarded with "a run is in progress". |
| Return to town | The driver ended the run through the game's own `GameUtility.ReserveEndDungeon(Giveup)`. The game opened its results screen; the server paused on it as a menu it does not handle (S17). The driver pressed it as P1 would, and the game returned to town. Same process, no reseed or restart. |
| Second run | Back in town the server waited 40 seconds, past the old 30-second automatic re-entry, without starting. A second command started run 2. Its first room was checkpointed with run 2's seed. |

Same build: [DriverDisabled](../SpacewarTest/Evidence/v0.5.0-b-failures/DriverDisabled/20261217-234423/evidence.json) is now VERIFIED: without the driver, command.txt stayed unread and normal hosting entered no dungeon in 20 seconds. [Test-ServerStartup](../SpacewarTest/Evidence/v0.5.0-b-startup/20261217-235436/steps.log) (54 checks), [Test-StartupGuards](../SpacewarTest/Evidence/v0.5.0-b-startup-guards/20261217-235819/steps.log) (12 checks), [Test-SlotSessions](../SpacewarTest/Evidence/v0.5.0-b-slots/20261218-000028/steps.log) (62 checks), [Test-HostIntroduction](../SpacewarTest/Evidence/v0.5.0-b-introduction/20261218-000731/steps.log) (44 checks, normal hosting), [SeedFailure](../SpacewarTest/Evidence/v0.5.0-b-failures/SeedFailure/20261217-234526/evidence.json), [UnreadyProbe](../SpacewarTest/Evidence/v0.5.0-b-failures/UnreadyProbe/20261217-235144/evidence.json), [UnknownPrompt](../SpacewarTest/Evidence/v0.5.0-b-failures/UnknownPrompt/20261217-235230/evidence.json) and [StallWatchdog](../SpacewarTest/Evidence/v0.5.0-b-failures/StallWatchdog/20261217-235343/evidence.json) all VERIFIED.

**Not covered.** A run ended only through Give Up, and the results screen was pressed by the driver: the server pauses on it as an unknown menu, and handling the end of a run is step 10. Clearing a stage or the dungeon before returning to town is step 14. Sending the command from the launcher's Host Co-op is step 13; P1's in-game host controls and P2's ready indicator are v0.5.1-b. The command does not choose a dungeon: the server starts the first open story dungeon, d0001.

#### Review fixes: commands outside the waiting state

A review of the first version found four gaps. A command was discarded only in some unavailable states, so one written while Steam networking was down, while a menu was still being checked, while town loaded or while the server was not ready stayed on disk and started a run once readiness returned. A stale command that could not be deleted was only logged, so it could start a later run once unlocked. Resuming a suspended dungeon had only been tested with `-noah-dev-autostart`, which skips the entry guard. And the route was chosen once, then reused for later runs.

**Changes.** A command now counts only in one state, the one the status file names: `Ready: waiting in town for P1's start command`. That is ready, in town, free play, no menu, nothing reserved, and settled for 4 seconds. Every other state discards it with the reason. If it cannot be deleted, no start is accepted, the removal is retried every second, and the log says when it is gone. Open routes are checked again before each run. A waiting profile that holds a start command is still deleted as disposable at the next startup.

**18 December 2026 · VERIFIED twice ([run 1](../SpacewarTest/Evidence/v0.5.0-b-start/20261218-062159/steps.log), [run 2](../SpacewarTest/Evidence/v0.5.0-b-start/20261218-062708/steps.log)).** Test-StartCommand.ps1 rewritten for the review, NoahCoop 25F6FDD6110F, driver CC44BDBA7F02. All 25 checks passed in both runs, original saves unchanged. Part A uses an isolated profile with the failure audit (for its network and menu controls); part B uses the hosting path, a slot session created from P1's ID store, with no developer flag.

| Case | Observed |
| --- | --- |
| During startup | Discarded: "the server has not reached town yet". |
| Networking off | Discarded: "not ready (unavailable: Waiting for Steam networking)". No run after networking returned. |
| Blocking menu | Discarded while it was checked ("Checking a blocking menu") and while it held play ("a menu the server does not know is open"). No run after it closed. |
| Test driver | Its dungeon start was refused; the server stayed in town. |
| Six rapid commands | Exactly one run, one dungeon entry, its first room checkpointed with its seed; the rest were discarded as "a run is in progress". |
| During the run, and while it ended | Discarded. Back in town, no run started in 35 seconds. |
| Three runs | Three commands, three different seeds, each first room checkpointed with its own; the open routes checked before each run. |
| Locked stale command, restart in a dungeon | The file was held open across the restart. The server refused it as left over and could not remove it, then resumed the suspended run with run 3's seed, under normal hosting; the native load was not refused and no run started. Once unlocked it was removed and started nothing. |
| Waiting for P1's save (part B) | Discarded: "the server is waiting for P1's save". Once the save appeared, the new session waited in town without starting. |
| Hosting path resume (part B) | One run on a command, the server stopped in the dungeon and restarted the way Host Co-op starts it: the session resumed with that run's seed and no new run started. |

Two earlier attempts on this build failed from test mistakes, kept as evidence: [the first](../SpacewarTest/Evidence/v0.5.0-b-start/20261218-061635/steps.log) wrote the command while the server was already deleting it (the server now retries a locked removal), and [the second](../SpacewarTest/Evidence/v0.5.0-b-start/20261218-061805/steps.log) matched "in town" inside a discard message because PowerShell `-match` ignores case.

Same build: [DriverDisabled](../SpacewarTest/Evidence/v0.5.0-b-failures/DriverDisabled/20261218-063205/evidence.json), [SeedFailure](../SpacewarTest/Evidence/v0.5.0-b-failures/SeedFailure/20261218-063308/evidence.json), [UnreadyProbe](../SpacewarTest/Evidence/v0.5.0-b-failures/UnreadyProbe/20261218-063923/evidence.json), [UnknownPrompt](../SpacewarTest/Evidence/v0.5.0-b-failures/UnknownPrompt/20261218-064008/evidence.json), [StallWatchdog](../SpacewarTest/Evidence/v0.5.0-b-failures/StallWatchdog/20261218-064119/evidence.json), [Test-ServerStartup](../SpacewarTest/Evidence/v0.5.0-b-startup/20261218-064211/steps.log) (54 checks), [Test-StartupGuards](../SpacewarTest/Evidence/v0.5.0-b-startup-guards/20261218-064603/steps.log) (12), [Test-SlotSessions](../SpacewarTest/Evidence/v0.5.0-b-slots/20261218-064813/steps.log) (62) and [Test-HostIntroduction](../SpacewarTest/Evidence/v0.5.0-b-introduction/20261218-065515/steps.log) (44) all VERIFIED.

**Still not covered.** Steam service loss and reconnection (as opposed to networking off) is step 12; the command is screened the same way but that path is tested there. The launcher's repeated clicks are step 13. A route that closes between runs was not produced: the check runs before every run, but the world here never changed which routes were open.

#### Second review fixes: a lock that ends another way

The second review found that the block on starts could outlive the locked command. The screen returned as soon as the file was missing, so if someone else removed it, or the server moved from the waiting profile to the slot session (a new path), the block stayed and the ready server never accepted another command. It also found that the docs above wrongly said the slot-session copy leaves a start command out: an archive restore copied every file.

**Changes.** When the file is gone the block ends, with a note. On the move to the slot session, a locked command left in the waiting profile stays there unread and no longer blocks. Restoring an archive leaves out a start command it holds. A command that is locked while the server waits for it (still being written) is tried again each frame, logged once, instead of being reported every frame.

**18 December 2026 · VERIFIED twice ([run 1](../SpacewarTest/Evidence/v0.5.0-b-start/20261218-070744/steps.log), [run 2](../SpacewarTest/Evidence/v0.5.0-b-start/20261218-071351/steps.log)).** NoahCoop 3DBEA30DCB94, driver 48FE8B19DAFB. Test-StartCommand.ps1 now has 31 checks; all passed in both runs, original saves unchanged. The new cases:

| Case | Observed |
| --- | --- |
| Locked, then removed by someone else | During a run, a locked command was refused and could not be removed. The test released and deleted it; the server noted it was gone without deleting it itself. After the run returned to town, one command started exactly one run (run 4), checkpointed with its seed. |
| Locked across the move to the session (part B) | Locked while the server waited for P1's save, it was refused and blocked starts. When P1's save appeared, the server moved to the slot session, noted the command stays unread in the waiting profile, waited in town, and the next command started run B. |
| Archive holding a start command (part B) | A start command was placed in the session, which `-noah-fresh-session` then archived with it. Restoring that archive left the command out with a note, resumed the suspended run with run B's seed, and started nothing; the archive kept its copy. |

Same build: [DriverDisabled](../SpacewarTest/Evidence/v0.5.0-b-failures/DriverDisabled/20261218-071950/evidence.json), [SeedFailure](../SpacewarTest/Evidence/v0.5.0-b-failures/SeedFailure/20261218-072054/evidence.json), [UnreadyProbe](../SpacewarTest/Evidence/v0.5.0-b-failures/UnreadyProbe/20261218-072709/evidence.json), [UnknownPrompt](../SpacewarTest/Evidence/v0.5.0-b-failures/UnknownPrompt/20261218-072753/evidence.json), [StallWatchdog](../SpacewarTest/Evidence/v0.5.0-b-failures/StallWatchdog/20261218-072905/evidence.json), [Test-ServerStartup](../SpacewarTest/Evidence/v0.5.0-b-startup/20261218-072958/steps.log) (54 checks), [Test-StartupGuards](../SpacewarTest/Evidence/v0.5.0-b-startup-guards/20261218-073345/steps.log) (12), [Test-SlotSessions](../SpacewarTest/Evidence/v0.5.0-b-slots/20261218-073552/steps.log) (62) and [Test-HostIntroduction](../SpacewarTest/Evidence/v0.5.0-b-introduction/20261218-074252/steps.log) (44) all VERIFIED.

### Step 09 protects checkpoints

**Native safeguards first (S36).** [Probe-NativeSave.ps1](../SpacewarTest/Scenarios/Probe-NativeSave.ps1), [evidence](../SpacewarTest/Evidence/v0.5.0-b-save-probe/20261218-090515/evidence.json), on the step 08 server. It sampled the profile folder 16,000 times during a room save. The game wrote `SaveData00.sav` in place: no temporary file, no backup, and the slot read 0 bytes for about 2 ms before the new 18,756 bytes landed. The old server had replaced its room record 11 ms earlier. With the slot then held open against writing, `SaveGame` returned true, the request finished without an error, and nothing was written, while the old server still advanced the room record. The game offers nothing to reuse, so the server checks the write itself. Patching the game's own stream writer and reader classes to observe the write crashed it at boot, so the probe watches the disk instead.

**What was built.** [ServerCheckpoints.cs](../NoahCoop/ServerCheckpoints.cs), with changes in [ServerMode.cs](../NoahCoop/ServerMode.cs), [ServerInitialization.cs](../NoahCoop/ServerInitialization.cs) and [ServerReadiness.cs](../NoahCoop/ServerReadiness.cs):

- **A verified save (S06, S36).** On each room change the server calls the native save and waits for its request. It then reads the slot back and requires that it changed, decodes as a complete save and belongs to the stage being saved. Only then does the checkpoint count. Until then the room record does not move.
- **Two rotating checkpoints and a stage backup (S06, S20).** A verified save is copied into `NoahServer-checkpoints`: into `A` or `B`, whichever is not the newest valid one, and also into `stage` in a stage's first room (a stage-start backup; see the second review below). Each copy is a save plus a manifest with its generation, hash, size and room line, and, since the second review, a checksum over the manifest's own lines. It is written to a temporary file, flushed to disk, read back and checked, then moved into place; the room record follows the same way. A valid copy is never replaced by an unverified one.
- **Three retries, then a pause (S07).** A refused or unverified save is retried in the same room after 2 seconds, up to three times. If it still fails, the server pauses (status `paused`, "saving failed; retry or end at the last valid checkpoint"). P1 can retry (`NoahServer.retry`) or end hosting at the last valid checkpoint (`NoahServer.end`). The launcher sends both in step 13.
- **The startup check (S36).** Before the game loads, the server reads every checkpoint and compares the slot and room record with the newest valid one. It restores that copy if the slot cannot be read, is not a complete save, is a later save of the same stage that was never verified, or if the room record moved without its save. The replaced files are kept in `replaced-<time>`. A valid save the checkpoint cannot explain, such as a different stage or an older save, is not replaced: the step 06 guards decide, and they block a substituted save as before.
- **P1's approval for the stage backup (S20, S44).** If both rotating copies are unusable, the server does not load. It writes a new request to `NoahServer-rollback.txt` and waits. Only `NoahServer.rollback` naming that request restores the stage backup. A file left from before, a wrong request, a timeout or a restart approves nothing; a restart asks again with a new request. If nothing is valid, every file is kept and P1 can retry or cancel.

**18 December 2026 · VERIFIED twice ([run 1](../SpacewarTest/Evidence/v0.5.0-b-checkpoints/20261218-105603/steps.log), [run 2](../SpacewarTest/Evidence/v0.5.0-b-checkpoints/20261218-110059/steps.log)).** [Test-Checkpoints.ps1](../SpacewarTest/Scenarios/Test-Checkpoints.ps1), NoahCoop 792C58E72A96, driver 46617F5445AE. One isolated profile with the failure audit, restarted nine times, every stop a hard termination. All 17 checks passed in both runs, no mod errors, original saves unchanged:

| Case | Observed |
| --- | --- |
| Rotation | Room changes wrote A generation 1 with the stage backup, then B 2 and A 3. Each manifest matched its save and the room record. |
| Save refused once | The native request was refused once. The room record waited; the save was retried 2 seconds later in the same room and verified. |
| Slot that cannot be written | With the slot held open, the native save reported success four times and nothing changed on disk. The server paused, attempted nothing more, and kept the last valid pair. After the slot was released, P1's retry saved the room and play resumed. |
| P1 ends during the pause | A second pause was ended by P1. The last valid pair remained, and the restart verified it and resumed. |
| Stop right after `SaveGame` | The server was killed as the native call returned. The slot and room record were still a pair, and the restart verified them. |
| Later save never recorded | The test removed the newest checkpoint after a real room save and put the room record back, as a stop before verification leaves them. The restart restored the last verified checkpoint. |
| Short slot | Slot cut to 64 bytes: the newest checkpoint was restored into slot 1, the short slot kept aside, no other slot used. |
| Newest checkpoint damaged too | The older one (B) was restored. |
| Both damaged | The server did not load and waited for P1. A stale approval, a wrong approval and a restart did not count; the restart asked with a new request. The matching approval restored the stage backup and play resumed. |
| Nothing valid | Every file was left unchanged, the game did not load, and P1 cancelled. |

Two earlier passes on the same build caught test mistakes and are kept: [one](../SpacewarTest/Evidence/v0.5.0-b-checkpoints/20261218-101023/steps.log) expected the restore line without the room text, and [the other](../SpacewarTest/Evidence/v0.5.0-b-checkpoints/20261218-101648/steps.log) left only one rotating copy before damaging both. Before that, two passes on an earlier step 09 build ([1](../SpacewarTest/Evidence/v0.5.0-b-checkpoints/20261218-092028/steps.log), [2](../SpacewarTest/Evidence/v0.5.0-b-checkpoints/20261218-092809/steps.log)) were VERIFIED without the later-save case, and [the first pass](../SpacewarTest/Evidence/v0.5.0-b-checkpoints/20261218-091251/steps.log) found that the restore log quoted the runtime's exception names, which the kit counts as mod errors; the messages now keep only the reason.

**The step 03 defects (same build).** [RefusedSave](../SpacewarTest/Evidence/v0.5.0-b-failures/RefusedSave/20261218-101507/evidence.json) is VERIFIED: the room record did not advance on the refusal, the save was retried in the same room, and the restart resumed in the saved room. [InterruptedWrite](../SpacewarTest/Evidence/v0.5.0-b-failures/InterruptedWrite/20261218-101358/evidence.json) is VERIFIED: after termination right after the save call the room record stayed on the previous room. With the slot then cut to 64 bytes, the restart restored checkpoint A instead of starting a new file in slot 2. The case now checks for the checkpoints and the restore, and records the native timing (the save is not on disk when `SaveGame` returns) without counting it as a failure.

**Regressions on the same build.** [Test-StartCommand](../SpacewarTest/Evidence/v0.5.0-b-start/20261218-102409/steps.log) (31 checks), [DriverDisabled](../SpacewarTest/Evidence/v0.5.0-b-failures/DriverDisabled/20261218-103017/evidence.json), [SeedFailure](../SpacewarTest/Evidence/v0.5.0-b-failures/SeedFailure/20261218-103119/evidence.json), [UnreadyProbe](../SpacewarTest/Evidence/v0.5.0-b-failures/UnreadyProbe/20261218-103733/evidence.json), [UnknownPrompt](../SpacewarTest/Evidence/v0.5.0-b-failures/UnknownPrompt/20261218-103816/evidence.json), [StallWatchdog](../SpacewarTest/Evidence/v0.5.0-b-failures/StallWatchdog/20261218-103928/evidence.json), [Test-ServerStartup](../SpacewarTest/Evidence/v0.5.0-b-startup/20261218-104019/steps.log) (54 checks), [Test-StartupGuards](../SpacewarTest/Evidence/v0.5.0-b-startup-guards/20261218-100815/steps.log) (12 checks), [Test-SlotSessions](../SpacewarTest/Evidence/v0.5.0-b-slots/20261218-104403/steps.log) (62 checks) and [Test-HostIntroduction](../SpacewarTest/Evidence/v0.5.0-b-introduction/20261218-105059/steps.log) (44 checks) are VERIFIED. On an earlier step 09 build, [Test-StartupGuards failed](../SpacewarTest/Evidence/v0.5.0-b-startup-guards/20261218-095237/steps.log): the startup check restored the dungeon checkpoint over the town save the test substitutes, so the step 06 guard never saw it. The check now restores only damage it can explain, as above.

**Not covered.** Saves on boss victories and stage completion use the same path but are first reached in step 14. The room record at the end of a run is step 10. The launcher's retry, end and approval buttons, and its confirmed fresh start (step 07's archive path), are step 13. The disk filling up was not produced; it fails the same check as the held slot.

#### Review fixes: recovery paths that could be bypassed

A review of 7ffda6e found three gaps. Slot hosting checked the format of the suspended session's slot by reading its first four bytes before checkpoint recovery ran, so a missing, empty or cut slot stopped slot selection instead of reaching the valid checkpoints. The stage backup was written after the rotating copy and decided by comparing with the newest rotating copy, so if its write failed, the retry took the new rotating copy as proof of a backup and skipped it. And P1's retry of a held recovery cleared the hold before recovering again, without catching a failure, so a repeated failure could leave the server unblocked without a checked slot.

**Changes.** When the slot cannot be read, slot hosting takes the format from the newest checkpoint whose save matches its manifest, and the startup check restores the slot. The stage backup is now decided from the stage backup itself: one missing, damaged or from another stage is written, and a damaged one in the middle of a stage is rewritten from the current room. P1's retry keeps the hold until recovery succeeds, and a failure keeps it with the new reason. The run surfaced one more gap: if the game could not read the slot at boot (here, locked), its load menu kept that error after a restore and rejected the restored slot. After any restore the server now has the game read the slot's header again.

**18 December 2026 · VERIFIED twice ([run 1](../SpacewarTest/Evidence/v0.5.0-b-checkpoints/20261218-121403/steps.log), [run 2](../SpacewarTest/Evidence/v0.5.0-b-checkpoints/20261218-122112/steps.log)).** NoahCoop A758535D07DF, driver DF9CFF63ACED. The failure-audit driver gained two controls inside the server's own checkpoint writes: refusing the stage backup write, and stopping the process between a checkpoint's save and its manifest. Test-Checkpoints.ps1 now has 22 checks; all passed in both runs, original saves unchanged. The new cases:

| Case | Observed |
| --- | --- |
| Stage backup write refused | A new run's first room wrote its rotating copy, then the stage backup write was refused. The retry 2 seconds later saved the room again and wrote the stage backup for the new run. |
| Stop between save and manifest | The process was killed after a checkpoint's save was moved into place and before its manifest. At restart that copy did not match its manifest; the other rotating copy was restored over the unrecorded slot, and the next room rewrote the invalid copy. |
| Startup recovery keeps failing | With a short slot held open, the restore failed at startup and again on P1's retry. The server stayed blocked and the game did not load. Once the slot was free, P1's retry restored the newest checkpoint, the game read the slot again and play resumed. |

[Test-SlotSessions](../SpacewarTest/Evidence/v0.5.0-b-slots/20261218-122823/steps.log) gained runs 8b–8d (68 checks): the suspended slot 1 session resumed through checkpoint recovery with its slot missing, empty and cut to 3 bytes, through normal slot hosting, with one slot file each time. An [earlier pass](../SpacewarTest/Evidence/v0.5.0-b-checkpoints/20261218-115544/steps.log) on the build before the header fix is kept: it stopped where the load menu rejected the restored slot.

Same build: [RefusedSave](../SpacewarTest/Evidence/v0.5.0-b-failures/RefusedSave/20261218-123620/evidence.json), [InterruptedWrite](../SpacewarTest/Evidence/v0.5.0-b-failures/InterruptedWrite/20261218-123758/evidence.json), [DriverDisabled](../SpacewarTest/Evidence/v0.5.0-b-failures/DriverDisabled/20261218-125826/evidence.json), [SeedFailure](../SpacewarTest/Evidence/v0.5.0-b-failures/SeedFailure/20261218-125928/evidence.json), [UnreadyProbe](../SpacewarTest/Evidence/v0.5.0-b-failures/UnreadyProbe/20261218-130543/evidence.json), [UnknownPrompt](../SpacewarTest/Evidence/v0.5.0-b-failures/UnknownPrompt/20261218-130625/evidence.json), [StallWatchdog](../SpacewarTest/Evidence/v0.5.0-b-failures/StallWatchdog/20261218-130736/evidence.json), [Test-StartCommand](../SpacewarTest/Evidence/v0.5.0-b-start/20261218-123907/steps.log) (31 checks), [Test-ServerStartup](../SpacewarTest/Evidence/v0.5.0-b-startup/20261218-130843/steps.log) (54 checks), [Test-StartupGuards](../SpacewarTest/Evidence/v0.5.0-b-startup-guards/20261218-124506/steps.log) (12 checks) and [Test-HostIntroduction](../SpacewarTest/Evidence/v0.5.0-b-introduction/20261218-125314/steps.log) (44 checks) are VERIFIED. A second Test-StartCommand record ([evidence](../SpacewarTest/Evidence/v0.5.0-b-start/20261218-124714/steps.log)), also VERIFIED, comes from a mistake in the test runner script that ran it in place of Test-ServerStartup.

#### Second review: stage-start backup and room record integrity

A second review of 5100c89 found two gaps. A stage backup lost or damaged in the middle of a stage was rewritten from the current room, so S20's stage-start backup could silently become a mid-stage one. And a checkpoint's room record was checked only for its number of fields: a changed seed, position or stage could pass while the save itself matched its hash.

**Changes.** The stage backup is written only in a stage's first room: when no rotating copy and not the room record already holds another room of the same dungeon, seed and stage. A retry in the same room still counts as the first room, so a failed stage backup write is still retried. Later in the stage a missing or unusable backup is reported in each checkpoint line and left as it is; the next stage starts a new backup after copying the unusable files into `unusable-stage-*`. Manifests are now `NoahCheckpoint 2` and end with a checksum over their own lines. On reading, the room record must have 13 fields of the right kinds, finite positions, and name the stage its save was made in. Version 1 manifests from 5100c89 are still read, with the room record checks but no checksum.

**18 December 2026 · VERIFIED twice ([run 1](../SpacewarTest/Evidence/v0.5.0-b-checkpoints/20261218-174458/steps.log), [run 2](../SpacewarTest/Evidence/v0.5.0-b-checkpoints/20261218-175527/steps.log)).** NoahCoop 7DB212926602, driver 38ABB3F03D72. Test-Checkpoints.ps1 now has 27 checks; all passed in both runs, original saves unchanged. The new cases:

| Case | Observed |
| --- | --- |
| Changed seed in a room record | The newest copy's manifest no longer matched its checksum. It was not used; the other rotating copy was restored over a short slot. |
| Another stage, checksum made to match | The room record named another stage than its save, so the copy was unusable; the other rotating copy was restored. |
| Malformed room record, checksum made to match | With A's position set to NaN and B's save damaged, both were unusable and the stage backup waited for P1's approval as before. |
| Stage backup damaged mid-stage | The next room's checkpoint reported no stage backup for this stage and left the damaged files byte for byte. |
| Next stage after that | The first room of the next stage wrote a new stage backup, after the damaged files were copied aside. |

An [earlier pass](../SpacewarTest/Evidence/v0.5.0-b-checkpoints/20261218-173503/steps.log) on the same build is kept. It failed in the mid-stage case because the test damaged the backup before the restart's first save. The game had loaded the stage entrance with a new dungeon seed, which is a new stage start, and that first save correctly wrote a new backup. The test now waits for that save.

Same build: [Test-SlotSessions](../SpacewarTest/Evidence/v0.5.0-b-slots/20261218-180551/steps.log) (68 checks), [RefusedSave](../SpacewarTest/Evidence/v0.5.0-b-failures/RefusedSave/20261218-181350/evidence.json), [InterruptedWrite](../SpacewarTest/Evidence/v0.5.0-b-failures/InterruptedWrite/20261218-181529/evidence.json), [DriverDisabled](../SpacewarTest/Evidence/v0.5.0-b-failures/DriverDisabled/20261218-183343/evidence.json), [SeedFailure](../SpacewarTest/Evidence/v0.5.0-b-failures/SeedFailure/20261218-183446/evidence.json), [UnreadyProbe](../SpacewarTest/Evidence/v0.5.0-b-failures/UnreadyProbe/20261218-184103/evidence.json), [UnknownPrompt](../SpacewarTest/Evidence/v0.5.0-b-failures/UnknownPrompt/20261218-184147/evidence.json), [StallWatchdog](../SpacewarTest/Evidence/v0.5.0-b-failures/StallWatchdog/20261218-184259/evidence.json), [Test-StartCommand](../SpacewarTest/Evidence/v0.5.0-b-start/20261218-181640/steps.log) (31 checks), [Test-StartupGuards](../SpacewarTest/Evidence/v0.5.0-b-startup-guards/20261218-182249/steps.log) (12 checks), [Test-HostIntroduction](../SpacewarTest/Evidence/v0.5.0-b-introduction/20261218-182502/steps.log) (44 checks) and [Test-ServerStartup](../SpacewarTest/Evidence/v0.5.0-b-startup/20261218-183008/steps.log) (54 checks) are VERIFIED.

**Limit.** The first room is recognized from the rotating copies and the room record, which hold the last rooms reached. Only if both rotating copies and the room record were lost while the server ran mid-stage would the next room be taken as a stage start. Losing them while it is stopped holds the server at startup instead. A resume does not save the recorded room again, so the rotating copies do not fill up with one room.

### Step 10 suspends or ends a run

Step 10 (S08, S25–27) lets P1 suspend or end a run through the game's own system menu. S26 stays provisional and S27 open: this step records the native restrictions and applies them as they are.

**Native findings ([Probe-RunEnd](../SpacewarTest/Scenarios/Probe-RunEnd.ps1), [final probe](../SpacewarTest/Evidence/v0.5.0-b-runend-probe/20261218-192722/steps.log), early save).**

| Where | Save & Quit | Give Up |
| --- | --- | --- |
| Start room or cleared room | Offered | Offered |
| Uncleared fight | Disabled (`bDisableSuspend`, disabled view) | Offered |
| Town | Offered | Not shown |

- **Confirmation.** Each choice opens the game's one-button dialog. Its button is Yes, and Back is No. A declined Give Up saved nothing and left the menu open.
- **Give Up.** Yes calls `UpdateSaveParam(ResultDead)` and `SaveGame` in the same frame, then the results screen opens. After its button the system menu stays open in its `Exit` state. Once it is closed, as Back does, the game returns to town and saves again (`UpdateSaveParam(Free)` and `SaveGame`). The room record still pointed into the finished run.
- **Driver lessons.** Calling the menu's confirm handler directly left the dialog open, and Back with no event object threw. The [first three probes](../SpacewarTest/Evidence/v0.5.0-b-runend-probe/20261218-191520/steps.log) are kept as these failures. The driver now presses the dialog's own controls (`savedialog yes|no`).

**Changes.** P1's choices are files in the server's profile; the launcher's Stop Hosting writes them from step 13.
- `NoahServer.suspend` is Save & Quit. Where the game disables it, it is refused and the menu is closed with nothing changed. Otherwise the server presses the game's menu and Yes, checks that the save is Save & Quit's own (`SaveType` Any) in the current stage, and keeps it as a checkpoint with the room record. It then stops with the status "Suspended by P1".
- `NoahServer.giveup` asks for Give Up. The server writes `NoahServer-giveup.txt` with a new token, and the run continues. `NoahServer.giveup` naming that token confirms it, and `NoahServer.cancel` cancels it.
- **Run end.** After any run end, the server presses the results screen as a known one-button notice (S17) and closes the menu the game leaves open. It then records the town save as the session's checkpoint; the room record becomes a town record. After P1's Give Up, hosting stops with "Ended by P1 (Give Up)".
- **Restart after a run end.** A Give Up or results save newer than the last checkpoint is kept, not replaced, so a stop never revives a finished run.
- **Session summary.** Each checkpoint updates `NoahServer-session.txt` with state, place, difficulty, time and players, for the launcher's S08 prompt.
- **Stale choices.** Choices left in the profile before startup are discarded.

**18 December 2026 · VERIFIED twice ([run 1](../SpacewarTest/Evidence/v0.5.0-b-stop/20261218-194944/steps.log), [run 2](../SpacewarTest/Evidence/v0.5.0-b-stop/20261218-195414/steps.log)).** NoahCoop 969A77AF3D26, driver 8261FF6C7F20, [Test-StopHosting.ps1](../SpacewarTest/Scenarios/Test-StopHosting.ps1) with 14 checks on an isolated early save, original saves unchanged.

| Case | Observed |
| --- | --- |
| Stale choices | Suspend, Give Up and cancel files left before startup were discarded and did nothing. A cancel with nothing waiting was ignored. |
| Give Up not confirmed | The request wrote a token and the status asked for confirmation. A wrong token was ignored. The cancel removed the request, the save and room record were unchanged, and the next room saved normally. |
| Save & Quit in a fight | Refused: the game had disabled it. The menu was closed, nothing changed, and the server did not pause. |
| Run ends by itself | The driver ended the run through the game's own end-of-run call. The server pressed the results, reached town, recorded the town save, and the next run started. |
| Save & Quit | The menu, Yes, a verified save kept as a checkpoint, and the server stopped by itself. The restart verified that save and loaded straight into the same room. |
| Give Up | Request and confirmation, then the game's Give Up, the results, town recorded, and hosting stopped. The restart started in town, verified, without blocking. |
| Stop after the Give Up save | The process was killed right after Yes, before the results were pressed. The restart kept the Give Up save, pressed the results and recorded town. |

Two earlier passes on that test are kept. [194416](../SpacewarTest/Evidence/v0.5.0-b-stop/20261218-194416/steps.log): the shutdown handler replaced the stop reason in the status file, which is now kept. [194650](../SpacewarTest/Evidence/v0.5.0-b-stop/20261218-194650/steps.log): a case-insensitive check took "Dungeon seed restored" for a restore.

Test-Checkpoints cases 1b and 7b now let the server press the results. Case 1b arms its refused stage-backup write after town is recorded, because town is a stage start of its own. Same build: [Test-Checkpoints](../SpacewarTest/Evidence/v0.5.0-b-checkpoints/20261218-195808/steps.log) (27 checks), [Test-SlotSessions](../SpacewarTest/Evidence/v0.5.0-b-slots/20261218-200831/steps.log) (68), [Test-StartCommand](../SpacewarTest/Evidence/v0.5.0-b-start/20261218-201631/steps.log) (31), [Test-StartupGuards](../SpacewarTest/Evidence/v0.5.0-b-startup-guards/20261218-202238/steps.log) (12), [Test-HostIntroduction](../SpacewarTest/Evidence/v0.5.0-b-introduction/20261218-202445/steps.log) (44), [Test-ServerStartup](../SpacewarTest/Evidence/v0.5.0-b-startup/20261218-202953/steps.log) (54), [RefusedSave](../SpacewarTest/Evidence/v0.5.0-b-failures/RefusedSave/20261218-203331/evidence.json), [InterruptedWrite](../SpacewarTest/Evidence/v0.5.0-b-failures/InterruptedWrite/20261218-203510/evidence.json), [DriverDisabled](../SpacewarTest/Evidence/v0.5.0-b-failures/DriverDisabled/20261218-203620/evidence.json), [SeedFailure](../SpacewarTest/Evidence/v0.5.0-b-failures/SeedFailure/20261218-203724/evidence.json), [UnreadyProbe](../SpacewarTest/Evidence/v0.5.0-b-failures/UnreadyProbe/20261218-204339/evidence.json), [UnknownPrompt](../SpacewarTest/Evidence/v0.5.0-b-failures/UnknownPrompt/20261218-204423/evidence.json) and [StallWatchdog](../SpacewarTest/Evidence/v0.5.0-b-failures/StallWatchdog/20261218-204535/evidence.json) are VERIFIED.

**Not covered.**
- **Run end.** It was produced by the game's own end-of-run call, not by the party's defeat: the server's Noah cannot die, and players arrive in v0.5.1-b.
- **Save & Quit in town** was not run in these two passes; the review below covers it.
- **Restore checks.** What a suspended save restores (HP, potions, chests, drops, enemies) is step 02's evidence. Outstanding loot and interactions stay open under S27 (v0.5.2-b–v0.5.3-b), and queued suspension after a fight under S26 (v0.5.3-b).
- **Step 13.** The launcher's Stop Hosting buttons and its S08 prompt are step 13.
- **Give Up and a stop.** A Give Up stopped before town is recorded keeps hosting after the restart: the stop request lived in the stopped process.

#### Review: Give Up requests, the way back to town and unverified suspension

A source review found three gaps. All three are fixed and tested.
- **An old Give Up request could end a new run.** A request now belongs to its run: dungeon, seed and the run's number in this server. It is void once that run ends or another run is in progress, and its request file is removed. A confirmation with no request waiting is ignored.
- **A stop on the way back to town could leave recovery blocked.** The window lay between the game's town save and the server recording it. When the results show, the server now durably writes `NoahServer-runend.txt`, with the run's room record. At startup, a slot that the newest checkpoint does not explain is kept as the game's town save only when that record names the current room record and the newest checkpoint is that room. The slot must also be a town save (`SaveType` Free) from another stage than the run's, saved later and at the same difficulty. The server then records town and removes the record. Anything else still meets the step 06 guards.
- **An unverified Save & Quit stopped hosting at once.** Now nothing is recorded from it and the last valid checkpoint stays as it was. The server holds at the title, with its status blocked, until P1 checks the save again (`NoahServer.retry`) or stops hosting at that checkpoint (`NoahServer.end`). A retry never takes the slot from before Save & Quit as the suspension.

The test found two more problems:
- A server that had just finished Save & Quit in town could still start a developer run in its last update. Nothing else acts once the server is quitting.
- The session summary now names its room and checkpoint. At startup it follows the checkpoint verified or restored.

[Test-StopRecovery.ps1](../SpacewarTest/Scenarios/Test-StopRecovery.ps1) runs as an isolated slot session from the early save, the way P1 hosts. Only a slot session turns on the startup check for an existing session. Both audits now accept an isolated slot session's sessions root, and the failure audit also accepts the save audit's profile.

**19 December 2026 · VERIFIED twice ([run 1](../SpacewarTest/Evidence/v0.5.0-b-stop-recovery/20261218-214624/steps.log), [run 2](../SpacewarTest/Evidence/v0.5.0-b-stop-recovery/20261218-215613/steps.log)).** NoahCoop 48F3E5A6BEBE, driver F8276D31B516, 16 checks, original saves unchanged.

| Case | Observed |
| --- | --- |
| Old Give Up token | The request was void when its run ended by itself, and its file was removed. In the next run the old token was ignored, and the run went on and kept saving its rooms. |
| Stop on the way back to town | The driver stopped the server after the game's town save, before the server's first checkpoint write. The room record was still the run's. The restart kept the town save, recorded town, removed the run-end record, and hosting went on. |
| Unverified Save & Quit | The game's save write was refused. Nothing was recorded, the slot and room record were unchanged, and the server held, blocked, instead of quitting. A retry refused the old slot, and P1's end stopped hosting. The restart verified the last valid checkpoint and resumed it, and the summary named it. |
| Stop while the suspension is published | The restart restored the last published checkpoint of that room, resumed there, and the summary named the checkpoint in use. |
| Save & Quit deeper in the run | Two and three rooms in: the restart restored the room, seed, position within 1 unit and facing. |
| Save & Quit in town, then normal hosting | The town save was kept and hosting stopped. The restart in normal hosting was verified in town, the summary still said suspended, and nothing started for 15 s. P1's start command then started the run. |

Earlier passes of that test are kept as evidence of what they found:
- [211251](../SpacewarTest/Evidence/v0.5.0-b-stop-recovery/20261218-211251/steps.log): the reason for voiding a request.
- [211421](../SpacewarTest/Evidence/v0.5.0-b-stop-recovery/20261218-211421/steps.log): the audits could not run together.
- [212001](../SpacewarTest/Evidence/v0.5.0-b-stop-recovery/20261218-212001/steps.log): a check raced the next run.
- [212252](../SpacewarTest/Evidence/v0.5.0-b-stop-recovery/20261218-212252/steps.log): direct profile. A restored room save loaded with no stage, and the server began a new run without its guard.
- [213050](../SpacewarTest/Evidence/v0.5.0-b-stop-recovery/20261218-213050/steps.log): the summary check.
- [213515](../SpacewarTest/Evidence/v0.5.0-b-stop-recovery/20261218-213515/steps.log) and [214045](../SpacewarTest/Evidence/v0.5.0-b-stop-recovery/20261218-214045/steps.log): a run started while quitting.

Same build: [Test-StopHosting](../SpacewarTest/Evidence/v0.5.0-b-stop/20261218-215206/steps.log) (14 checks), [Test-Checkpoints](../SpacewarTest/Evidence/v0.5.0-b-checkpoints/20261218-220202/steps.log) (27), [Test-SlotSessions](../SpacewarTest/Evidence/v0.5.0-b-slots/20261218-221232/steps.log) (68), [Test-ServerStartup](../SpacewarTest/Evidence/v0.5.0-b-startup/20261218-223715/steps.log) (54), and the seven failure cases [RefusedSave](../SpacewarTest/Evidence/v0.5.0-b-failures/RefusedSave/20261218-224055/evidence.json), [InterruptedWrite](../SpacewarTest/Evidence/v0.5.0-b-failures/InterruptedWrite/20261218-224236/evidence.json), [DriverDisabled](../SpacewarTest/Evidence/v0.5.0-b-failures/DriverDisabled/20261218-224348/evidence.json), [SeedFailure](../SpacewarTest/Evidence/v0.5.0-b-failures/SeedFailure/20261218-224452/evidence.json), [UnreadyProbe](../SpacewarTest/Evidence/v0.5.0-b-failures/UnreadyProbe/20261218-225114/evidence.json), [UnknownPrompt](../SpacewarTest/Evidence/v0.5.0-b-failures/UnknownPrompt/20261218-225158/evidence.json) and [StallWatchdog](../SpacewarTest/Evidence/v0.5.0-b-failures/StallWatchdog/20261218-225311/evidence.json) are VERIFIED. [Test-StartCommand](../SpacewarTest/Evidence/v0.5.0-b-start/20261218-225454/steps.log) (31), [Test-StartupGuards](../SpacewarTest/Evidence/v0.5.0-b-startup-guards/20261218-230104/steps.log) (12) and [Test-HostIntroduction](../SpacewarTest/Evidence/v0.5.0-b-introduction/20261218-230314/steps.log) (44) are VERIFIED on a rerun. Their first passes ([222045](../SpacewarTest/Evidence/v0.5.0-b-start/20261218-222045/steps.log), [223136](../SpacewarTest/Evidence/v0.5.0-b-startup-guards/20261218-223136/steps.log), [223440](../SpacewarTest/Evidence/v0.5.0-b-introduction/20261218-223440/steps.log)) timed out because Steam's anonymous game-server login did not answer for about 10 minutes ("no anonymous login after 90 s"). No changed code had run yet.

**Not covered.**
- **Direct-profile developer tests.** They do not set the existing-session flag, so the guard against loading town instead of the run is off. So is the save-parameter refresh before the first save after a reload. In [212252](../SpacewarTest/Evidence/v0.5.0-b-stop-recovery/20261218-212252/steps.log) a room save made right after a resume later loaded with no stage. Hosting always uses slot sessions, where both apply. Step 15's regression pass should run these recovery cases as slot sessions.
- **Restarting after a Give Up.** A restart after an interrupted Give Up keeps hosting rather than stopping: a restart is P1's new start.
- **A real defeat.** It needs combat (v0.5.2-b) and is part of v0.5.3-b and v0.5.4-b.

#### Second review: checkpoint time, the town save's origin and a late Save & Quit save

- **The summary's checkpoint time was the time of writing.** At startup it is written again, so a restart made an older checkpoint look new. Each manifest already records when its checkpoint was made. The summary now gives that time (`saved=`), from the commit or from the checkpoint verified or restored at startup.
- **The run-end record kept a hash it never used.** It now keeps the run's last save as it was when the results showed: the game's own results save after Give Up (ResultDead), or the last room checkpoint when the run ended without one. The driver's `endrun` call saves nothing first. A town save is kept after a stop only if it follows that save: saved after it, at its difficulty, and with play time continuing from it within 10 minutes. The town save must also still match the record's room, the newest checkpoint and type Free in another stage.
- **A late Save & Quit save.** The failure audit's new `failsave delay-write N` lets the game write the save, puts the previous slot back once it changes, and returns the new save N seconds later.

**19 December 2026 · VERIFIED twice ([run 1](../SpacewarTest/Evidence/v0.5.0-b-stop-recovery/20261219-041621/steps.log), [run 2](../SpacewarTest/Evidence/v0.5.0-b-stop-recovery/20261219-042422/steps.log)).** NoahCoop 2EE0404B091A, driver 75769726A656, Test-StopRecovery with 22 checks, original saves unchanged. The new cases:

| Case | Observed |
| --- | --- |
| Checkpoint time across a restart | P1's end left the summary with the last checkpoint's own time. The restart kept that time, equal to the manifest's, rather than the time of the restart. |
| Checkpoint time after a restore | After the stop during publication, the summary named the checkpoint in use with its own time, and said restored when it was. |
| Substituted town save | A second slot session from the same template ended a run and recorded its own town save. That save was newer, at the same difficulty, and was copied over the slot while a genuine run-end record existed. The restart refused it ("play time (178.2 s) does not continue from the run's end (232.8 s)"), recorded nothing, kept the record and blocked. With the genuine town save back, the next restart recovered to town. |
| Late Save & Quit save | The save landed 30 s late. The server held, with the last valid checkpoint unchanged, and once the save was there, P1's retry verified it. It was kept as the suspension and hosting stopped. The restart resumed that room. |

[Run 20261219-041251](../SpacewarTest/Evidence/v0.5.0-b-stop-recovery/20261219-041251/steps.log) is kept: it required a results save, which a run ended by the driver does not write. [Test-StopHosting 20261219-043209](../SpacewarTest/Evidence/v0.5.0-b-stop/20261219-043209/steps.log) is kept too: its last case did the right thing, but the check ran after the next developer run had replaced the slot. It now checks as town is recorded. [20261219-052945](../SpacewarTest/Evidence/v0.5.0-b-stop/20261219-052945/steps.log) is kept as well. The test stopped the server right after Yes, before the game's Give Up save reached the disk. The restart then correctly resumed the run's last checkpoint, since the run had not ended on disk. The test now stops the server once that save is on disk.

Same build: [Test-StopHosting](../SpacewarTest/Evidence/v0.5.0-b-stop/20261219-052543/steps.log) (14 checks, and [again](../SpacewarTest/Evidence/v0.5.0-b-stop/20261219-053650/steps.log)), [Test-Checkpoints](../SpacewarTest/Evidence/v0.5.0-b-checkpoints/20261219-043609/steps.log) (27 checks), [Test-SlotSessions](../SpacewarTest/Evidence/v0.5.0-b-slots/20261219-044637/steps.log) (68), [Test-StartCommand](../SpacewarTest/Evidence/v0.5.0-b-start/20261219-045447/steps.log) (31), [Test-StartupGuards](../SpacewarTest/Evidence/v0.5.0-b-startup-guards/20261219-050100/steps.log) (12), [Test-HostIntroduction](../SpacewarTest/Evidence/v0.5.0-b-introduction/20261219-050312/steps.log) (44), [Test-ServerStartup](../SpacewarTest/Evidence/v0.5.0-b-startup/20261219-050823/steps.log) (54), [RefusedSave](../SpacewarTest/Evidence/v0.5.0-b-failures/RefusedSave/20261219-051216/evidence.json), [InterruptedWrite](../SpacewarTest/Evidence/v0.5.0-b-failures/InterruptedWrite/20261219-051357/evidence.json), [DriverDisabled](../SpacewarTest/Evidence/v0.5.0-b-failures/DriverDisabled/20261219-051507/evidence.json), [SeedFailure](../SpacewarTest/Evidence/v0.5.0-b-failures/SeedFailure/20261219-051610/evidence.json), [UnreadyProbe](../SpacewarTest/Evidence/v0.5.0-b-failures/UnreadyProbe/20261219-052232/evidence.json), [UnknownPrompt](../SpacewarTest/Evidence/v0.5.0-b-failures/UnknownPrompt/20261219-052316/evidence.json) and [StallWatchdog](../SpacewarTest/Evidence/v0.5.0-b-failures/StallWatchdog/20261219-052428/evidence.json) are VERIFIED.

**Not covered.** A substituted town save made within 10 minutes of play after the run's end, in the same playthrough and at the same difficulty, cannot be told from the genuine one. Such a save has to come from this session's own way back to town.

### Step 11 recovers from stalls

Step 11 (S17, S21–23, S44) adds a watchdog outside the game, so a frozen or crashed server cannot hide from it. The launcher runs it as `NoahCoopLauncher.exe --watchdog <settings>`. Host Co-op starts it from step 13.

**Native findings ([Probe-StorySkip](../SpacewarTest/Scenarios/Probe-StorySkip.ps1), [run 1](../SpacewarTest/Evidence/v0.5.0-b-story-skip-probe/20261219-063218/steps.log), [run 2](../SpacewarTest/Evidence/v0.5.0-b-story-skip-probe/20261219-063814/steps.log), early save).** The town scene after a run's end was held with no page pressed.
- **The skip button.** It is a hold button (`HoldButton`, button Y, 1.5 s) that stays closed until shown. Showing it (`Play`), as the game does when a player reaches for Skip, let its own timer fill, and the box skipped the scene by itself 3.6 s later, with no page pressed and no world change.
- **The old fallback.** Setting the box's `mSkip` directly, which the server's old 60-second fallback did, left the scene open for good, even after pages were pressed again. Filling the button (`Max`) or setting its hold flag while it was closed did nothing.
- **The game's own skip conditions.** The scene data and the box can each forbid skipping (`bDisableSkip`, `mEnableSkip`), and a scene can turn it off for a while (`SetTempDisableSkip`). The town scene allows it.

**Changes.**
- **Heartbeat.** The server writes `NoahServer-heartbeat.txt` from its main thread every second, with its pid, frame, state and any stuck state it found itself. A frozen main thread stops it.
- **Deliberate exits.** Before Save & Quit, Give Up and P1's end, the server writes `NoahServer-exit.txt` (durable, with its pid). Each start clears the old one.
- **Story scenes.** A scene that keeps moving is a story wait, however long. One that stands still for the scene limit (`-noah-scene-timeout`, 120 s by default) uses its own skip only where the scene allows it. Otherwise, or if the skip has not ended it 30 s later, the server reports itself stuck.
- **The watchdog.** It starts one headless server copy (never a player's game) and watches the heartbeat. It treats an exit with no exit record, no heartbeat for the freeze limit (60 s by default) and a reported stuck state as failures. It stops the old process and verifies it has ended before restarting; the host lock is a system mutex that ends with it. The restart resumes from the last checkpoint. Waiting, paused and blocked servers keep their heartbeat and are left alone, so a restart never answers a prompt or approves a rollback (S44).
- **Restart limit.** A restart fails if it is not ready within the startup limit (5 minutes) or fails again within the stable limit (10 minutes). Three in a row stop the watchdog with the status `gave-up` for P1. A stable restart resets the count. A first start that fails is not restarted, since startup offers its own retry (S09).
- **What it leaves.** `NoahWatchdog-status.txt` gives the state, server pid, restarts, failed restarts and the reason, for the launcher (step 13). The failed run's logs are kept beside the watchdog's log, because the next start overwrites them.

**19 December 2026 · VERIFIED twice ([run 1](../SpacewarTest/Evidence/v0.5.0-b-watchdog/20261219-064007/steps.log), [run 2](../SpacewarTest/Evidence/v0.5.0-b-watchdog/20261219-064525/steps.log)).** NoahCoop 012987987F94, driver 745CA335129F, Test-Watchdog with 11 checks on one slot session with the failure audit, the freeze limit at 10 s and the stable limit at 60 s, original saves unchanged.

| Case | Observed |
| --- | --- |
| Heartbeat | The watchdog started the server. Its heartbeat named that server and advanced. |
| Frozen main thread | `failstall 15000` froze it. After 10 s with no heartbeat the watchdog stopped it, verified it had ended and restarted it. The restart verified its checkpoint at startup. The frozen run's logs were kept, with the game's own hang entry. |
| Crash | A killed server was restarted. It came soon after the last restart, so that restart counted as failed. After 60 s stable the count was reset. |
| Intended hold | An unknown blocking menu paused the server for 20 s with its heartbeat going, and nothing restarted. |
| Scene that allows skipping | Held still, the town scene ended with its own skip after the scene limit, with no restart. |
| Scene with skipping disabled | With the scene's own `SetTempDisableSkip`, it was never skipped. The server reported itself stuck and the watchdog restarted it. |
| Save & Quit | The watchdog ended with `finished` and started nothing. |
| Room loads | Over these runs, with their room loads and returns to town, only the three injected failures restarted the server. |
| Three failed restarts | With the test holding the host lock, as another server would, each restart was refused. After exactly three the watchdog stopped with `gave-up`. |
| Failed first start | With the lock still held, a new watchdog's first start failed. It was not restarted (`startup-failed`). |

[Run 20261219-062659](../SpacewarTest/Evidence/v0.5.0-b-watchdog/20261219-062659/steps.log) is kept: the server filled the skip button and set `mSkip`, the scene stayed open, and after 30 s the server reported itself stuck and was restarted. That failure led to the probe above. The launcher's own [package check](../NoahCoopLauncher/Test-Package.ps1) passed with the new mode.

On the same build (NoahCoop 012987987F94): [Test-StopRecovery](../SpacewarTest/Evidence/v0.5.0-b-stop-recovery/20261219-065032/steps.log) (22 checks), [Test-StopHosting](../SpacewarTest/Evidence/v0.5.0-b-stop/20261219-065818/steps.log) (14), [Test-StartupGuards](../SpacewarTest/Evidence/v0.5.0-b-startup-guards/20261219-072543/steps.log) (12), [Test-ServerStartup](../SpacewarTest/Evidence/v0.5.0-b-startup/20261219-073231/steps.log) (54), [RefusedSave](../SpacewarTest/Evidence/v0.5.0-b-failures/RefusedSave/20261219-073605/evidence.json), [InterruptedWrite](../SpacewarTest/Evidence/v0.5.0-b-failures/InterruptedWrite/20261219-073746/evidence.json), [DriverDisabled](../SpacewarTest/Evidence/v0.5.0-b-failures/DriverDisabled/20261219-073857/evidence.json), [SeedFailure](../SpacewarTest/Evidence/v0.5.0-b-failures/SeedFailure/20261219-074001/evidence.json), [UnreadyProbe](../SpacewarTest/Evidence/v0.5.0-b-failures/UnreadyProbe/20261219-074625/evidence.json), [UnknownPrompt](../SpacewarTest/Evidence/v0.5.0-b-failures/UnknownPrompt/20261219-074709/evidence.json) and [StallWatchdog](../SpacewarTest/Evidence/v0.5.0-b-failures/StallWatchdog/20261219-074821/evidence.json) are VERIFIED.

The same batch failed three tests ([Test-Checkpoints](../SpacewarTest/Evidence/v0.5.0-b-checkpoints/20261219-070218/steps.log), [Test-StartCommand](../SpacewarTest/Evidence/v0.5.0-b-start/20261219-072037/steps.log), [Test-HostIntroduction](../SpacewarTest/Evidence/v0.5.0-b-introduction/20261219-072751/steps.log)) for one reason: the new heartbeat file was not on the list of known server files. A slot's waiting profile refused to be replaced ("Unexpected data in the waiting profile"), and the nothing-valid case counted the heartbeat as a changed file. The waiting profile now accepts the heartbeat and exit files, and that test leaves them out of its comparison, as it does the status file. On NoahCoop 494C17F5697B: [Test-Checkpoints](../SpacewarTest/Evidence/v0.5.0-b-checkpoints/20261219-075027/steps.log) (27 checks), [Test-StartCommand](../SpacewarTest/Evidence/v0.5.0-b-start/20261219-080045/steps.log) (31), [Test-HostIntroduction](../SpacewarTest/Evidence/v0.5.0-b-introduction/20261219-080650/steps.log) (44), [Test-SlotSessions](../SpacewarTest/Evidence/v0.5.0-b-slots/20261219-081151/steps.log) (68) and [Test-Watchdog](../SpacewarTest/Evidence/v0.5.0-b-watchdog/20261219-081948/steps.log) (11) are VERIFIED.

The watchdog now starts the server hidden, as the other tests do, because the BepInEx console otherwise opened a window for every start and restart. Test-Watchdog also starts the launcher hidden, and Test-HostIntroduction starts P1's game hidden. On that build: [Test-Watchdog](../SpacewarTest/Evidence/v0.5.0-b-watchdog/20261219-082544/steps.log) (11 checks) and [Test-HostIntroduction](../SpacewarTest/Evidence/v0.5.0-b-introduction/20261219-083050/steps.log) (44) are VERIFIED.

**Review · 19 December 2026.** A review of the pushed step found four problems and asked for the tests below. Every earlier result above is kept as the record of its own build.
- **One-time choices were repeated.** A restart reused the launch arguments, so a crash after a confirmed fresh session or an archive restoration could have archived or restored again. Restarts now leave out `-noah-fresh-session` and `-noah-restore-archive <id>`, and the watchdog logs what it leaves out.
- **The heartbeat could be lost in the profile move.** While P1 is in the introduction the server waits in a waiting profile and later moves to the slot session (step 07), but the watchdog read one fixed profile. The watchdog now names its own folder (`-noah-watch`), where the server writes its heartbeat and exit record. The heartbeat names the current profile, which the watchdog follows.
- **Stability counted from the first hold.** A restart held paused or blocked could reset the failed-restart count. Only continuous time ready or waiting now counts. Paused and blocked servers are still never restarted.
- **The watchdog's own files.** A write error in its log or status could end the watchdog and leave the server unwatched. Lines and status are now kept and retried, the trouble is logged once the files work again, and a server that cannot be started counts as a failed restart.
- **Story choices (S17), native evidence.** The game's scene script has no choice or branch node. Its about 40 node types are text, fades, characters, sound, waits, `ButtonWait` and `DisableSkip`. The scene box (`EventDialog`) only moves forward (next page, button wait, skip, fast-forward), and its popup is text only. A scene skip therefore never answers a choice. Decisions outside scenes are other menus, and an unknown one pauses the server, never pressed (step 03).

**19 December 2026 · VERIFIED twice ([run 1](../SpacewarTest/Evidence/v0.5.0-b-watchdog/20261219-100230/steps.log), [run 2](../SpacewarTest/Evidence/v0.5.0-b-watchdog/20261219-101412/steps.log)).** NoahCoop 0BB2238C039B, driver 5103257D3606, Test-Watchdog with 22 checks, original saves unchanged. The 11 checks above passed again, with these new cases.

| Case | Observed |
| --- | --- |
| Heartbeat gaps | Through startup, room loads and town, the longest gap between heartbeats was 1.3 s against the 10 s freeze limit. |
| Fresh session, then a crash | The restart left `-noah-fresh-session` out, resumed the new session and archived nothing more. |
| Both rotating checkpoints damaged | Damaged during a freeze, so the restart found both unusable and waited for P1's rollback approval. Held 75 s, longer than the stable limit, the failed-restart count stayed at 1. After the approval play resumed, and only then did stable time reset the count. |
| Confirmed Give Up | The watchdog ended with `finished` (abandoned, Give Up by P1) and started nothing. |
| Archive restoration, then a crash | The restart left `-noah-restore-archive` out and resumed the restored session without restoring it again. |
| Saves that keep failing | With the slot held open, four failed saves paused the server for P1. It stayed paused 20 s with no restart, and P1's end was a deliberate exit. |
| Introduction | Hosting started in slot 2's waiting profile while P1's game had no playthrough ID. It waited 20 s with its heartbeat going. Once the ID was recorded it moved to the slot session, and the watchdog followed without a restart. A crash there restarted it: it checked P1's save in the waiting profile again and resumed the same session. |
| Locked watchdog files | With the watchdog's log and status locked, a crash was still restarted. The kept lines were written once the files were free, and watching continued. |

Five runs on the way failed on the test itself, each kept: [20261219-090913](../SpacewarTest/Evidence/v0.5.0-b-watchdog/20261219-090913/steps.log) looked for the session choice in the server log, which opens after it; [20261219-091653](../SpacewarTest/Evidence/v0.5.0-b-watchdog/20261219-091653/steps.log) and [20261219-092725](../SpacewarTest/Evidence/v0.5.0-b-watchdog/20261219-092725/steps.log) counted the watchdog's "no restart" line as a restart (PowerShell matching ignores case); [20261219-093745](../SpacewarTest/Evidence/v0.5.0-b-watchdog/20261219-093745/steps.log) wrote the ID store with an empty line, which the server rightly refused; [20261219-095104](../SpacewarTest/Evidence/v0.5.0-b-watchdog/20261219-095104/steps.log) read the heartbeat before the restarted server had moved back to its session. In each the server behaved as described above.

**Full regression on the final build (NoahCoop 0BB2238C039B, driver 5103257D3606).** Every earlier v0.5.0-b check was run again after the review fixes, and all are VERIFIED with the original saves unchanged: [Test-Watchdog](../SpacewarTest/Evidence/v0.5.0-b-watchdog/20261219-101412/steps.log) (22 checks), [Test-StopRecovery](../SpacewarTest/Evidence/v0.5.0-b-stop-recovery/20261219-102539/steps.log) (22), [Test-StopHosting](../SpacewarTest/Evidence/v0.5.0-b-stop/20261219-103320/steps.log) (14), [Test-Checkpoints](../SpacewarTest/Evidence/v0.5.0-b-checkpoints/20261219-103731/steps.log) (27), [Test-SlotSessions](../SpacewarTest/Evidence/v0.5.0-b-slots/20261219-104805/steps.log) (68), [Test-StartCommand](../SpacewarTest/Evidence/v0.5.0-b-start/20261219-105619/steps.log) (31), [Test-StartupGuards](../SpacewarTest/Evidence/v0.5.0-b-startup-guards/20261219-110232/steps.log) (12), [Test-HostIntroduction](../SpacewarTest/Evidence/v0.5.0-b-introduction/20261219-110442/steps.log) (44), [Test-ServerStartup](../SpacewarTest/Evidence/v0.5.0-b-startup/20261219-110956/steps.log) (54) and the Step 03 failure cases [RefusedSave](../SpacewarTest/Evidence/v0.5.0-b-failures/RefusedSave/20261219-111353/evidence.json), [InterruptedWrite](../SpacewarTest/Evidence/v0.5.0-b-failures/InterruptedWrite/20261219-111535/evidence.json), [DriverDisabled](../SpacewarTest/Evidence/v0.5.0-b-failures/DriverDisabled/20261219-111647/evidence.json), [SeedFailure](../SpacewarTest/Evidence/v0.5.0-b-failures/SeedFailure/20261219-111751/evidence.json), [UnreadyProbe](../SpacewarTest/Evidence/v0.5.0-b-failures/UnreadyProbe/20261219-112414/evidence.json), [UnknownPrompt](../SpacewarTest/Evidence/v0.5.0-b-failures/UnknownPrompt/20261219-112459/evidence.json), [StallWatchdog](../SpacewarTest/Evidence/v0.5.0-b-failures/StallWatchdog/20261219-112613/evidence.json). The launcher's `Test-Package.ps1` passed on the same launcher build. SteamDrop stays with Step 12.

**Second review · 19 December 2026.** Two edge cases in the watchdog, both fixed in the launcher only:

- **A freeze counted as stable time.** Stability was measured on the clock from the first healthy state, and a frozen server keeps its last state. A freeze 9.5 minutes into a restart could reset the failed-restart count at 10 minutes, before the freeze was noticed. Stable time now runs only up to the last heartbeat.
- **Quoted one-time arguments.** Restart arguments were compared with their quote marks, so `"-noah-fresh-session"` would have been repeated. Windows removes the quotes before the game reads them, so names are now compared without them.

**19 December 2026 · VERIFIED twice ([run 1](../SpacewarTest/Evidence/v0.5.0-b-watchdog/20261219-121655/steps.log), [run 2](../SpacewarTest/Evidence/v0.5.0-b-watchdog/20261219-122939/steps.log)).** Launcher with both fixes; NoahCoop 1D581E2FAE68 and driver F3A2C842321E are built from the same mod source as the full regression above, and differ only in the commit they embed. Test-Watchdog now has 24 checks, original saves unchanged:

- Restart arguments, read the way the game reads them, leave out `-noah-fresh-session` and `-noah-restore-archive` whether quoted or not, and keep every other argument whole (6 cases, without starting the game).
- A freeze 55 s into a restart (stable limit 60 s) was noticed 65 s after the server was ready, past the limit on the clock. The count was not reset, and the restart counted as failed (2 in a row). Only 60 s of heartbeats afterwards reset it.
- The fresh-session and archive-restoration crash cases now pass their choices quoted, and the restart still resumes without repeating them.

The [first two runs](../SpacewarTest/Evidence/v0.5.0-b-watchdog/20261219-120430/steps.log) ([second](../SpacewarTest/Evidence/v0.5.0-b-watchdog/20261219-121034/steps.log)) passed every new check but failed the test's own total, which still expected three injected restarts; the extra freeze makes four. Only the launcher changed, so the other regressions above stand; the launcher's `Test-Package.ps1` passed again.

**Not covered.** Showing the skip button skips a scene headless, where no input reads as held. The watchdog's status reaches P1 only through the launcher, from step 13, which also sets its limits and runs it on Host Co-op. A Steam service outage while the process stays up is step 12. The empty-session timeout (S11) and inactivity are step 13.
### Step 12 checks server Steam connectivity

Step 12 (S32) closes SteamDrop: a server that loses its anonymous Steam login while its process keeps running. The earlier Steam checks stand: anonymous login next to desktop Steam in both launch orders ([Test-SteamServer](../SpacewarTest/Evidence/v0.5.0-b-steam/20261213-215724)) and the lobby reaching a restarted server through its new ID ([Test-LobbyServer](../SpacewarTest/Evidence/v0.5.0-b-lobby/20261214-145821)).

**Native findings.**
- **Steam does not log a game server on again by itself after a logoff.** In the [Step 03 baseline](../SpacewarTest/Evidence/v0.5.0-b-failures/SteamDrop/20261216-171653/evidence.json) the server noticed the loss and stayed logged off. On 19 December the game server's own callbacks reported the disconnect (SteamServersDisconnected, result 1) and nothing after it until the server called `LogOnAnonymous` again.
- **A reconnection in the same process keeps the same Steam ID.** In every run below the ID after each reconnection matched the one before; only a new process got a new ID (each run's server had a different one). The road map's "new server ID" holds for a restart; within the process the current ID is what must be reported, as the Step 15 line below already says.

**Changes.**
- **Reconnection.** On a lost login the server waits 10 s for Steam's own reconnection, then logs on again at 10, 20 and 40 s and then every 60 s, for as long as the process runs, without a restart. A first logon that takes over 90 s is retried the same way. Each attempt and the game server's connect and disconnect callbacks are logged.
- **The ID file.** `NoahServer-steam.txt` is removed when the login is lost, since that ID no longer reaches the server, and written again at the next logon with the ID the server then has.
- **Status.** While the login is lost the server is `unavailable`, with the step `Steam login lost: waiting for Steam to reconnect` or `... logging on again (attempt N)`. It answers no probe, and is ready again once logged on.
- **Test controls.** The isolated driver's `failsteam refuse N` refuses the server's next N logon attempts, to keep Steam away while the process runs; `failsteam logoff` drops the login as before.

**19 December 2026 · VERIFIED twice ([run 1](../SpacewarTest/Evidence/v0.5.0-b-failures/SteamDrop/20261219-133730/evidence.json), [run 2](../SpacewarTest/Evidence/v0.5.0-b-failures/SteamDrop/20261219-133914/evidence.json)).** NoahCoop 6903B9765913, driver D417F6531C33, `Test-ServerFailures.ps1 -Case SteamDrop` with 11 checks on the early save, original saves unchanged. Both outages fell during the developer test's automatic dungeon start, and the run went on: the first room checkpoint was saved while the login was lost.

| Check | Result |
|---|---|
| Before | The server's ID answered a probe in town. |
| Login lost | The ID file was removed, the status was `unavailable` / `Steam login lost`, and the ID gave no answer. |
| Reconnection | One logon attempt 10 s after the loss; logged on again 11.3 to 11.4 s after it. The ID file holds the current ID, which answers. |
| Steam kept away | Two attempts refused, the third logged on; waits 10, 20 and 40 s; the status named each attempt; reconnected about 41.5 s after the loss, and the current ID answers. |
| Process | The same server process ran throughout. |

A probe that should be answered gets a second, recorded try. In [one earlier run](../SpacewarTest/Evidence/v0.5.0-b-failures/SteamDrop/20261219-133207/steps.log) on the same build no Steam connection request reached the server for 12 s from the first probe and the probe after the first reconnection, while a later probe in that run reached the same ID. That run was rejected; neither verified run needed a second try. [Two runs before it](../SpacewarTest/Evidence/v0.5.0-b-failures/SteamDrop/20261219-132818/steps.log) ([second](../SpacewarTest/Evidence/v0.5.0-b-failures/SteamDrop/20261219-133002/steps.log)) required a new ID after the reconnection and failed on it, which is how the same-ID finding was made, and a test bug read the first reconnection as one character. [Run 133416](../SpacewarTest/Evidence/v0.5.0-b-failures/SteamDrop/20261219-133416/steps.log) passed every check and was rejected by the offline assertion's own pattern, since fixed.

**Regression on the step 12 build (NoahCoop 6903B9765913, driver D417F6531C33).** Every earlier v0.5.0-b check was run again on this build, and all are VERIFIED with the original saves unchanged: [Test-Watchdog](../SpacewarTest/Evidence/v0.5.0-b-watchdog/20261219-134235/steps.log) (24 checks), [Test-StopRecovery](../SpacewarTest/Evidence/v0.5.0-b-stop-recovery/20261219-135520/steps.log) (22), [Test-StopHosting](../SpacewarTest/Evidence/v0.5.0-b-stop/20261219-140247/steps.log) (14), [Test-Checkpoints](../SpacewarTest/Evidence/v0.5.0-b-checkpoints/20261219-140649/steps.log) (27), [Test-SlotSessions](../SpacewarTest/Evidence/v0.5.0-b-slots/20261219-141712/steps.log) (68), [Test-StartCommand](../SpacewarTest/Evidence/v0.5.0-b-start/20261219-142514/steps.log) (31), [Test-StartupGuards](../SpacewarTest/Evidence/v0.5.0-b-startup-guards/20261219-143119/steps.log) (12), [Test-HostIntroduction](../SpacewarTest/Evidence/v0.5.0-b-introduction/20261219-143330/steps.log) (44), [Test-ServerStartup](../SpacewarTest/Evidence/v0.5.0-b-startup/20261219-143845/steps.log) (54), and the failure cases [RefusedSave](../SpacewarTest/Evidence/v0.5.0-b-failures/RefusedSave/20261219-144232/evidence.json), [InterruptedWrite](../SpacewarTest/Evidence/v0.5.0-b-failures/InterruptedWrite/20261219-144412/evidence.json), [DriverDisabled](../SpacewarTest/Evidence/v0.5.0-b-failures/DriverDisabled/20261219-144522/evidence.json), [SeedFailure](../SpacewarTest/Evidence/v0.5.0-b-failures/SeedFailure/20261219-144626/evidence.json), [UnreadyProbe](../SpacewarTest/Evidence/v0.5.0-b-failures/UnreadyProbe/20261219-145242/evidence.json), [UnknownPrompt](../SpacewarTest/Evidence/v0.5.0-b-failures/UnknownPrompt/20261219-145327/evidence.json) and [StallWatchdog](../SpacewarTest/Evidence/v0.5.0-b-failures/StallWatchdog/20261219-145441/evidence.json). [Test-LobbyServer](../SpacewarTest/Evidence/v0.5.0-b-lobby/20261219-134123/steps.log) passed as before. The launcher did not change in step 12.

**Not covered.** The outage here is the server's own logoff and refused logons in its process; a real network loss would also take desktop Steam's player login, which the game needs, and was not produced. Lobby routing after Steam returns, players' links during an outage and refusing unauthenticated joins are v0.5.1-b (S32). The launcher's display of the status is step 13.
#### Step 12 review

A source review found three gaps, all confirmed in the code. A failed removal or write of `NoahServer-steam.txt` was logged once and never tried again, so a locked file could keep an old ID during an outage or leave a reconnected server with no ID while it reported itself ready. A killed server left its ID file behind, and the next process kept it until its own logon, however long that took. And the 90 s first-logon message counted from the server's start, so an outage later in a run would report "no anonymous login after 90 s" at once (the verified runs above lost the login within 90 s of the start, so they never showed it).

**Fixes.**
- **The ID file follows the login.** While logged on it must hold the current ID, otherwise it must be absent. A removal or write that fails is retried every 2 s, a written file is read back, and the log names the number of tries. Until the file holds the current ID the server is `unavailable` (or `starting`) with the step `Publishing the server's Steam ID for the lobby`.
- **A killed server's ID.** At its Steam start, and when it moves to a slot session, the server removes any ID file it did not write, before it logs on.
- **The first-logon limit** applies only to the first logon. A logon after an outage logs the outage's own time ("after 11.6s of the outage").
- **Test controls.** `failsteam lockid S` holds the ID file open with no sharing for S seconds (creating a placeholder if there is none), and the server option `-noah-fail-steam-refuse N` refuses the first N logons from the start.

**SteamDrop now has 16 checks**, adding: Steam kept away for four refusals, so the waits reach the 60 s cap (10, 20, 40, 60, 60 s); the ID file locked when the login is lost (removal retried, done while the login was still lost); the file locked when the server logs on again (unavailable until the current ID is written, then it answers); outages more than 90 s after the start with no first-logon message; and a killed server whose ID file is removed by the next process before that process's own logon, which Steam refuses once, so it logs on after its 90 s limit with a new ID that answers. Test-Watchdog has a 25th check: a Steam outage with one refused logon while the watchdog supervises the server; the heartbeat reports `unavailable`, the server logs on again by itself and is not restarted.

**19 December 2026 · VERIFIED twice ([run 1](../SpacewarTest/Evidence/v0.5.0-b-failures/SteamDrop/20261219-152900/evidence.json), [run 2](../SpacewarTest/Evidence/v0.5.0-b-failures/SteamDrop/20261219-153639/evidence.json)).** NoahCoop E02898E614D6, driver C2DC8C609428, 16 checks each, original saves unchanged, no probe retries. Both runs: reconnection about 11.8 s after an ordinary loss; about 141.6 s with four refusals (waits 10, 20, 40, 60, 60 s); with the file locked at the loss, removal after 8 and 9 tries while the login was still lost, then logon after 2 attempts (about 21.5 s); with the file locked at the logon, `unavailable: Publishing the server's Steam ID for the lobby` until the 8th try wrote it; the next process removed the killed server's ID, logged on at about 91.7 s and wrote a new ID that answered. The [first run on this build](../SpacewarTest/Evidence/v0.5.0-b-failures/SteamDrop/20261219-150724/evidence.json) passed all 16 checks but was rejected: the offline assertion expected 15. With the count corrected it evaluates VERIFIED offline, and it is kept as rejected.

**Targeted regression for the review fixes** (AGENTS.md: targeted after each step, the full suite in Step 15). The fixes change when the server is ready (it now waits for its ID file), what it does at its Steam start, and the move from the waiting profile to the slot session. Run on the same build, all VERIFIED (the lobby test PASS) with original saves unchanged:
- **Steam ID and lobby:** [Test-LobbyServer](../SpacewarTest/Evidence/v0.5.0-b-lobby/20261219-154418/steps.log), which reads the ID file and reaches a restarted server through its new ID.
- **Watchdog supervision of an outage:** [Test-Watchdog](../SpacewarTest/Evidence/v0.5.0-b-watchdog/20261219-154530/steps.log) (25 checks; an [earlier run](../SpacewarTest/Evidence/v0.5.0-b-watchdog/20261219-151507/steps.log) passed with the new check worded "about 30 s", corrected to the 20 s it lasts).
- **Readiness:** [Test-ServerStartup](../SpacewarTest/Evidence/v0.5.0-b-startup/20261219-162101/steps.log) (54), [UnreadyProbe](../SpacewarTest/Evidence/v0.5.0-b-failures/UnreadyProbe/20261219-162446/evidence.json) (no answer before readiness, S09) and [Test-StartCommand](../SpacewarTest/Evidence/v0.5.0-b-start/20261219-162530/steps.log) (31; P1's start counts only when ready).
- **The profile move:** [Test-HostIntroduction](../SpacewarTest/Evidence/v0.5.0-b-introduction/20261219-163142/steps.log) (44), from the waiting profile into the slot session.
- **Restarts and stops, which these servers go through:** [Test-StopRecovery](../SpacewarTest/Evidence/v0.5.0-b-stop-recovery/20261219-155845/steps.log) (22), [Test-StopHosting](../SpacewarTest/Evidence/v0.5.0-b-stop/20261219-160625/steps.log) (14) and [Test-Checkpoints](../SpacewarTest/Evidence/v0.5.0-b-checkpoints/20261219-161027/steps.log) (27). These ran as part of a full pass that was stopped after Test-Checkpoints when the policy changed to targeted tests.

**Not rerun.** Slot sessions (the watchdog runs start slot sessions), startup guards (their paths are unchanged) and the RefusedSave, InterruptedWrite, SeedFailure, DriverDisabled, StallWatchdog and UnknownPrompt cases (save, seed, menu and stall paths unchanged). All passed on the step 12 build above, and Step 15 runs the full suite.

### Step 13 connects launcher controls

Step 13 (S08, S11, S24–25, S37) connects Host Co-op in the launcher to the server and its watchdog, and adds the empty-session timeout. P1 decided on 19 December 2026 that Host Co-op picks one of P1's save slots in the launcher, and that the server's world template is made natively on P1's PC, with no save file shipped. The design is in [PERSISTENT-SESSION.md](PERSISTENT-SESSION.md) (Host Co-op in the launcher, the native template, the empty session).

**Native findings.**
- **The template is made the game's own way.** It goes through the title, the load menu's empty slot and its difficulty dialog, the Normal difficulty, the opening pressed through, the tutorial ended with the game's own `EndDungeonTarget(EndDungeonType.Tutorial)`, town and the slot's first save, at story phase 10020. The load menu's Difficulty dialog had to be answered too: the [first probe](../SpacewarTest/Evidence/v0.5.0-b-template-probe/20261219-165500/steps.log) waited on it. [Probe 165745](../SpacewarTest/Evidence/v0.5.0-b-template-probe/20261219-165745/steps.log) passed, and so did [174135](../SpacewarTest/Evidence/v0.5.0-b-template-probe/20261219-174135/steps.log) without the test driver.
- **A new game has Give Up off.** The game turns its saved Give Up switch on (disabled) as the new file is made, right after the difficulty choice and before the tutorial, and nothing up to phase 10020 turns it off ([probe 185012](../SpacewarTest/Evidence/v0.5.0-b-template-probe/20261219-185012/steps.log), which logs every change; [184720](../SpacewarTest/Evidence/v0.5.0-b-template-probe/20261219-184720/steps.log) read it from the template's save). The game sets the field directly: its `SetDisbleGiveup` was never called. In all 301 earlier menu records, from seeds at phase 10030, Give Up was offered. So a session from a new template cannot Give Up, and loaded into town it cannot Save & Quit there, until its story moves on, as in a new game. **Unverified:** whether a tutorial played to its own end turns Give Up on sooner. The template, like Test-HostIntroduction, ends the tutorial with the game's call. Nothing is changed to work around it.
- **The game's menu decides.** The system menu exists once, in the scene (logged), and its switches are the game's. In a town the session was loaded into, Save & Quit was off. In a town reached after a run's end it was offered, as in step 10, and the verified run's Save & Quit there was the game's own.
- **Windows.** A WinForms label hides "&" unless `UseMnemonic` is off; the launcher's status read "Save  Quit". A message box shows "&" as written. Both were checked on screen, since UI Automation drops a title's first "&" either way. Flat buttons expose no UI Automation patterns, so the test finds controls by their text and clicks with `BM_CLICK`. Owned dialogs appear under the main window, not beside it.

**Changes.**
- **Launcher.** Host Co-op checks the install, keeps the server copy current (hard links, BepInEx without P1's co-op files, audio off), makes the template once, shows the slot picker and, for a slot with a session, the S08 prompt: where (stage and room by name), state, difficulty, checkpoint time and players, with Resume Session, Start New Session after confirmation, and Cancel. It then starts the watchdog in normal hosting (no developer start; P1's game opens unless it is already running). While hosting the window shows the server's status and P1's controls. Stop Hosting offers Save & Quit, Give Up (only in a run, confirmed against the server's request) and Cancel; before a world is hosted it stops the server. When the game refuses Save & Quit or Give Up, the launcher shows the server's reason and hosting goes on. Closing goes to the tray, and a second launcher brings the window back. The empty-session timeout can be set to 5, 10, 15, 30 or 60 minutes, or unlimited. Joining a friend starts no server; the running-game check ignores the server copy. `--dev --test-root` runs it from a test copy.
- **Server.** `-noah-make-template` makes the template (exempt from the S02 start guard: it is the game's own new file, not a run). `-noah-empty-timeout` sets the wait. The S11 freeze opens the system menu when the last player leaves and closes it when one returns; initial waiting never times out. On timeout the freeze menu is closed and Save & Quit runs as P1's Stop Hosting does. Where the game refuses it, an uncleared fight (S47) or such a town, the server stops at the last valid checkpoint and writes the session summary. The exit kind is `timeout`, which the watchdog does not restart. In a town without Save & Quit, P1's Stop Hosting also stops at the town checkpoint. A refused Save & Quit or Give Up is written to `NoahServer-stop-refused.txt` for the launcher.
- **Test controls.** The isolated driver's `players N` reports connected players to the server (connections are v0.5.1-b), which triggers inactivity directly. `Test-Launcher.ps1` drives the real launcher window on a test copy of the game (`SpacewarTest\Dual\Host`) with UI Automation; `Probe-Template.ps1` makes a template alone.

**19 December 2026 · VERIFIED ([run 20261219-205844](../SpacewarTest/Evidence/v0.5.0-b-launcher/20261219-205844/steps.log)).** NoahCoop 06E5A130CA67, driver 64724BBECC56, launcher 7AC44F281AD6, 44 checks, original saves unchanged. The empty-session timeout was 0.5 min. The template was made from the second session on; the fight phase's second session used a template from the step 10 seed (phase 10030), started through the confirmed Start New Session.

| Phase | Checks |
|---|---|
| First Host Co-op | The timeout shown; one template run, made natively (phase 10020) with the tutorial ended the game's way; the server copy hard-linked; one slot picker with each slot's save and session; one watchdog and server with normal hosting arguments; Host Co-op hidden while hosting; Start run offered in town. |
| Tray | Closing keeps the launcher, watchdog and server running with no window; a second launcher exits and the same window comes back. |
| Initial waiting and inactivity | 40 s past the timeout with nobody ever connected: no freeze or timeout. After a player left: play frozen, and resumed when the player came back. The timeout setting is saved and offers Unlimited. |
| Timeout in town | The game offered no Save & Quit in that town: stopped at the town checkpoint with exit kind `timeout` and no restart; the session summary kept for resume; the launcher shows the end. |
| S08 prompt | The slot shows its session; the prompt names where, state, difficulty, checkpoint time and players; Cancel and a declined Start New Session change nothing; Resume keeps the session. |
| Empty fight | A run started by Start run, through the game's room changes to an uncleared fight; the timeout stopped at the room's entrance (S47, the game refused Save & Quit); the S08 prompt names the stage and room; Resume. |
| Refusals | Stop Hosting Cancel sends nothing. Give Up names the run; the game refused it (phase 10020) and the launcher showed why, as for Save & Quit in the fight; hosting went on, and the timeout ended it. |
| Later session | Confirmed Start New Session set the old session aside (archives 1 to 2); a run started and Give Up through the launcher ended it in town. Back in town, Give Up is unavailable and Save & Quit was the game's own, with the status label showing "&" as written (its `SS_NOPREFIX` style, since UI Automation drops it either way). Stop Hosting while the server was starting stopped it; closing without hosting exits. P1's test slot save unchanged. |

**Rejected runs.** Each failure was fixed before the next run.
- Before the full runs: [170907](../SpacewarTest/Evidence/v0.5.0-b-launcher/20261219-170907/steps.log) found no timeout control. [171236](../SpacewarTest/Evidence/v0.5.0-b-launcher/20261219-171236/steps.log), stopped, found **a product bug**: a game folder path ending in "\" dropped the first letter of every server-copy file. [172045](../SpacewarTest/Evidence/v0.5.0-b-launcher/20261219-172045/steps.log) found that the S02 guard refused the template's tutorial entry, which the probe had hidden with the developer start; it now runs as normal hosting. [174318](../SpacewarTest/Evidence/v0.5.0-b-launcher/20261219-174318/steps.log), stopped, waited on a slot picker the test could not see (owned dialogs), then on a playthrough ID the test had not written.
- The inactivity command: [180002](../SpacewarTest/Evidence/v0.5.0-b-launcher/20261219-180002/steps.log), [180816](../SpacewarTest/Evidence/v0.5.0-b-launcher/20261219-180816/steps.log), [181049](../SpacewarTest/Evidence/v0.5.0-b-launcher/20261219-181049/steps.log) and [181321](../SpacewarTest/Evidence/v0.5.0-b-launcher/20261219-181321/steps.log) got no answer, because the failure-audit guard refuses `fail` commands outside its audit. It is now the general `players N`. [181543](../SpacewarTest/Evidence/v0.5.0-b-launcher/20261219-181543/steps.log): the timeout link missed its click, a DPI offset, so it is now a button.
- The empty session: [182019](../SpacewarTest/Evidence/v0.5.0-b-launcher/20261219-182019/steps.log) found that the town timeout wrote no session summary and called town "an uncleared fight", and the test's restart and start patterns were wrong. [182608](../SpacewarTest/Evidence/v0.5.0-b-launcher/20261219-182608/steps.log) and [183120](../SpacewarTest/Evidence/v0.5.0-b-launcher/20261219-183120/steps.log), stopped, found the town without Save & Quit. [184052](../SpacewarTest/Evidence/v0.5.0-b-launcher/20261219-184052/steps.log), stopped, found the Give Up refusal (the finding above) and a launcher that showed nothing while the test waited.
- The launcher's refusal: [185353](../SpacewarTest/Evidence/v0.5.0-b-launcher/20261219-185353/steps.log) could not find the box titled "Save & Quit", which UI Automation reads as "Save  Quit"; both refusals are now titled "Stop Hosting". [190037](../SpacewarTest/Evidence/v0.5.0-b-launcher/20261219-190037/steps.log): the town check read an earlier session's log lines.
- Evidence: [190931](../SpacewarTest/Evidence/v0.5.0-b-launcher/20261219-190931/steps.log) and [191739](../SpacewarTest/Evidence/v0.5.0-b-launcher/20261219-191739/steps.log) passed all 43 checks but were rejected by the evidence assertion, missing the build hashes and the processes the launcher started. The test records both now.
- [192646](../SpacewarTest/Evidence/v0.5.0-b-launcher/20261219-192646/steps.log) was VERIFIED with 43 checks on launcher 2BDC0129CDD0. Its status label then showed the "&" problem found above, so it is kept as superseded. [204635](../SpacewarTest/Evidence/v0.5.0-b-launcher/20261219-204635/steps.log), on the fixed launcher, was rejected by a new check that read the label through UI Automation; the check now reads the label's style and text.

**Targeted regression** (AGENTS.md), on NoahCoop 06E5A130CA67 and driver 64724BBECC56, each for the code step 13 changed in it:
- **Stop Hosting** (the refusal file, the system-menu lookup, the town fallback): [Test-StopHosting](../SpacewarTest/Evidence/v0.5.0-b-stop/20261219-193522/steps.log) (14 checks) and [Test-StopRecovery](../SpacewarTest/Evidence/v0.5.0-b-stop-recovery/20261219-193927/steps.log) (22), whose Save & Quit in town after a run's end stayed the game's own.
- **The watchdog's handling of the 	imeout exit:** [Test-Watchdog](../SpacewarTest/Evidence/v0.5.0-b-watchdog/20261219-194716/steps.log) (25).
- **Readiness, status and the S02 guard's template exemption:** [Test-StartCommand](../SpacewarTest/Evidence/v0.5.0-b-start/20261219-200031/steps.log) (31).
- **The new startup options:** [Test-StartupGuards](../SpacewarTest/Evidence/v0.5.0-b-startup-guards/20261219-200643/steps.log) (12).
- **The session summary, which now names rooms:** [Test-Checkpoints](../SpacewarTest/Evidence/v0.5.0-b-checkpoints/20261219-200853/steps.log) (27) and [Test-SlotSessions](../SpacewarTest/Evidence/v0.5.0-b-slots/20261219-201927/steps.log) (68).
- **The empty-session freeze, which now runs before prompt handling:** [UnknownPrompt](../SpacewarTest/Evidence/v0.5.0-b-failures/UnknownPrompt/20261219-202742/evidence.json).

All VERIFIED with the original saves unchanged. **Not rerun:** Test-ServerStartup, Test-HostIntroduction, Test-LobbyServer and the RefusedSave, InterruptedWrite, SeedFailure, DriverDisabled, StallWatchdog and UnreadyProbe cases. Step 13 did not change their paths; all passed on the step 12 build, and Step 15 runs the full suite.

The launcher package test (`Build.ps1`, then `Test-Package.ps1`) passes: "PASS v0.5.2 package, development preservation and release repair".

**Not covered.** Real players' connections and Stop Hosting's guest confirmation (S24) are v0.5.1-b; inactivity is reported by the driver. The tray balloon is shown but not read. Launching P1's game from Host Co-op is off in the test (`launchGame=0`), which runs no P1 game. A template made on first Host Co-op takes about a minute; its 20-minute limit was not reached.

#### Step 13 review pass (20 December 2026)

A review of commit 3c0bdb9 found six gaps. All were fixed on NoahCoop 853B7618DFB4, driver 5194BA94A989 and launcher F3D9597BA22A:
1. **Stop Hosting during a hold.** Only a server with no world yet (starting, or waiting for P1's introduction) is still stopped outright, and only if its state hasn't changed while P1 read the question. A server that is `blocked` (checkpoint recovery, a rollback waiting for approval, an unverified Save & Quit, a blocked initialization) or `paused` waiting for P1 (failed saves, an unknown menu) gets its own question and is ended through `NoahServer.end`. End keeps every checkpoint and backup and approves nothing. The server's End now also covers a blocked initialization and an unknown menu (S17).
2. **The timeout's Save & Quit is not verified.** The server already waits 15 s for a late write. With nobody there, it then stops at the last valid checkpoint with the `timeout` exit, which the watchdog does not restart, instead of holding for P1. P1's own Save & Quit hold is unchanged.
3. **Stale status.** The launcher uses the heartbeat only when its pid is the server pid the watchdog reports. Until then the server shows as starting and commands are refused with a message; nothing is sent to the previous profile.
4. **A failed game launch.** The hosting controls appear before P1's game is opened. A failed launch is a notice, and hosting stays managed from the window.
5. **Templates.** The launcher writes `compat.txt` (the GameAssembly.dll hash) with each template it makes. A template is reused only if its files match `template.txt` and it was made by this game build. Otherwise P1 is told why: **No** starts nothing; **Yes** moves it aside (kept as `<template>.set-aside-<time>`) and makes a new one natively. Closing the launcher during a template run stops that run; its profile is kept and no template is published.
6. **Refusals.** Every Stop Hosting choice the server does not carry out writes `NoahServer-stop-refused.txt`, including refusals before Save & Quit starts and a refused Give Up request, and the launcher shows it. When no answer comes, the launcher says so.

**New evidence:**
- **Launcher:** [Test-Launcher 20261220-032440](../SpacewarTest/Evidence/v0.5.0-b-launcher/20261220-032440/steps.log), 54 checks, VERIFIED. This is the clean pass of every earlier phase plus the new ones:
  - closing during the template run;
  - a Save & Quit refused while a Give Up waits;
  - a failed game launch;
  - the unlimited timeout (75 s empty, no stop);
  - Stop Hosting while a rollback approval waits, with both room checkpoints damaged (End; every recovery file unchanged; nothing approved);
  - a damaged template refused, then set aside and remade at phase 10020.
- **Offline launcher code:** [Test-LauncherUnits 20261220-063533](../SpacewarTest/Evidence/v0.5.0-b-launcher-units/20261220-063533/steps.log), 11 checks, VERIFIED. It loads the launcher's code in Windows PowerShell 5.1 and checks:
  - a stale heartbeat is ignored and commands are refused;
  - the current heartbeat is used;
  - missing, incomplete, damaged, unrecorded and other-build templates are reported;
  - setting a template aside keeps it.
- **Timeout recovery:** [Test-StopRecovery 20261220-030005](../SpacewarTest/Evidence/v0.5.0-b-stop-recovery/20261220-030005/steps.log), 26 checks, VERIFIED. New cases 3c (the timeout's Save & Quit with a refused save) and 3d (a save that lands after 30 s) both end with the `timeout` exit and record nothing, and the restart resumes from the last valid checkpoint.
- **End during an unknown menu:** [UnknownPrompt 20261220-031021](../SpacewarTest/Evidence/v0.5.0-b-failures/UnknownPrompt/20261220-031021/evidence.json), VERIFIED. End while an unknown menu holds play stops the server without saving, with the slot unchanged.

**Targeted regressions**, for the refusal paths and the End handler: [Test-StopHosting 20261220-031107](../SpacewarTest/Evidence/v0.5.0-b-stop/20261220-031107/steps.log) (14) and [Test-Checkpoints 20261220-031439](../SpacewarTest/Evidence/v0.5.0-b-checkpoints/20261220-031439/steps.log) (27), both VERIFIED. The launcher package test passes. Every run kept the original saves unchanged.

**Still not covered:**
- **P1's real game launch.** The launch through Steam opens the installed game with personal saves, so it stays out of the automated test; only its failure path is tested.
- **Joining a friend without a local server.**
- **A player returning in the last seconds before the timeout, and leaving during loading or a checkpoint write.**
- **A locked (not late) save on the timeout path.** It was not injected separately; the refused and late cases cover the unverified result.
- **Retry and rollback approval pressed in the launcher.** Their server side is verified in step 09 and step 10.
- **The template's `compat.txt` check.** It compares the GameAssembly.dll hash, so a game update that changes only data files is not detected.
#### Step 13 second review pass (20 December 2026)

The second review found that stopping a server that has no world yet relied on a status that could be missing, stale or replaced, and that the launcher killed a process id read again from disk. Fixed on the final build (launcher 55AE3937AD2B):
1. **A guarded startup stop.** The launcher no longer kills the server or writes the watchdog's stop file. It remembers the server process P1 confirmed (its id and start time, only for a game process in the server copy) and asks that process to stop with `Watch\server\NoahServer.stopstartup`. The server checks the request itself: one for another process id is ignored, and one that arrives after it hosts a world (ready, or any state but starting or waiting) is refused, written to `NoahServer-startstop-refused.txt` and shown. It stops only while it still has no world, with the `stopped` exit, which the watchdog does not restart. With no answer in 60 s the request is withdrawn and nothing is stopped.
2. **Commands bound to the server P1 chose.** Start run, Retry, End, rollback approval, Save & Quit, Give Up and Cancel are written only if the server is still the same process with the same session. Otherwise nothing is sent and P1 is told why. A server still starting that picks its session is the same server; a server that became ready meanwhile is refused for its state.
3. **The launcher's end status.** It decides that hosting has ended before it reads the status, so the watchdog's final status is always shown.
4. **The empty-session freeze waits for a due room checkpoint.** When the last player leaves during a room change, play freezes once the new room's checkpoint is saved (S11).

**New evidence:**
- **Launcher:** [Test-Launcher 20261220-102617](../SpacewarTest/Evidence/v0.5.0-b-launcher/20261220-102617/steps.log), 59 checks, VERIFIED. New in this pass:
  - declining a rollback in the launcher changes nothing; approving it restores the stage generation named in the request, with P1's slot save unchanged;
  - the launcher's Retry recovers once the damaged checkpoints are good again;
  - a server that became ready while the stop question was open is not stopped, and the same process keeps running;
  - the server ignores another process's startup stop and refuses one once it hosts;
  - normal startup cancellation (exit `stopped`, watchdog `finished`).
- **Offline launcher code:** [Test-LauncherUnits 20261220-132602](../SpacewarTest/Evidence/v0.5.0-b-launcher-units/20261220-132602/steps.log), 30 checks, VERIFIED. Adds a missing and a locked status file, a replacement with the same process id text, another process id, a server that became ready or blocked, a changed or newly chosen session, an unknown or ended process and a non-game process. Every refused case writes nothing.
- **Empty-session edges:** [Test-EmptyEdges 20261220-101021](../SpacewarTest/Evidence/v0.5.0-b-empty-edges/20261220-101021/steps.log), VERIFIED: a return 25 s into a 30 s timeout resumes play; leaving during a room load freezes only after the room checkpoint; leaving during a 5 s late checkpoint write lets it finish, then freezes, times out with the checkpoint paired, and the restart resumes from it.

**Targeted regressions:** [Test-StopHosting 20261220-095624](../SpacewarTest/Evidence/v0.5.0-b-stop/20261220-095624/steps.log) (14) and [Test-StopRecovery 20261220-095955](../SpacewarTest/Evidence/v0.5.0-b-stop-recovery/20261220-095955/steps.log) (26) on the final server code; [Test-Watchdog 20261220-035419](../SpacewarTest/Evidence/v0.5.0-b-watchdog/20261220-035419/steps.log) (25) on the startup stop and exit-record changes, before the freeze change, which it does not exercise. All VERIFIED. Every run kept the original saves unchanged.

**Failed runs kept as history:** Test-EmptyEdges 20261220-035222 found the freeze before the room checkpoint; 20261220-094205 could not inject the late write (its profile name was not accepted by the failure audit). Test-Launcher 20261220-041023 pressed an unnamed control for Approve rollback (a gap in the test's control names, now an error); 20261220-094401 and 20261220-101254 found the end-status race and the refusal reason.

**Now covered from the first pass's list:** the last seconds before the timeout, leaving during loading or a checkpoint write, and Retry and rollback approval pressed in the launcher.

**Still not covered:**
- **P1's real game launch and joining a friend**, as before.
- **A locked save on the timeout path**, as before.
- **The template's `compat.txt`** still compares only GameAssembly.dll.
- **A server hung before the mod loads** cannot take the startup stop; the watchdog's startup timeout ends it.
### Step 14 completes one stage

Step 14 (S03, S10, S48) plays one continuous run on the headless server from the run's start through the first boss and into the following stage. The server's own Noah is played through the game's controller 0 with controlled inputs: it walks, jumps, drops and attacks with the game's own moves, and goes through each room's doors on the shortest path to the stage's goal room. The only test command on the route is the route choice at a stage's end (`nextstage 0`, the first option the route gate offers), sent once the Noah stands in the cleared goal room. No boss hit command, death handler, room skip or stage skip is used. `Test-StageRun.ps1` runs it on an isolated copy of the early save, with the dungeon seed fixed by the story audit.

**Native findings.**
- **The King dies by HP, not by its death flag.** In every run the King's HP fell to 0, its animation turned to `dead` and it left the room, while its native `IsDead()` stayed False. The test counts the first sample at HP 0 as the death.
- **The boss room opens at phase 10040.** Its intro scene (`ev_kng0_enter_s`, `sev0050`, `ev_kng0_pre`) moves the phase to 10050 before the fight. After the death come `sev0060`, then phase 10060, then `Clear_Kng0` 0 → 1 and the room's clearance, as Step 01 found. In run 172747 the counter and the clearance first appear in the same boss sample (17:40:49.6968742Z, sample 736, after the phase change in sample 733); the audit samples about twice a second, so their order within that half second is not resolved. The checker requires the counter no later than the clearance.
- **The game saves no uncleared fight room.** A save written in the boss room before its clear still records the previous stage (the slot header names stg_0102_n), because the game's save parameters were last refreshed there. The native Save & Quit refreshes them (`UpdateSaveParam(Any)`) just before its save.
- **The run start supply waits on its dialog.** The game's get dialog for the starting Lilliputs waits for A, as a player confirms it.
- **The game reads "stick down" from its direction bits.** A one-way floor is dropped through with down + jump only when the controller's `Axis1Down`/`DPadDown` bits are set; the stick value alone does not do it.

**Changes.**
- **Server.**
  - A new stage whose first room is an uncleared fight (a boss stage is its boss room alone) defers that room's checkpoint until the game clears the room. Until then the last valid checkpoint, the previous stage's goal room, stays the one to resume from. Without this the four failed verifications paused the server mid-fight (run 145647, and again in 161608 after the clear).
  - Once that deferred room is cleared, its checkpoint refreshes the save parameters as the native Save & Quit does, then saves. Only the deferred room takes this path; other rooms save as in step 09.
  - The S11 freeze does not wait for a deferred checkpoint (it is not due until the clear).
  - **A late write of a retried checkpoint (S36, step 14 review).** When a room checkpoint is verified only after a retry, the earlier request's write can still land. For 60 s the server watches the slot. Paired means both the slot and the room record match the newest checkpoint: a repair that put the slot back but not the room record is finished, and a save that is neither paired nor the late write closes the watches but keeps the markers for startup. A watch that expires removes its marker only if the slot and room record are verified as paired at that moment. A slot save counts as the late write only if it is not the checkpoint itself (another hash, an earlier native save time), has the checkpoint's stage, room and save type, is newer than the save before the first attempt, and carries exactly the native save ID (header `SaveID`) of one of that checkpoint's earlier, unverified save requests that the game accepted. The game numbers every save (`SaveDataManager.mSaveID`); the server reads that counter before and after each accepted request and, from the verified attempt's own save, whether a save carries the counter after its request or the counter before it plus one, and applies the same to the earlier attempts. `SaveGame(slot)` numbers its save within the call (it calls `SaveGame(slot, counter + 1)`, seen in the save audit trace), so every accepted attempt must move the counter by exactly one and the verified save must carry its own attempt's number; otherwise, or with IDs that are not distinct, nothing is identified and no watch opens. Observed: counters 0→1, 1→2 with the verified save numbered 2, and so on, in every watch of 20261221-062906 and 20261221-064141. A save's time does not identify it: a distinct save with the late write's exact native time is left alone. A refused request wrote nothing and is not recorded; a checkpoint whose earlier attempts were all refused opens no watch. Verification itself commits a slot save only if it carries the current attempt's own number; at the run's end the game's own requests since its results showed (its arrival save in town) are recorded as the town checkpoint's earlier requests, so the newest of them must be the arrival save the first verification finds, and the later server retries record theirs; with no game request, the first verification has no number and skips the check. The run end sets its own lower bound for a late write: the slot before the server's first town request (attempt 2), never the previous checkpoint's. (6) Delayed town-save retries (`failsave swap-write 3` after the results, next run held in town by the test-only `failsave hold-start`; 20261221-090358, and 20261221-094702 with the game's requests recorded: counters 0->1, 1->2, 2->3, earlier IDs 1,2): the game's own arrival save in town (process counter 0 → save ID 1) was held, so verifying it (attempt 1) found the slot unchanged; the server's first own request (attempt 2, ID 2) was met by that arrival save and rejected ("holds save ID 1, not this attempt's 2"); attempt 3 (ID 3) was verified as generation 22 (counters 1->2, 2->3, earlier ID 2); attempt 2's own write (ID 2) landed later and was put right. The watch's lower bound was the run's last checkpoint (generation 21, native time 639334412755221147), no older. Held in town before any next run, the slot hash equalled generation 22's save and the room record its town record; after the next run's first checkpoint a restart verified generation 23 at startup. Runs 20261221-080435 and -081831 had a wrong expectation (and read pairing after the next run had begun saving), -083737 a misrouted driver command and -085034 a test line that skipped the restart; none was a server failure. (6b) The game's arrival save landing after a server retry is verified (`failsave delay-write 8`, 20261221-094702): the arrival save (ID 6) was held, so attempt 1 found the slot unchanged; the server's request (ID 7) was verified as generation 24 (counters 5->6, 6->7, earlier ID 6); the arrival save landed 3.2 s later and was put right ("native save ID 6 of its earlier requests' 6"); held in town, the slot hash equalled generation 24's save and the room record its town record; after the next run's first checkpoint a restart verified generation 25. Run 20261221-091932 failed: with the game's requests recorded at attempt 1, the run end's lower bound was no longer taken, so no watch opened ("no verified lower bound"); it is now taken at attempt 2. Run 20261221-093655 ended in a native crash 6 s after launch, before the mod loaded (empty mod log). The native save time is the UTC time of the save, and the markers record those request times; a marker without them is not used. A save of that checkpoint's stage, map and kind, no later than the checkpoint and later than the slot's save before its first attempt, is that write: the newest checkpoint is put back (the write is kept aside as for any restore) and the pairing is checked, and a failed repair is retried. Each retried checkpoint has its own watch and marker (`late-write-<generation>`, with copies of the checkpoint and of the earlier save), so the next startup recognizes the same write if the server stopped first; the markers are removed only once the slot is paired. Without a verified lower bound (the slot could not be read before the first attempt) no watch opens, and any other save is left to the existing checks, which do not replace it. A save of that window is also refused as a new checkpoint.
  - `ServerNoah.StageAuditActive`, set only by the isolated test driver, lets the server Noah keep its colliders and leaves its pin, so it can play. Readiness does not require it kept out of play while that is set.
- **Test driver.** `StageAudit.cs` adds the `stage <seconds>|off|report` command (isolated server, `NOAH_STAGE_AUDIT=1`, `NOAH_QA_INPUT=1`, `-noah-stage-audit`, a `stage-*` profile only). It reuses the clear bot to fight, explores for content that is not cleared, never leaves a room the game has not cleared (120 s with no enemy in sight ends the audit as an error), confirms get dialogs with A and walks to the door on the shortest path to the goal. A door not reached in 15 s of free play is stepped onto; a door whose walk went through another door is stepped onto the next time. Every door, kill and fallback is logged and counted. Only while the stage audit runs, the clear bot also swings in the air at enemies above it and drops through a floor to enemies below it, with a fight snapshot every 10 s.
- **Step 14 recovery audit, risks and checks (20261221-064141 unless named).**
  - Request acceptance: a refused request is never a source (5f). Identity: exact save ID, not time (provenance check, 2 of 2; 5g with the late write's exact time, live and at startup, each recorded against the repair or late-write log line, `lateWriteAt` = `craftedAt`). The watched checkpoint itself and other rooms are not replaced (5e, 5c).
  - Generations and retries: an earlier write during the retry's verification is not committed (5i); an older watch's late write after a newer checkpoint restores the newest (5j, restart verified). Partial repair: 5a. Marker lifetime: removed only when paired (5d expiry, 5b and 5h startup). Live and startup recovery: cases 3, 3b, 5b. Crashes and repeated recovery: 5b, 5h.
  - False passes removed: 5g fails without the actual late-write time; the provenance check needs at least one repair; 5e is a hash case only, so 5g covers a distinct save. Every check reads its observation from this run.
  - Remaining: a late write later than the 60 s watch is left to the existing checks live; the save counter starts again in each process, so a startup match also needs the time order (the slot save older than the marker's checkpoint), which assumes the clock does not go back between runs.
- **Test driver, late-repair faults.** `failsave swap-write N` holds back the next save, puts it in the slot as the following save's request is done (before the server reads the slot), and lands that following save N s later. `failsave late-room-fail N` cuts off the room record write of the next N late-write repairs halfway (after the slot is put back); `failsave late-crash` terminates the server as it starts the next late-write repair. The launch options `-noah-fail-late-startup-crash` and `-noah-fail-late-startup-room-crash` terminate the startup repair of a late write as it starts, or after the slot is put back and before the room record is written. Both are failure-audit controls of the isolated server only.
- **Test driver, `nextroom fight|cleared|<content type>`.** The next room of the stage in list order that is an uncleared fight room, a cleared room or of that content type (such as `Goal`), so the empty-session test lands where it needs to whatever the layout. Plain `nextroom` is unchanged.

**20 December 2026 · VERIFIED ([run 20261220-172747](../SpacewarTest/Evidence/v0.5.0-b-stage/20261220-172747/steps.log)).** NoahCoop D0D849A11050, driver 5C86DA722EDD, early save, original saves unchanged, mod log errors 0, 0 failed checks.

| Part | Observed |
|---|---|
| stg_0101_n | Start room to goal room through every room in order, each room's checkpoint saved and verified. |
| stg_0102_n | The same, start to goal. |
| stg_0103_nb_01 | The King killed by damage: HP fell from 1100 to 0 under Noah's attacks: 242 samples of the King, 108 distinct HP values. Then `sev0060`, phase 10050 → 10060, `Clear_Kng0` 0 → 1 and the room cleared, in the native order (death, scene, phase, counter and clearance). The room's checkpoint deferred during the fight, then saved once, after its clearance, with the native parameter refresh. |
| stg_0104_n | Reached through the route choice; its first room's checkpoint saved and verified. |
| Route | 18 rooms entered, each with its own successful checkpoint in the same order; no stage repeated or left backwards. 33 kills (1 boss). 12 doors walked, 2 stepped onto (one high door not reached in 15 s, one after a walk went through the wrong door). No room or stage reserved, no forced scene skip, no checkpoint failure, no pause. |

The same build's [run 20261220-171522](../SpacewarTest/Evidence/v0.5.0-b-stage/20261220-171522/steps.log) also played the whole route; its one failed check was a fault in the checker (it required phase 10050 before the death, but the room opens at 10040). Its recorded trace passes the corrected boss checks offline.

**Failed runs kept as history:** 20261220-145647 (the boss room checkpoint failed mid-fight and paused the server; the King was still killed by damage and the native order was seen), 151320 (stuck 25 minutes on enemies on the floor below a ledge), 154128 and 154717 (the same room, stopped by hand: no air swing, then down input not reaching the game), 155233 (two rooms looped through a wrong door, stopped by hand), 161608 (the boss room checkpoint failed after the clear, before the parameter refresh), 164728 (the whole route played; the checker looked for the King's death flag, which stays False).

**Targeted regressions** on the same build, for the checkpoint, freeze and readiness changes:
- **Checkpoints:** [Test-Checkpoints 20261220-174127](../SpacewarTest/Evidence/v0.5.0-b-checkpoints/20261220-174127/steps.log) (27), VERIFIED; after the late-write fix again [Test-Checkpoints 20261220-184614](../SpacewarTest/Evidence/v0.5.0-b-checkpoints/20261220-184614/steps.log) (27), VERIFIED on NoahCoop A3AD51EE4037, on 5B0435B91AC5 [Test-Checkpoints 20261221-042620](../SpacewarTest/Evidence/v0.5.0-b-checkpoints/20261221-042620/steps.log) (27), VERIFIED, and on the final build [Test-Checkpoints 20261221-044703](../SpacewarTest/Evidence/v0.5.0-b-checkpoints/20261221-044703/steps.log) (27), VERIFIED on NoahCoop 3448FF1F45A9, [Test-Checkpoints 20261221-051617](../SpacewarTest/Evidence/v0.5.0-b-checkpoints/20261221-051617/steps.log) (27, DCB139954783), [Test-Checkpoints 20261221-053935](../SpacewarTest/Evidence/v0.5.0-b-checkpoints/20261221-053935/steps.log) (27, 0F2A430BF4D3), and [Test-Checkpoints 20261221-061355](../SpacewarTest/Evidence/v0.5.0-b-checkpoints/20261221-061355/steps.log) (27, 1596F6638E6C), and [Test-Checkpoints 20261221-065240](../SpacewarTest/Evidence/v0.5.0-b-checkpoints/20261221-065240/steps.log) (27, 4851442C2A8E), and [Test-Checkpoints 20261221-071906](../SpacewarTest/Evidence/v0.5.0-b-checkpoints/20261221-071906/steps.log) (27), VERIFIED on the final build 9225A8DE1B42, original saves unchanged.
- **Run end and stops on the final build (the run-end verification now records its own save numbers):** [Test-StopHosting 20261221-072914](../SpacewarTest/Evidence/v0.5.0-b-stop/20261221-072914/steps.log) (14) on 9225A8DE1B42, [Test-StopHosting 20261221-093705](../SpacewarTest/Evidence/v0.5.0-b-stop/20261221-093705/steps.log) (14) again on the final build B9196B9835B7, and [Test-StopRecovery 20261221-100157](../SpacewarTest/Evidence/v0.5.0-b-stop-recovery/20261221-100157/steps.log) (26, again on the final build B9196B9835B7, covering the startup run-end recovery) and [20261221-073252](../SpacewarTest/Evidence/v0.5.0-b-stop-recovery/20261221-073252/steps.log) (26), VERIFIED on 9225A8DE1B42, original saves unchanged.
- **Continuous stage on the final build:** [Test-StageRun 20261221-074331](../SpacewarTest/Evidence/v0.5.0-b-stage/20261221-074331/steps.log), PASS on NoahCoop 9225A8DE1B42, driver D082A780D38C, early save, original saves unchanged. stg_0101_n → stg_0102_n → stg_0103_nb_01 → stg_0104_n; the King 1100 → 0 HP by damage (112 distinct values); phases 10040, 10050, 10060; `Clear_Kng0` 0 → 1; boss samples death 13234, scene 13256, phase 13265, counter and clearance 13267 (the same sample again); reserved doors 0; 20 room checkpoints, each verified on its first attempt with the save identity check, the boss room's (generation 18) after the clearance, then stg_0104_n (generations 19 and 20).
- **Startup recovery after stops (the changed startup check):** [Test-StopRecovery 20261220-185621](../SpacewarTest/Evidence/v0.5.0-b-stop-recovery/20261220-185621/steps.log) (26), VERIFIED on NoahCoop A3AD51EE4037, original saves unchanged.
- **Readiness and the server Noah kept out of play:** [Test-ServerStartup 20261220-180029](../SpacewarTest/Evidence/v0.5.0-b-startup/20261220-180029/steps.log) (54), VERIFIED. The first try, [20261220-175342](../SpacewarTest/Evidence/v0.5.0-b-startup/20261220-175342/steps.log), lost one driver command in its third room (the trace shows `targets` then `nudge`, with no `status` between), so that room's pin checks read an empty status. The first two rooms passed the same checks, and the rerun passed all five.
- **Empty-session edges:** [Test-EmptyEdges 20261221-094702](../SpacewarTest/Evidence/v0.5.0-b-empty-edges/20261221-094702/steps.log) (32), VERIFIED on the final build, NoahCoop B9196B9835B7, driver 54FABFDDDB3C, original saves unchanged; [20261221-070639](../SpacewarTest/Evidence/v0.5.0-b-empty-edges/20261221-070639/steps.log) (26, VERIFIED on 9225A8DE1B42) gave the 5i and 5j figures quoted below. [20261221-064141](../SpacewarTest/Evidence/v0.5.0-b-empty-edges/20261221-064141/steps.log) (23, VERIFIED on 4851442C2A8E) gave the 5g and 5h figures quoted below. [20261221-062906](../SpacewarTest/Evidence/v0.5.0-b-empty-edges/20261221-062906/steps.log) on the same build failed only in the first version of case 5h: the test expected the room record to differ after the second stop (the late write is the checkpoint's own room, so it matches), and the startup it then waited on loaded into town (the pre-existing finding below); 5h now runs last in case 5 and does not use that resumed play. [20261221-060331](../SpacewarTest/Evidence/v0.5.0-b-empty-edges/20261221-060331/steps.log) (20, VERIFIED on 1596F6638E6C) printed `()` in two 5g messages; its evidence and server logs give the times (live 639334301821805538, the generation 12 repair line in run4; startup 639334302435184112, the generation 14 late-write line in run5, each equal to the crafted save's), and the tightened 5g checks pass on them offline. Two runs before it failed at the first late write, which was left in the slot (the safe outcome): [20261221-055401](../SpacewarTest/Evidence/v0.5.0-b-empty-edges/20261221-055401/steps.log) and [20261221-055725](../SpacewarTest/Evidence/v0.5.0-b-empty-edges/20261221-055725/steps.log) tried to record the native save time from the game's `SaveDataManager.SerializeData`, which the save path never called through the patch. [20261221-052922](../SpacewarTest/Evidence/v0.5.0-b-empty-edges/20261221-052922/steps.log) (19, VERIFIED on 0F2A430BF4D3) used a time window, since replaced. [20261221-050645](../SpacewarTest/Evidence/v0.5.0-b-empty-edges/20261221-050645/steps.log) (15, VERIFIED on DCB139954783) added case 5e. [20261221-050021](../SpacewarTest/Evidence/v0.5.0-b-empty-edges/20261221-050021/steps.log) on the same build failed only its new case 5e check, a test bug (a one-line result was not kept as a list); the server had kept the slot and markers. [20261221-043802](../SpacewarTest/Evidence/v0.5.0-b-empty-edges/20261221-043802/steps.log) (13, VERIFIED on 3448FF1F45A9) added case 5d; the run before the expiry correction, [20261221-041816](../SpacewarTest/Evidence/v0.5.0-b-empty-edges/20261221-041816/steps.log) (12, VERIFIED on 5B0435B91AC5), saw the same case 5 results quoted below. Its late write, repair and freeze cases match the earlier [20261220-184025](../SpacewarTest/Evidence/v0.5.0-b-empty-edges/20261220-184025/steps.log) (8, VERIFIED on A3AD51EE4037), whose times are given below. It picks the late write's room instead of taking whatever the layout gives (`nextroom fight`, `nextroom cleared`), adds the boss-room freeze, and adds case 5 (late-write recovery under faults):
  - **Uncleared fight room (ma_0101_C_04_01).** The first save request was held back 5 s; the retry was verified as A generation 3 at 18:42:05, the held write landed at 18:42:07 (native save time 639333889227346618: after the slot's save before the first attempt, 639333889107083125, and before the checkpoint's, 639333889252396505; map 5) and the server put generation 3 back at 18:42:08, the slot and room record paired again (DDBD4204BC41). Log order: left 3, checkpoint 6, freeze 9. Save & Quit was refused (S26), the timeout stopped at generation 3 with exit `timeout`, and the restart verified generation 3 and resumed in that room.
  - **Cleared room (ma_0101_A_gol).** The same with B generation 4 (verified 18:43:16, landed 18:43:18, put right 18:43:19). The timeout's Save & Quit then ran and saved generation 5; the restart verified generation 5 in that room.
  - **Uncleared boss fight (stg_0103_nb_01, reached with `nextroom Goal` and `nextstage 0`).** Its checkpoint was deferred, play froze 0.3 s after the last player left without waiting for it, no boss checkpoint was saved, Save & Quit was refused, and the timeout stopped at generation 8 (the stg_0102_n goal room) with the slot paired; the restart verified generation 8 there.
  - **Case 5, in stg_0101_n (20261221-041816).** (a) A live repair whose room record write is cut off halfway (`failsave late-room-fail 1`) fails once, and the watch finishes it: the slot and room record are paired with generation 8. (b) A server terminated as it starts the repair (`failsave late-crash`) leaves the late write in the slot (9524B891E335, checkpoint 86E441EDA90A) and its markers; startup recognizes the write from the marker, restores generation 9 (the write kept in one `replaced-*` folder), and removes the markers once paired. (d) Its watch then expires while the room record on disk is cut in half: the watch ends with "not verified as paired, the marker is kept", the marker files stay (3), and the record is put back (20261221-043802). (e) The watched checkpoint itself, put back in the slot after the next checkpoint (same stage, room and kind, inside the old time window): not replaced, the watch closes with "another save", the markers stay (20261221-050645). (f) A checkpoint verified on the attempt after a refused save request (`failsave refuse 1`): "none of its 1 earlier attempt(s) was an accepted save request", no watch, no new marker. (g) A distinct save of the watched checkpoint's stage, room and kind, made by copying the checkpoint (its own save ID) with only its native save time set to the late write's exact time: during the watch it is not replaced and the watch closes with the markers kept (time 639334301821805538, the repaired late write's); at startup, with a stopped repair's marker and that stop's late write's time, "It is not replaced", the slot unchanged at the check, the markers kept and nothing replaced. Each repaired late write's save ID (2 and 4) is one the markers recorded, and no checkpoint's own ID (3 and 5) is (20261221-060331). (h) Repeated recovery (20261221-064141, generation 15): a startup stopped as it starts repairing the late write (`-noah-fail-late-startup-crash`) leaves the slot, the 6 marker files and the folders unchanged; a startup stopped after putting the slot back but before writing the room record (`-noah-fail-late-startup-room-crash`) keeps the markers and the replaced late write in its folder; the next startup verifies the pair and only then removes the markers. (i) An earlier attempt's write landing while the retry is verified (`failsave swap-write 6`, 20261221-070639): attempt 2 found save ID 1 in the slot, not its own 2, and failed ("holds save ID 1, not this attempt's 2 (an earlier attempt's write"); attempt 3 was verified (ID 3) as generation 16; the retry's own write (ID 2) landed later and was put right, paired. (j) An earlier write of generation 17 (save ID 4, held 25 s) landing after generation 18 was committed (18 at 07:16:08.59, landed 07:16:24.63): generation 18 was put back, slot and room record generation 18's; a restart then verified generation 18 at startup. (c) The same stop again, then the save from before that checkpoint's first attempt (another room) put in the slot: startup reports "a valid save … does not explain (saved before it). It is not replaced", the slot is unchanged at the check, the three markers stay and nothing is replaced.
  - **Pre-existing resume finding, not changed by step 14 (fixed in step 15).** A room checkpoint saved in stg_0102_n after the server restarted there loads into town on the next start, and the server blocks safely ("Slot returned to town instead of its recorded dungeon"; the session is kept). It is reproduced without any late write or restore on this build ([probe 20261221-041214](../SpacewarTest/Evidence/v0.5.0-b-latewrite-probe/20261221-041214/steps.log)) and on the step 13 baseline 1d1d0e7 ([probe 20261221-041515](../SpacewarTest/Evidence/v0.5.0-b-latewrite-probe/20261221-041515/steps.log)): the first restart from a stg_0102_n checkpoint resumes, the checkpoint saved after it does not. A checkpoint saved after a restart in stg_0101_n resumes. It first showed in [20261221-035624](../SpacewarTest/Evidence/v0.5.0-b-empty-edges/20261221-035624/steps.log), where case 5 ran in stg_0102_n after case 4; case 5 now runs in stg_0101_n ([probe 20261221-040914](../SpacewarTest/Evidence/v0.5.0-b-latewrite-probe/20261221-040914/steps.log) ran it alone there, VERIFIED). Fixed in Step 15 (`NoahCoop/ServerMode.cs`, `NoahCoop/ServerCheckpoints.cs`; verified in `Test-Stage2Restart.ps1` [20261221-183350](../SpacewarTest/Evidence/v0.5.0-b-stage2-restart/20261221-183350/steps.log)).
  - **Failed history.** [20261220-175127](../SpacewarTest/Evidence/v0.5.0-b-empty-edges/20261220-175127/steps.log) and [20261220-175816](../SpacewarTest/Evidence/v0.5.0-b-empty-edges/20261220-175816/steps.log): the finding above, before the fix; the late write landed in an uncleared fight room about 2 s after A generation 3 was verified and left the slot unpaired, the stop could not write (S26), and the restart was not reached. [20261220-181801](../SpacewarTest/Evidence/v0.5.0-b-empty-edges/20261220-181801/steps.log): the server put the checkpoint back, but the test's own variable hid its checkpoint folder and it failed before checking. [20261220-183601](../SpacewarTest/Evidence/v0.5.0-b-empty-edges/20261220-183601/steps.log): the uncleared case and its restart passed; the cleared case left on a restarted server no player had joined, which S11 exempts, so no timeout started (the test now connects a player first).

**Not covered:**
- **The server Noah still ignores hits** (`NoHits`): the bot could not be hurt or downed. Taking damage, healing and downed players belong to v0.5.2-b and v0.5.4-b.
- **The route choice is a test command** (`nextstage 0`), the first option only. Choosing a route in play is a players' decision in later versions.
- **No rewards were collected.** Gold, pickups and treasure stay refused for the server Noah, and boss rewards and payouts belong to v0.5.2-b and v0.5.3-b.
- **Door fallbacks.** Two of 14 door crossings were steps onto the door rather than walks. The door still moved the Noah natively. No door used the room-change reservation fallback (`reserved 0`); the checker now fails a run that does. Re-evaluated offline on the recorded 172747 trace with the tightened checks (counter no later than clearance, no reserved doors): 0 failures.
- **S03's other cases, from earlier evidence.** Existing profiles and reload: step 04's [route and restart comparison](../SpacewarTest/Evidence/v0.5.0-b-saves/20261217-015610/evidence.json) (P1's copy and the early save, each across 15 stage boundaries, reloading the same final room and routes) and the step 09 checkpoint restarts ([Test-Checkpoints 20261220-174127](../SpacewarTest/Evidence/v0.5.0-b-checkpoints/20261220-174127/steps.log) on this build). A fresh profile: step 13's native template, a new game made the game's own way ([Test-Launcher 20261220-102617](../SpacewarTest/Evidence/v0.5.0-b-launcher/20261220-102617/steps.log)). Those crossed stages and rooms with test commands, so they show save isolation and reload, not a victory. A stage played to its boss was run here on the early save only, once. A reload in the middle of a played stage, other bosses and the two-PC stage checks (v0.5.6-b) are not covered.

### Step 15 failure and regression tests

On the completed server build, run the eight cases in the [Step 03 evidence table](#step-03-shared-testing-infrastructure) again. Use the isolated server with Steam running and the test builds installed as described above.

```powershell
pwsh -NoProfile -File SpacewarTest/Scenarios/Test-ServerFailures.ps1 -Case All
```

Require eight fresh VERIFIED results, a successful command exit, unchanged source saves and clean sandbox restoration. Keep the new evidence alongside the original failures. Never use `-RecordBaseline` for acceptance. Offline replay checks old records and cannot prove a fix.

- **04 · SeedFailure** — Reject missing, corrupt and locked saves before dungeon entry. Leave initialization retryable and write no success marker.
- **06 · UnreadyProbe and UnknownPrompt** — Refuse early probes and answer once ready. Identify unknown menus, pause safely and leave unfamiliar dialogs for P1.
- **08 · DriverDisabled** — Ignore developer commands and wait in town until the host explicitly starts a run.
- **09 · RefusedSave and InterruptedWrite** — Keep the last valid save and room record together, verify retries and recover safely from a damaged copy. Never silently switch slots.
- **12 · SteamDrop** — Reconnect and report the current server ID without restarting the process.
- **11 · StallWatchdog** — Preserve the passing control. Detect the induced stall, resume and avoid false alarms during ordinary loading.

Also repeat the existing crash, reload, invalid checkpoint, rollback approval and isolation checks.

**Step 15 verification record (2026-12-21, sandbox verified):**
- **Final builds under test:** `NoahCoop.dll` `56DC1A6DF1C6`, `NoahTestDriver.dll` `17B88C97AAF0`, `NoahCoopLauncher.exe` `1D2E543D48CF`, `SteamServerTest.exe` `F16061632DE6` / `C1AC68E7DA24`. Earlier unaffected Step 15 regression suites ran on `776B2876BDED` (`24a7078`) and `40BD6DC8C2A2` (`2077e2c0`) and remain valid; all eight Step 03 failure scenarios, `Test-HeadlessServer.ps1`, `Test-Stage2Restart.ps1`, `Test-ServerSaves.ps1`, `Test-Checkpoints.ps1`, `Test-Package.ps1` and `Test-LauncherUnits.ps1` were run on the final corrected build `56DC1A6DF1C6` / `1D2E543D48CF`. Every acceptance run exited 0 with 0 mod errors, 0 cleanup errors and original saves unchanged.
- **Regressions found and fixed during Step 15:**
  - **Deferred boss-room checkpoint stage identity (`NoahCoop/ServerMode.cs`, `NoahCoop/ServerCheckpoints.cs`):** `Test-StoryPhase.ps1 -Save both` failed in `20261221-160442` and `20261221-160932` because `deferredRoom` tracked only `mapKey` (not stage ID), so a second boss stage (`stg_0105_nb_03`, also `mapKey == 0`) matched the earlier boss stage's `deferredRoom`. Fixed by tracking `deferredStage` alongside `deferredRoom`, and updated `Test-StoryPhase.ps1`, `Test-ServerSaves.ps1` and `Test-BossDefeat.ps1` to recognize deferred uncleared boss-room checkpoints while keeping verified checkpoint checks on all normal stages.
  - **Stale `Next routes:` on deferred boss stages (`NoahCoop/ServerMode.cs`):** `ServerMode.cs` now logs `Next routes: ...` when deferring an uncleared boss-stage checkpoint, so `Test-ServerSaves.ps1` (`20261221-183608`) records the live offered routes (`stage 4 of 16: stg_0104_n | stg_0105_n`) matching the driver's choices.
  - **Second-stage repeated-restart defect (`NoahCoop/ServerMode.cs`, `NoahCoop/ServerCheckpoints.cs`):** on reload into a non-entrance checkpoint room in `stg_0102_n`, `ServerMode.cs` set `haveSavedRoom = true` before jumping, bypassing `ServerCheckpoints.cs`'s `!haveSavedRoom` native save-parameter refresh so the next room save wrote `SaveType.Free` and loaded back into town on the following restart. Fixed by calling `gm.UpdateSaveParam(SaveType.Any, false)` in the cleared stage entrance before jumping to a non-entrance checkpoint room on reload (`runsStarted == 0 && stage.IsClearContent()`), and rejecting `SaveType.Free` in `PollSave` for dungeon checkpoints. Verified by `Test-Stage2Restart.ps1` ([20261221-183350](../SpacewarTest/Evidence/v0.5.0-b-stage2-restart/20261221-183350/steps.log), VERIFIED on `56DC1A6DF1C6`).
- **Step 03 failure suite on final build (`Test-ServerFailures.ps1 -Case All`, without `-RecordBaseline`, `56DC1A6DF1C6`) — 8/8 VERIFIED:**
  - `SeedFailure`: [evidence.json](../SpacewarTest/Evidence/v0.5.0-b-failures/SeedFailure/20261221-185227/evidence.json)
  - `RefusedSave`: [evidence.json](../SpacewarTest/Evidence/v0.5.0-b-failures/RefusedSave/20261221-185816/evidence.json)
  - `InterruptedWrite`: [evidence.json](../SpacewarTest/Evidence/v0.5.0-b-failures/InterruptedWrite/20261221-185928/evidence.json)
  - `UnreadyProbe`: [evidence.json](../SpacewarTest/Evidence/v0.5.0-b-failures/UnreadyProbe/20261221-190009/evidence.json)
  - `UnknownPrompt`: [evidence.json](../SpacewarTest/Evidence/v0.5.0-b-failures/UnknownPrompt/20261221-190027/evidence.json)
  - `SteamDrop`: [evidence.json](../SpacewarTest/Evidence/v0.5.0-b-failures/SteamDrop/20261221-190114/evidence.json)
  - `StallWatchdog`: [evidence.json](../SpacewarTest/Evidence/v0.5.0-b-failures/StallWatchdog/20261221-190826/evidence.json)
  - `DriverDisabled`: [evidence.json](../SpacewarTest/Evidence/v0.5.0-b-failures/DriverDisabled/20261221-190850/evidence.json)
- **Headless server, repeated-restart, saves & checkpoint regressions on final build (`56DC1A6DF1C6`):**
  - `Test-HeadlessServer.ps1` ([20261221-185042](../SpacewarTest/Evidence/v0.5.0-b-server/20261221-185042/steps.log), PASS: `unityAudioDisabled: True`, 0 Windows audio sessions/libraries, anonymous Steam server, restart persistence, original saves unchanged).
  - `Test-Stage2Restart.ps1` ([20261221-183350](../SpacewarTest/Evidence/v0.5.0-b-stage2-restart/20261221-183350/steps.log), VERIFIED: `stg_0102_n` first and second restarts both resume their recorded fight rooms without returning to town).
  - `Test-ServerSaves.ps1 -Save both -Stages 3` ([20261221-183608](../SpacewarTest/Evidence/v0.5.0-b-saves/20261221-183608/steps.log), PASS: 26/26 world report lines on both saves, 3 crossings with accurate live routes on crossing 2 & 3, matching restart stage/room/routes).
  - `Test-Checkpoints.ps1` ([20261221-184036](../SpacewarTest/Evidence/v0.5.0-b-checkpoints/20261221-184036/steps.log), VERIFIED: all 27 checks across 19 runs).
- **Offline and package checks:** `Test-BossTrace.ps1` (PASS: 5 recorded traces, synthetic lethal hit, 18 rejection cases), `Test-SaveQuitTrace.ps1` (PASS: 15 recorded probes, 22 altered probes rejected), `NoahCoopLauncher/Build.ps1` + `Test-Package.ps1` (PASS, plugin SHA-256 `56DC1A6DF1C6`, launcher `1D2E543D48CF`), `Test-LauncherUnits.ps1` ([20261221-220944](../SpacewarTest/Evidence/v0.5.0-b-launcher-units/20261221-220944/steps.log), VERIFIED 30/30 on `1D2E543D48CF`).
- **Additional unaffected v0.5.0-b live regressions (valid across Step 15):**
  - Startup, introduction, start command, slots (`776B2876BDED`): `Test-StartupGuards.ps1` ([20261221-154019](../SpacewarTest/Evidence/v0.5.0-b-startup-guards/20261221-154019/steps.log), VERIFIED), `Test-ServerStartup.ps1` ([20261221-154218](../SpacewarTest/Evidence/v0.5.0-b-startup/20261221-154218/steps.log), VERIFIED), `Test-HostIntroduction.ps1` ([20261221-154548](../SpacewarTest/Evidence/v0.5.0-b-introduction/20261221-154548/steps.log), VERIFIED), `Test-StartCommand.ps1` ([20261221-155055](../SpacewarTest/Evidence/v0.5.0-b-start/20261221-155055/steps.log), VERIFIED), `Test-SlotSessions.ps1` ([20261221-155649](../SpacewarTest/Evidence/v0.5.0-b-slots/20261221-155649/steps.log), VERIFIED).
  - Story, boss trace, stop/recovery, watchdog, empty-session edges, Steam, lobby, launcher UI, continuous stage (`40BD6DC8C2A2` / `2622228A144E`): `Test-StoryPhase.ps1 -Save both` ([20261221-161406](../SpacewarTest/Evidence/v0.5.0-b-story/20261221-161406/steps.log), PASS), `Test-BossDefeat.ps1 -Save early -Boss stg_0103_nb_` ([20261221-162606](../SpacewarTest/Evidence/v0.5.0-b-boss/20261221-162606/steps.log), PASS), `Test-StopHosting.ps1` ([20261221-163952](../SpacewarTest/Evidence/v0.5.0-b-stop/20261221-163952/steps.log), VERIFIED), `Test-StopRecovery.ps1` ([20261221-164342](../SpacewarTest/Evidence/v0.5.0-b-stop-recovery/20261221-164342/steps.log), VERIFIED), `Test-Watchdog.ps1` ([20261221-165420](../SpacewarTest/Evidence/v0.5.0-b-watchdog/20261221-165420/steps.log), VERIFIED, longest heartbeat gap 1.3 s of 10 s), `Test-EmptyEdges.ps1` ([20261221-170719](../SpacewarTest/Evidence/v0.5.0-b-empty-edges/20261221-170719/steps.log), VERIFIED), `Test-SteamServer.ps1` ([20261221-172150](../SpacewarTest/Evidence/v0.5.0-b-steam/20261221-172150/steps.log), PASS), `Test-LobbyServer.ps1` ([20261221-172255](../SpacewarTest/Evidence/v0.5.0-b-lobby/20261221-172255/steps.log), PASS), `Test-Launcher.ps1` ([20261221-172433](../SpacewarTest/Evidence/v0.5.0-b-launcher/20261221-172433/steps.log), VERIFIED across all 11 phases), `Test-StageRun.ps1` ([20261221-173724](../SpacewarTest/Evidence/v0.5.0-b-stage/20261221-173724/steps.log), PASS).
- **Historical evidence note:** `Test-ServerInfrastructure.ps1 -RequireBaseline` flagged the historical Step 03 diagnostic run `InterruptedWrite/20261217-042318` (preserved as history; see Step 03 above) until v0.5.1-b step 19, which counts such runs as failed attempts.

### Step 16 resource usage (S28)

**Measurement record (2026-12-21, sandbox verified, headless audio-disabled configuration):**
- **Host baseline:** Intel Core i9-14900KF (32 logical processors, 31.8 GB RAM).
- **Dedicated phase profile (`Test-ResourceUsage.ps1`, [20261221-200313](../SpacewarTest/Evidence/v0.5.0-b-resources/20261221-200313/steps.log), [evidence.json](../SpacewarTest/Evidence/v0.5.0-b-resources/20261221-200313/evidence.json), `NoahCoop.dll` `56DC1A6DF1C6`, `VERIFIED`, 0 mod errors, `unityAudioDisabled: True`, 0 Windows audio sessions/libraries, original saves unchanged):**
  - Offline checker self-test (`Test-ResourceUsage.ps1 -SelfTest`): `SELFTEST PASS` — verified valid latency extraction (`4101`, `25`), rejection of missing/malformed/zero latency (`-1`), and rejection of mid-phase and late-phase heartbeat stops via `tailBeatGapMs`.

| Phase | Wall (s) | CPU (s) | Avg logical cores (% host) | Working set avg / peak (MB) | Private avg / peak (MB) | Max threads | Responding | Beats / Max gap / Tail gap | Steam hello (ms) |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| Idle in town (normal hosting) | 30.77 | 50.56 | 1.64 (5.12%) | 729.9 / 731.8 | 759.4 / 760.6 | 114 | 30 / 30 | 30 / 1078 ms / 63 ms | 4060 (cold P2P) |
| Active dungeon + 3 room transitions | 30.81 | 48.47 | 1.57 (4.91%) | 786.9 / 800.1 | 809.3 / 821.6 | 80 | 30 / 30 | 30 / 1075 ms / 63 ms | 25 (warm P2P) |
| Frozen empty session (S11) | 20.50 | 31.78 | 1.55 (4.84%) | 785.3 / 785.6 | 807.2 / 807.3 | 80 | 20 / 20 | 20 / 1068 ms / 63 ms | — |

- *(Earlier run [20261221-194442](../SpacewarTest/Evidence/v0.5.0-b-resources/20261221-194442/steps.log) observed `0.96–1.02` logical cores, `728–790 MB` working set, `4101 ms` cold / `25 ms` warm hello in raw probe logs before latency parsing and trailing-gap checks were tightened.)*
- **Aggregated resource usage across Step 15 regression runs (63 server processes, 4,401 OS responsiveness samples, 0 unresponsive; 4,481 combined with the 80 Step 16 phase samples):**

| Scenario | Build | Server runs | Peak working set (MB) | Total CPU (s) | Total wall (s) | Avg logical cores | Responding / Unresponsive |
| --- | --- | --- | --- | --- | --- | --- | --- |
| `Test-HeadlessServer.ps1` ([20261221-185042](../SpacewarTest/Evidence/v0.5.0-b-server/20261221-185042/evidence.json)) | `56DC1A6DF1C6` | 2 | 780.0 | 125.07 | 83.6 | 1.50 | 43 / 0 |
| `Test-Stage2Restart.ps1` ([20261221-183350](../SpacewarTest/Evidence/v0.5.0-b-stage2-restart/20261221-183350/evidence.json)) | `56DC1A6DF1C6` | 3 | 804.7 | 119.74 | 82.5 | 1.45 | 136 / 0 |
| `Test-ServerSaves.ps1` ([20261221-183608](../SpacewarTest/Evidence/v0.5.0-b-saves/20261221-183608/evidence.json)) | `56DC1A6DF1C6` | 6 | 795.0 | 344.68 | 239.2 | 1.44 | 132 / 0 |
| `Test-Checkpoints.ps1` ([20261221-184036](../SpacewarTest/Evidence/v0.5.0-b-checkpoints/20261221-184036/evidence.json)) | `56DC1A6DF1C6` | 19 | 798.8 | 835.92 | 563.8 | 1.48 | 1025 / 0 |
| `Test-EmptyEdges.ps1` ([20261221-170719](../SpacewarTest/Evidence/v0.5.0-b-empty-edges/20261221-170719/evidence.json)) | `40BD6DC8C2A2` | 16 | 795.5 | 1257.05 | 813.2 | 1.55 | 789 / 0 |
| `Test-StageRun.ps1` ([20261221-173724](../SpacewarTest/Evidence/v0.5.0-b-stage/20261221-173724/evidence.json)) | `40BD6DC8C2A2` | 1 | 859.2 | 667.17 | 618.0 | 1.08 | 1122 / 0 |
| `Test-ServerFailures.ps1` (`SeedFailure` / `SteamDrop` / `StallWatchdog`) | `56DC1A6DF1C6` | 16 | 817.4 | 1230.24 | 795.9 | 1.55 | 1154 / 0 |

- **S28 decision (native timing):** Keep native simulation timing unchanged. Steady-state headless operation uses ~1.0–1.6 logical cores (~3–5% of host) and 730–859 MB working set (~2.7% of host RAM), with 0 unresponsive samples across 4,481 combined samples, 25 ms warm Steam hello latency, and ≤1.08 s main-thread heartbeat gaps (`63 ms` trailing gap; 1.3 s max across 6 watchdog runs in `Test-Watchdog.ps1`). Freezing an empty session under S11 barely lowers CPU usage (worth tracking for future optimization, not a v0.5.0-b blocker). No optimization or tick-rate throttling is warranted in v0.5.0-b; combined P1-client + server load during a boss fight will be measured in playable integration (v0.5.1-b+) and before release (v0.5.6-b).

### Step 17 milestone closure review (v0.5.0-b)

**Closure audit (2026-12-21, Sandbox verified):**
- **Final milestone builds:** `NoahCoop.dll` `56DC1A6DF1C6`, `NoahTestDriver.dll` `17B88C97AAF0`, `NoahCoopLauncher.exe` `1D2E543D48CF`.
- **Programmatic evidence audit:** all 28 acceptance `evidence.json` records across Steps 01–16 were audited programmatically (`TOTAL=28, FAILURES=0`): every record reports `PASS` or `VERIFIED`, `saveComparison.unchanged = true`, and `logs.modErrors = 0`. Offline checkers (`Test-BossTrace.ps1`, `Test-SaveQuitTrace.ps1`), package verification (`Test-Package.ps1`), launcher unit tests (`Test-LauncherUnits.ps1`, 30/30 VERIFIED), and `Test-ResourceUsage.ps1 -SelfTest` all passed.
- **Independent acceptance areas mapped to passing evidence:**

| Acceptance area | Decisions | Verified evidence |
| --- | --- | --- |
| Native behavior & story/boss timing | S01–03, S10, S26–27 (investigated), S48 (native timing) | Step 01 (`Test-StoryPhase.ps1` [20261221-161406](../SpacewarTest/Evidence/v0.5.0-b-story/20261221-161406/steps.log), `Test-ServerSaves.ps1` [20261221-183608](../SpacewarTest/Evidence/v0.5.0-b-saves/20261221-183608/steps.log), `Test-BossDefeat.ps1` [20261221-162606](../SpacewarTest/Evidence/v0.5.0-b-boss/20261221-162606/steps.log), `Test-BossTrace.ps1`); Step 02 (15 `v0.5.0-b-savequit` probes + `Test-SaveQuitTrace.ps1`). |
| Startup, seeding, isolation & run starts | S02, S04–05, S09–10, S17–19, S23, S37 | `Test-HeadlessServer.ps1` ([20261221-185042](../SpacewarTest/Evidence/v0.5.0-b-server/20261221-185042/steps.log)), `Test-StartupGuards.ps1` ([20261221-154019](../SpacewarTest/Evidence/v0.5.0-b-startup-guards/20261221-154019/steps.log)), `Test-ServerStartup.ps1` ([20261221-154218](../SpacewarTest/Evidence/v0.5.0-b-startup/20261221-154218/steps.log)), `Test-HostIntroduction.ps1` ([20261221-154548](../SpacewarTest/Evidence/v0.5.0-b-introduction/20261221-154548/steps.log)), `Test-StartCommand.ps1` ([20261221-155055](../SpacewarTest/Evidence/v0.5.0-b-start/20261221-155055/steps.log)), Step 03 `SeedFailure` / `UnreadyProbe` / `UnknownPrompt` / `DriverDisabled` (all VERIFIED on `56DC1A6DF1C6`). |
| Checkpoints, slots & rollback approval | S06–08, S20, S29–31, S36, S44 | `Test-SlotSessions.ps1` ([20261221-155649](../SpacewarTest/Evidence/v0.5.0-b-slots/20261221-155649/steps.log)), `Test-Checkpoints.ps1` ([20261221-184036](../SpacewarTest/Evidence/v0.5.0-b-checkpoints/20261221-184036/steps.log)), `Test-Stage2Restart.ps1` ([20261221-183350](../SpacewarTest/Evidence/v0.5.0-b-stage2-restart/20261221-183350/steps.log)), `Test-EmptyEdges.ps1` ([20261221-170719](../SpacewarTest/Evidence/v0.5.0-b-empty-edges/20261221-170719/steps.log)), Step 03 `RefusedSave` / `InterruptedWrite` (both VERIFIED on `56DC1A6DF1C6`). |
| Process lifecycle, watchdog & launcher | S08, S11, S17, S21–25, S37 | `Test-StopHosting.ps1` ([20261221-163952](../SpacewarTest/Evidence/v0.5.0-b-stop/20261221-163952/steps.log)), `Test-StopRecovery.ps1` ([20261221-164342](../SpacewarTest/Evidence/v0.5.0-b-stop-recovery/20261221-164342/steps.log)), `Test-Watchdog.ps1` ([20261221-165420](../SpacewarTest/Evidence/v0.5.0-b-watchdog/20261221-165420/steps.log)), `Test-Launcher.ps1` ([20261221-172433](../SpacewarTest/Evidence/v0.5.0-b-launcher/20261221-172433/steps.log)), `Test-LauncherUnits.ps1` ([20261221-220944](../SpacewarTest/Evidence/v0.5.0-b-launcher-units/20261221-220944/steps.log)), `Test-Package.ps1`, Step 03 `StallWatchdog` (VERIFIED on `56DC1A6DF1C6`). |
| Steam service & lobby routing | S09–10, S32 | `Test-SteamServer.ps1` ([20261221-172150](../SpacewarTest/Evidence/v0.5.0-b-steam/20261221-172150/steps.log)), `Test-LobbyServer.ps1` ([20261221-172255](../SpacewarTest/Evidence/v0.5.0-b-lobby/20261221-172255/steps.log)), Step 03 `SteamDrop` ([20261221-190114](../SpacewarTest/Evidence/v0.5.0-b-failures/SteamDrop/20261221-190114/evidence.json), VERIFIED on `56DC1A6DF1C6`). |
| Independent completion & resource usage | S03, S10, S28, S48 | `Test-StageRun.ps1` ([20261221-173724](../SpacewarTest/Evidence/v0.5.0-b-stage/20261221-173724/steps.log), continuous stage + King defeated by damage + `stg_0104_n` checkpoint), `Test-ResourceUsage.ps1` ([20261221-200313](../SpacewarTest/Evidence/v0.5.0-b-resources/20261221-200313/steps.log), VERIFIED on `56DC1A6DF1C6`, native timing kept under S28). |

- **Regressions resolved before closure:** deferred boss-room stage identity (`ServerMode.cs`, `ServerCheckpoints.cs`), live `Next routes:` on deferred boss stages (`ServerMode.cs`), second-stage (`stg_0102_n`) repeated-restart reload parameter refresh (`ServerMode.cs`, `ServerCheckpoints.cs`), and strict latency + trailing-heartbeat checks (`Test-ResourceUsage.ps1`).
- **Retained historical baselines:** the 13 passing two-game prototype records remain preserved on the published roadmap (`Earlier prototype`) for comparison when playable integration runs through the server starting in `v0.5.1-b`.
- **Open policy & milestone boundaries preserved (out of scope for v0.5.0-b):** `S26` remains provisional, `S27` remains open, `S42` remains deferred, and room-reset HP/consumable recovery remains a native test question for `v0.5.5-b`. Playable admission/link loss/votes (`v0.5.1-b`), combat/loot (`v0.5.2-b`), stopped-session client restoration/story/payouts (`v0.5.3-b`), downed players (`v0.5.4-b`), live re-entry/encounter resets (`v0.5.5-b`), and Steam invite UI/full-run/two-PC release checks (`v0.5.6-b`) remain in their assigned milestones.
- **Verdict:** **v0.5.0-b is Sandbox Verified and closed.**

### v0.5.1-b step 01: three-process setup

**Result (2026-12-21, sandbox).** `NoahCoop.dll` `56DC1A6DF1C6`, `NoahTestDriver.dll` `17B88C97AAF0`, unchanged from v0.5.0-b. All four parts of `Test-ThreeGames.ps1` passed in [20261221-205823](../SpacewarTest/Evidence/v0.5.1-b-setup/20261221-205823/steps.log) (63 checks, 0 mod errors, 0 hangs, original saves unchanged). The tutorial part passed again in [20261221-210411](../SpacewarTest/Evidence/v0.5.1-b-setup/20261221-210411/steps.log) after it switched to the game's Skip.

| Part | Observed |
| --- | --- |
| Failures | With the server, P1 or P2 failing to launch, the command reported it, started nothing further and stopped only its own processes. An unrelated `LittleNoah.exe` kept running. |
| Early | P2 started while the server waited for P1. A hello sent by the network probe was declined. With the launch command killed, `-Stop` closed all three games. |
| Seeded | Server, ready, P1, P2. The server saved in two rooms with both players in town and in a third after both closed. Neither player's saves changed. |
| Tutorial | P1 played a new file while the server waited and P2 was held. P2 started only after the server was ready from P1's first save. |

- **Skipping scenes.** P1 holds the game's Skip (Y, 1.5 s). P1's launch to server ready took 55 s, against 111 s with next page only, with the same story phase (10020) and world flags.
- **Regression.** The two-game launch still works: both games in play, linked, 0 mod errors, original saves unchanged. The mod, driver and `ServerCommon.ps1` did not change, so no server scenario was rerun.
- **Failed runs kept.** `20261221-205034`: the script could not read a log the game holds open. `20261221-205600`: a game was judged closed milliseconds after it started. Both were faults in the new scripts and are fixed.
- **Not covered.** The players' games do not connect to the server (steps 04-06), so the early join is a launch plus a probe's hello. The tutorial rooms were skipped through the game's own tutorial end. One PC and one Steam account.
### v0.5.1-b step 02: one hosted world from the launcher

**Result (2026-12-22, sandbox).** [Test-LauncherHosting.ps1](../SpacewarTest/Scenarios/Test-LauncherHosting.ps1) passed in [20261221-213808](../SpacewarTest/Evidence/v0.5.1-b-hosting/20261221-213808/steps.log): 20 checks, 0 mod errors, 0 hangs, original saves unchanged. Launcher `B96D1157EB2A`, `NoahCoop.dll` `E8236E3D9128` (mod source unchanged since v0.5.0-b), driver `8882F629164C`. Every launch was made by clicking the real launcher window.

| Part | Observed |
| --- | --- |
| Join friend | A wrong lobby ID started nothing. A full one opened one game, which read the request. No server. |
| Host Co-op | Three clicks, then Join friend, gave one slot picker, one server, one watchdog and one game. A second server started directly on the same session exited with code 3 and changed no checkpoint. |
| Failed start | Another owner took the session lock as the server launched. The launcher reported the failure, nothing was left running and every checkpoint kept its hash. The retry resumed the same session. |
| Occupied session | With the launcher and watchdog ended and the server still running, Host Co-op named that server and changed nothing, twice. An owner that appeared during the slot choice was found too. Once free, the session resumed under one server. |

**Launcher changes.**
- **Older join requests.** Host Co-op removes a request no game has read. A game opened from Steam within five minutes of a join that never went through can still act on it.
- **Launch order.** P1's game opens after the server's Steam login, or after two minutes without one. Step 07 of v0.5.0-b recorded that a second game copy can keep the server out of Steam, and the launcher used to open the game straight away. The old order was not tested again.
- **While hosting is prepared** the other buttons are off.
- **Occupied session.** The launcher looks for a running server before preparing anything and again before starting one. The server's own lock still decides.

**Also seen.** A server crashed three seconds into its start had already reported a status, so the watchdog restarted it and it resumed the same run ([20261221-213424](../SpacewarTest/Evidence/v0.5.1-b-hosting/20261221-213424/steps.log)). Only a server that ends before its first status counts as a failed start.

**Single Player button removed (2026-12-22).** The build above also had a Single Player button, which passed its checks. P1 had it removed: it did the same as Play in Steam, and the mod loads either way. Playing alone now means starting from Steam, with no server. The two-button launcher `DE3A545722D3` passed the rest of the test in [20261221-220015](../SpacewarTest/Evidence/v0.5.1-b-hosting/20261221-220015/steps.log) (17 checks, 0 mod errors) and `Test-LauncherUnits.ps1` (30 of 30). `Test-Launcher.ps1` was not rerun: only the button and its handler changed since its pass.

**Regression.** On the first build, `Test-LauncherUnits.ps1` passed (30 of 30) and the full `Test-Launcher.ps1` passed in [20261221-214101](../SpacewarTest/Evidence/v0.5.0-b-launcher/20261221-214101/steps.log) (59 checks, 0 mod errors). Their shared window helpers now live in `LauncherCommon.ps1`. The server, watchdog and two-game launch did not change, so their tests were not rerun.

**Failed runs kept.** Four earlier runs stopped on faults in the new test: the driver's local link replaced the Steam lobby code (now `NOAH_NATIVE_LOBBY=1` keeps it), a session has no checkpoints before its first run, and two forced failures that did not make the start fail.

**Not covered.** P1's game was opened from the test copy, not through Steam. The joined lobby does not exist: joining the server is steps 04-06. A server left without its watchdog can only be ended by hand.

### v0.5.1-b step 03: follow P1 through the tutorial

**Result (2026-12-22, sandbox).** `NoahCoop.dll` `0EC1A5FC3DB1`, driver `D5CDBC07E21E`, launcher `E8C4BC45B6B0`. Original saves unchanged in every run.

**Hosting during the introduction (S18, S19).** `Test-LauncherHosting.ps1 -Part Tutorial` passed 12 checks in three runs ([1](../SpacewarTest/Evidence/v0.5.1-b-tutorial/20261222-020458/steps.log), [2](../SpacewarTest/Evidence/v0.5.1-b-tutorial/20261222-020949/steps.log), [3](../SpacewarTest/Evidence/v0.5.1-b-tutorial/20261222-024553/steps.log)). P1 was already playing a new file in their own game when Host Co-op was clicked:

- The slot without a save could be hosted. The server waited, and P1's open game was kept with no second game started.
- The server logged in to Steam with P1's game already open. Earlier tests had always started the server first.
- A hello during the introduction was declined, and no session or world existed yet.
- P1's first save made the same server process ready by itself, about 13 s later. Neither game restarted and P1's save was only read.

**Never ready too early (S09).** [Test-Readiness.ps1](../SpacewarTest/Scenarios/Test-Readiness.ps1) passed 18 checks in [20261222-020658](../SpacewarTest/Evidence/v0.5.1-b-readiness/20261222-020658/steps.log). One server is held short of its first ready while each condition in turn is the only one failing. The server stayed unready and left a real Steam hello unanswered each time.

| Condition | Before the first ready | On a ready server |
| --- | --- | --- |
| World loading | checked | not applicable |
| Server Noah active | checked | checked |
| Blocking screen | checked | checked |
| Steam networking | checked | checked |
| Steam login | checked | step 12 of v0.5.0-b |
| Save isolation | checked | checked |

**Fixed.** Save isolation was checked once at startup and then trusted. With the game's save path pointed elsewhere, the old mod `CA0B50C7CA56` [reported ready](../SpacewarTest/Evidence/v0.5.1-b-readiness/20261222-020825/steps.log). The server now checks the path every frame, and stops admitting players and acting until it points back. Its Noah also counts as out of play only after a complete pass.

**Regressions** on the same build: `Test-ServerStartup` ([54](../SpacewarTest/Evidence/v0.5.0-b-startup/20261222-021549/steps.log)), `Test-HostIntroduction` ([44](../SpacewarTest/Evidence/v0.5.0-b-introduction/20261222-021913/steps.log)), `Test-StartCommand` ([31](../SpacewarTest/Evidence/v0.5.0-b-start/20261222-022405/steps.log)), `Test-SlotSessions` ([68](../SpacewarTest/Evidence/v0.5.0-b-slots/20261222-022945/steps.log)) and the Hosting part of `Test-LauncherHosting` ([17](../SpacewarTest/Evidence/v0.5.1-b-hosting/20261222-023720/steps.log)). They cover readiness, the server Noah, the save path and its move into the session.

**P1's game froze once: very likely a graphics driver error.** In [one tutorial run](../SpacewarTest/Evidence/v0.5.1-b-tutorial/20261222-021139/last-game-phase.log) P1's game stopped as the opening scene began, before anything was hosted. Fourteen repeats of that scene did not freeze. The hang log was not kept; the test keeps it now. Windows logged two NVIDIA driver errors (`nvlddmkm` 153) at 02:11:58 and 02:12:00 UTC, 19 s after that run began. See [the freezes](#game-freezes-graphics-driver-errors).

**Other failed run.** The [first readiness run](../SpacewarTest/Evidence/v0.5.1-b-readiness/20261222-020331/steps.log) gave Steam's first connection too little time. Only the test changed.

**Not covered.** The driver breaks the conditions and ends the tutorial rooms through the game's own tutorial end. The hello comes from the network probe; players' games join the server from step 04.
### v0.5.1-b step 04: route the lobby to the server

**Result (2026-12-22, sandbox).** Build before the correction below: `NoahCoop.dll` `55980AE108A5`, driver `2411FE20ABA1`, launcher `1FCE201E2084`. Original saves unchanged in every run.

`Test-LauncherHosting.ps1 -Part Lobby` runs the hosted server, P1's real game and a second real game that knows only the lobby ID. It passed on the final build ([17 checks](../SpacewarTest/Evidence/v0.5.1-b-lobby/20261222-034532/steps.log)) and in three runs on the build before it ([1](../SpacewarTest/Evidence/v0.5.1-b-lobby/20261222-032118/steps.log), [2](../SpacewarTest/Evidence/v0.5.1-b-lobby/20261222-032520/steps.log), [3](../SpacewarTest/Evidence/v0.5.1-b-lobby/20261222-033635/steps.log)). The only mod change between them is the height of the status line, which cut off letters.

- **Lobby (D7).** P1's game made one friends-only lobby with two slots, once the server had answered it. The server took no slot.
- **Probe in each direction (S09).** The server answered each game's hello, and each game answered the server's own probe.
- **Refused IDs.** A missing ID, a plain number, a player's ID and a well-formed ID nobody answers. The joining game did not attach or enter the lobby.
- **No control through the lobby.** Both games, one of them the lobby's owner, sent 70 forged packets each. The server ignored them; its session, save and town state stayed the same.
- **Steam login lost (S32).** The lobby named no server until the login returned, then both games attached again.
- **Crash and restart.** The restarted server had a new Steam ID. The same lobby was refreshed first, and P2 attached only to the new ID.
- **Stop Hosting** closed the lobby.
- **Two-game prototype.** A lobby made with F7 and no server still opens and can be entered.

**Regressions** on the build before the status line change (`B6B4E9589D0C`): `Test-LobbyServer` ([log](../SpacewarTest/Evidence/v0.5.0-b-lobby/20261222-032436/steps.log)), `Test-Readiness` ([18](../SpacewarTest/Evidence/v0.5.1-b-readiness/20261222-032801/steps.log)), `Test-ServerFailures -Case SteamDrop` ([16](../SpacewarTest/Evidence/v0.5.0-b-failures/SteamDrop/20261222-032923/steps.log)), the Hosting ([17](../SpacewarTest/Evidence/v0.5.1-b-hosting/20261222-033914/steps.log)) and Tutorial ([12](../SpacewarTest/Evidence/v0.5.1-b-tutorial/20261222-034138/steps.log)) parts, `Test-ThreeGames -Part Seeded` ([17](../SpacewarTest/Evidence/v0.5.1-b-setup/20261222-034329/steps.log)) and `Test-LauncherUnits` (30). They cover the server's channel, its Steam login, the launcher and the two-game link.

**Failed runs.** All four were faults of the test. In [the first](../SpacewarTest/Evidence/v0.5.1-b-lobby/20261222-031016/steps.log), both games shared one Steam account, and Steam gave P1's packets to P2's game. The test driver now sorts them. [One](../SpacewarTest/Evidence/v0.5.1-b-lobby/20261222-031328/steps.log) was a script error. In [two](../SpacewarTest/Evidence/v0.5.1-b-lobby/20261222-031521/steps.log) [more](../SpacewarTest/Evidence/v0.5.1-b-lobby/20261222-031816/steps.log) the simulated login loss was refused by the driver's own safety check. It now has a command that works only in the launcher tests' server copy.

**Correction after review (2026-12-22).** Build `NoahCoop.dll` `4F5117E93CAF`, driver `14427728EFB1`, launcher `559140E98DAC`. The review found that P1's game believed its own write: it reported the lobby ready without checking it and never looked at the lobby's data again. The earlier runs hid this, because the driver's `route free` reset the remembered ID and so forced a new write.

- **Repair.** Every half second P1's game compares the lobby itself with what it should say, and writes it again when it differs, at most every 2 s. It asks Steam for a fresh copy of the data every 10 s.
- **Ready only when true.** The lobby is reported ready only after the right ID reads back. Until then P1 is told that it is trying again.
- **Joining game.** It used to give up at once when the route mark vanished more than 20 s after it started looking, even while attached. It now waits 20 s from the last time it saw the mark.
- **Test.** `route free` no longer resets anything. The test damages the lobby in four ways (no ID, another server's ID, two IDs that disagree, no route mark) and refuses the write that names a restarted server.

It passed twice, 22 checks each ([1](../SpacewarTest/Evidence/v0.5.1-b-lobby/20261222-044520/steps.log), [2](../SpacewarTest/Evidence/v0.5.1-b-lobby/20261222-044903/steps.log)). Regressions on this build: the Hosting ([17](../SpacewarTest/Evidence/v0.5.1-b-hosting/20261222-045245/steps.log)) and Tutorial ([12](../SpacewarTest/Evidence/v0.5.1-b-tutorial/20261222-045507/steps.log)) parts and `Test-LauncherUnits` (30). The server's code did not change, so the server regressions above were not repeated. The refused write is simulated inside the mod; Steam itself was not made to refuse one. A write that Steam accepts but loses was not produced either.
**Not covered.** One Steam account and one PC: the second lobby slot was never taken by another account, and lobby ownership never moved to P2. The test wrote the join request file, because the launcher refuses to join while a game runs on the same PC. Who may join is step 05, and playing through the server starts with step 06.
### v0.5.1-b step 05: check who can join

**Result (2026-12-22, sandbox).** Final build `NoahCoop.dll` `F829783D4EFF`, driver `26903285AB15`. The launcher was rebuilt from unchanged source for each run. Original saves unchanged in every run.

`Test-LauncherHosting.ps1 -Part Access` runs the hosted server, P1's real game and a second real game. It passed on the final build ([30 checks](../SpacewarTest/Evidence/v0.5.1-b-access/20261222-071240/steps.log)) and twice on the build before the new panel, `FFA09C9A7A63` ([1](../SpacewarTest/Evidence/v0.5.1-b-access/20261222-063106/steps.log), [2](../SpacewarTest/Evidence/v0.5.1-b-access/20261222-063919/steps.log)).

- **A lobby ID alone (D8, S33).** Refused, and P2's game stays out of the lobby.
- **Friendship and invitation.** Each one alone is refused with its own reason. With both, P2 gets in, even while already waiting. An invitation can be taken back and given again, and it survives a server crash.
- **Identity.** A bad ticket and no ticket are refused for an invited friend. A real ticket lets the same game back in.
- **Tutorials (S18).** P2's game read its own fresh save as unfinished and was refused. The save stayed byte for byte the same. P1's unfinished tutorial refuses P1 and leaves P2 alone.
- **Versions (S35).** An older or newer protocol, game or unlisted mod, and another build of the same game version, are refused with what to update. A newer mod that lists the host's version gets in.
- **Private data.** No Steam ID reached a log.

**The lobby panel** now uses the running game's own dialog frame, buttons, controller icons and fonts. Nothing is copied into the repository. If the game has not loaded them, plain colors stand in. `Test-LobbyPanel.ps1` takes pictures of each view in one real game; they stay in the ignored `SpacewarTest/runs/`. The frame, buttons, longest message, Xbox and PlayStation icons and status line were checked by eye at 1280 x 720, and the open lobby and a refusal at 640 x 360 in the Access run. The script also clicks Join and Close with window messages, and both answered. Paste, Copy and the controller buttons were not pressed. `GUI.DrawTextureWithTexCoords` fails in this game's build, so the pieces are drawn through a clip. The old Steam banner (`LobbyArtwork.cs`) is gone.

**Regressions** on the final build: the Lobby ([22](../SpacewarTest/Evidence/v0.5.1-b-lobby/20261222-070414/steps.log)) and Hosting ([17](../SpacewarTest/Evidence/v0.5.1-b-hosting/20261222-070816/steps.log)) parts, `Test-ThreeGames -Part Seeded` ([log](../SpacewarTest/Evidence/v0.5.1-b-setup/20261222-071041/steps.log)) and `Test-LauncherUnits` (30). On `FFA09C9A7A63`, before the panel change, which left the server's code alone: `Test-LobbyServer` ([log](../SpacewarTest/Evidence/v0.5.0-b-lobby/20261222-064328/steps.log)), `Test-Readiness` ([log](../SpacewarTest/Evidence/v0.5.1-b-readiness/20261222-064413/steps.log)), the Tutorial part ([log](../SpacewarTest/Evidence/v0.5.1-b-tutorial/20261222-064801/steps.log)) and `Test-ServerFailures -Case SteamDrop` ([log](../SpacewarTest/Evidence/v0.5.0-b-failures/SteamDrop/20261222-064947/steps.log)).

**Failed runs.** Both were faults of the test. [One](../SpacewarTest/Evidence/v0.5.1-b-access/20261222-062444/steps.log) counted log lines after the event it waited for. In [the other](../SpacewarTest/Evidence/v0.5.1-b-access/20261222-062714/steps.log), P2 leaving the lobby ended P1's membership too, because both games share one Steam account. A further start on the final build made no evidence, because the launcher units were building the launcher at the same moment.

**Correction after review (2026-12-22).** Build `NoahCoop.dll` `E330E3801F87`, driver `A594E4F798D7`. The review of commit `00deb91e` found two gaps.

- **Replaced sign-in.** When an account connected again, the server ended the earlier Steam session but left the earlier connection confirmed. The runs above hid this: both test games share one account, and P1's game relied on it. Now every earlier connection of the account loses its confirmation, and only the newest counts. The replaced game is told why and cannot take the place back by asking. Once the newer game is gone, it counts again with a new ticket.
- **Missing mod version.** An empty compatibility list split into one empty entry, which matched a missing version. A game that names no version is now always refused, whatever the lists hold.
- **Test.** The driver now keeps the two games apart openly, as stand-ins. In the new checks P2's game is no stand-in, so Steam really moves P1's session to it.

`Test-LauncherHosting.ps1 -Part Access` passed twice, 38 checks each ([1](../SpacewarTest/Evidence/v0.5.1-b-access/20261222-073946/steps.log), [2](../SpacewarTest/Evidence/v0.5.1-b-access/20261222-081416/steps.log)). Regressions on the same build: the Lobby ([22](../SpacewarTest/Evidence/v0.5.1-b-lobby/20261222-074604/steps.log)), Hosting ([17](../SpacewarTest/Evidence/v0.5.1-b-hosting/20261222-075356/steps.log)) and Tutorial ([12](../SpacewarTest/Evidence/v0.5.1-b-tutorial/20261222-075624/steps.log)) parts, `Test-LobbyServer` ([log](../SpacewarTest/Evidence/v0.5.0-b-lobby/20261222-075002/steps.log)), `Test-Readiness` ([18](../SpacewarTest/Evidence/v0.5.1-b-readiness/20261222-075047/steps.log)), `Test-ThreeGames -Part Seeded` ([log](../SpacewarTest/Evidence/v0.5.1-b-setup/20261222-075209/steps.log)), `Test-LauncherUnits` (30) and `Test-ServerFailures -Case SteamDrop` ([1](../SpacewarTest/Evidence/v0.5.0-b-failures/SteamDrop/20261222-080659/steps.log), [2](../SpacewarTest/Evidence/v0.5.0-b-failures/SteamDrop/20261222-082033/steps.log), [3](../SpacewarTest/Evidence/v0.5.0-b-failures/SteamDrop/20261222-082746/steps.log)).

**Failed runs of the correction.**
- [First](../SpacewarTest/Evidence/v0.5.1-b-access/20261222-072640/steps.log): the first fix replaced only the connection that held the Steam session. It now covers every earlier one.
- [Second](../SpacewarTest/Evidence/v0.5.1-b-access/20261222-073222/steps.log): the test made the lobby name no server, so P2's game connected again and became the newest. The run also showed that a replaced game's cancelled ticket briefly knocked out the newer game, and that a used ticket cost 15 s. Both were changed.
- [Third](../SpacewarTest/Evidence/v0.5.1-b-access/20261222-080040/steps.log): the link to the server timed out as Steam dropped this PC's login ("Service Unavailable" in Steam's connection log).
- **Open: one server crash.** In [a SteamDrop run](../SpacewarTest/Evidence/v0.5.0-b-failures/SteamDrop/20261222-075815/steps.log) the server died at 07:59:45 while idle in town, before any probe or join request and before Steam's outage. Windows recorded an access violation in `UnityPlayer.dll` at offset `0x879834`, on the main thread, called from the game's own code with a damaged pointer. The cause is unknown. It did not return in the three later runs. That run kept no server logs. The test now saves them on an unexpected error; that path has not run yet.

**Not covered.**
- Both games share one Steam account. P2 is a stand-in player whose friendship the test sets. The server did recognize a real friend and a stranger from P1's own friends list.
- The other versions and P1's unfinished tutorial were reported by the driver. In play, the server takes versions and tutorial completion from the guest's own game and cannot check them itself.
- P1 invites through a developer file until the invitation screen in v0.5.6-b. The list of compatible mod versions is empty.
- Taking the slot is step 06.

### v0.5.1-b step 06: admit two players in town

**Result (2026-12-22, sandbox).** Build `NoahCoop.dll` `A63F04CCAE3D`, driver `41A8A8979544`. Original saves unchanged in every run.

`Test-LauncherHosting.ps1 -Part Slots` runs the hosted server, P1's real game and a second real game. It passed [27 checks](../SpacewarTest/Evidence/v0.5.1-b-slots/20261222-085349/steps.log).

- **Two players, one world.** P1 comes into slot 1 and P2 into slot 2 of the same ready server. Each has a character of its own in the server's town. The server's own Noah is a third object, holds no slot and is in neither game's list of players.
- **Too early (S09).** With P2 allowed to join, one readiness condition of the running server was broken at a time: world, server Noah, unknown menu, save folder, networking, Steam login. P2 asked for 6 s each time and got no slot, then came in once the condition held again.
- **Steam login lost (S32).** P1 kept the slot and the same character through the outage.
- **Same account again.** A newer connection takes over the same slot and character, and the slot is never free in between. While the first connection still counts, a second one is refused.
- **Third player.** Refused uninvited, and refused as full when invited. Neither attempt changed the two characters. Once P2 leaves, the invited third player gets the slot, and P2 then waits.
- **Tutorials (S18).** With P1's tutorial reported unfinished, P1 loses the slot in town and P2 cannot come in either.
- **Replies.** P1's game was only ever told of slot 1, P2's only of slot 2.
- **Empty session (S11).** It now follows the real players: play freezes when both leave and goes on when they return.
- **Runs (S16).** Both keep their slots when a run starts. Nobody comes in during a run, and the slot of a player who left stays with that account.
- Both windows were checked by eye: "Your friend is in the co-op world as P2." and "You are in the co-op world as P2."

**Regressions** on the same build: the Access ([38](../SpacewarTest/Evidence/v0.5.1-b-access/20261222-085909/steps.log)), Lobby ([22](../SpacewarTest/Evidence/v0.5.1-b-lobby/20261222-090528/steps.log)), Hosting ([17](../SpacewarTest/Evidence/v0.5.1-b-hosting/20261222-090921/steps.log)) and Tutorial ([12](../SpacewarTest/Evidence/v0.5.1-b-tutorial/20261222-091143/steps.log)) parts, `Test-LobbyServer` ([log](../SpacewarTest/Evidence/v0.5.0-b-lobby/20261222-091334/steps.log)), `Test-Readiness` ([18](../SpacewarTest/Evidence/v0.5.1-b-readiness/20261222-091418/steps.log)), `Test-ServerFailures -Case SteamDrop` ([log](../SpacewarTest/Evidence/v0.5.0-b-failures/SteamDrop/20261222-091540/steps.log)), `Test-ThreeGames -Part Seeded` ([log](../SpacewarTest/Evidence/v0.5.1-b-setup/20261222-092404/steps.log)), `Test-Launcher` ([59](../SpacewarTest/Evidence/v0.5.0-b-launcher/20261222-092602/steps.log)) and `Test-LauncherUnits` (30). The server crash seen once in step 05 did not return.

**Failed run.** The [first run](../SpacewarTest/Evidence/v0.5.1-b-slots/20261222-084924/steps.log) found two faults in the mod, both fixed. After a lost Steam login the server had not ended its old Steam sessions, so Steam refused the same players as duplicates for about 25 s and P1 lost the slot. And a player who connected anew gave the slot up for a moment.

**Not covered.**
- Both games share one Steam account. P2 and the third player are stand-ins, and P2 never took the second lobby place under another account.
- The characters stand still without colliders and only in town. Nothing shows them in the players' games yet. Input and movement are step 09, the party's appearance step 10.
- If P1 takes an invitation back during a run, that guest's game lets go of the server although the slot stays reserved. Step 08 settles reservations during a run.
- Coming back into a running run is v0.5.5-b.

**Correction after review (2026-12-22).** Build `NoahCoop.dll` `DA73F1FF4CE0`, driver `50E7D80FCBB2`; one code comment was corrected afterwards. The review of commit `f2b39530` found that a player who leaves during the change from town to a dungeon was judged by the game's dungeon ID alone, and that no test covered it.

- **What the game does.** The start command returns while the ID is still empty, and the ID is there by the next frame. The slots are checked once per frame. In every measured start they already saw the ID at their first check, so the slot was kept even before this correction. That was the game's timing, not a rule of ours.
- **Change.** A run now begins for the slots with the start command itself and lasts until the world is back in town. If no dungeon follows within 10 s in town, the start counts as failed and the normal town rules return. That failure path has not been run.
- **Test.** P2 leaves at the first check after the start command, once as the game is and once with the ID hidden from the slots for 5 s, so that the world looks like town. Both times P2's slot was kept up to the first room and an invited third player got nothing. A [control build](../SpacewarTest/Evidence/v0.5.1-b-slots/20261222-100221/steps.log) without the new rule lost the slot in the second case, so the test does catch the fault.

`Test-LauncherHosting.ps1 -Part Slots` passed with [33 checks](../SpacewarTest/Evidence/v0.5.1-b-slots/20261222-100503/steps.log). `-RunOnly` runs just the run-start part. Regressions on the same build: the Access ([38](../SpacewarTest/Evidence/v0.5.1-b-access/20261222-101100/steps.log)), Lobby ([22](../SpacewarTest/Evidence/v0.5.1-b-lobby/20261222-101719/steps.log)) and Hosting ([17](../SpacewarTest/Evidence/v0.5.1-b-hosting/20261222-102105/steps.log)) parts and `Test-LauncherUnits` (30). `Test-StartCommand` failed once through the server crash below and [passed](../SpacewarTest/Evidence/v0.5.0-b-start/20261222-102631/steps.log) when repeated.

**Failed runs of the correction.** [The first](../SpacewarTest/Evidence/v0.5.1-b-slots/20261222-095835/steps.log) used the unchanged mod to look for the gap. Its failures were faults of the new test: it never invited the third player and expected the ID to appear later than it does.

**Open: the server crash from step 05 came back.** In [a Test-StartCommand run](../SpacewarTest/Evidence/v0.5.0-b-start/20261222-102329/steps.log) the server died at 10:24:51 while entering the first room, with no player connected. It is the same access violation at `UnityPlayer.dll+0x879834` with the same call stack as in step 05, before the slot code existed. These are the only two crashes at that address Windows has on record. In both dumps Unity's animation graph update (PlayableGraph) stored a function pointer on the main thread's stack, and a moment later its upper half had been overwritten with the number 1.0. The routine itself does not write there.

**Investigation of that crash (2026-12-22).** The evidence points to the test PC's processor, not to the mod or the game. A processor test later the same day found a faulty core (below).

- **No software writer found.** `Probe-StackWrites.ps1` pauses the thread right after the pointer is stored, lets every other thread run for 15 ms and watches those bytes with the processor's own write watch. Over 6,228 pauses (131 s) in town and in a starting run, no thread wrote there and the bytes never changed ([1](../SpacewarTest/Evidence/v0.5.1-b-crash/20261222-105722/steps.log), [2](../SpacewarTest/Evidence/v0.5.1-b-crash/20261222-105953/steps.log)). In play the pointer is exposed for well under a microsecond per frame. As a control, a thread of the server wrote there on purpose 20 times, and the watch caught all 20. In one of the four measured stretches the paused thread was one of Unity's workers running the same routine instead of the main thread.
- **Half a store.** The lower half of the pointer was right and the upper half was 1.0. The probe saw that an old 1.0 can already lie there before the store. A program cannot store half of such a value; a faulty processor can.
- **The test PC has logged processor faults.** Windows recorded three corrected errors between July and September 2026, two internal parity errors and one TLB error, all on the same core. Unrelated programs on it have also crashed with memory faults.
- **Processor test: one faulty core.** An ordinary program (compression, arithmetic, sorting, storing and reading back values), without the game or the mod, ran on one core at a time. On the core with the logged errors it died with an access violation in three of three runs, after about 155, 32 and 61 s with both threads busy. In the first of these the program's log check was not tied to that core; the other two ran wholly on it. A neighbouring core and an ordinary core each ran 4 min clean, with about 57,000 and 55,000 correct results. The other cores were not tested this long, and Windows logged no new hardware error. The test ran outside this repository, so its script and output are not stored here.
- **What this means for the crash:** it is put down to the test PC's faulty processor, not to the mod, the server or the game. Which core the server was on is not known, so this is the best explanation rather than proof. It is closed, and reopens only if the crash happens on sound hardware.
- **In play** the watchdog restarts a crashed server from its last checkpoint (v0.5.0-b step 11). Nothing in the mod was changed for this.
### v0.5.1-b step 07: start each run manually

**Result (2026-12-22, sandbox).** Build `NoahCoop.dll` `59D3935902F9`, driver `A7130777015D`. Original saves unchanged in every run.

`Test-LauncherHosting.ps1 -Part Start` runs the hosted server, P1's real game and a second real game. It passed [19 checks](../SpacewarTest/Evidence/v0.5.1-b-start/20261222-124444/steps.log), and 18 [before](../SpacewarTest/Evidence/v0.5.1-b-start/20261222-114610/steps.log) one check was added for the launcher's message.

- **Three runs, three commands (S02).** P1 started a run alone, with P2 not ready and with P2 ready. Two were started from P1's own game by running off the airship's edge, one with the launcher's **Start run**.
- **Nothing starts by itself (S10).** Unattended tests enter 4 s after town and again 30 s after a run. The server waited 40 s in town four times without starting: P1 alone, after the first run, with P2 ready, and after the last run. The launcher passes no unattended option, and a start asked for by the test driver on the server was refused.
- **After each run.** The test ended each run through the game's own Give Up. A command that named the run before did nothing, and one given during a run did nothing.
- **P2 cannot start.** P2 running off the edge is told "Only the host can start a run." and nothing is sent. A start command sent by P2's game anyway was refused by the server.
- **P2's ready.** P2 pressed the panel's Ready button, took it back and gave it again. P1's game, P1's panel and the launcher followed each time. Ready ends when a run starts and does not carry over.
- Both players' own games stay in town after the departure, with their Noah free to move.
- Pictures of both games and the launcher were checked by eye. That led to four display fixes: a button label too wide for its button, a line shown twice, a message that broke out of its box and a launcher message left over from the last run.

**Regressions** on the same mod build: the Slots ([33](../SpacewarTest/Evidence/v0.5.1-b-slots/20261222-115208/steps.log)), Access ([38](../SpacewarTest/Evidence/v0.5.1-b-access/20261222-120341/steps.log)), Lobby ([22](../SpacewarTest/Evidence/v0.5.1-b-lobby/20261222-120954/steps.log)), Hosting ([17](../SpacewarTest/Evidence/v0.5.1-b-hosting/20261222-125049/steps.log)) and Tutorial ([12](../SpacewarTest/Evidence/v0.5.1-b-tutorial/20261222-121607/steps.log)) parts, `Test-StartCommand` ([log](../SpacewarTest/Evidence/v0.5.0-b-start/20261222-115806/steps.log)), `Test-LobbyServer` ([log](../SpacewarTest/Evidence/v0.5.0-b-lobby/20261222-121756/steps.log)), `Test-Readiness` ([18](../SpacewarTest/Evidence/v0.5.1-b-readiness/20261222-122037/steps.log)), `Test-ServerFailures -Case SteamDrop` ([log](../SpacewarTest/Evidence/v0.5.0-b-failures/SteamDrop/20261222-122200/steps.log)), `Test-ThreeGames -Part Seeded` ([log](../SpacewarTest/Evidence/v0.5.1-b-setup/20261222-122913/steps.log)), `Test-Launcher` ([59](../SpacewarTest/Evidence/v0.5.0-b-launcher/20261222-125546/steps.log)), `Test-LauncherUnits` (30) and the panel pictures of `Test-LobbyPanel`.

**Failed runs.** All were faults of the tests.
- [Start](../SpacewarTest/Evidence/v0.5.1-b-start/20261222-114342/steps.log): the test driver holds a stick step for 5 s at most, so P1 never reached the edge. The [first passing run](../SpacewarTest/Evidence/v0.5.1-b-start/20261222-113551/steps.log) calls the departure a world map; its pictures show the airship's edge.
- [Readiness](../SpacewarTest/Evidence/v0.5.1-b-readiness/20261222-121840/steps.log): the driver answered 1.4 ms before the server's next frame reported it ready. The test now asks once more in that case.
- [Launcher](../SpacewarTest/Evidence/v0.5.0-b-launcher/20261222-125314/steps.log): run with a choice of phases that do not work without the ones left out.

**Not covered.**
- Both games share one Steam account, so P2 is a stand-in.
- Leaving town through the world map was not tried. The check sits on the game's own request to enter a dungeon.
- Ready was clicked with the mouse. Its R key and controller button were not pressed.
- The players' own games do not follow into the run yet. Input and movement are step 09.

**Correction after review (2026-12-22).** Build `NoahCoop.dll` `117391100816`, driver `891435B8E732`. The review of commit `d6a674cf` found that a start command named only the number of runs started. That number does not change when the world returns to town, so a command given during a run and delivered after it could start the next run.

- **Confirmed.** The new test on the [reviewed build](../SpacewarTest/Evidence/v0.5.1-b-start/20261222-131739/steps.log): a command given during the first run and delivered back in town was accepted and started a run.
- **Change.** Each time the server begins to wait in town it takes a new number and tells the games. A start command must name the present one. There is none during a run, on the way back or while anything holds the server up, and each command uses its number up. The co-op protocol is now version 4.
- **Test.** The driver holds a real command back in P1's game and delivers it later. Three late commands were refused and started nothing: given during a run, given before a run, and given before an interruption by a menu. A command delivered 5 s late within its own waiting period still started its run. `-Part Start` passed with [22 checks](../SpacewarTest/Evidence/v0.5.1-b-start/20261222-132104/steps.log).
- **The launcher's Start run** was not affected: it writes a file on the same PC, which the server deletes unused whenever it is not waiting.

Regressions on the same build: the Slots ([33](../SpacewarTest/Evidence/v0.5.1-b-slots/20261222-133351/steps.log)), Access ([38](../SpacewarTest/Evidence/v0.5.1-b-access/20261222-133951/steps.log)), Lobby ([22](../SpacewarTest/Evidence/v0.5.1-b-lobby/20261222-134613/steps.log)) and Hosting ([17](../SpacewarTest/Evidence/v0.5.1-b-hosting/20261222-135003/steps.log)) parts, `Test-StartCommand` ([log](../SpacewarTest/Evidence/v0.5.0-b-start/20261222-132804/steps.log)), `Test-Readiness` ([18](../SpacewarTest/Evidence/v0.5.1-b-readiness/20261222-135227/steps.log)) and `Test-ServerFailures -Case SteamDrop`, which failed once through the crash below and [passed](../SpacewarTest/Evidence/v0.5.0-b-failures/SteamDrop/20261222-135945/steps.log) when repeated. The tutorial, three-game and launcher tests were not repeated: nothing they use changed.

**A third server crash (2026-12-22): the test PC's processor.** In [that SteamDrop run](../SpacewarTest/Evidence/v0.5.0-b-failures/SteamDrop/20261222-135353/steps.log) the server died at 13:59:08 in the first room, with no player connected, at another address (`UnityPlayer.dll+0x6A4EDA`) but in the same animation graph update as the two crashes under step 06. The dump shows the routine reading a pointer from its stack, using it, and reading the same place again a moment later. The second read gave zero, while the memory still holds the right pointer. No code of the mod is on that call stack. As before, this points to the test PC's processor, in which the test under step 06 found a faulty core. All three crashes are put down to it and reopen only if one happens on sound hardware.

### v0.5.1-b step 08: keep both slots reserved

**Result (2026-12-22, sandbox).** Build `NoahCoop.dll` `B38AE342535D`, driver `7467FF4FE35D`. Original saves unchanged in every run.

`Test-LauncherHosting.ps1 -Part Reserve` runs the hosted server, P1's real game and a second real game as the guest. It passed [20 checks](../SpacewarTest/Evidence/v0.5.1-b-reserve/20261222-180337/steps.log), and 20 [before](../SpacewarTest/Evidence/v0.5.1-b-reserve/20261222-170436/steps.log) one message was shortened. On a [build from before this step](../SpacewarTest/Evidence/v0.5.1-b-reserve/20261222-171217/steps.log) it failed: no record, the guest put out when its invitation was taken back, and not recognized on its return.

- **The record (S16).** P1's start command writes down which two Steam accounts the run belongs to, before the run exists.
- **Voluntary exit.** P2 closed its game during a run and started it again. It was recognized although P1 had taken its invitation back meanwhile. No kick control was added (S34), and taking an invitation back no longer puts a player out of a run.
- **Server restart.** The server was killed during the run. The watchdog's new server came back in that run with both slots reserved and recognized P1 and P2, without an invitation and with an empty test friends list.
- **No substitute.** Another invited friend was refused during the run, after P2 left and after the restart.
- **P1 changes guests between runs.** Back in town the first guest, no longer invited, stayed out. The second came in, and the next run was recorded as theirs. The first was then refused in it.
- **Back in town** the run's own guest got the slot although another invited player asked for it every second. A guest who is not there, or no longer invited, keeps no claim.
- **Which run came back.** A crash in saved town reserved nothing. A crash after a run had ended, but before town was saved, brought that run back with its own two players.
- **A damaged record** is kept under another name and gives nobody a slot. Both players came in normally once the world was back in town.
- No Steam ID appears in the evidence.

**Regressions** on the same build: the Slots ([33](../SpacewarTest/Evidence/v0.5.1-b-slots/20261222-171648/steps.log)), Access ([38](../SpacewarTest/Evidence/v0.5.1-b-access/20261222-172301/steps.log)), Start ([22](../SpacewarTest/Evidence/v0.5.1-b-start/20261222-172916/steps.log)), Lobby ([22](../SpacewarTest/Evidence/v0.5.1-b-lobby/20261222-173613/steps.log)) and Hosting ([17](../SpacewarTest/Evidence/v0.5.1-b-hosting/20261222-174008/steps.log)) parts, `Test-StartCommand` ([31](../SpacewarTest/Evidence/v0.5.0-b-start/20261222-174239/steps.log)), `Test-SlotSessions` ([68](../SpacewarTest/Evidence/v0.5.0-b-slots/20261222-174828/steps.log)), `Test-ServerFailures -Case SteamDrop` ([16](../SpacewarTest/Evidence/v0.5.0-b-failures/SteamDrop/20261222-175603/steps.log)) and `Test-LauncherUnits` (30). Slots now expects a returning P2 to be told that its place is kept and to get its slot back in town.

**Failed runs.** None was a fault of the mod.
- [First](../SpacewarTest/Evidence/v0.5.1-b-reserve/20261222-165039/steps.log) and [third](../SpacewarTest/Evidence/v0.5.1-b-reserve/20261222-165523/steps.log): the test read an old log line, waited for the wrong answer, expected another room name, and crashed the server a fourth time before the watchdog counted from zero again (S21). The steady running that resets that count is 20 s in this test, 10 min otherwise.
- [Second](../SpacewarTest/Evidence/v0.5.1-b-reserve/20261222-165501/steps.log): a typing error in the test. Nothing was tested.
- [Fourth](../SpacewarTest/Evidence/v0.5.1-b-reserve/20261222-170253/steps.log): P1's game froze through a [graphics driver error](#game-freezes-graphics-driver-errors) before the first check.

**Not covered.**
- Both games share one Steam account, so both guests are stand-ins played by the same game.
- Identity only. Characters and items after a restart are v0.5.3-b, and coming back into a run is v0.5.5-b.
- Runs were ended through the game's own Give Up request.

**Correction after review (2026-12-23).** Build `NoahCoop.dll` `BEB95D03F3FE`, driver `729A75DADCBA`. The review of step 08 found two gaps. `-Part Reserve -RunOnly` runs just the checks for them. On the [build from before the correction](../SpacewarTest/Evidence/v0.5.1-b-reserve/20261223-035329/steps.log) both failed.

- **A run could start without its record.** A failed write was tried again every 2 s, but the run did not wait for it, so a crash in between lost the reservation (S16). Now the record is written first and the run starts only after it. The server tries for 10 s. If that fails, no run starts, the server stays in town, and P1 is told in the game and in the launcher. The test blocks the file: nothing started. In a second attempt the file was freed while the server was still trying, and the run started once the record was saved.
- **A waiting guest was carried into the next run.** The place held in town for a returning guest was written into the next run even if that guest never came back in, so P1 could not start alone. Now only a guest who is in the world when P1 starts belongs to the run. In the test the run was recorded as P1's alone, and the guest had no place in it.
- The full `-Part Reserve` passed with [26 checks](../SpacewarTest/Evidence/v0.5.1-b-reserve/20261223-035648/steps.log). Step 09 is kept: `-Part Move` passed with [30](../SpacewarTest/Evidence/v0.5.1-b-move/20261223-043130/steps.log).
- **Failed runs.** Two were faults of the test: the driver hooked a method the correction had removed ([log](../SpacewarTest/Evidence/v0.5.1-b-reserve/20261223-020838/steps.log)), and the test relied on P2's game asking at the right moment ([log](../SpacewarTest/Evidence/v0.5.1-b-reserve/20261223-021402/steps.log)). In a [third](../SpacewarTest/Evidence/v0.5.1-b-reserve/20261223-021633/steps.log) P1's game froze while it opened, with two [graphics driver errors](#game-freezes-graphics-driver-errors). The test took a picture of the frozen window, a call that never returned, and stood still for 90 min until the game was closed. It now stops when a window does not answer for 60 s.

Regressions on the same build: the Slots ([33](../SpacewarTest/Evidence/v0.5.1-b-slots/20261223-042153/steps.log)), Start ([22](../SpacewarTest/Evidence/v0.5.1-b-start/20261223-040723/steps.log)), Hosting ([17](../SpacewarTest/Evidence/v0.5.1-b-hosting/20261223-042859/steps.log)), Access ([38](../SpacewarTest/Evidence/v0.5.1-b-access/20261223-045047/steps.log)) and Lobby ([22](../SpacewarTest/Evidence/v0.5.1-b-lobby/20261223-045701/steps.log)) parts, `Test-StartCommand` ([31](../SpacewarTest/Evidence/v0.5.0-b-start/20261223-041605/steps.log)), `Test-SlotSessions` ([68](../SpacewarTest/Evidence/v0.5.0-b-slots/20261223-043547/steps.log)), `Test-ServerFailures -Case SteamDrop` ([16](../SpacewarTest/Evidence/v0.5.0-b-failures/SteamDrop/20261223-044322/steps.log)), `Test-Launcher` ([59](../SpacewarTest/Evidence/v0.5.0-b-launcher/20261223-050058/steps.log)) and `Test-LauncherUnits` (30). The readiness, tutorial and three-game tests were not repeated.

### v0.5.1-b step 09: input and movement

**Result (2026-12-23, sandbox).** Build `NoahCoop.dll` `54416FA69DB6`, driver `1100963E03E1`. Original saves unchanged in every run.

`Test-LauncherHosting.ps1 -Part Move` runs the hosted server, P1's real game and a second real game. It passed [30 checks](../SpacewarTest/Evidence/v0.5.1-b-move/20261223-011920/steps.log). `-RunOnly` runs just the part in a run. Both games and the server write down every Noah's position in each frame (the `track-*` files), and the test compares them.

- **Alone and together (D5, D7).** P1 moved, then P2 moved and jumped, then both at once. Only the player's own Noah moved. The other game and the server showed it on the way it really took, at most 0.02 units off, facing the same way in the same order. At rest all three agreed after every part.
- **Slow and lossy link.** Made by the test driver in both games, in both directions. The other window ran behind as below. Nobody drifted, and the player's own Noah is never delayed.

| Latency each way | Added at random | Lost | Other window behind by | Off the real way by at most |
|---|---|---|---|---|
| none | none | none | 0.08 to 0.09 s | 0.02 |
| 100 ms | up to 40 ms | 2 % | 0.35 s | 0.04 |
| 250 ms | up to 150 ms | 10 % | 0.72 s | 0.10 |

- **Commands for the other character.** Each game sent commands for the other player's character, for no player, out of date, from another room, without a real position and in nobody's name. No character moved. The first five are named in the server log; the last is ignored.
- **No duplicates, no lost control.** Two Noahs in each game and three on the server (its own is one) at every comparison. When P2 left, P1's game showed nobody; after the return each moved its own again. The prototype's test keys (I, J, K, L) no longer reach the other Noah.
- **In a run.** Both games followed into the server's first room with the server's seed and moved there. P1 walked to the exit, was told "The way on is not open yet." and could go on playing. After the run both games returned to town through the game's own results and scenes and moved again.
- **Own saves.** The run is not written to either player's own save. After the run both games saved as usual.
- Pictures of both windows were checked by eye.

**A fault found by the Reserve part, fixed.** The game saves when a run begins, so following into the run wrote it to the player's own save. P2, closing the game during a run and [opening it again](../SpacewarTest/Evidence/v0.5.1-b-reserve/20261223-004527/steps.log), came back into that run alone. A game now refuses to save while it is in its copy of the server's run. The Reserve part checks that a reopened game is in its own town.

**Regressions.** On the final build: the Reserve ([21](../SpacewarTest/Evidence/v0.5.1-b-reserve/20261223-013923/steps.log)), Slots ([33](../SpacewarTest/Evidence/v0.5.1-b-slots/20261223-012339/steps.log)) and Start ([22](../SpacewarTest/Evidence/v0.5.1-b-start/20261223-013042/steps.log)) parts and `Test-ServerFailures -Case SteamDrop` ([16](../SpacewarTest/Evidence/v0.5.0-b-failures/SteamDrop/20261223-014747/steps.log)). On the build before the save fix (`954112570810`), which changes nothing outside a run a player followed into: the Access ([38](../SpacewarTest/Evidence/v0.5.1-b-access/20261223-003528/steps.log)), Lobby ([22](../SpacewarTest/Evidence/v0.5.1-b-lobby/20261223-004132/steps.log)) and Hosting ([17](../SpacewarTest/Evidence/v0.5.1-b-hosting/20261223-005040/steps.log)) parts, `Test-StartCommand` ([31](../SpacewarTest/Evidence/v0.5.0-b-start/20261223-005310/steps.log)) and `Test-SlotSessions` ([68](../SpacewarTest/Evidence/v0.5.0-b-slots/20261223-005857/steps.log)). `Test-LauncherUnits` (30) ran on an earlier build of this step; the launcher did not change. No crash and no graphics driver error in any of these runs.

**Failed runs.**
- Movement: [one](../SpacewarTest/Evidence/v0.5.1-b-move/20261222-234902/steps.log) was a trial that stops on purpose, and [one](../SpacewarTest/Evidence/v0.5.1-b-move/20261222-235737/steps.log) had a typing error in the test. In the others the test did not know what the game shows after a first run: the summon stone, two first-time messages and two scenes. They also showed that both games counted as being in the same room for a moment while neither had one; that is fixed.
- [SteamDrop](../SpacewarTest/Evidence/v0.5.0-b-failures/SteamDrop/20261223-010634/steps.log) failed once: Steam took 119 s for an anonymous login that normally takes seconds, and two login checks were missed. It passed when repeated.

**Not covered.**
- Both games share one Steam account and one PC, so P2 is a stand-in and the link was slowed by the test driver.
- Only the run's first room. Moving on through a stage is v0.5.2-b. Until then each game has its own enemies, chests and pickups there, and what a player brings home from its copy is paid by the game itself. Payouts are v0.5.3-b.
- A player who loses the server during a run stays in its copy of the room, which is not saved. Link loss is steps 12 to 14.
- The other Noah's look, attacks, effects and HP are step 10.

**Correction after review (2026-12-23).** Build `NoahCoop.dll` `0C839CFF08AF`, driver `9D513330A711`. The review of step 09 found two gaps in the code. Both showed up in new tests on the [build from before the correction](../SpacewarTest/Evidence/v0.5.1-b-move/20261223-101011/steps.log).

- **Movement from before a player came back.** P1's game did not check the order of packets once P2 had connected anew. In the test all five kept packets were taken and P2's Noah jumped back 2.07 units. The server had the same gap: a game that leaves and comes back keeps its attachment, while the server counted from zero again, so it took a command from before P2 left. Now both keep counting as long as the attachment is the same. The server's own counter starts higher after each restart.
- **Saves when the check itself fails.** An error in the check, or nothing to read, let the game save. In the test the run then went into both players' own saves. Now a save that cannot be told apart from the run is left out, and the player is told: "Your own game could not be saved just now. It is saved at the next chance." Every save the game made by itself in the recorded tests had a room loaded, so this should not hold back a normal one.
- `-Part Move` passed with [36 checks](../SpacewarTest/Evidence/v0.5.1-b-move/20261223-101346/steps.log): the 30 above and six for the correction. None of the old packets was taken, both saves stayed as they were in town, and after the run both games saved as usual.
- The errors were made by the test driver. None has been seen in play. The old build's run ended early through a slip in one new test line, after the new checks had failed.
- **Not covered.** A movement packet that crosses a restart of the server.

Regressions on the same build: the Slots ([33](../SpacewarTest/Evidence/v0.5.1-b-slots/20261223-101848/steps.log)), Reserve ([26](../SpacewarTest/Evidence/v0.5.1-b-reserve/20261223-102550/steps.log)), Start ([22](../SpacewarTest/Evidence/v0.5.1-b-start/20261223-103628/steps.log)), Access ([38](../SpacewarTest/Evidence/v0.5.1-b-access/20261223-110236/steps.log)), Lobby ([22](../SpacewarTest/Evidence/v0.5.1-b-lobby/20261223-105130/steps.log)) and Hosting ([17](../SpacewarTest/Evidence/v0.5.1-b-hosting/20261223-105525/steps.log)) parts and `Test-LauncherUnits` (30). The tests without players were not repeated: the correction only touches movement and the players' own saves.

**Failed runs.** The Access part failed twice before it passed on the same build, both times in Steam's part of the connection. In the [first](../SpacewarTest/Evidence/v0.5.1-b-access/20261223-104508/steps.log) the Steam client on the test PC lost its connection while P1's game connected anew (its own log: "I/O Operation Failed", login back 7 s later). In the [second](../SpacewarTest/Evidence/v0.5.1-b-access/20261223-105755/steps.log) Steam answered P2's request to join the lobby with nothing ("Steam status 0"), although the server had let P2 in; Steam gave no reason and logged no loss, so the cause is not known.

### v0.5.1-b step 10: both views of the party

**Result (2026-12-23, sandbox).** Build `NoahCoop.dll` `7C24DEE4E2D3`, driver `CE3F77F40A3C`. Original saves unchanged in every run.

`Test-LauncherHosting.ps1 -Part Party` runs the hosted server, P1's real game and a second real game. It passed twice in a row with [97](../SpacewarTest/Evidence/v0.5.1-b-party/20261223-141731/steps.log) and [97 checks](../SpacewarTest/Evidence/v0.5.1-b-party/20261223-142507/steps.log). Both games write down in each frame what their own player does and what they show of the other (the `looks-*` files), and the test compares the two. The [build before this step](../SpacewarTest/Evidence/v0.5.1-b-party/20261223-143225/steps.log) fails the first of these checks: it shows each player in the other game's own skin, without HP and without Zipper's halo. That run ended there, because the test driver cannot read the rest from the old build.

- **Skins.** On arrival, after both changed skin, after P2 changed there and back, in a run, back in town and after P2 had left and returned, each game showed the skin the other player wore. Zipper has one halo in each game, and it goes when Zipper goes. Skin and height come from the other game, not from the viewer's own Anima.
- **Movement and attacks.** Noah's and the Lilliputs' animations, places and facing were the same in both games, with at most 1.0 % of a recording's frames different (the limit is 3 %), always for a frame or two at the start or end of an animation.
- **Lilliputs.** Both parties are shown with the right Lilliputs at the right size. One of each two versions of every Lilliput in the game's table attacked once, five at a time, and two of the same kind stood side by side.
- **HP.** With 40/100 and 15/75 the game's own small bars showed 40 % and 20 % of the right maximum in the other window.
- **Effects.** 471 of 471 effects of the second run without a slowed link were shown, at the same place. Attack effects had the same turn, size and mirroring, at most 0.25 apart. Thrown things flew the same way, at most 0.01 off. The beam ran between the same two points. Nothing was still on in the other game once it was off in its own.
- **Slow and lossy link** (100 ms, up to 40 ms at random, 5 % lost, made by the test driver): movement and animations stay right. A short effect can be lost (26 of 28 were shown). None goes on for ever.
- **Forged looks.** For the other player, for nobody, of no skin, without real HP, from another room, out of date and cut short: all seven were refused from both games and named in the server log.
- **Server Noah.** The server counts three Noahs with its own, each game only the two players.
- Pictures of both windows were checked by eye, for every group of Lilliputs.

**Native behavior looked at first.** The game has a small HP bar (`EnemyHpGaugeManager`, in runs only), a halo per character (`CreateRing`), a line effect with two ends (`EffectComponent.mLine`) and a loader for any skin and Lilliput. All four are used. It has no name above a head for a second player, so that stays the mod's label.

**Faults found by the test and by looking at the pictures, all fixed.**
- A player vanished in the other game while taking the summon stone.
- Attack effects were shown twice, because the shown animation makes some by itself, and thrown things hung in the air where they began.
- An effect was not sent when its Lilliput had only just come out.
- One Lilliput's effect names a bone it does not have and flashed at the room's zero point.
- **A beam stayed on for good in the other window.** Only the pictures showed it; the checks of that time [passed](../SpacewarTest/Evidence/v0.5.1-b-party/20261223-132825/steps.log). The end of every effect is now sent. The new check fails on the [build before the fix](../SpacewarTest/Evidence/v0.5.1-b-party/20261223-134312/steps.log) and names the beam.
- The same beam lay along the ground instead of between its two points. Again only a picture showed it.

**Regressions.** On the final build: the Move ([36](../SpacewarTest/Evidence/v0.5.1-b-move/20261223-143443/steps.log)), Slots ([33](../SpacewarTest/Evidence/v0.5.1-b-slots/20261223-143933/steps.log)), Reserve ([26](../SpacewarTest/Evidence/v0.5.1-b-reserve/20261223-144637/steps.log)), Start ([22](../SpacewarTest/Evidence/v0.5.1-b-start/20261223-145710/steps.log)), Access ([38](../SpacewarTest/Evidence/v0.5.1-b-access/20261223-152409/steps.log)), Lobby ([22](../SpacewarTest/Evidence/v0.5.1-b-lobby/20261223-151016/steps.log)) and Hosting ([17](../SpacewarTest/Evidence/v0.5.1-b-hosting/20261223-151412/steps.log)) parts, `Test-ServerFailures -Case SteamDrop` ([16](../SpacewarTest/Evidence/v0.5.0-b-failures/SteamDrop/20261223-151646/steps.log)) and `Test-LauncherUnits` (30). `Test-StartCommand`, `Test-SlotSessions` and `Test-Launcher` were not repeated: they run without players, and the launcher did not change.

**Failed runs.** About twenty runs came before the two that passed. Some showed the faults above; in others the test itself was wrong. It compared recordings that do not begin and end together, took a summon's glow for a thrown thing ([example](../SpacewarTest/Evidence/v0.5.1-b-party/20261223-133528/steps.log)), and gave a player more of one Lilliput than the game accepts. Two runs on the final build failed through this PC:
- [Party](../SpacewarTest/Evidence/v0.5.1-b-party/20261223-141342/steps.log): the Steam client lost its connection (its own log: "I/O Operation Failed"), and P1's game with it.
- [Access](../SpacewarTest/Evidence/v0.5.1-b-access/20261223-150554/steps.log): P2's game froze right after two graphics driver errors, see [Game freezes](#game-freezes-graphics-driver-errors). Both tests passed when repeated.

**Not covered.**
- Both games share one Steam account and one PC. The names above the heads, the slow link and the lost HP came from the test driver.
- Whether an attack hits, and what enemies do, is v0.5.2-b. Encounters are step 11.
- The second version of each Lilliput uses the same effects. It was only tried in two earlier runs of this step, not on the final build. The Anima skills on the Y and B buttons were not used.
- Only the run's first room.

**Correction (2026-12-23, sandbox).** Build `NoahCoop.dll` `D1A7530B116F`, driver `DA085DE3EA9D`. Original saves unchanged in every run.
- Active remote effects now end immediately (`RemoteEffects.EndAll`, forced) whenever the other player is hidden (disconnect timeout, room mismatch, loading), despawned on skin change, reconnected (`PlayerLook.Forget`), or when the local player changes rooms (`PlayerLink.Update`), alongside clearing queued `party`, `events`, and `flights`.
- Delayed visual packets (type `17`) are now checked against the receiving player's current room (`haveHere && here.Map.IsValid() && RoomAddress.Read(b.AsSpan(24)).SameRoom(here)`) in `PlayerLink.Receive` before forwarding to `PlayerLook.Receive`, and `poses` clears when the other player's movement switches rooms.
- `Test-LauncherHosting.ps1 -Part Party` passed with [99 checks](../SpacewarTest/Evidence/v0.5.1-b-party/20261223-174157/steps.log), including three new checks: a delayed type `17` effect packet from another room is dropped (`fault=none events=0->0 shown=0->0; looping=0`), and a live looping effect (`Pfb_Ef_ChrZip1_Barrier00`) on P2 ends in P1's game when P2 disconnects without sending an end packet (`looping=0`, no leftover effect). Two earlier runs on the same build had transient failures outside the new checks (`attack-p2` `ChrFry0` frame count, `all-4` beam window); both passed on the clean 99/99 run.
- Targeted regression: `Test-LauncherHosting.ps1 -Part Move` passed with [36 checks](../SpacewarTest/Evidence/v0.5.1-b-move/20261223-175508/steps.log).

### v0.5.1-b step 11: trigger encounters beyond the camera

**Result (2026-12-23, sandbox).** Build `NoahCoop.dll` `406DC5FD3D81`, driver `3E19B1F7EC23`. Original saves unchanged in every run; 0 cleanup errors.

**Native encounter investigation (shipped `GameDataManager` and live runtime checks).**
- `GenerateConfigData` has 848 rows: `Init: 550`, `NextFromAnd: 104`, `NextFromOr: 130`, `None: 64`, **`InFuncPoint: 0`**. `MapTriggerData`, `CommonTriggerData`, and `PhaseTriggerData` contain **0** `FuncitonPointIn -> GenerateGroup` rows ([database dump](../SpacewarTest/Evidence/v0.5.1-b-encounter/20261223-222821/steps.log)). No artificial encounter boundaries or unused `InFuncPoint` production hooks were added.
- **Regular fight rooms (`Init` waves):** wave 1 spawns natively on room entry even beyond the camera. In a wide fight room (`ma_0101_C_*`), all 4 `Init` enemies (`Pfb_ChrRat0_E`, `Pfb_ChrGag0_E`) already patrol (`cond=Search`, `act=Walk`/`Turn`) while outside P1's camera (`inCam=False`, `vpInCam=False`), and transition to `SearchedAttack`/`Attack` and `Move`/`ChaseRun` once P1 moves into range (`inCam=True`, `vpInCam=True`). On the server, enemy AI stays paused (`cond=Init`, `act=Wait`) in v0.5.1-b because enemy replication and combat outcomes belong to v0.5.2-b.
- **Player-activated encounters (both Monster House switch variants):**
  - Variant 1 (`PlecementCategory.MH_Switch`, 27 shipped `_mns_` maps): `OnAction` -> `ct0009` (`Event/evs_mh01`) -> `ct0009_1` (`GenerateGroup/wav_mns`).
  - Variant 2 (`PlecementCategory.MH_Switch_S`, 24 shipped `_emh_` maps): `OnAction` -> `ct0011` (`Menu/MonsterHouseMenu`) -> `OnClick` (element choice `Fire`/`Ice`/`Wind`) -> `ct0012` (`cond=IsRoomElement` -> `ActivateMHSwitch`) -> `ct0012_1` (`Event/evs_mh01`) -> `ct0012_2` (`GenerateGroup/wav_mns`).

**Implementation and room-following fix.**
- `NoahCoop/ServerEncounters.cs` adds reliable protocol type `18` (`Size = 58 + RoomAddress.Size`), client hooks on `PlacementObjectBehavior.OnAction` (`MH_Switch`) and `MonsterHouseMenu.OnClick` (`MH_Switch_S`), idle server Noah guard on `PlacementObjectBehavior.ActivateMHSwitch` (plus `ServerNoah.NoPickups`), server-side validation (`ServerSlots.Encounter`), and `ServerReadiness.ClosePrompts` handling for validated `MonsterHouseMenu` choices without pausing the server (unvalidated `MonsterHouseMenu` still pauses the server under S17).
- `NoahCoop/GuestEntry.cs` now uses `GameUtility.ReserveNextStage(Math.Max(0, host.Select), false)` when advancing stages within the same dungeon (`host.Index > local.Index && local.Index >= 0`), keeping client and server `StageManager` RNG layouts and `mapKey`s identical across stage transitions (fixing a room-key mismatch where `ReserveStage` produced a different `mapList` layout and caused `from-another-room` / `encounter-player-not-in-room` rejections).

**Acceptance and targeted regressions (same build `406DC5FD3D81`, driver `3E19B1F7EC23`).**
- `Test-LauncherHosting.ps1 -Part Encounter` passed with [21 checks](../SpacewarTest/Evidence/v0.5.1-b-encounter/20261223-224848/steps.log):
  - Wide fight room `Init` wave spawns natively on entry; out-of-camera vs in-camera enemy AI state recorded on server and P1.
  - Stage transition `stg_0101_n -> stg_0102_n`: both clients follow with matching `mapKey` (`key=0`, `ma_0102_C_03_01`).
  - **P1 near (`inCam=True`, `dist=0.45`) on `MH_Switch` (`po_mns_02`)**: starts inactive, idle server Noah blocked (`idleBlocked 0->1`), 7 invalid/forged requests rejected, native activation matches P1 (`wav_mns`, 6/6 enemies), duplicate rejected.
  - **P1 distant (`inCam=False`, `dist=13.32`) on `MH_Switch_S` (`po_mns_07`)**: starts inactive beyond server camera, idle server Noah blocked (`idleBlocked 1->2`), 8 invalid/forged requests (including bad element) rejected, native activation via `MonsterHouseMenu` (`Ice`) matches P1 (`elem=Ice`, `wav_mns`, 5/5 enemies spawned beyond camera), duplicate rejected.
  - **P2 distant (`inCam=False`, `dist=13.32`) on `MH_Switch` (`po_mns_02`)**: starts inactive beyond server camera, native activation matches P2 (`wav_mns`, 5/5 enemies spawned beyond camera), duplicate rejected.
  - **P2 near (`inCam=True`, `dist=0.45`) on `MH_Switch_S` (`po_mns_07`)**: starts inactive, native activation via `MonsterHouseMenu` (`Fire`) matches P2 (`elem=Fire`, `wav_mns`, 6/6 enemies), duplicate rejected.
  - Zero unknown-menu server pauses during `MonsterHouseMenu`; original saves unchanged; no Steam ID in any log.
- Targeted regressions on the same build (covering `GuestEntry.cs`, `PlayerLink.cs`, `ServerPlayers.cs`, `ServerSlots.cs`, `ServerSteam.cs`, `ServerNoah.cs`, `ServerReadiness.cs`):
  - `Test-LauncherHosting.ps1 -Part Move` passed with [36 checks](../SpacewarTest/Evidence/v0.5.1-b-move/20261223-230604/steps.log).
  - `Test-LauncherHosting.ps1 -Part Party` passed with [99 checks](../SpacewarTest/Evidence/v0.5.1-b-party/20261223-232551/steps.log) (one earlier run on the same build, [20261223-231811](../SpacewarTest/Evidence/v0.5.1-b-party/20261223-231811/steps.log), passed 98/99 with a 1-frame combo timing flake on `all-4` actor 5 where 0 beams fired in P2's own game as well).

#### Correction after step 12: two weak spots in step 11

**Result (2026-12-24, sandbox).** `-Part Encounter` passes with [24 checks](../SpacewarTest/Evidence/v0.5.1-b-encounter/20261224-070223/steps.log). Build `NoahCoop.dll` `7301E84FEFFB`, driver `152F7AA8F20B`. Original saves unchanged. Both were found by reading the code. A review had named two open step 11 issues without describing them here, so these need not be the same two.

| Weak spot | Correction | Check |
|---|---|---|
| After one report was taken up, even one the server's game then turned down, the idle server Noah could activate any switch in that room | Only the switch of an accepted report may be activated. A report that comes to nothing (turned down, or its element choice timed out) releases the switch again | The server's game turns P1's report down: the idle Noah is still blocked and the switch stays off |
| A game reported each switch once. A refused or lost report was never made again, so that room's fight never began on the server | The game repeats the report every 0.5 s until the server says that the switch is on (`N S 1 19`), or until it leaves the room. Protocol 9 | Turned down for 4 s: on after 10 reports. Link cut for 2 s: on after 5 reports |

**Control.** With the same driver the build before, `66CD25FC5F69`, [fails 6 checks](../SpacewarTest/Evidence/v0.5.1-b-encounter/20261224-070747/steps.log): the idle Noah turned the switch on, and neither the refused nor the lost report ever reached the server's world.

**Affected earlier tests, same build.** [Link](../SpacewarTest/Evidence/v0.5.1-b-link/20261224-071407/steps.log) 33, [Move](../SpacewarTest/Evidence/v0.5.1-b-move/20261224-072027/steps.log) 36, [Access](../SpacewarTest/Evidence/v0.5.1-b-access/20261224-072514/steps.log) 38, [Slots](../SpacewarTest/Evidence/v0.5.1-b-slots/20261224-073116/steps.log) 33, Units 30.

**Limits.** After 3 s without a link the player takes no part until it can come in safely (S51, S41), so a switch pressed during a longer loss does not count on the server. The timed-out element choice was not provoked in a test. Earlier runs of the new checks failed on the test's own faults: the server's Noah was placed past a real door, a 6 s cut was expected to count, and the driver did not pass packets under 20 bytes between two games on one Steam account.

**Not covered.**
- Enemy replication, combat damage, and wave-clear outcomes remain in v0.5.2-b.
- Two-PC testing over a real network remains in v0.5.6-b.

### v0.5.1-b step 12: detect gameplay link loss

**Result (2026-12-24, sandbox).** `Test-LauncherHosting.ps1 -Part Link` passed with [27 checks](../SpacewarTest/Evidence/v0.5.1-b-link/20261224-024737/steps.log). Build `NoahCoop.dll` `219CA93ACB4E`, driver `E1B37990951D`. Original saves unchanged; no Steam ID in any log.

**How it works.**

- **Pulses** ([LinkPulse.cs](../NoahCoop/LinkPulse.cs)). Each game and the server send each other a small unreliable packet four times a second from a thread of their own, because a game that loads a room draws no frame for seconds. A pulse says how long ago its sender last heard the other side, so a link that works in one direction only counts as lost on both sides. Join protocol 8.
- **Server** ([ServerLinks.cs](../NoahCoop/ServerLinks.cs)). After 3 s of silence, or 15 s without a frame in that game, the player takes no part: commands are refused, the character goes, and an active P2 leads when it was P1. The place is kept. Back within 10 s in town, the player comes in again. Back in a run, the player waits without control, leadership or credit (live entry is v0.5.5-b). After 10 s the link is closed once, and the place stays reserved during a run. Rewards do not exist on the server yet; later steps ask `TakesPart`.
- **Known ends skip the wait:** a game that says it leaves, P1's process ending on this PC, and Steam cancelling the ticket of a game that is silent as well.
- **The player's game** ([LinkHold.cs](../NoahCoop/LinkHold.cs)). Its copy of the run stands still behind the game's own system menu with a line saying why, until the player is in again. Give Up still leaves that copy.

| Check | Result |
|---|---|
| Lost link, P1 and P2 | Noticed 2.5 s after the cut; both players are told; P2 leads once and only while P1 is away |
| Back within 10 s | In town both came in again by themselves and moved in step. In a run P1 waited, paused; late movement, forged commands and a start command were refused |
| Not back within 10 s | Closed once after 10.0 s, place kept, nothing repeated in the next 14 s; P2 played on |
| Later reconnection | Waits over a new link; both came in when the world was back in town |
| One direction only | Lost on both sides |
| P1's game killed / P2's game closed | Known after 0.4 s / at once, without the 10 s |
| Loading a run | No link lost while both games drew no frame |

**Found and corrected on the way.**

- **The menu alone does not stop the game.** Opened with `MenuManager.Open`, the system menu stood on the screen while time ran on (`dt` 0.0167) and Noah could still walk. The game's own route, `MenuTarget` through its menu state, stops time (`dt` 0).
- **P2 was dropped along with P1.** P1's game takes the server's ID out of the lobby when its own link fails, and P2's game then let go of a link that worked. A working link is now kept whatever the lobby says.
- **A player who left and came straight back** could lose the link after 3 s: the first pulses counted as late. Pulses now carry the sender's clock.
- **A replaced connection** (the same account in a second game) could take its place back by connecting anew. It no longer tries.

**Affected earlier tests.** On the final build: [Slots](../SpacewarTest/Evidence/v0.5.1-b-slots/20261224-022752/steps.log) 33, [Access](../SpacewarTest/Evidence/v0.5.1-b-access/20261224-023450/steps.log) 38, [Hosting](../SpacewarTest/Evidence/v0.5.1-b-hosting/20261224-024044/steps.log) 17, [Lobby](../SpacewarTest/Evidence/v0.5.1-b-lobby/20261224-030026/steps.log) 22, [Reserve](../SpacewarTest/Evidence/v0.5.1-b-reserve/20261224-030428/steps.log) 26, [Move](../SpacewarTest/Evidence/v0.5.1-b-move/20261224-031450/steps.log) 36 and [Encounter](../SpacewarTest/Evidence/v0.5.1-b-encounter/20261224-032022/steps.log) 21 checks. On the build before the last two corrections: [Start](../SpacewarTest/Evidence/v0.5.1-b-start/20261224-014720/steps.log) 22, [Party](../SpacewarTest/Evidence/v0.5.1-b-party/20261224-020606/steps.log) 99, SteamDrop 16, Units 30.

Expectations changed with the rule: Slots no longer expects the same character object after a lost link (the character goes at once and is made anew), and Hosting starts its run before it closes P1's game, since a closed game now leaves at once. Encounter failed four times on random layouts that step 11 never met: with a Monster House room in the stage the game shows a first-time message on arrival, which only B closes (the test pressed A), and a later part expected to be in a room the test had already left. Both are corrected in the test; the mod was not at fault.

#### Correction after the review of step 12

**Result (2026-12-24, sandbox).** `-Part Link` passes with [33 checks](../SpacewarTest/Evidence/v0.5.1-b-link/20261224-051041/steps.log). Build `NoahCoop.dll` `66CD25FC5F69`, driver `B577418CAB6D`. Original saves unchanged.

| Gap | Correction | Check |
|---|---|---|
| A link that fails before its first pulse was not judged by the 3 s | The 3 s count from when a side begins to follow the link. A game sends pulses from the moment it asks to come in, so one that loads just then is heard | Pulses cut before P2 came in: lost 3.0 s later on the server, noticed in P2's game too |
| A link that came back after the 10 s could still be accepted, when a frame came late | Server and game look at the deadline before the recovery | Link back after 15 s while both stood still for 6 s: closed |
| In town an old request to come in brought a lost player back | While a link is lost, only its pulses bring it back. Requests over it get no answer; a game that connects anew has another attachment | The game's last request delivered during the cut: P2 stayed out until its pulses came |
| Found by Reserve: a pause released while its menu was still opening left the player in that menu | The release is kept until the menu stands open, then closes it | Paused and released in one frame: the menu opened, closed and play went on |

**Controls.** With the same driver the published build `219CA93ACB4E` [fails the checks for the first three](../SpacewarTest/Evidence/v0.5.1-b-link/20261224-035152/steps.log) (P2 was never lost; came back by the old request; came back after 14.7 s). The build before the menu correction, `2EF4A688FBD3`, [stays in the menu](../SpacewarTest/Evidence/v0.5.1-b-link/20261224-044534/steps.log).

**Affected earlier tests.** On the final build: [Slots](../SpacewarTest/Evidence/v0.5.1-b-slots/20261224-052358/steps.log) 33 and [Reserve](../SpacewarTest/Evidence/v0.5.1-b-reserve/20261224-050004/steps.log) 26. Before the menu correction only: [Access](../SpacewarTest/Evidence/v0.5.1-b-access/20261224-041115/steps.log) 38, [Lobby](../SpacewarTest/Evidence/v0.5.1-b-lobby/20261224-041713/steps.log) 22, [Move](../SpacewarTest/Evidence/v0.5.1-b-move/20261224-043242/steps.log) 36, SteamDrop 16, Units 30.

Slots now allows for Steam taking longer than 10 s to confirm a new ticket (12 s in one run): the place in town is free by then and the player comes in anew. A stand-in that sends no pulse is lost after 3 s and gives its place up 10 s later, where it used to be 15 s of silence.

**Not covered.**

- **The server's empty-session freeze (S11) does not stop time.** It opens the menu the direct way described above: with nobody connected the server reported `frozen=True` but `state=Main` and time running. Nobody can act meanwhile, but the simulation goes on. This was reported as working in v0.5.0-b; step 15, which owns empty sessions, [corrected it](#v051-b-step-15-distinguish-empty-and-inactive-sessions).
- The cuts are made inside the game by the test driver. Both games use one Steam account on one PC, so a real internet failure and Steam's cancelled ticket for a remote P2 remain for the two-PC tests (v0.5.6-b).
- A lost Steam login was left to [step 13](#v051-b-step-13-recover-from-steam-outages).
- Give Up, Return to Title and Save & Quit pressed by choice during a co-op run were not tested.

### v0.5.1-b step 13: recover from Steam outages

**Result (2026-12-24, sandbox).** `Test-LauncherHosting.ps1 -Part Steam` passed with [22 checks](../SpacewarTest/Evidence/v0.5.1-b-steam/20261224-103429/steps.log). Build `NoahCoop.dll` `AEA7D88B4F9A`, driver `1322FA755C34`. Original saves unchanged; no Steam ID in any log.

**What was wrong.** The links themselves survive the loss of the server's Steam login. The mod ended them: the server stopped reading packets and forgot every confirmed account, and P1's game let go as soon as the server's ID file was gone.

**How it works now.**

- **Whoever is in stays in** ([ServerSteam.cs](../NoahCoop/ServerSteam.cs), [ServerAccess.cs](../NoahCoop/ServerAccess.cs)). The server goes on reading packets. A connection that Steam had confirmed and that has a place keeps its confirmation, also when Steam says that this player's account is offline. Its pulses decide, as in step 12.
- **Nobody new comes in.** The server is not ready without Steam, so hellos, new requests for access and new connections get no answer. A run cannot be started either (S09).
- **A link that fails meanwhile follows step 12.** Back within 10 s, the player takes part again in town and waits in a run. After 10 s the link is closed, and the player can connect anew only once Steam can confirm the account.
- **Which server to reconnect to** ([ServerRoute.cs](../NoahCoop/ServerRoute.cs)). A working link is kept whatever the ID file or the lobby says. A failed one has its 10 s, unless another server ID is there by then: the old link cannot come back, so the game connects to the current ID at once.
- **The lobby.** It names no server during the outage and the current one afterwards. Steam can drop the lobby itself. P1's game then makes a new one and P2's game learns its ID over the working link and follows. Join protocol 10.
- **A Steam error while entering the lobby** no longer ends the join; the game asks again after 5 s.

| Check | Result |
|---|---|
| 45 s without Steam in town, 35 s in a run | Both took part all the time and moved in step in both games and on the server; P1 is told |
| A third player with a real ticket, friendship and an invitation | Not answered |
| P2's link cut for a while / for good, without Steam | In town back in after 4.4 s, in a run waiting; closed after 10 s and kept out until Steam was back |
| Steam back, same server ID | After 141 s P1 had never left, P2 came in by itself, the lobby named the server again |
| Lobby lost during the outage | Nobody lost the link; new lobby after Steam's return, P2 in it |
| Another server ID | A new server process: in town both came in again, in a run both were recognized and wait |

**Control.** With the same driver the build before this step, `CADE6DCE9834`, [fails at the first check](../SpacewarTest/Evidence/v0.5.1-b-steam/20261224-094116/steps.log): P1's game had left the world 5 s after the login was lost.

**Affected earlier tests.** On the final build: [Lobby](../SpacewarTest/Evidence/v0.5.1-b-lobby/20261224-103026/steps.log) 23, [Slots](../SpacewarTest/Evidence/v0.5.1-b-slots/20261224-104219/steps.log) 33 and [Link](../SpacewarTest/Evidence/v0.5.1-b-link/20261224-104847/steps.log) 33. On the build before the lobby request was repeated, `9E2624457E7E`: [Access](../SpacewarTest/Evidence/v0.5.1-b-access/20261224-095317/steps.log) 38, [Reserve](../SpacewarTest/Evidence/v0.5.1-b-reserve/20261224-095913/steps.log) 26, [Move](../SpacewarTest/Evidence/v0.5.1-b-move/20261224-100931/steps.log) 36, [Encounter](../SpacewarTest/Evidence/v0.5.1-b-encounter/20261224-101416/steps.log) 24, [Hosting](../SpacewarTest/Evidence/v0.5.1-b-hosting/20261224-101929/steps.log) 17, [SteamDrop](../SpacewarTest/Evidence/v0.5.0-b-failures/SteamDrop/20261224-102215/evidence.json) 16, Units 30. Slots now expects P1 to keep the same character through an outage. One Lobby run failed because Steam did not answer P2's request to enter the lobby, without any outage; that is the last correction above, and the test now forces that error.

**Not covered.**

- Only the server's own Steam login really went away. Steam's word that a player's account is offline and the loss of the lobby were made by the test driver. An outage of the players' own Steam clients, and real internet failures, remain for the two-PC tests (v0.5.6-b).
- Within one server process the ID never changed, also after 141 s. The changed ID was tested with a new process, not together with an outage.
- Combat during an outage: enemies are v0.5.2-b.

### v0.5.1-b step 14: continue when either game closes

**Result (2026-12-24, sandbox).** `Test-LauncherHosting.ps1 -Part Exit` passed with [31 checks](../SpacewarTest/Evidence/v0.5.1-b-exit/20261224-142423/steps.log). Build `NoahCoop.dll` `EE977ABD3D49`, driver `23C267B6C4D5`. Original saves unchanged; no Steam ID in any log.

**What was already there.** Slots, kept places, leadership and the start command (steps 06–12) carried the whole path without a change. This step proves it with games that really close, and tells the players what is going on.

**What is new.**

- P2 is told that the host is away, in its status line, in the panel (F6) and when it tries to leave town ([ServerRoute.cs](../NoahCoop/ServerRoute.cs), [RunStart.cs](../NoahCoop/RunStart.cs)). P1, coming back, is told that P2 is ready.
- With only P2 in the world, the launcher adds "You are away: open Little Noah from Steam to come back." ([HostUi.cs](../NoahCoopLauncher/HostUi.cs)).

| Check | Result |
|---|---|
| P1's window closed in a run | Known at once, without the 10 s of a lost link; same server; P2 leads and P1's place is kept |
| P2 alone | Moves, changes rooms with the world and sets off a Monster House once |
| The lobby P1 left | P2's game does not host and does not repair a damaged lobby; its link and the server are unaffected; an invited third player gets no place |
| The run ends natively (`Dead`) with P1 away | P2 is back in town as P2, moves, gets ready and waits. P2's command, P2's own departure and 40 s of waiting start nothing |
| P1's game opened again | In as P1 and leading, in a new lobby that P2's game follows to; P2 still ready; P1 starts the next run |
| P1 closes and returns during that run | P1 waits, P2 leads on; when the run ends (`Giveup`) P1 comes in and leads |
| P2's window closed in a run | P1 leads on, moves and changes rooms; after the run P2's place is free and P1 starts the next run alone |
| Empty session (S11) | Starts only when P1 closes too |

**Control.** With the same driver the Step 13 build, `AEA7D88B4F9A`, [fails at the first new text](../SpacewarTest/Evidence/v0.5.1-b-exit/20261224-132916/steps.log): its launcher does not say that P1 is away. The run stops there, so it says nothing about the later checks on that build. The two checks before it, about the server and the new leader, pass there too.

**Affected earlier tests.** On this build: [Encounter](../SpacewarTest/Evidence/v0.5.1-b-encounter/20261224-134359/steps.log) 24 (its functions moved to `EncounterTools.ps1`), [Start](../SpacewarTest/Evidence/v0.5.1-b-start/20261224-134923/steps.log) 22, [Reserve](../SpacewarTest/Evidence/v0.5.1-b-reserve/20261224-135810/steps.log) 26, [Lobby](../SpacewarTest/Evidence/v0.5.1-b-lobby/20261224-141036/steps.log) 23, [Link](../SpacewarTest/Evidence/v0.5.1-b-link/20261224-141445/steps.log) 33, [Hosting](../SpacewarTest/Evidence/v0.5.1-b-hosting/20261224-142108/steps.log) 17, [Slots](../SpacewarTest/Evidence/v0.5.1-b-slots/20261224-143242/steps.log) 33, [the launcher](../SpacewarTest/Evidence/v0.5.0-b-launcher/20261224-133107/steps.log) 59 and Units 30. The first Slots run [stopped](../SpacewarTest/Evidence/v0.5.1-b-slots/20261224-140830/steps.log) when P2's game froze 6 s after a graphics driver error; see [the freezes](#game-freezes-graphics-driver-errors).

**Correction after review (2026-12-24).** The launcher took "takes no part" for "the game is closed". It told a P1 who waits for town to open Little Noah, although it was running, and did so while the game was still opening. P2 had the same fault: waiting or cut off, it was shown as "not here".

The server's status now says for each player whether it is in, waiting, cut off or absent ([RunStart.cs](../NoahCoop/RunStart.cs)). The launcher shows each as such and tells P1 to open the game only while it is closed ([HostUi.cs](../NoahCoopLauncher/HostUi.cs)).

| P1 | The launcher says |
|---|---|
| Game closed | You are away: open Little Noah from Steam to come back. |
| Game open, not in the world | Your game is open but not in the co-op world yet. |
| Waiting for town | You are waiting: you come in when the world is back in town. |
| Link lost | Your game lost its connection and is reconnecting. |

Build `NoahCoop.dll` `2152F79ED99B`, driver `891E6ABD0ABD`. [Exit](../SpacewarTest/Evidence/v0.5.1-b-exit/20261224-160350/steps.log) passed with 35 checks and [Link](../SpacewarTest/Evidence/v0.5.1-b-link/20261224-161136/steps.log), with the lost and waiting players, with 37. The build before, `EE977ABD3D49`, [fails the three checks](../SpacewarTest/Evidence/v0.5.1-b-exit/20261224-155517/steps.log) of an opening and a waiting P1. Affected tests on the corrected build: [Start](../SpacewarTest/Evidence/v0.5.1-b-start/20261224-161757/steps.log) 22, [Hosting](../SpacewarTest/Evidence/v0.5.1-b-hosting/20261224-162643/steps.log) 17, [the launcher](../SpacewarTest/Evidence/v0.5.0-b-launcher/20261224-162920/steps.log) 59 and Units 30.

**One unexplained failure.** The first run of the corrected build [stopped](../SpacewarTest/Evidence/v0.5.1-b-exit/20261224-155256/steps.log) because P1's game never opened; the launcher showed a message box whose text the test did not record. No Windows error was logged. The check for a running game now also survives a process that has only just started, which is one possible cause but not a proven one: 250 starts of a small program did not reproduce it. The test now records the text of such a box.

**Not covered.**

- **A real change of lobby owner.** Both test games use one Steam account. That needs the second account of the two-PC tests (v0.5.6-b).
- **Victory.** The driver ended the runs, as nobody can fight in the shared world yet. Ended as `Clear`, the game went from the results to its title screen, and the server stayed at "Loading the server's world" ([log](../SpacewarTest/Evidence/v0.5.1-b-exit/20261224-130952/server-01-failure.log)). The real victory, story holds and credit are v0.5.3-b.
- **The server restarting while P1's game is closed.** P1's game writes the lobby, so until P1 is back a new server ID reaches nobody.
- Rooms were changed by the driver.

### v0.5.1-b step 15: distinguish empty and inactive sessions

**Result (2026-12-24, sandbox).** `Test-LauncherHosting.ps1 -Part Empty` passed with [24 checks](../SpacewarTest/Evidence/v0.5.1-b-empty/20261224-193826/steps.log). Build `NoahCoop.dll` `C5B99C3E1515`, driver `5B4A64674EC2`. Original saves unchanged; no Steam ID in any log.

**What was wrong.**

- **The freeze did not stop time.** The server opened the game's system menu without the game's menu state, so the world ran on behind it. It now asks for that menu as the game does for a player ([ServerEmpty.cs](../NoahCoop/ServerEmpty.cs)). Only the clocks of the screen (popups, windows) go on, as in a player's own pause.
- **The limit could be held up.** It counted only once play was frozen, so a menu the server does not know could keep an empty server running for ever. Such a server now stops at its last valid checkpoint when the time is over.

**Three counts.** The log names a session by who is there: `Session: inactive; connected 1 (P2), taking part 0, places reserved 2 (P1 P2)`.

| Session | Connected | Taking part | World | Time to the limit |
|---|---|---|---|---|
| Not begun | nobody yet | nobody | runs | none |
| Active | at least one | at least one | runs | none |
| Inactive | at least one, waiting | nobody | runs | none |
| Empty | nobody | nobody | stands still | runs |

| Check | Result |
|---|---|
| Both links lost at once in town | The time begins with the loss of the second link, while the links are still being tried; the world stood still 0.8 s later and the server stayed ready |
| Both back after 7 s | Time stopped, play goes on, both move |
| One link after the other | The first loss starts nothing, the second does at once; one player back is enough |
| In a run, P2 waits and P1's link is lost | Inactive for 20 s: no time, the world runs |
| P2's link lost too | Empty at once; giving the links up after 10 s changes nothing |
| P1 back with 49 s left, only waiting | The time stops |
| The 15-minute limit | Save & Quit, verified; the launcher says why; nothing restarts; the session can be resumed |
| Unlimited | No stop after 100 hours |
| An unknown menu is open | Left alone until the limit, then the stop at the last checkpoint |

**Control.** With the same driver the build before, `2152F79ED99B`, [fails at the first freeze](../SpacewarTest/Evidence/v0.5.1-b-empty/20261224-170702/steps.log): it reports `frozen=True` with `state=Main` and every clock running. The run stops there.

**Affected earlier tests.** On this build: [Exit](../SpacewarTest/Evidence/v0.5.1-b-exit/20261224-200505/steps.log) 35, [Link](../SpacewarTest/Evidence/v0.5.1-b-link/20261224-194321/steps.log) 37, [Start](../SpacewarTest/Evidence/v0.5.1-b-start/20261224-194941/steps.log) 22, [Slots](../SpacewarTest/Evidence/v0.5.1-b-slots/20261224-195825/steps.log) 33, [Reserve](../SpacewarTest/Evidence/v0.5.1-b-reserve/20261224-180017/steps.log) 26, [Encounter](../SpacewarTest/Evidence/v0.5.1-b-encounter/20261224-181153/steps.log) 24, [Hosting](../SpacewarTest/Evidence/v0.5.1-b-hosting/20261224-175743/steps.log) 17, [the launcher](../SpacewarTest/Evidence/v0.5.0-b-launcher/20261224-173105/steps.log) 59, [the empty session's edges](../SpacewarTest/Evidence/v0.5.0-b-empty-edges/20261224-190116/steps.log) 32, [stop and recovery](../SpacewarTest/Evidence/v0.5.0-b-stop-recovery/20261224-185043/steps.log) 26, [Stop Hosting](../SpacewarTest/Evidence/v0.5.0-b-stop/20261224-172716/steps.log) 14 and the launcher's units 30.

**Failed runs before these passes.**

- **One is unexplained.** The first runs of [the edges](../SpacewarTest/Evidence/v0.5.0-b-empty-edges/20261224-170845/steps.log) and [stop and recovery](../SpacewarTest/Evidence/v0.5.0-b-stop-recovery/20261224-172146/steps.log), a few minutes apart, failed because a save the game had asked for reached the slot seconds late or not at all. The server noticed, kept the last valid checkpoint and retried or held, as it should. No new pause stood at that moment. Both tests passed on the build before ([edges](../SpacewarTest/Evidence/v0.5.0-b-empty-edges/20261224-183050/steps.log), [stop](../SpacewarTest/Evidence/v0.5.0-b-stop-recovery/20261224-182009/steps.log)) and, repeated, on this one.
- **The test PC's graphics driver** (nvlddmkm 153) stopped a test game in two runs of Slots, two of Exit and one of Empty. Each was repeated.
- **The test setup.** With the test windows kept in the background, the game's log window could lie above the game, and the test closed or clicked that instead. This spoiled runs of Exit, Link and Start, [on the build before](../SpacewarTest/Evidence/v0.5.1-b-exit/20261224-181830/steps.log) as well. The test copies no longer open log windows.

**Correction after review (2026-12-24).** The status, which the launcher shows, said "play frozen" as soon as the session was empty, about half a second before the pause was confirmed. It now says "freezing play" until the pause stands ([ServerEmpty.cs](../NoahCoop/ServerEmpty.cs)). While the pause is being lifted, at the limit or for P1's Stop Hosting, it says that instead.

Build `NoahCoop.dll` `F73D4B312D5C`, driver `5B4A64674EC2`. [Empty](../SpacewarTest/Evidence/v0.5.1-b-empty/20261224-201643/steps.log) passed with 25 checks. The new one reads the whole server log and fails on any "play frozen" outside a confirmed pause; applied to the recording of the build before, `C5B99C3E1515`, it finds five. Affected tests: [Exit](../SpacewarTest/Evidence/v0.5.1-b-exit/20261224-202153/steps.log) 35 and [the launcher](../SpacewarTest/Evidence/v0.5.0-b-launcher/20261224-202933/steps.log) 59.

**Not covered.**

- **Waiting out the time.** The driver made the empty session older; the limit itself is the server's own.
- **Fights.** Resetting an encounter when nobody takes part is v0.5.5-b.
- **A server process that restarts** counts as not begun until somebody connects, so it has no limit until then.
- The links were cut inside the games on one PC.

### v0.5.1-b step 16: vote to pause and resume

**Result (2026-12-24, sandbox).** `Test-LauncherHosting.ps1 -Part Pause` passed with [32 checks](../SpacewarTest/Evidence/v0.5.1-b-pause/20261224-220606/steps.log). Build `NoahCoop.dll` `FEB5059FC030`, driver `FE22FAE3DA0B`. Original saves unchanged; no Steam ID in any log.

**The button.** F2, L1 + R1 + D-pad Right, or Pause in the co-op panel ([PauseVote.cs](../NoahCoop/PauseVote.cs)). It asks, agrees, says "ready to go on", takes any of these back and stops the countdown. The game's normal menu is untouched. [ServerPause.cs](../NoahCoop/ServerPause.cs) decides.

| Step | World | What leads on |
|---|---|---|
| Asked | runs | everyone who takes part says yes |
| Agreed | runs until play is free | no scene, load, room save or safety pause |
| Paused | stands still, as do both games | everyone who takes part is ready |
| Going | stands still for 3 s | nobody takes it back, no safety pause begins |

| Check | Result |
|---|---|
| Own menu: status and equipment, settings, the map in a run | Only that player stands still; the other walks on and sees them standing; the server's world runs |
| One player asks | Play goes on; the request can be taken back |
| Both ask | World and both games stand still 0.4 s later; the launcher shows it; closing the menu does not end it |
| One player is ready | Still paused |
| Both are ready | 3.0 s, then play goes on. Either player can stop the countdown |
| Late, repeated or older votes | Refused |
| The missing voter leaves, or its link is lost | The other's word is enough, also during the countdown |
| A player comes in during the pause | Has a say in ending it |
| A player who waits | Has no vote and holds nothing up. The other pauses and goes on alone |
| Both links fail during the pause and return | Still paused; both have to say ready again |
| A failed save, or a menu the server does not know | Comes first: no pause begins, a countdown stops, nothing is pressed |
| Stop Hosting during the pause | Save & Quit verified |

**Control.** With the same driver the build before, `F73D4B312D5C`, passes the four checks of the players' own menus in town and [stops where P1 asks](../SpacewarTest/Evidence/v0.5.1-b-pause/20261224-221216/steps.log).

**Affected earlier tests.** On this build: [Link](../SpacewarTest/Evidence/v0.5.1-b-link/20261224-221415/steps.log) 37, [Empty](../SpacewarTest/Evidence/v0.5.1-b-empty/20261224-222559/steps.log) 25, [Start](../SpacewarTest/Evidence/v0.5.1-b-start/20261224-223051/steps.log) 22, [Slots](../SpacewarTest/Evidence/v0.5.1-b-slots/20261224-223933/steps.log) 33, [Access](../SpacewarTest/Evidence/v0.5.1-b-access/20261224-224556/steps.log) 38, [Steam](../SpacewarTest/Evidence/v0.5.1-b-steam/20261224-225153/steps.log) 22, [Exit](../SpacewarTest/Evidence/v0.5.1-b-exit/20261224-234024/steps.log) 35, [Encounter](../SpacewarTest/Evidence/v0.5.1-b-encounter/20261224-230525/steps.log) 24, [Hosting](../SpacewarTest/Evidence/v0.5.1-b-hosting/20261224-232446/steps.log) 17, [Stop Hosting](../SpacewarTest/Evidence/v0.5.0-b-stop/20261224-231048/steps.log) 14, [stop and recovery](../SpacewarTest/Evidence/v0.5.0-b-stop-recovery/20261224-231429/steps.log) 26, [the launcher](../SpacewarTest/Evidence/v0.5.0-b-launcher/20261224-232721/steps.log) 59 and its units 30.

**Failed runs.** The test PC's graphics driver (nvlddmkm) stopped a test game once each in Pause, Empty and Exit; the repeats passed. Earlier runs of Pause stopped or failed on mistakes in the test itself, not in the mod.

**Not covered.** The failed save was stood in for by its flag on the server, and the F2 key by the mod's reading of it. The controller combination was not pressed. P1 leaving while a request is open follows the general rule here (the remaining player's yes is enough); S43 changes that in step 17. A server that restarts during the pause comes back running.

**Correction (2026-12-25): Steam outages (S32).** The review of `db8faf4e` found that the pause treated a server that only lost its Steam login as not ready, although its links still work. Confirmed on that build: [the players stayed paused](../SpacewarTest/Evidence/v0.5.1-b-pause/20261225-053254/steps.log) until Steam was back. The pause now ignores such an outage, as the links do. A server that cannot hear its players at all still holds it.

Build `C4BFE5B2E90A` passes [all 38 checks](../SpacewarTest/Evidence/v0.5.1-b-pause/20261225-053627/steps.log), six of them new: losing Steam changes neither the pause nor who is ready; both go on, pause again and stop the countdown without Steam; Steam's return changes nothing either; a login lost within the countdown does not stop it; nobody lost a place. [Steam](../SpacewarTest/Evidence/v0.5.1-b-steam/20261225-054321/steps.log) passes with 22. The other tests above ran on the build before; this change only matters while Steam is away. The outage is the server's own logoff in town, as in step 13. Meanwhile the launcher shows the lost Steam login instead of the pause. One run ended before its first check because the test PC's graphics driver failed.

### v0.5.1-b step 17: cancel pending requests on departure

**Result (2026-12-25, sandbox).** `Test-LauncherHosting.ps1 -Part Cancel` passed with [19 checks](../SpacewarTest/Evidence/v0.5.1-b-cancel/20261225-064937/steps.log). Build `NoahCoop.dll` `F6832FBB32E0`. Original saves unchanged; no Steam ID in any log.

**The rule (S43).** When P1 leaves or its link is lost before play has paused, the request ends, whoever asked and also when both had agreed ([ServerPause.cs](../NoahCoop/ServerPause.cs)). P2 leads at once. The request's number changes, so votes still under way for it are late. A pause that stands stays.

| P1 goes away while | Result |
|---|---|
| P2 has asked; P1's yes is still under way (link lost) | Request ends, P2 leads and is told. Neither player's late yes brings it back, also after P1's return. A new request needs both again |
| P1 has asked itself (leaves) | Request ends. P2 can ask anew and pauses alone |
| the pause stands | It stays. P2 goes on alone, 3.0 s after it is ready |
| both agreed and a failed save comes first | Request ends; the save still waits for the host. Once resolved, play goes on without a pause |
| both agreed and an unknown menu comes first | Request ends; the menu is left to the host. No pause begins after it |
| P2 has asked in a run (P1's game closes) | Request ends, P2 plays on, may pause alone and may not start a run |

**On screen.** The first run passed, but its picture showed that the co-op world's general line replaced the message at once in town, as it had for the shared pause since step 16. That line now waits while the pause has something to say.

**Control.** On the build before, `C4BFE5B2E90A`, [P2's request becomes a pause](../SpacewarTest/Evidence/v0.5.1-b-cancel/20261225-062350/steps.log) once P1's link is lost.

**Affected earlier tests.** On this build: [Pause](../SpacewarTest/Evidence/v0.5.1-b-pause/20261225-062837/steps.log) 38, [Link](../SpacewarTest/Evidence/v0.5.1-b-link/20261225-063528/steps.log) 37 and [Exit](../SpacewarTest/Evidence/v0.5.1-b-exit/20261225-064153/steps.log) 35. They cover the shared pause, a lost link and a closed game, which this step changes.

**Not covered.** Queued Save & Quit and committed room transitions are v0.5.3-b. A start command the server has already accepted is not cancelled.

**Correction (2026-12-25): the moment in which the pause opens.** The review of `a176d374` found that a request was no longer cancelled once the server had asked the game for its menu, about a quarter of a second before play stands still. Confirmed on that build: P1 left 0.16 s before, and [P2 was paused all the same](../SpacewarTest/Evidence/v0.5.1-b-cancel/20261225-065833/steps.log). The request now ends there too: the server closes the menu as soon as it is open.

Build `AF64AC1A448A` passes [all 24 checks](../SpacewarTest/Evidence/v0.5.1-b-cancel/20261225-070049/steps.log), five of them new. P1's game really leaves within that moment, and the log's times prove it. Play is free 0.29 s later; P2 is told, plays on and can pause again at once. If P1 was alone, the world freezes as an empty session and runs again when P1 is back. [Pause](../SpacewarTest/Evidence/v0.5.1-b-pause/20261225-070459/steps.log) 38 and [Empty](../SpacewarTest/Evidence/v0.5.1-b-empty/20261225-072020/steps.log) 25 pass on this build. Link and Exit above ran on the build before.

One run of Empty stopped because a real controller, in use on the test PC, reached the test games and opened the settings above the menu that holds a game still. They stay open until the player closes them, like any menu of their own; a probe with sent buttons showed the same. The test games now ignore real controllers.

### v0.5.1-b step 18: protect host recovery controls

**Result (2026-12-25, sandbox).** `Test-LauncherHosting.ps1 -Part Controls` passed with [22 checks](../SpacewarTest/Evidence/v0.5.1-b-controls/20261225-081404/steps.log). Build `NoahCoop.dll` `E09DF0FBF442`. Original saves unchanged; no Steam ID in any log.

**The rule (S15, S24, S44).** The server tells both games what waits for a decision ([HostDecision.cs](../NoahCoop/HostDecision.cs)). P2's game can send one thing only: try the failed save again, and only while P1 is not taking part. It names the failure it answers, so a late request does nothing. Everything else is decided in the launcher on P1's PC.

| What waits | P2 | P1, in the launcher |
|---|---|---|
| A save failed four times, P1 taking part | Is told that the host decides; its request is refused | Retry, or End at checkpoint |
| The same, P1 away | May try again or leave | The same |
| Both room checkpoints damaged after a restart | Is told; may wait or leave. Nothing it sends decides | Go back to the stage backup, look again, or stop. No waits on, and another restart asks anew |

The damaged files are kept in every case, also after P1's Yes. Save & Quit, Give Up and End at checkpoint name the connected friend and ask first; No changes nothing.

**Found and fixed.** With both players gone while a failed save waited, the empty world was not frozen (S11). Once it was, P1's Retry could not save, because a save needs play to be free. The freeze is now lifted for the retry and comes back. An empty session does not time out while a failed save waits: that is P1's decision. P2's rollback message ran into the area's name on screen and was shortened.

**Control.** On the build before, `AF64AC1A448A`, [hosting stopped without a question](../SpacewarTest/Evidence/v0.5.1-b-controls/20261225-074226/steps.log) while the friend was connected.

**Affected earlier tests.** On this build: [Empty](../SpacewarTest/Evidence/v0.5.1-b-empty/20261225-082134/steps.log) 25, [Pause](../SpacewarTest/Evidence/v0.5.1-b-pause/20261225-083943/steps.log) 38, [Cancel](../SpacewarTest/Evidence/v0.5.1-b-cancel/20261225-084647/steps.log) 24, [Exit](../SpacewarTest/Evidence/v0.5.1-b-exit/20261225-085828/steps.log) 35, [Link](../SpacewarTest/Evidence/v0.5.1-b-link/20261225-090607/steps.log) 37, [Steam](../SpacewarTest/Evidence/v0.5.1-b-steam/20261225-091224/steps.log) 22, [Lobby](../SpacewarTest/Evidence/v0.5.1-b-lobby/20261225-092014/steps.log) 23, [Stop Hosting](../SpacewarTest/Evidence/v0.5.0-b-stop/20261225-092418/steps.log) 14, [stop and recovery](../SpacewarTest/Evidence/v0.5.0-b-stop-recovery/20261225-092811/steps.log) 26, [empty edges](../SpacewarTest/Evidence/v0.5.0-b-empty-edges/20261225-095149/steps.log) 32 and [the launcher](../SpacewarTest/Evidence/v0.5.0-b-launcher/20261225-093839/steps.log) 59, and the launcher's 30 unit checks. They cover saving, freezing, stopping and what the players are told, which this step changes. Two needed a repeat. A first run of Exit lost its Steam connection. A first run of [empty edges](../SpacewarTest/Evidence/v0.5.0-b-empty-edges/20261225-082631/steps.log) failed as it had once in step 15: a save the game asks for on arriving in town reached the slot 4.9 s late, only with the server's next request. The server noticed, retried and saved correctly. The cause of such a late save is still unknown.

**Not covered, and open.**

- Play was not held while a failed save waited, although S07 says "pause". Corrected below.
- P1 was away with its game open. If P1's game is closed while the server restarts, P2 cannot find the new server until P1's game is open again (step 14), so P2 is not told about a rollback until then.
- While the server waits for the rollback it does not know who is connected, so Stop Hosting asks there without naming the friend.
- The button combination was sent as key readings, not pressed on a controller.

**Correction (2026-12-25): a failed save now pauses play (S07).** With players present the world went on while the server said "paused", so what they did was not covered by any save. Now the server's world and the games of those who take part stand still from the failure until the save is there ([ServerEmpty.cs](../NoahCoop/ServerEmpty.cs), [LinkHold.cs](../NoahCoop/LinkHold.cs)), through the game's own system menu as for the shared pause. The server lifts it for each new try, because a save needs play to be free; the players' games stay paused meanwhile. A player still on the way into the room arrives there first.

Build `C50E7CCADF1A` passes [27 checks](../SpacewarTest/Evidence/v0.5.1-b-controls/20261225-103439/steps.log), five of them new. The game's clocks stand on the server and in both games, and pushing the stick moves nobody. P2's game stays paused while its retry fails, and goes on once the save is there. A link that is lost and comes back finds play still paused, and P2 can still ask for another try. On the build before, [the world does not stop](../SpacewarTest/Evidence/v0.5.1-b-controls/20261225-101458/steps.log).

The first build of this correction let go of the pause every few seconds, because the server's answer to a waiting game was taken for the end of it. [The test found it](../SpacewarTest/Evidence/v0.5.1-b-controls/20261225-101106/steps.log): P1 could walk 1.2 units.

Affected earlier tests on this build: [Pause](../SpacewarTest/Evidence/v0.5.1-b-pause/20261225-113136/steps.log) 38, [Cancel](../SpacewarTest/Evidence/v0.5.1-b-cancel/20261225-104246/steps.log) 24, [Empty](../SpacewarTest/Evidence/v0.5.1-b-empty/20261225-110933/steps.log) 25, [Link](../SpacewarTest/Evidence/v0.5.1-b-link/20261225-111434/steps.log) 37, [checkpoints](../SpacewarTest/Evidence/v0.5.0-b-checkpoints/20261225-104638/steps.log) 27, [watchdog](../SpacewarTest/Evidence/v0.5.0-b-watchdog/20261225-105635/steps.log) 25 and [stop and recovery](../SpacewarTest/Evidence/v0.5.0-b-stop-recovery/20261225-112059/steps.log) 26. Pause and Cancel now expect the world to stand still while a failed save comes first. One run each of Controls and Pause was stopped by the test PC's graphics driver and repeated.

As before this step, nobody who has left can come in while a failed save waits.

### v0.5.1-b step 19: the full regression suite

**Result (2026-12-25, sandbox).** All tests listed here passed on one build: `NoahCoop.dll` `1B56FC20C0CA`, `NoahTestDriver.dll` `7820EF3D3C1B`, `NoahCoopLauncher.exe` `EC87B46FF0E4`, from commit `7310c012`. Exit needed three runs (below). The original saves are unchanged after every run, the mod logged no error and no log holds a Steam ID.

**Setup.** One PC, one test at a time. The launcher starts the server, then P1's and P2's games open. Both games share one Steam account, with stand-in accounts for the lobby. Each game has its own copy and profile.

**P1, P2 and the server together.** The pictures of both windows and the logs of all three were checked for each.

| Test | Checks |
|---|---|
| [Three separate games](../SpacewarTest/Evidence/v0.5.1-b-setup/20261225-131446/steps.log) | 63 |
| [Tutorial](../SpacewarTest/Evidence/v0.5.1-b-tutorial/20261225-131938/steps.log) | 12 |
| [Hosting from the launcher](../SpacewarTest/Evidence/v0.5.1-b-hosting/20261225-132144/steps.log) | 17 |
| [Lobby](../SpacewarTest/Evidence/v0.5.1-b-lobby/20261225-132424/steps.log) | 23 |
| [Who can join](../SpacewarTest/Evidence/v0.5.1-b-access/20261225-132832/steps.log) | 38 |
| [Admission in town](../SpacewarTest/Evidence/v0.5.1-b-slots/20261225-133437/steps.log) | 33 |
| [Starting a run](../SpacewarTest/Evidence/v0.5.1-b-start/20261225-134120/steps.log) | 22 |
| [Reserved places](../SpacewarTest/Evidence/v0.5.1-b-reserve/20261225-135007/steps.log) | 26 |
| [Movement, also over a slow link](../SpacewarTest/Evidence/v0.5.1-b-move/20261225-140030/steps.log) | 36 |
| [Encounters off camera](../SpacewarTest/Evidence/v0.5.1-b-encounter/20261225-140516/steps.log) | 24 |
| [Lost link](../SpacewarTest/Evidence/v0.5.1-b-link/20261225-141041/steps.log) | 37 |
| [Both views of the party](../SpacewarTest/Evidence/v0.5.1-b-party/20261225-141707/steps.log) | 100 |
| [Steam outage](../SpacewarTest/Evidence/v0.5.1-b-steam/20261225-142433/steps.log) | 22 |
| [P1 leaves and returns, then P2 leaves](../SpacewarTest/Evidence/v0.5.1-b-exit/20261225-171131/steps.log) | 35 |
| [Empty and inactive](../SpacewarTest/Evidence/v0.5.1-b-empty/20261225-144013/steps.log) | 25 |
| [Shared pause](../SpacewarTest/Evidence/v0.5.1-b-pause/20261225-144509/steps.log) | 38 |
| [Requests end when a player leaves](../SpacewarTest/Evidence/v0.5.1-b-cancel/20261225-145208/steps.log) | 24 |
| [Host recovery controls](../SpacewarTest/Evidence/v0.5.1-b-controls/20261225-145556/steps.log) | 27 |

**Server baseline.** A dash means that the test records one result, not a count.

| Test | Checks |
|---|---|
| [Headless server](../SpacewarTest/Evidence/v0.5.0-b-server/20261225-124655/steps.log) | - |
| [Startup](../SpacewarTest/Evidence/v0.5.0-b-startup/20261225-124828/steps.log) | 54 |
| [Startup guards](../SpacewarTest/Evidence/v0.5.0-b-startup-guards/20261225-125146/steps.log) | 12 |
| [Introduction](../SpacewarTest/Evidence/v0.5.0-b-introduction/20261225-125332/steps.log) | 44 |
| [Slot sessions](../SpacewarTest/Evidence/v0.5.0-b-slots/20261225-125813/steps.log) | 68 |
| [Start command](../SpacewarTest/Evidence/v0.5.0-b-start/20261225-130552/steps.log) | 31 |
| [Readiness](../SpacewarTest/Evidence/v0.5.1-b-readiness/20261225-131136/steps.log) | 18 |
| [Lobby service](../SpacewarTest/Evidence/v0.5.0-b-lobby/20261225-131306/steps.log) | - |
| [Steam service](../SpacewarTest/Evidence/v0.5.0-b-steam/20261225-131357/steps.log) | - |
| [Checkpoints](../SpacewarTest/Evidence/v0.5.0-b-checkpoints/20261225-150237/steps.log) | 27 |
| [Watchdog](../SpacewarTest/Evidence/v0.5.0-b-watchdog/20261225-151215/steps.log) | 25 |
| [Stop and recovery](../SpacewarTest/Evidence/v0.5.0-b-stop-recovery/20261225-152501/steps.log) | 26 |
| [Stop Hosting](../SpacewarTest/Evidence/v0.5.0-b-stop/20261225-153528/steps.log) | 14 |
| [Empty edges](../SpacewarTest/Evidence/v0.5.0-b-empty-edges/20261225-153903/steps.log) | 32 |
| [Launcher](../SpacewarTest/Evidence/v0.5.0-b-launcher/20261225-155300/steps.log) | 59 |
| [Second-stage restart](../SpacewarTest/Evidence/v0.5.0-b-stage2-restart/20261225-160557/steps.log) | 4 |
| [Saves](../SpacewarTest/Evidence/v0.5.0-b-saves/20261225-160730/steps.log) | - |
| [Story scenes](../SpacewarTest/Evidence/v0.5.0-b-story/20261225-163602/steps.log) | - |
| [Boss defeat](../SpacewarTest/Evidence/v0.5.0-b-boss/20261225-164347/steps.log) | - |
| [Three stages and the first boss](../SpacewarTest/Evidence/v0.5.0-b-stage/20261225-164713/steps.log) | - |
| [Resource use](../SpacewarTest/Evidence/v0.5.0-b-resources/20261225-170915/steps.log) | - |

The eight failure cases passed again: [SeedFailure](../SpacewarTest/Evidence/v0.5.0-b-failures/SeedFailure/20261225-161749/evidence.json), [RefusedSave](../SpacewarTest/Evidence/v0.5.0-b-failures/RefusedSave/20261225-162347/evidence.json), [InterruptedWrite](../SpacewarTest/Evidence/v0.5.0-b-failures/InterruptedWrite/20261225-162506/evidence.json), [UnreadyProbe](../SpacewarTest/Evidence/v0.5.0-b-failures/UnreadyProbe/20261225-162557/evidence.json), [UnknownPrompt](../SpacewarTest/Evidence/v0.5.0-b-failures/UnknownPrompt/20261225-162621/evidence.json), [StallWatchdog](../SpacewarTest/Evidence/v0.5.0-b-failures/StallWatchdog/20261225-162715/evidence.json), [DriverDisabled](../SpacewarTest/Evidence/v0.5.0-b-failures/DriverDisabled/20261225-162748/evidence.json), [SteamDrop](../SpacewarTest/Evidence/v0.5.0-b-failures/SteamDrop/20261225-162831/evidence.json).

Without a live game: the launcher's [30 unit checks](../SpacewarTest/Evidence/v0.5.0-b-launcher-units/20261225-154648/steps.log), the package, the boss and Save & Quit recordings, the resource checker's self-test, the launcher's look and the replay of all recorded failures.

**Latency.** Both players walk at once. The figures are how far the picture of the other player is behind, and how far the server is behind.

| Link, each way | Other player's game | Server |
|---|---|---|
| Same PC | 70-90 ms | 30 ms |
| 100 ms, up to 40 ms uneven, 2% lost | 360 ms | 150-160 ms |
| 250 ms, up to 150 ms uneven, 10% lost | 670-680 ms | 350 ms |

Nobody left the walked path by more than 0.05 units, and the delay went back to normal afterwards.

**Resource use at native timing.** Measured on an i9-14900KF with 31.8 GB RAM. One sample of each running copy every 5 s ([samples](../SpacewarTest/Evidence/v0.5.1-b-resources/20261225-124655/samples.txt), [summary and method](../SpacewarTest/Evidence/v0.5.1-b-resources/20261225-124655/summary.txt)). In 14 two-player tests and the third run of Exit:

| Copy | Processor cores, average | Peak working set |
|---|---|---|
| Server, no graphics | 1.38 | 822 MB |
| P1's game | 0.52 | 1,642 MB |
| P2's game | 0.54 | 1,414 MB |

Alone, the server used 1.59 cores in town, 1.55 in a run and 1.45 with an empty session, with at most 1.1 s between heartbeats. That is close to v0.5.0-b (1.64, 1.57 and 1.55). Over all tests the peaks were 846 MB for the server (full stage), 1,663 MB for P1 (the Exit run whose graphics driver failed) and 1,414 MB for P2. Of the 5,315 samples, the only ones that found a game not responding are 11 from the graphics driver failure below. Another game was open on the PC throughout. Frame times were not measured.

**Failures and repeats.**

- Exit, [first run](../SpacewarTest/Evidence/v0.5.1-b-exit/20261225-143229/steps.log): 34 of 35 checks. The server's own Steam connection broke for 8 s just as a stranger asked for P1's place, so the stranger was told "Checking" and not "Full". The server let nobody in, kept its Steam ID and was not restarted.
- Exit, [second run](../SpacewarTest/Evidence/v0.5.1-b-exit/20261225-161155/steps.log): P1's game froze after 21 passed checks, together with three errors of the test PC's graphics driver.
- Exit, [third run](../SpacewarTest/Evidence/v0.5.1-b-exit/20261225-171131/steps.log): all 35 checks.
- `Test-ServerInfrastructure.ps1` stopped at recorded runs that had failed in v0.5.0-b. It now checks them, counts them as failed attempts and never uses them as a baseline. The newest run of each case must still have passed. Apart from the two test fixes below nothing else changed in this step. The mod and the launcher are unchanged.
- The full stage took 22 minutes, not 10. The test's bot looked for the last enemies of one room for 12 minutes; the server kept running normally.

**Added after review (same day, same build).** Three older scripts had not been run and the record did not say so.

- [`Test-ServerSave.ps1`](../SpacewarTest/Evidence/v0.5.0-b-save/20261225-180303/steps.log) passes. It can now be pointed at a build; before, it took the installed mod.
- `Test-LobbyPanel.ps1` passes: a click on Join answers and all eight pictures are right. Its first run failed. The script ignored Windows display scaling, so its clicks missed, and a real controller in use on the PC reached the test game. Both are fixed in the script. The two-player tests already leave real controllers out; the older tests that start one copy directly do not.
- `Test-SaveQuit.ps1` no longer fits the server. It is the step 02 investigation of 16 December and starts the server on an exchanged save after deleting `NoahServer-room.txt`. Since step 09 the server keeps its own checkpoints and goes back to those. Only [Combat](../SpacewarTest/Evidence/v0.5.0-b-savequit/20261225-180912/steps.log) still passes. The others fail:

| Case | Why it fails now |
|---|---|
| Room, [P1](../SpacewarTest/Evidence/v0.5.0-b-savequit/20261225-180500/steps.log) and [early](../SpacewarTest/Evidence/v0.5.0-b-savequit/20261225-180712/steps.log) save | The server's Noah is held in the middle of the room, so the test cannot move it |
| [Hurt](../SpacewarTest/Evidence/v0.5.0-b-savequit/20261225-181014/steps.log) | The server restores its own checkpoint, with full HP |
| [Chest](../SpacewarTest/Evidence/v0.5.0-b-savequit/20261225-181210/steps.log), [Enemies](../SpacewarTest/Evidence/v0.5.0-b-savequit/20261225-181628/steps.log) | The server comes back in the right room from its own checkpoint; the test waits for a new one |
| [Boss](../SpacewarTest/Evidence/v0.5.0-b-savequit/20261225-182020/steps.log) | The server writes no checkpoint in an uncleared boss room; the test waits for one |
| [Give Up](../SpacewarTest/Evidence/v0.5.0-b-savequit/20261225-182318/steps.log) | The test looks for an older form of a log line. The reload then went back to the server's own checkpoint, not to the results the test expects |

The server's own Save & Quit and Give Up, with restarts, are covered by Stop and recovery, Stop Hosting and the launcher above. Whether a changed HP, a used potion or an opened chest survives the server's Save & Quit is not tested on this build. That belongs to restoring a stopped session in v0.5.3-b.

**Not covered.**

- Two PCs. Both players' games, a real network and two Steam accounts are release checks for v0.5.6-b. Latency here is simulated.
- Combat and loot between two players. The older two-game scripts (Spawns, RoomClear, Leave, Events, Effects, Pose, Fliers, Stages) test them without the server and belong to v0.5.2-b and later. They were not run.
- The pause buttons were sent as key readings, not pressed on a controller.
- The open points of steps 14 to 18 stand.

### v0.5.1-b step 20: can combat begin?

**Result (2026-12-25, sandbox): yes, combat work may begin.** All six conditions of the [go/no-go rule](PERSISTENT-SESSION.md) for v0.5.2-b passed with evidence. One defect was found, corrected and retested first. **v0.5.1-b is Sandbox Verified and closed.** Nothing was tried on two PCs.

**Builds.** The full suite of step 19 ran on `NoahCoop.dll` `1B56FC20C0CA`. The correction gives `NoahCoop.dll` `82B073115A06` and `NoahTestDriver.dll` `82CAE9395F47`. The launcher's source is unchanged. The new check and the eleven tests that the correction can affect ran again on this build. The other step 19 results stand: the correction does nothing unless a menu the server does not know is open.

| Condition | Evidence |
|---|---|
| The server runs with nobody at the controls | [Headless server](../SpacewarTest/Evidence/v0.5.0-b-server/20261225-124655/steps.log), [Three stages and the first boss](../SpacewarTest/Evidence/v0.5.0-b-stage/20261225-164713/steps.log), [Watchdog](../SpacewarTest/Evidence/v0.5.0-b-watchdog/20261225-202322/steps.log) |
| It waits by itself while P1 plays the tutorial | [Tutorial](../SpacewarTest/Evidence/v0.5.1-b-tutorial/20261225-131938/steps.log), [Introduction](../SpacewarTest/Evidence/v0.5.0-b-introduction/20261225-125332/steps.log) |
| Known prompts are closed; unknown ones pause everyone | [Decide](../SpacewarTest/Evidence/v0.5.1-b-decide/20261225-193411/steps.log), [Startup](../SpacewarTest/Evidence/v0.5.0-b-startup/20261225-194206/steps.log), [UnknownPrompt](../SpacewarTest/Evidence/v0.5.0-b-failures/UnknownPrompt/20261225-193919/evidence.json) |
| Its own Noah takes no part, also with two players there | [Decide](../SpacewarTest/Evidence/v0.5.1-b-decide/20261225-193411/steps.log), [Startup](../SpacewarTest/Evidence/v0.5.0-b-startup/20261225-194206/steps.log), [Encounters](../SpacewarTest/Evidence/v0.5.1-b-encounter/20261225-194540/steps.log) (its switches) |
| Both players trigger encounters, also outside the server's camera | [Encounters](../SpacewarTest/Evidence/v0.5.1-b-encounter/20261225-194540/steps.log): each from 13.3 units away, out of the server's view |
| Two players on one server that is never a player | [Admission](../SpacewarTest/Evidence/v0.5.1-b-slots/20261225-204342/steps.log), [Decide](../SpacewarTest/Evidence/v0.5.1-b-decide/20261225-193411/steps.log) |
| Each keeps playing when the other's game closes | [Exit](../SpacewarTest/Evidence/v0.5.1-b-exit/20261225-171131/steps.log), both directions |

**The defect: an unknown window did not pause play (S17).** The server reported itself paused and told both players, but its world ran on and both games could be played: with the stick pushed each player [walked 2.57 units](../SpacewarTest/Evidence/v0.5.1-b-decide/20261225-184126/steps.log). Earlier tests used the system menu, which stops time by itself. Whether a menu does is a setting in the game's data (`MenuData.bDisableTimeStop`), and the tutorial window does not. No enemy could act yet, so nobody could be hurt; from v0.5.2-b on that would have been possible.

- **Correction.** While such a window is open the server stops the world's clocks with the game's own call (`TimeManager.Stop`, the one its menu state uses), and both games stand still as they do for a failed save.
- **Found by a second review of the correction.** If the window closed after both players had left, the server went on waiting for it and let nobody in again. [Shown on the first correction](../SpacewarTest/Evidence/v0.5.1-b-decide/20261225-192640/steps.log), then corrected. The review also found checks of the new test that proved less than they said; they were rewritten.

**The new check.** `Test-LauncherHosting.ps1 -Part Decide` passed [36 checks](../SpacewarTest/Evidence/v0.5.1-b-decide/20261225-193411/steps.log) with two players connected:

- An unknown window, once in town and twice in a run: named, nothing pressed, world and both games still, both players told, play goes on once it is closed. P1 can end hosting there and the checkpoint stays.
- The window closes while nobody is there: both players can come in again.
- The server's Noah was hit, given gold and warped 10 times onto players, enemies and an item in three rooms. Each time it went back to its place. It has no colliders, took no gold, item or starting supply, and the game's own log of state changes shows nothing asked for.
- A window of the game's own is closed and nobody has to do anything.

**Run again on the final build.**

| Test | Checks |
|---|---|
| [Decide (new)](../SpacewarTest/Evidence/v0.5.1-b-decide/20261225-193411/steps.log) | 36 |
| [Admission in town](../SpacewarTest/Evidence/v0.5.1-b-slots/20261225-204342/steps.log) | 33 |
| [Encounters off camera](../SpacewarTest/Evidence/v0.5.1-b-encounter/20261225-194540/steps.log) | 24 |
| [Shared pause](../SpacewarTest/Evidence/v0.5.1-b-pause/20261225-195500/steps.log) | 38 |
| [Requests end when a player leaves](../SpacewarTest/Evidence/v0.5.1-b-cancel/20261225-195102/steps.log) | 24 |
| [Empty and inactive](../SpacewarTest/Evidence/v0.5.1-b-empty/20261225-201136/steps.log) | 25 |
| [Host recovery controls](../SpacewarTest/Evidence/v0.5.1-b-controls/20261225-201647/steps.log) | 27 |
| [Readiness](../SpacewarTest/Evidence/v0.5.1-b-readiness/20261225-194036/steps.log) | 18 |
| [Startup](../SpacewarTest/Evidence/v0.5.0-b-startup/20261225-194206/steps.log) | 54 |
| [Watchdog](../SpacewarTest/Evidence/v0.5.0-b-watchdog/20261225-202322/steps.log) | 25 |
| [UnknownPrompt](../SpacewarTest/Evidence/v0.5.0-b-failures/UnknownPrompt/20261225-193919/evidence.json) | - |
| [UnreadyProbe](../SpacewarTest/Evidence/v0.5.0-b-failures/UnreadyProbe/20261225-194012/evidence.json) | - |

The original saves stayed unchanged in every run, the mod logged no error and no log holds a Steam ID.

**Failures and repeats.** [Two runs](../SpacewarTest/Evidence/v0.5.1-b-decide/20261225-191952/steps.log) of the new check [stopped](../SpacewarTest/Evidence/v0.5.1-b-decide/20261225-192312/steps.log) before the first check: P1's game froze in the same seconds as errors of the test PC's graphics driver, with no mod code running. Other failed runs came from an early version of the correction and from faults in the new test. Admission in town needed three runs: [one](../SpacewarTest/Evidence/v0.5.1-b-slots/20261225-200202/steps.log) froze the same way, and in [another](../SpacewarTest/Evidence/v0.5.1-b-slots/20261225-203632/steps.log) one check of 33 failed. P2 had already been told that the server waits for the host and so did not ask to come in; the check knew only the answer to such a request. Nobody came in. The check now accepts both.

**What this does not say.**

- **"Never targeted" holds because no enemy on the server acts yet.** Whom an enemy chooses can only be tested once enemies act. That has to be among the first checks of v0.5.2-b.
- An unknown window is recognized after about 1.5 s; until then the world runs. That matters once enemies act (v0.5.2-b).
- No unknown window that ends in a room change or loading was tried.
- All on one PC and one Steam account. Two PCs, a second account and a real change of lobby owner are release checks (v0.5.6-b).
- A real defeat, combat, loot, stories and restored sessions stay in v0.5.2-b to v0.5.5-b. The open points of steps 14 to 19 stand.

### v0.5.2-b step 01: the combat sandbox

**Result (2026-12-26, sandbox): complete, after being reopened for an outside review.** The step's own requirements are met. The strict co-op fight and the server freeze check have now passed, and a solo fight on the same seed, room and builds is compared with it. Three things are **not verified**: `dev give potion`, opening a boss room with `dev room boss`, and driverless games joining. The evidence comes from several runs, not from one full run of the stricter test. One isolated server and two games run a recorded co-op fight, developer commands set it up, and a server without the driver ignores them. Co-op combat itself is unchanged: steps 02 to 24 own the differences below.

**Builds.** `NoahCoop.dll` `A40B62091F9A` in all the runs below. The runs from 115456 on use `NoahTestDriver.dll` `F4A7A848BF31`; 073035 used driver `6641EDA9D463` and launcher `17526492B7B2`.

**Run it.**

```powershell
pwsh -NoProfile -File SpacewarTest\Scenarios\Test-CombatBaseline.ps1              # the solo fight
pwsh -NoProfile -File SpacewarTest\Scenarios\Test-LauncherHosting.ps1 -Part Sandbox   # one server, two games; -Cases a, b or c for one case
```

**Review findings (2026-12-26) and what changed.**

| Finding | Change |
| --- | --- |
| A stall, the 180 s limit, a player not following, not back in free play or a dead player were findings, so an unfinished fight could pass | They are failed checks. [Assert-CombatFight.ps1](../SpacewarTest/Scenarios/Assert-CombatFight.ps1) also requires, per player and in the fight room, enemies spawned, a natural death for every one (reused objects included), one natural `ClearContent` and no forced line in the fight, and across the players at least one enemy attack or damaging hit on Noah. Offline it passes 073035, fails 071829 (P2: 4 of 8 enemies without a death, no clear) and refuses seven altered copies of 073035 |
| Freeze on the server was "proven" by enemy positions, but the server's enemies never move. That part of 073035 proves nothing | The run reads the server's game clock and enemy animation time before, during and after, and checks that the test fails without the freeze command. Passed in [111705](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261226-111705/steps.log), [115456](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261226-115456/steps.log) and [120311](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261226-120311/steps.log) |
| Solo and co-op were compared with a fixed solo path | [Compare-Combat.ps1](../SpacewarTest/Scenarios/Compare-Combat.ps1) takes the newest solo run whose fight passes and writes room, seed, builds and entry of both sides. Unless seed, room and builds match, it labels the comparison descriptive. 073035 against 062522 is descriptive only: do not put its differences down to co-op. The comparison below matches |
| `dev room boss` never ran, `dev give potion` was only refused | Both ran solo and neither is verified (below) |

**Developer commands** (test driver only, written to a copy's `command.txt`; [CombatAudit.cs](../SpacewarTest/GameDriver/CombatAudit.cs)):

| Command | Effect |
| --- | --- |
| `combat track on` / `off` | Records to `combat.log` beside the trace |
| `combat address`, `combat state` | The room's full address; what a developer command could change |
| `combat mark travel` / `all` | Marks in this game's record that another process was forced |
| `dev status`, `dev rooms`, `dev enemytable`, `dev items`, `dev passives` | Lists |
| `dev room <key, map ID, fight or boss>` | Changes room |
| `dev spawn <charaId[:aiSetId]> [count] [x y]` | Spawns a named enemy |
| `dev freeze on` / `off`, `dev clear` | Holds the room still; clears it |
| `dev give item, accessory, crystal, passive, potion, potionmax, key, mana or gold <id or amount> [n]` | Grants |
| `seed <n>` (server) | The next hosted run starts with this seed (only the server's one draw of it is replaced) |
| `window <w> <h>`, `handover on` / `off` | Sizes a test window; gives a game to the user (bot, menu and walking help stop, real input reaches it) |

**Opt-in.** Every `dev` command is refused unless an empty file `combat-dev.txt` lies beside `command.txt` at that moment (`SpacewarTest\GameDriver` of that copy). `combat ...` commands only record and need no opt-in. None of this exists without the test driver, which is only in the test copies.

**Native paths.**

| Area | Native path reused | Replacement or addition, and why |
| --- | --- | --- |
| Room change | The game's stage map jump to the arrival spot inside a door (`toDoor_N`); its map jump to `toDoor_0` for a map outside the stage | Replaces the older command's kept position, which could put Noah outside the new room with the camera off. A kept position is now used only if the room has no usable door |
| Spawn | The room's enemy generator: its character registration, a generate record and a wave, popped by the room's own update | A record and wave of its own per spawn, then the requested position |
| Freeze | The game's `TimeManager` window stop | None |
| Clear | The game's death handler (`OnDead`), its death effect and its wave start; the game decides when the room is clear | Health is set to 0 first: not a real hit, so every such kill is marked |
| Grants | `BattleUtil` gold, mana, potion and item calls; the character's `AddPassive` | None |
| Fights and walking | The game's own controller input | None |
| Recording | Harmony on `UpdateHit`, `OnDead`, `ClearContent` and `Reserve` | Spawns, targets, reactions and drops are polled every frame: the game's methods take large structs by value, and patching those (or `OnReaction`) crashes the game |
| Save isolation without the driver | None: the test driver isolates a player's copy | [NoahSaveGuard](../SpacewarTest/SaveGuard/SaveGuard.cs), a test-only plugin that only redirects the save folder, so that a driverless copy can be run safely |

**Forced actions.** A command writes a numbered `forced` line naming what it touches. Deaths, clears, drops and exits read `natural` or name those numbers. A process that was not commanded is marked by the test script (`combat mark`), not by the mod. The validator ([Assert-CombatTrace.ps1](../SpacewarTest/Scenarios/Assert-CombatTrace.ps1)) refuses altered records. The sandbox fails on a natural death or clear after a forced line, or a natural drop or gold change in a room a forced line names; exits are not judged.

**Hands-on check (2026-12-26, run [114111](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261226-114111/steps.log), [notes](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261226-114111/handover-notes.txt)).** A person as P1 and the bot as P2, in the stall room `ma_0101_C_03_01` on seed 632533828, each cleared both waves in their own game (all 8 enemies; P2 about 20 s after the start, P1 about 3 min). The person said jumping and climbing felt normal. The stall did not recur. **Conclusion: most likely the bot's climbing; not reproduced in co-op; not proven.** The run is not the strict co-op fight: the freeze that held the room until the start, and the dev room command, leave deaths and clears marked `forced`. It reads FAIL for two checks of the script, which could not bring P1's window forward and so saw no key arrive; the same check run by hand passed (D moved P1 and not P2).

**Handover rule.** `dev freeze on` stops Noah as well as the enemies: before asking a person to play, say that nothing responds until "go", or release Noah first. Start it with `NOAH_SANDBOX_HANDOVER=<folder>` (create `<folder>\go`, then `done`); `NOAH_SANDBOX_ROOM` and `NOAH_SANDBOX_SEED` choose the room.

**Known limits of the test bot: poor climbing, and no way to drop down from a ledge.** In the stall room `ma_0101_C_03_01` its second jump often does not take: solo run [092428](../SpacewarTest/Evidence/v0.5.2-b-climb/20261226-092428/trace.log) had 21 failed climbs and cleared; [110336](../SpacewarTest/Evidence/v0.5.2-b-climb/20261226-110336/trace.log), with an attempted fix (walking out from under a ledge), had 30 and did not clear. That fix and a later change of jump timing were removed: the bot's movement is the committed one, with jump logging added. Co-op run [093123](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261226-093123/steps.log) did not stall.

**Strict co-op fight: passed** ([120311](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261226-120311/steps.log), 55 checks, fight room `ma_0101_C_02_01`, seed 796719460). Each player: 9 enemies (2 of them reused objects), 9 natural deaths, one natural `ClearContent`, nothing forced in the fight, no death; 14 enemy attacks and hits on players. Seven altered copies of the records are refused. The server freeze check and its negative control passed in the same run. **The seed and room were chosen because the bot can clear them.** No controller was connected to the games in this run.

**The failed attempts before it.** [115456](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261226-115456/steps.log) (seed 632533828, room `ma_0101_A_02_01`) failed: P1 killed 2 of 4 enemies, then the bot stayed on a ledge above the others until the 40 s stall limit; P2 cleared its 4. Four later checks also failed: both games refused their own `dev freeze on` because a menu was open (open finding below). [120100](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261226-120100/steps.log) never reached the fight: P2's game crashed while starting (below).

**Developer commands: not verified as a whole** (solo, [121235](../SpacewarTest/Evidence/v0.5.2-b-baseline/20261226-121235/steps.log)).

- Gold, mana, key, item, accessory, crystal and passive grants had their effect.
- **Potion: not verified.** The test save has no potion slot, so `dev give potion 1` is refused: `no more potions can be carried (0/0)`. `dev give potionmax 1` calls the belt's `SetPotionMax(1, true)`; the command answered `done`, with `potions=0/0` before and after and `changed=False`. Why the call changed nothing is not known.
- **Boss room: opening one is not verified.** This stage lists no boss room and `dev room boss` answers `refused: no boss room here`, which is the right answer there. Roadmap step 13 (summoning a boss) has to prove that a boss room opens. The script now checks the refusal this way; that branch has not run. The run that recorded it counts the refusal as a failed check.

**Solo and co-op** (same seed, room and builds; solo [121235](../SpacewarTest/Evidence/v0.5.2-b-baseline/20261226-121235/steps.log), co-op [120311](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261226-120311/steps.log), [counts](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261226-120311/comparison.json)). Both players are played by the bot, and the way into the room differs. The solo fight has [its own verdict](../SpacewarTest/Evidence/v0.5.2-b-baseline/20261226-121235/fight-verdict.json): it passes the co-op fight's rules up to the exit. **The solo run as a whole is FAIL**: no enemy hit landed on Noah (its "hits go both ways" check), and the potion and boss checks above.

| | Solo | P1 | P2 | Server |
| --- | --- | --- | --- | --- |
| Enemy spawns | 9 | 9 | 9 | 5 |
| Enemies taking a target | 9 | 9 | 9 | 0 |
| Enemy attacks | 2 | 4 | 5 | 0 |
| Damaging hits on enemies | 20 | 20 | 21 | 0 |
| Damaging hits on Noah | 0 | 3 | 2 | 0 |
| Reactions | 16 | 19 | 13 | 0 |
| Natural deaths | 9 | 9 | 9 | 0 |
| Drops | 12 | 10 | 11 | 0 |
| Enemy objects reused | 2 | 2 | 2 | 0 |
| Room clear | 1 | 1 | 1 | 0 |

- Each game has its own enemies, hits, drops and clear. The server's enemies only idle. One fight each is too little to read anything into the differences in attacks and hits.
- Freezing the server leaves both games' clocks running. An enemy spawned on the server appears in neither game.
- A door on foot is refused in a hosted run ("The way on is not open yet.", `RunStart.cs`), by design today; both players at the door would not open it. Recorded on the same mod build in [the exit hold run](../SpacewarTest/Evidence/v0.5.2-b-exithold/20261226-065942/steps.log) (14 of 14) and [073035](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261226-073035/steps.log); the sandbox now walks to the door only with `NOAH_SANDBOX_WALKS=1`.
- After both players clear the room, the server's copy stays uncleared and refuses Save & Quit (see [the design note](PERSISTENT-SESSION.md)).

**Normal hosting.** With no driver in any copy, the command files stay unread, no `combat.log` appears, the logs show no driver and saves are unchanged (cases a and b, 31 checks, [110744](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261226-110744/steps.log); the run was later lost to graphics driver errors, and the changes since then do not touch those cases). A hosted run with no driver in the server ignores the commands. With the driver and no `combat-dev.txt`, all three refuse every `dev` command and their state is unchanged.

**Driverless joining: not verified.** One attempt ([121638](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261226-121638/stopped.txt)): with Enter and Space sent to each window, both driverless games left the title screen and stayed on the Load screen, so neither joined the server's world. The user stopped it because the windows took over the screen.

**Saves.** P1's and P2's test saves are copies; the server writes only its own session's copy. The original saves are unchanged after every run.

**Stall findings.** [071829](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261226-071829/steps.log): in co-op, neither game recorded a hit for 40 s and the old test passed it on. Its cause is taken to be the bot; climbing was not reproduced in co-op and this is not proven. 115456 is a second, different co-op stall of the bot (no drop down).

**Open finding: a menu opened by itself** ([115456](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261226-115456/last-game-mod.log), [P2](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261226-115456/sandbox-p2-mod.log), 2026-12-26). Just after the server's `dev room` moved both players to `ma_0101_C_03_01` (11:58:12.9 UTC), each game played the room's entry event (`Main` to `Event` and back, about 1 s), and the next frames requested `Reserve(Menu)` and went to `Menu`: P1 for about 40 s (until about 11:58:55, times estimated from the log's clock), P2 for about 26 s. The test had sent no menu command then. Cause unknown; not seen in the other runs looked at.

**Open finding: two game crashes at one place.** `LittleNoah.exe` crashed in `UnityPlayer.dll` (0xc0000005) at offsets `0xed3d12` (P1, 12:00:07 UTC, as 115456 closed it) and `0xed3d16` (P2, 12:01:48 UTC, during start, within a second of the driver switching off two connected controllers). No graphics driver error was logged. A link with the controllers is possible and unproven; there are no symbols. NoahCoop never switches a controller off; the test driver does. The memory dumps stay on the PC.

**Failed and lost runs, all kept.**

| Run | Cause |
| --- | --- |
| [063304](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261226-063304/steps.log) | Test: wrong state comparison; the driver found its command file held |
| [063648](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261226-063648/steps.log) | Test: expected a checkpoint folder that does not exist before a run |
| [064425](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261226-064425/steps.log) | Test: expected the server to take gold; "nothing natural after a forced action" counted refused exits and other untouched events. Both checks were changed (above) |
| [071149](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261226-071149/steps.log) | Test: the picture of P2 caught its console window |
| [071829](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261226-071829/steps.log) | Test: P2 was killed while idle among enemies; each game's enemies are now held before they are cleared |
| Solo baseline runs before 062522 | Built the recorder and test. Seven were lost to graphics driver errors and 062222 failed on corpses seen as alive; see [notes](../SpacewarTest/Evidence/v0.5.2-b-baseline/notes.txt) |
| [093123](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261226-093123/steps.log) | Fight checks passed (both 8 of 8, one natural clear); the server did not stop cleanly: the script left it in an uncleared room, which refuses Save & Quit, and it was killed |
| [110336](../SpacewarTest/Evidence/v0.5.2-b-climb/20261226-110336/steps.log) | Bot: 30 failed climbs, not cleared |
| [110744](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261226-110744/steps.log) | Cases a and b passed; lost in case c to graphics driver errors (nvlddmkm 153, 11:12 UTC) |
| [111705](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261226-111705/steps.log) | Test: the named room was not in the run's stage, so it arrived already cleared |
| [112317](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261226-112317/steps.log) | Test: hands-on room not offered by that run's stage |
| [112603](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261226-112603/lost-run.txt) | Lost: P1 froze with graphics driver errors (11:26 UTC); restored by hand and checked |
| [115456](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261226-115456/steps.log), [120100](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261226-120100/steps.log) | Above |
| [120801](../SpacewarTest/Evidence/v0.5.2-b-baseline/20261226-120801/steps.log) | Test: waited for a boss room after the refusal and ended without saving its record |

**Targeted regressions: passed (2026-12-26).** On the sandbox builds above, which include the held exit. From 074148 to 075304 the graphics driver was the one installed that morning; from 081354 on it was NVIDIA 621.14 (32.0.16.2114), installed about 11:10 local, **with the PC not restarted** by the user's choice although the installer asked for it. No nvlddmkm event was logged after that install through the last run. Stamps are UTC. Not the full suite:

| Test | Result |
| --- | --- |
| `-Part Encounter` ([074148](../SpacewarTest/Evidence/v0.5.1-b-encounter/20261226-074148/steps.log)) | Verified, 24 of 24. The logs of the nine v0.5.1-b runs show no result that the old jump placement affected (camera x only) |
| `-Part Decide` ([074716](../SpacewarTest/Evidence/v0.5.1-b-decide/20261226-074716/steps.log)) | Failed 3 checks: the test read the launcher's status once, 0.02 to 0.04 s after the server's log line. It now waits up to 10 s |
| `-Part Decide` again ([075304](../SpacewarTest/Evidence/v0.5.1-b-decide/20261226-075304/steps.log)) | Lost to graphics driver errors (nvlddmkm 153 at 10:54 local time) |
| `-Part Decide` rerun ([081354](../SpacewarTest/Evidence/v0.5.1-b-decide/20261226-081354/steps.log)), graphics driver 621.14, PC not restarted | Verified, 36 of 36 |
| `-Part Move` ([081850](../SpacewarTest/Evidence/v0.5.1-b-move/20261226-081850/steps.log)) | Verified, 36 of 36 |
| `-Part Link` ([082341](../SpacewarTest/Evidence/v0.5.1-b-link/20261226-082341/steps.log)) | Verified, 37 of 37 |
| `Test-StageRun.ps1` ([083014](../SpacewarTest/Evidence/v0.5.0-b-stage/20261226-083014/steps.log)) | Pass: stg_0101_n to stg_0104_n, one boss, no reserved door |
| `Test-StartCommand.ps1` ([084246](../SpacewarTest/Evidence/v0.5.0-b-start/20261226-084246/steps.log)) | Verified |
| `Test-Launcher.ps1` ([084859](../SpacewarTest/Evidence/v0.5.0-b-launcher/20261226-084859/steps.log)) | Verified, 59 of 59 |

**Not verified.**

- P2 is let in by the server driver's stand-in, on one Steam account and one PC. Not tried on two PCs.
- `dev give potion`, opening a boss room, and driverless games joining.
- The server's enemies never acted, so nothing is known about server-side targeting or hits.
- A reused enemy object in the older hosting mode may keep its earlier enemy ID: see [the design note](PERSISTENT-SESSION.md).

### v0.5.2-b step 02: compare the three enemy lists

**Result (2026-12-26, sandbox): the comparison works and reports today's differences.** The server, P1 and P2 each have their own enemies; that they differ during play is expected until steps 03 to 12. NoahCoop is unchanged (`A40B62091F9A`); the driver is `1AD70F806F6E`.

**Which enemy is which across processes.** The room's generator record (`gen=ge_0101_C_12`) in the same full room address. Wave, position and kind must then agree. The handle and life number (`h=20.1#2`) are a process's own: the three processes give one record different handles and reuse different objects. An enemy without a generator record cannot be compared and rejects the report; none of 960 enemy spawns on record lacked one.

**Report.** `combat census <id>` (test driver) writes into the combat record a begin line with the full room address, one row per enemy (record, wave, position, kind, handle, life, name, HP, alive) and an end line with the row count, all in one frame. The driver also writes one after every poll that saw an enemy appear, die or leave.

**Comparison** ([EnemyReplication.ps1](../SpacewarTest/Scenarios/EnemyReplication.ps1), beside the unchanged two-game one). `Match`, `Differ` with a reason per enemy, or `Rejected`: no report, cut report, different rooms, old or repeated report, a record listed twice, a list that disagrees with that process's own spawn and removal lines, or an empty list where living enemies are required. Every field of the room address has to be there and agree with the room's name. A clear requires no living enemy anywhere **and** each game's own `cleared=1`: the list is empty between two waves as well. It samples until two comparisons in a row give the same verdict on the same lists (room, clear, each living enemy and its HP), at most 5 times; otherwise `Unsettled`, which never passes. During a fight HP keeps changing, so a live comparison has to wait for a quiet moment.

```powershell
pwsh -NoProfile -File SpacewarTest\Scenarios\Test-Spawns.ps1 -Records <evidence folder> -Sample entry-2 [-ExpectClear] [-Controls] [-Out <file>]
pwsh -NoProfile -File SpacewarTest\Scenarios\Test-Spawns.ps1 -Records <evidence folder> -Label allclear -ExpectClear   # all samples of a label, as the run judged them
pwsh -NoProfile -File SpacewarTest\Scenarios\Run-Hidden.ps1 -Log <file> SpacewarTest\Scenarios\Test-LauncherHosting.ps1 -BuildDirectory <builds> -Part Sandbox -Cases d
pwsh -NoProfile -File SpacewarTest\Scenarios\Test-WorldSyncIds.ps1
```

**Live run** ([123839](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261226-123839/steps.log), seed 796719460, room `ma_0101_C_02_01`, verified):

| Sample | Server | P1 | P2 | Result |
| --- | --- | --- | --- | --- |
| On entry, nobody fighting | 5 | 5 | 5 | Match |
| One enemy spawned on the server only | 6 | 5 | 5 | Differ: that record is alive in server, not listed in P1 or P2 |
| P1 alone cleared | 6 | 0 | 5 | Differ |
| All three cleared | 0 | 0 | 0 | Match |

**Reused objects.** Each process reused two objects in a second wave; the two lives have different records, and the first one's death repeated after the second appeared leaves the second alive.

**Controls, offline.** On the live sample `entry-2`: the unaltered sample matches; a missing, duplicate and extra entry, a different HP, an old, repeated, cut (no end, short of a row), other-room and empty report are each caught in each of the three processes; a lasting difference is not resampled away and a changing one never passes. With the controls added after the review below, 67 of 67 on `entry-2` and 9 of 9 on `allclear-2`; every single result is kept ([living](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261226-123839/offline-controls-living.json), [clear](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261226-123839/offline-controls-clear.json)). The first run of the tool was on lists rebuilt from [120311](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261226-120311/steps.log): equal on entry, different HP mid-fight, 5 alive on the server at the end against 0 in both games.

**An outside review of this step (2026-12-26) and what changed.** All of it is in the comparison; NoahCoop and the driver are unchanged.

| Finding | Change |
| --- | --- |
| Two samples counted as settled when they gave the same verdict, even if the lists had changed in between | The lists themselves have to be the same. Matching lists whose HP, enemy, seed or room keeps changing end `Unsettled` |
| An address field missing in all three reports still compared equal | Each of the nine fields is required, in each report (27 controls) |
| An empty list passed as a clear without the game saying so | The game's own `cleared` flag is required. This was no theory: in 123839 P1's list was empty and not cleared after 5 enemies, with 4 still to come |
| Judged offline, a sample did not show whether it was fresh | The result says what was checked (`Freshness`). `-Label` judges a label's samples in order. Runs now keep when each sample was asked for in `lists.json`; 123839 does not have it, so only its frame order is checked again |
| Control results were not kept one by one, and older instructions described two games only | Kept with the run; instructions corrected |

With each of the first three changes switched off, 5, 27 and 4 controls fail. A second look at the same step found two smaller gaps, also closed: a report that does not say whose it is, or an enemy row that lacks any of its details, is refused. All 433 enemy rows on record have them. On [132911](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261226-132911/steps.log) 106 of 106 living and 9 of 9 clear controls pass, and the eight recorded results of 123839 and 132911 are the same as before. The recorded results of 123839 stand under the new rules. The live run was repeated with them: [132911](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261226-132911/steps.log), verified, the same four results, with every comparison and request time in [lists.json](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261226-132911/lists.json). The run before it, [132645](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261226-132645/steps.log), was lost to the graphics driver (nvlddmkm 153, 13:28 UTC; P2's game froze) and counts neither way. **The first one's repeated death is still a reconstruction in the record:** a late death message over the network can only be tested once the server sends deaths to the games.

**Older hosting mode: a fault in the logic, not fixed, never seen live.** [Test-WorldSyncIds.ps1](../SpacewarTest/Scenarios/Test-WorldSyncIds.ps1) transcribes how `WorldSync` binds IDs. When a second enemy gets a dead one's object under the same handle and has no generator record of its own (spawned by an event), it keeps the first one's ID, and the host's repeated tombstone ends it in the guest's game. A second enemy with a record is bound again and lives. The test fails (two of four cases) until this is fixed. A live test needs a room with event-spawned enemies and two games in the older hosting mode. The comment in `WorldSync.cs` that a reused object gets a new handle version does not match what the combat record shows.

**Two gaps from a second review of step 01, fixed.**

- The fight rules ([Assert-CombatFight.ps1](../SpacewarTest/Scenarios/Assert-CombatFight.ps1)) now read each enemy life in order: numbered lines without gaps, spawn then one death, nothing naming it outside its life, lives of a reused object in order, the clear after the last death. 120311, 073035 and solo 121235 pass, 071829 and 115456 fail, and 16 altered records are each refused for their own reason.
- A forced seed (`seed <n>`) is now used once, in the server's run start, and its patch removed; no other random draw is touched. 123839 checks that it was used exactly once.

**Test windows.** [Run-Hidden.ps1](../SpacewarTest/Scenarios/Run-Hidden.ps1) runs a test on a second Windows desktop that is never shown: no test window can appear on the screen, take focus or receive the user's keys; pictures come from the windows themselves. Sound still plays. The sandbox and solo tests refuse to start without it unless `NOAH_WINDOWS_ON_SCREEN=1`, which is for when the user agreed (real keys and hands-on checks need it). Checked once a second during [the probe](../SpacewarTest/Evidence/v0.5.2-b-baseline/20261226-123318/steps.log) and the live runs: no window of a test process on the user's desktop and none in front; games held 60 frames a second.

**Targeted regressions.** The recorder now writes the lists into the combat record and the fight rules changed, so the strict co-op fight was run once more: [124251](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261226-124251/steps.log), verified, 31 checks, 9 of 9 natural deaths and one natural clear for each player, all 16 altered records refused. The rules and the solo verdict were rechecked offline on the records named above. The launcher, hosting and other parts were not rerun: their code did not change.

**Not verified.** Two PCs. Comparison during a live fight (step 04). Enemies spawned by events. Whether the older hosting mode ever produces the `WorldSync` case.

### v0.5.2-b step 03: whom an enemy targets

**Question (S09, S52, D9).** Whom an enemy on the dedicated server targets today, whether each player can attract one, and what the server's Noah and a player's own Noah set off. Test driver only; NoahCoop is unchanged, and nothing here builds D9. A picture of where the players, enemy and server Noah stood is kept on this PC (`SpacewarTest\Evidence\v0.5.2-b-step03\whom-the-enemy-chose.png`); the repository keeps only logs and summaries.

**Native logic** (read in this build, image base 0x180000000). `EnemyController.UpdateEnemyThink` (0x1802fcd00) gives every enemy this machine's own player character through `AiCompornent.SetTarget` (0x1804fe8c0) at every think. `AiCompornent.UpdateAi` (0x1804feb20) notices only that target, through `SearchBattleCharaCollider.IsDiscoveryTarget` (0x1803517e0) and `SearchCollision.GetSearchTargets` (0x180445180). It throws if the target is null. An attack also needs this machine's camera on the enemy (`AiCompornent.IsInCamera`).

**Today, without help** ([143456](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261226-143456)). The target was the server's Noah. Players 1.06 and 0.66 away were never noticed or attacked. With the server Noah's colliders on, the enemy attacked it at 6.8 and 12.4 s; its HP stayed 100. NoahCoop normally prevents this by switching its colliders off and skipping the think.

**With test-only help.** The help: the stand-ins' colliders moved to the layers an enemy searches, the driver choosing the target in place of the game, a placeholder target until the choice, an assignment by hand, the server's Noah moved and its colliders switched on.

| Part | Run | Observed |
|---|---|---|
| P1 walks in and is noticed | [153312](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261226-153312) | noticed at 4.96 after walking 2.32, then chosen |
| P2 walks in and is noticed | [153312](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261226-153312) | noticed at 5.06 after walking 3.19, then chosen |
| Server's Noah nearer and in front, left out of the candidates | [153312](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261226-153312) | P1 chosen; attack starts at P1 at 21.7 and 27.3 s |
| Server's Noah let in (control) | [153312](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261226-153312) | chosen; 5 attack starts at it, 0 to 22.2 s |
| Target assigned by hand, camera on the enemy | [143456](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261226-143456) | 3 attack starts at P1 (6.6, 12.1, 20.1 s) and 3 at P2 (6.5, 12.1, 20 s); none without the camera |

**Limits.** Attraction and attack are shown together for P1 only. For P2 an attack is shown only with the target assigned by hand. No attack start reached a stand-in, and no hit on one has been seen (the server's Noah was hit 7 times in 153312; 23,115 hit lists were read for each stand-in). The step that drops them is not determined and stays open for the step that builds hits. Neither player's HP or game recorded a hit during the server's steps. Distances are recomputed from the recorded positions; the camera flag is the game's own answer and cannot be recomputed.

**Not accepted.** [150353](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261226-150353) supports the attraction result but is not counted: its rule was changed after the record had been seen, and P1 walked only 0.30 before the notice. 153312 ran on rules fixed beforehand; its quiet-period patrol (2.67 to 4.2 at 0.30/s) matches the untouched patrol in [142332](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261226-142332). The attraction and control records of 143456 are invalid: the help handed the enemy a null target and the server logged 23,962 exceptions. Its native and hand-assigned periods are free of them. Its 22 MB game log is kept cut to the first and last errors, with their count and line numbers.

**A new enemy.** For about 1 s after it appears, an enemy sees from x -3, not from where it is placed, and can notice a player there. P1's own game does the same for an enemy spawned by the test; no naturally spawned enemy is on record.

**What the server's Noah and P1's own set off.** "Refused" means the call was made and the world did not change; "never fired" means no call at all.

| Object | Server's Noah | P1's Noah (control) | Run |
|---|---|---|---|
| Supply | get requested, refused | took it | [145153](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261226-145153) |
| Coins | add-gold called, refused | gained gold | [152849](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261226-152849) |
| Switch, contact only | never fired | | [152849](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261226-152849) |
| Switch, forced interact | called, refused | ran the event | [152849](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261226-152849) |
| Doorway, P1 walking | | call and request, room change refused | [155119](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261226-155119) |
| Doorway, server pinned, warped 1 short of the zone | never fired; pin corrected it | | [155119](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261226-155119) |
| Doorway, server unpinned, into the zone | call, request, room changed | | [155119](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261226-155119) |

P1's switch control was a test move and a forced interact, not play, and the switch room was reached by a test-only map jump. `Assert-Trigger.ps1` passes these records and refuses altered copies. Its doorway rules were fixed before 155119; the others were written after their runs had been read.

Each record is judged for the parts it proves: `Assert-Aggro.ps1 -Record <file> -Parts attract,noah` for 153312 (23 altered copies refused) and `-Parts native,assign` for 143456 (11 refused). 143456's attraction part and 150353 are refused. The final review found that 143456 no longer passed, because lines of its discarded part were judged too; the checker now judges only the parts asked for.

**Finding: the pin does not stop a doorway.** In [154021](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261226-154021), kept as failed under the rule it ran with ("a pinned Noah warped into the zone never fires"), the pinned Noah warped onto `door_3` requested the jump in the same frame and the server changed room. The pin corrects a position only afterwards. 155119's "1 short" result shows where the boundary lies, not that anything protects a Noah inside it.

**Can it happen in normal hosting? Possible, never seen.**
- What places the server's Noah: the game's room entry (dungeon start and checkpoint resume), its scenes and events (the pin is off then), and NoahCoop's own warp back to the pin, which keeps 1 unit clear of every doorway. The mod's other warps do not run on the dedicated server, and the server does not follow players between rooms today.
- Room entry: of 7,502 recorded pinnings, 37 had entered within a doorway's x range, all in `ma_0101_C_02_01` at -10.5,4.5 during sandbox runs, and no room change followed. The closest of the others was 0.8 away.
- Pin corrections: of 70 distinct ones, the only two from within a doorway's x range were test moves to `door_0`'s x (-12.0, from the room's upper level down to y 0), which changed no room. So the jump is shown for `door_3`, and earlier for `door_1` and `door_0` of other rooms, not for every door.
- Full-stage records (the five passing runs of v0.5.0-b Step 14): all 19 or 21 `MapJump` reservations in each are accounted for by the town load, the dungeon start, three stage entries and the doorways the test walked the server's Noah through (14 or 16). None is left over. That audit plays the Noah unpinned, so these say nothing about the pin. Other old records were not traced room change by room change.
- An accidental trigger would move the players too: in 155119, when the unpinned server Noah went through `door_3`, P1's game followed into the next room at once; in 154021 both P1's and P2's did, within about a second of the server's jump.
- Smallest guard, not built: on the dedicated server, refuse a `MapJump` or `NextStage` reservation that NoahCoop did not ask for itself, where `RunStart` already refuses them for players. It must still allow the game's scripted moves, which have to be listed first. It belongs to the step that lets the server move between rooms.

**Outside review, 26 December 2026: accepted as a measurement step.** It confirmed the doorway finding from 154021 and named what stays open. Where each point is covered:

| Open point | Covered by |
|---|---|
| P2 attracted and then attacked, without a hand-assigned target | Steps 05 and 08 (server chooses targets; target and attack direction matched for both players) |
| An enemy's attack landing on a player | Step 07 (an enemy strikes each Noah in turn) |
| Doorway fired by the server's Noah | No step's to-do list names it yet; the guard above is proposed, not approved |
| Case c leaves the players at 3 HP | Test only: it now fails as "players too hurt to judge the fight" instead of unexplained |

**For steps 05 and 08.** The server must choose each enemy's target at every think, never pass null (use a placeholder), ignore the Init period, meet the camera condition or replace it, make stand-ins visible to enemy searches, give them hits and HP (open), add the nearest-plus-threat rule and leave downed players out.

**Other.** The graphics driver dropped three times during these runs (16:28, 17:05 and 17:46; [game freezes](#game-freezes-graphics-driver-errors)); a lost run counts neither way. [145942](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261226-145942) ran nothing and was wrongly marked VERIFIED, because two dot-sourced scripts shared the variable name `$parts`; a run now fails unless every requested part completes, each case has its own scope, and `Test-SandboxDry.ps1` checks cases e and f offline. The same clash had made `Compare-Combat -Baseline` ignore the baseline asked for; since this changes a step 01 tool: it now uses it or fails, and the log names the baseline. The headless server ran at about 580 frames a second on 1.6 cores, with no frame limit set by NoahCoop; no link to the driver errors was found.

**Reruns after the cases moved into their own scopes.**

- b passed (27 checks) in [155718](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261226-155718), the `-Cases bcd` run. c failed there and the run is kept as failed: both Noahs died in the developer-command part before their enemies were held. The margin was always thin (the passing runs [120311](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261226-120311) and [073035](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261226-073035) left the players at 10 and 21, and at 1 and 2 HP); this time the first fight took them to 60 and 72.
- The players' enemies are now held as soon as the server freeze has been judged, and c records both players' HP before the judged fight and at the hold, failing as "players too hurt to judge the fight". The server's clock check and its negative control read only the server's process and enemies, so they do not depend on the players' enemies running.
- c passed in [160745](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261226-160745) (HP 71 and 70 before the fight, 3 and 3 at the hold: passed with almost no margin).
- d failed in 160745: run after c, it asked for the fight room c had already cleared (`ma_0101_C_02_01`), and no enemy appeared in P1's game. d has passed only when run alone ([123839](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261226-123839), [132911](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261226-132911)). Run alone it passed again after the move, in [161401](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261226-161401): run it alone.
- a ran alone after the move in [173508](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261226-173508): all of its own checks passed (no driver loaded without the opt-in, every developer command refused, session, world and saves unchanged). The run is kept as FAIL for one test-tool reason: the new log check looked for P2's log after P2's game had been closed and its log moved into the evidence. Judged offline with `Assert-Logs.ps1`, every kept game log of the run is clean. The check now runs while the games are open; that order has not run live yet. Before this run, a run of a alone would also have failed as "left no result", because it ended before its result was recorded; fixed, and not covered by the dry run, which has no bodies for a to d.

### Second PC: first runs on another processor

**Result (2026-12-22, sandbox).** Development now also runs on a second PC (i9-13900KF, 64 GB RAM). Windows on it has no logged processor error, but its processor was not stress-tested. The mod and driver sources are those of step 07's corrected build. This PC compiled them itself with .NET SDK 11, so the hashes differ: `NoahCoop.dll` `0AE70BE912E5`, driver `316D787080E4`. Both builds had no warnings. The saves come from the same `FreshSave`. Original saves unchanged in every test.

| Test | Result |
| --- | --- |
| `Test-StartCommand` | Passed, 31 checks ([log](../SpacewarTest/Evidence/v0.5.0-b-start/20261222-161202/steps.log)) |
| `Test-ServerFailures -Case SteamDrop` | Passed, 16 checks ([log](../SpacewarTest/Evidence/v0.5.0-b-failures/SteamDrop/20261222-161822/steps.log)) |
| `Test-ThreeGames -Part Seeded` | [Failed](../SpacewarTest/Evidence/v0.5.1-b-setup/20261222-160335/steps.log) through the freeze below, then [passed](../SpacewarTest/Evidence/v0.5.1-b-setup/20261222-162540/steps.log), 17 checks |

- **The server crashes.** The two tests in which all three crashes happened ran once each here without one. That fits the first PC's faulty core, but the crash was rare there too, so two runs prove little.
- **P1's game froze again: very likely a graphics driver error.** In the failed three-game run P1's game stopped 27 s after its start, about 9 s after reaching town. The mod's hang log puts the main thread in the game, not in the mod. It never recovered. The launch command then hung too, until the test gave up after 8 min. P2's game and the server kept responding. A memory dump shows the main thread waiting inside `UnityPlayer.dll`, with no mod code on its stack. The dump stays on that PC and is not stored here. Windows logged an NVIDIA driver error 12 ms before P1's last log line. See [the freezes](#game-freezes-graphics-driver-errors).
- **Not reproduced.** The tester had clicked in P1's window just before. The next run, left alone, did not freeze. Neither did two watched runs with some clicks and window switches, but no click during startup was recorded, so that case is untested.
- **Not run here.** `Test-LauncherHosting` (all parts), the launcher tests, and the other parts of `Test-ThreeGames`.

### Game freezes: graphics driver errors

**Finding (2026-12-22, read from Windows' logs on both PCs).** When P1's game froze shortly after its start, Windows had logged an NVIDIA driver error (`nvlddmkm` event 153) at that moment. The mod's own code was not running in the one freeze that was dumped.

| Run | Driver errors (UTC) | What happened |
| --- | --- | --- |
| [Tutorial](../SpacewarTest/Evidence/v0.5.1-b-tutorial/20261222-021139/last-game-phase.log), first PC | 02:11:58, 02:12:00 | P1's game froze as the opening scene began |
| [Three games](../SpacewarTest/Evidence/v0.5.1-b-setup/20261222-160335/steps.log), second PC | 16:04:23, 16:04:26 | P1's game froze in town; its last line is 12 ms after the second error |
| [Reserve](../SpacewarTest/Evidence/v0.5.1-b-reserve/20261222-170253/steps.log), first PC | 17:03:23, 17:03:25 | P1's game stopped answering in town |
| [Reserve](../SpacewarTest/Evidence/v0.5.1-b-reserve/20261223-021633/steps.log), first PC, 23 December | 02:17:03, 02:17:06 | P1's game froze while it opened |
| [Access](../SpacewarTest/Evidence/v0.5.1-b-access/20261223-150554/steps.log), first PC, 23 December | 15:07:33, 15:07:35 | P2's game froze in town within a second of the second error; the main thread was in the game's own code |
| [Slots](../SpacewarTest/Evidence/v0.5.1-b-slots/20261224-140830/steps.log), first PC, 24 December | 14:09:22, 14:09:24 | P2's game froze in town; the main thread was in the game's own code |

- Two hosting runs on the first PC (21 December 21:30, 22 December 01:51) also have the error in their time span. One failed and one has no result; what stopped them was not looked into again.
- The two PCs have different cards and driver versions (RTX 5060 with 610.88, RTX 3090 with 621.14), so one bad driver release or one bad card does not explain it. The second PC has logged the error since July across several driver versions, mostly outside these tests.
- **Not known:** what sets the error off, and whether the game or the test setup makes it more likely.
- **For tests:** a freeze with this event in its time span says nothing about the mod. Repeat the run, on the other PC if it happens again.

### Server and connection checks
**Server startup**
- The server logs into Steam anonymously and never takes a player slot. Found 2026-12-14: the game itself also needs its own Steam player login, so the desktop Steam client stays required on P1's PC; the anonymous game server runs next to it in the same process. Checked 2026-12-14 (`Test-LobbyServer.ps1`, 2 of 2): a lobby with 2 slots points to the server's Steam ID and stays at 1 member; a player who knows only the lobby ID reaches the server through it.
- Validate the isolated world and reach town without forced scene skips. Verify eligibility before starting the selected dungeon. Use a controlled input to request the run. Unknown blocking menus pause with diagnostics.
- Compare the same early and current saves under isolated native loading and server initialization. Compare offered and locked routes and individual trigger results. Repeat with a later profile when available. This additional profile is not a v0.5.0-b prerequisite.
- Confirm native mandatory story events advance once on an isolated profile. Follow the playable interruption cases in their assigned integration milestones.
- Check one full stage and the following transition under S03. Preserve the historical route-crossing results separately from full-run verification before release.
- It reloads its own save after a restart. P1's save files stay unchanged, and the server never writes to either player's save.
- Its own Noah never affects targeting, collisions, loot, exits, camera checks or defeat.
- It plays no audio. No-graphics mode does not turn sound off: on 2026-12-14 the server still loaded Windows audio (`MMDevApi.dll`, `AUDIOSES.DLL`). Check that the server process opens no audio session and never appears in Windows' volume mixer. Since 2026-12-14 the server runs from its own copy with Unity's "Disable Unity Audio" setting on in `globalgamemanagers` (`SpacewarTest/New-ServerCopy.ps1`); server mode quits if audio is on. `Test-HeadlessServer.ps1` checks both.

**Playable integration (v0.5.1-b)**
- Test first admission in town, reserved identities, voluntary departure and guest retry or exit permissions (S15–16, S33–35). Exercise Steam friendship plus explicit authorization using test controls before the invite interface ships, independently completed tutorials, protocol and game-build rejection, occupied slots and an already authorized guest. Keep S34's absence of a dedicated kick control.
- Test P2 continuing and returning to the airship while P1 is absent, and P1 retaining sole authority to start another run (S12–13). Verify either client can continue after the other exits within the systems available at this milestone. Verify the S11 timer starts only when both are disconnected. Add combat, progression and encounter recovery coverage in their assigned milestones.
- **Transport recovery (S32, S51).** Test either connection recovering before 10 seconds, expiry at 10 seconds, a later reconnect, a confirmed crash and an intentional exit. Verify immediate suspension of participation, warning and automatic recovery attempts. Skip the wait for confirmed crashes and departures. Preserve the reserved identity across expiry. Drop both connections together and at staggered times. Steam loss while gameplay links still work leaves participation intact. A restored transport alone leaves the player subject to safe entry. Check the resulting leadership, reward and story effects when their systems are available, and verify actual re-entry in v0.5.5-b.
- **Pause and resume (S38–39).** Test both votes, solo pause and resume, personal menus, cancellation of the three-second countdown, loss of a voter and a waiting connection. Verify safety pauses take priority.
- **Input protection (S51).** Reject stale input immediately. Verify removal from combat in v0.5.2-b and live character restoration in v0.5.5-b.
- **Hosting prerequisite (S37, S41).** Verify that starting the game from Steam starts no server. Verify in v0.5.5-b that Single Player cannot accept a guest or switch to hosting mid-run, and start the first-join scenario with Host Co-op.
- **Pending requests (S43).** Disconnect P1 during a pending pause. Verify cancellation and temporary P2 leadership without administrative rights. In v0.5.3-b, repeat for queued Save & Quit when available and before and after committing a room transition. The committed transition finishes once. Safety pauses and required events remain in effect. In v0.5.5-b, verify live re-entry never replays a cancelled request.
- **Rollback permissions (S44).** In playable integration, verify P2 can see the problem, wait or leave. Temporary gameplay leadership grants no rollback authority.
- Both players connect with stable identities, and the server never counts as a third player.
- A repeated or failed launch never starts a second server for the same session.
- After a server restart the lobby points to the server's new Steam ID (it changes at every logon) before any client attempts to attach to the restarted server, and a stale ID from a crash is never used.
- P1 may host while completing the introduction. Both players finish it independently before guest admission. Keep tutorial flags personal. Verify P2’s advisory ready indicator and manual starts with P1 alone or both players ready.

**Integrated recovery and story (v0.5.3-b)** · Restore stopped sessions through the validated server checkpoints. Verify synchronized scenes and personal reward delivery.
- Crash the server, cut P1's internet in a test that requires recovery from a checkpoint, and restart P1's PC. Restore the stopped session with both playable clients and verify agreement on room and state without duplicate loot, rewards or players.
- Interrupt a checkpoint write: the server restores the previous valid copy and shows how much progress was lost.
- Interrupt combat, a room change and a payout in separate stopped-session tests. Restore the saved session and repeat recovery to check for duplicates. Verify that ending the session saves and stops the server cleanly.
- Test S26–27 and S43 with approved suspension behavior, confirmed abandonment and cancellation. Interrupt pending requests and committed transitions separately. Verify a committed transition finishes exactly once.
- **Mandatory events (S40, S46).** Test combat and damage protection during required scenes, tutorials and forced interactions. Verify optional dialogue remains personal. Exercise the rule that new campaign content waits when P1 is absent while ordinary encounters and completed content remain available.
- **Story boss (S48).** Disconnect P1 mid-fight and let P2 finish. Verify the encounter continues, victory counts once, only P2 earns the new defeat rewards and the first-time scene waits for P1. Repeat with the scene already completed. Report native limitations before choosing a fallback.
- **Interrupted scene (S49–50).** Lose P1 during dialogue and near the final story update, and verify the unfinished scene holds with the victory and earned awards preserved. Exercise scene replay from a controlled safe-entry state in this milestone and repeat an interruption during replay. Compare scene ID, phase, flags, boss counters and credit with uninterrupted completion. Lose P2 before and after completion and verify P1 can finish once without a replay. Require live returns in these cases only in v0.5.5-b.

**Live re-entry and encounter recovery (v0.5.5-b)**
- **S14, S41 / D8.** Use playable clients to request a first join with an eligible invitation and an unused guest slot. Repeat for P1 and P2 returning separately to reserved slots. Test town, a cleared room, active combat and a boss fight. Verify immediate eligibility in safe locations, waiting through combat, no early leadership transfer and a single admission when the room is safe. Reject a replacement guest for a reserved slot.
- **S47, both players disconnect during combat.** Clear Room 4, enter Room 5 and disconnect both clients during combat. Verify the first drop leaves combat running and the last freezes it. Check that recovery starts at Room 5's entrance with its encounter reset, Room 4 still cleared and no attacks before readiness and countdown completion. Repeat for a boss, one or both returning, a later return during combat, timeout and an invalid checkpoint. Verify S44 for stage rollback. Compare actual reward and story records with the v0.5.3-b baseline and check for duplicates.
- **S53, last active player disconnects.** Reconnect P1 during a fight and leave them waiting under S41. Disconnect P2, the last active player. Verify immediate freeze, exactly one S47 reset at the current room entrance, safe P1 entry and the S39 countdown. No S11 timer runs while P1 is connected. In a separate run disconnect the waiting player too and verify the timer starts then, without a second reset. Swap roles and test returns before and after combat resumes. Verify that a downed or spectator state change alone never triggers recovery.
- **Recovery comparison (S45, S47, S52–53).** Compare a live return with an encounter reset. Record HP, equipment, downed state and consumables through each path, including an early transport recovery, expiry and a wait for safe entry. Verify no free healing or revival from live entry and no duplicate pickup or award or loss of prior credit. Record native reset behavior before choosing the exact resource rollback policy.
- Repeat S46 and S48–50 through actual safe re-entry. Verify a required event starts once when P1 returns, unfinished scenes restart only when appropriate, P2 can wait through P1’s scene without losing earned credit and completed scenes never replay.

**Before release**
- Verify a full run through the final boss and ending. Include a stage, boss, loot, recovery and return to town. Compare both windows, all logs and all saves.
- Measure CPU, memory and responsiveness on P1's PC during a boss fight.
- Repeat on two PCs over Steam. A crash, failed restore, missing evidence, duplicate reward or stranded player blocks the release.

### v0.5.2-b step 04: only the server spawns enemies

**Result (27 December 2026, sandbox, one PC).** Every part of case g and the regressions below passed. They ran on mod build `0F8AC984FEB0` (driver `083F6FBC0557`). The final build `A6941CD10397` (driver `B1BF325FE376`) differs from it only for an enemy that leaves a player's game by itself; one run on the final build covers that (waves1 with five departures, below). The other runs were not repeated: they never reach that code, except one departure in Encounter 204435.

Command: `run-test.ps1 -Part Sandbox -Cases g -Seed 796719460 -RebuildMod`, one part at a time through `NOAH_SPAWN_PARTS`. Checker: `Assert-Spawn.ps1`, its rules 1 to 13 written before the first live run; each passed part also had its altered records refused. For the departing enemy, rule 14 was added, rule 4 allows exactly the creations and lines the test itself caused, and nothing else was loosened.

| Run | Mod build | Part | Result |
|---|---|---|---|
| [181114](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261226-181114) | `7971D9D3F8A2` | waves1 | Failed, 12 passed, 2 failed: 9 errors in the server, the game's death handler failing when a player's stand-in was named as killer |
| [181655](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261226-181655) |  | waves1 | Lost, graphics driver |
| [182947](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261226-182947) |  | waves1 | Failed before any check: the run stopped before it had left its host settings file |
| [183019](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261226-183019) | `AF2817215246` | waves1, `ma_0101_C_02_01` | 29 passed, 0 failed. A trial only: the server's Noah was still named as killer |
| [183513](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261226-183513) | `0F8AC984FEB0` | solo | 10 passed, 0 failed: after leaving co-op a solo run with the same seed makes its 5 enemies itself, and the checker counts them as local |
| [183855](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261226-183855) | `0F8AC984FEB0` | waves1 | Lost, graphics driver |
| [185054](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261226-185054) | `0F8AC984FEB0` | waves1 | Lost, graphics driver |
| [193012](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261226-193012) | `0F8AC984FEB0` | waves1 | Failed, test fault: a tutorial window on arrival (below) |
| [194033](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261226-194033) | `0F8AC984FEB0` | waves1 | Failed, test fault: the bot's second hit killed the enemy within 0.5 s, before the damaged sample |
| [194523](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261226-194523) | `0F8AC984FEB0` | waves1 | Failed, test fault: the games were held while a copy was in the middle of dying, and the flier was looked for before the follow-up wave had made it |
| [194945](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261226-194945) | `0F8AC984FEB0` | waves1 | 31 passed, 0 failed |
| [195332](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261226-195332) | `0F8AC984FEB0` | waves2, `ma_0101_C_05_01` | 12 passed, 4 failed, test fault: the room is not one of this stage (below) |
| [195928](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261226-195928) | `0F8AC984FEB0` | waves2 | 31 passed, 0 failed |
| [200702](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261226-200702) | `0F8AC984FEB0` | mhprobe | 10 passed, 0 failed: the server's developer clear kills a Monster House's enemies, 10 of 10 |
| [200954](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261226-200954) | `0F8AC984FEB0` | switch1 | 29 passed, 0 failed |
| [201306](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261226-201306) | `0F8AC984FEB0` | switch2 | 29 passed, 0 failed |

**What the passed parts show.**

- **No local spawning.** In both players' games every enemy was made on the server's word, each server ID once per game: 8 in each ordinary-room run, 10 in each Monster House run.
- **Ordinary waves from either player.** Waves1 and waves2 (`ma_0101_C_03_01`): P1's kills, then P2's, started the follow-up wave through the player's damage report (8 reports in each). ID, type and HP matched in all three lists, including one enemy below full HP (15 of 20).
- **Monster House from either player.** Switch1 and switch2 (`ma_0102_A_mns_01`): the switch 13.32 units from the server's Noah and outside its camera started the wave.
- **Fliers for either player.** Placed in the air in the follow-up wave of each ordinary-room run and in the wave each switch started. The `fliers` part was not run: it adds nothing to these four.
- **No errors** in the server's or the games' mod logs of the four runs.
- **Out of co-op** the game spawns by itself again (183513).

**Test changes behind the failed runs.** The test driver gained `dev hurt <n>`, which takes HP off one enemy without killing it, for the damaged sample. A window that opens on arrival is answered as a player would. In 193012 it was the game's own "Complete Challenges!" tutorial (closed with B) on a save that had not seen it; the same room did the same in solo runs before this step (`v0.5.2-b-climb` 092428 and 110336), so the mod does not cause it. That run then ended with "Timed out after 120s waiting for the server to stop": the known refusal of Save & Quit in an uncleared fight (S26), not new with this step. Its log: "Save & Quit refused: the game has disabled it here (ma_0101_C_03_01, uncleared fight: S26)".

**Rooms reached by the map jump.** A room that is not part of the run's stage arrives already cleared, and players' hits take no HP there. In 195332 (`ma_0101_C_05_01`) P2's 78 hits on enemies lowered nothing; in 195928, the same code in a room of the stage, all 16 hits in P2's record did. The same was seen in 111705 before this step. The test had also taken the arrival clear for a real one. It now counts only a clear after the room's first enemy, fails at once when an ordinary room arrives cleared, and judges a Monster House (which arrives cleared) by its waves; each has an offline control.

**Death timing** (194945, 195928, 200954, 201306; 72 copy deaths). Every ended copy left its game within 19 ms of its death there, and none started an action after it. A copy's death came 5 to 116 ms after the server's in the game that did not kill it in the ordinary rooms, 285 to 1101 ms after in the killer's own game, and 7 to 109 ms after in the Monster Houses. The killer's delay is probably the native motion after the killing hit; not checked. The trial 183019, before the server called the death burst at once, had kept the partner's copy for about 2 s.

**Wave end and room clear against the server** (each player minus the server, ms):

| Run | Event | P1 | P2 |
|---|---|---|---|
| 194945, waves1 (P1 kills) | first wave end | +761 | +45 |
| | follow-up wave end | +757 | +40 |
| | room clear | +743 | +27 |
| 195928, waves2 (P2 kills) | first wave end | +32 | +392 |
| | follow-up wave end | +47 | +778 |
| | room clear | +33 | +765 |
| 200954, switch1 | both wave ends | -1954 | -1949 |

No player's room cleared before the server's in the ordinary rooms. In the Monster Houses the room arrives cleared, so no later clear is recorded; both players' waves ended about 1.95 s before the server's. That comes from the test's developer clear on the server, which leaves its own enemies standing 2 s, so it says nothing about a real fight. The order can still occur, as in the trial 183019 (P1's clear 1.3 s before the server's): a copy killed in a game counts as ended there before the server confirms. Step 12 ("only the server advances waves and clears the room") has to settle it.

**The presser's wave runs first in its own record.** In 200954 and 201306 the presser's game shows the switch's wave running 3 to 4 ms before the server's record does, while the other player's shows it about 30 ms after. That is the game's own switch event in the presser's game: the mod only copies the server's wave flags, and a message could not arrive first. Its enemies still come only from the server. By the code, if the server refuses the report no enemy is made and the flag returns to the server's "not running"; the game repeats its report until the server answers or it leaves the room. The Encounter part covers a refusal that is later accepted. A lasting refusal is not expected in normal play by the code, not observed, and not tested.

**Corrected after an outside review (27 December 2026).** The roadmap said a player's game never starts a wave. The recordings say otherwise for the wave's own flags: the presser's game runs the wave 3 ms (200954) and 4 ms (201306) before the server, and the other player's game marks it "popped" 1975 and 1972 ms before the server, because it gets the "running" flag at once and does not wait out the switch event's delay. What step 04 shows is that the server controls which enemies are made: all 72 creations in the four runs came after the server's, by 18 ms or more. It does not show server control of wave state, which is step 12. The checker had passed the early start silently through a 100 ms allowance. `Assert-Spawn.ps1` now has no allowance, names the presser's own switch as the one exception to rule 7, prints every early flag, and refuses a wave that runs 1 ms early in a game whose player pressed nothing. Judged again offline with it: 194945, 195928, 200954, 201306, 213828 and 183513 pass with every altered copy refused. No game was run and the mod did not change.

**A lost link.** A game that loses the server spawns nothing until it is back in town. This is consistent with S51: that game stands still under its menu, so nobody plays on there. See the Link result below.

**Server load.** 1.52 to 1.58 cores in the four runs, about 720 to 745 frames a second. Before the step, 153312 averaged 655 frames a second; no earlier run recorded the server's CPU.

**The lost runs: what P1's game was doing.** An observation, not a cause. In 181655, 183855 and 185054 the driver error (153) came in the same second that P1's game stopped: under a second after the town appeared on the seeded save, around frame 2000, with `[route] the server says: Allowed` as the mod's last line. In the passed runs 183019 and 183513 the game went on from that point to its admission. By then the new patches were installed; they log nothing there, so the logs do not show whether they ran. 144621, earlier the same day and before this code existed, stopped at the same point (frame 1968). Since then one run was lost, Link 205009 (below).

**Run guard.** The guard was watching from the start. Each lost run still waited several minutes because the script was taking a picture of the frozen game, which does not return. `Save-Picture` and `Save-CombatPicture` now ask the guard first. Checked offline against the Windows log, and 185054 ended as lost after 1.3 minutes through its own cleanup.

**An enemy that leaves a player's game by itself.** Seen once, in Encounter 204435, P1's log: `ge_0101_C_39 left this game by itself (1); the server still has it`; it was made again at once (a thief, `wv_0101_C_05_Thi`, about 1 s after entry). P1 can see it run off and appear a second time, never two at once, because each game still moves its own copy until step 05, which ends the cause. It is the only such line in the mod logs of that evening's runs. Repeated departures were tested by command.

On build `0F8AC984FEB0` a game stopped making such an enemy after the fourth departure while the server still had it. It is now made again for as long as the server has it alive: three times at once, then 10 s after it left, with one warning per enemy and room visit. The death hook also skips a copy that has left, so a later enemy that gets its handle and object is not reported as it. A wider hazard with reused handles was suspected from our code and ruled out in the game's: deleting a record also clears its handle.

The developer command `dev leave` uses the game's own removal call, which an enemy's own action uses to leave.

| Run | Mod build, driver | Result |
|---|---|---|
| [212545](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261226-212545) | `CD698EFB15D6`, `FC4B037FC8FF` | Failed, 22 passed, 2 failed, two test faults. The game gave a departed copy's handle to the next wave's `ge_0101_C_27`; the driver's recorder still held it and listed C_27 as the departed enemy (list comparison, rules 5 and 9). A remake in the same frame is recorded before the removal, and rule 14 read that order as two copies at once |
| [213828](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261226-213828) | `A6941CD10397`, `B1BF325FE376` | 45 passed, 0 failed |

In 213828 departures 1 to 3 were remade in the same record poll, 4 and 5 after 10.0 s; P1's log has three departure lines and one warning, the server's enemy kept 20 of 20 HP, and the three lists matched afterwards. P1's `ge_0101_C_27` again got the departed copy's handle (`29.1#2`) and was recorded as itself. The recorder now treats a removed actor's handle as free, and rule 14 compares frames; on 212545's kept record rule 14 passes and still refuses an altered copy with two living at once. The recorder change cannot be replayed offline.

**Reused handles** (`#2` lines) after a death, in each process: 4 in 213828, 4 in waves2 195928; 194945 has 4 on the server and P2 and 2 in P1.

**Regressions** (all on `0F8AC984FEB0`).

| Test | Run | Result |
|---|---|---|
| Case c | [201629](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261226-201629) | 79 passed, 0 failed |
| Case d | [202120](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261226-202120) | Failed, 21 passed, 4 failed, test fault: at its end a line added for this step put the games back to following in the same room, where the server still listed its added enemy, and both logged that |
| Case d | [202500](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261226-202500) | 21 passed, 0 failed, that line removed |
| Case e: native, assign, attract, noah | [202828](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261226-202828) | **Failed**, one rule: `noah-excluded: choice: the server's Noah was behind the enemy`. The enemy stood at 2.49 facing left, the server's Noah at 2.50, P1 at -2.42, and it chose P1 (in 153312 it stood at 2.72). Staging, not targeting; the rule is unchanged. Its native, assign and attract parts count: the checker, asked for those alone, passes the kept record offline and refuses 25 altered copies. `own` was not asked for |
| Case e: noah | [203920](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261226-203920) | 13 passed, 0 failed |
| `-Part Encounter` | [204435](../SpacewarTest/Evidence/v0.5.1-b-encounter/20261226-204435) | 24 passed, 0 failed |
| `-Part Link` | [205009](../SpacewarTest/Evidence/v0.5.1-b-link/20261226-205009) | Lost, graphics driver (nvlddmkm 153 at 23:50:41), no check |
| `-Part Link` | [210921](../SpacewarTest/Evidence/v0.5.1-b-link/20261226-210921) | 37 passed, 0 failed |
| `-Part Exit` | [211552](../SpacewarTest/Evidence/v0.5.1-b-exit/20261226-211552) | 35 passed, 0 failed |

`-Part Link` was run because the enemy list is now forgotten on a cut link and `PlayerLink.Free` clears the followed seed; `-Part Exit` because a player alone triggering an encounter and changing rooms now depends on the server's enemies (S12). `-Part Move` was not run: the only `PlayerLink` change it would meet is in the branch for a game not in the co-op world, and Link and Exit both check movement against the server. Case f and its scripts were not touched.

**Which cases run on their own.** Case e: it leaves the games making their own enemies, so a request that combines it with c, d, f or g is refused. `Test-SandboxDry.ps1` therefore runs `fg` by default and `-Cases e` separately. `RunGuard.ps1` is now loaded for every part of `Test-LauncherHosting.ps1`, so a lost graphics driver ends a waiting run; checked offline against the 23:50:41 error.

**Not verified.** A cut link while living enemies are on the screen: Link's rooms held none, so it shows the holding and the return; Encounter's 2 s cut around a Monster House press shows the wave's five enemies arriving once after the link was back (step 05 withholds enemy updates; link recovery in live combat is v0.5.5-b). A press the server never accepts, as far as the presser's game goes. Server control of a wave's own flags (step 12; see the correction above). Boss summons (step 13). Two PCs.

### v0.5.2-b step 05: keep enemy decisions on the server

**State (27 December 2026, sandbox, one PC).** Reopened the same day: an outside review found that the one missing attack of run 053029 had been excused wrongly; see "Reopened" below, whose results replace what this section says about rule 7. Now carried, on mod build `E45CC2838728` (the stun fix), by three runs ending VERIFIED: the fight with the four throws ([093828](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261227-093828)), case c ([095557](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261227-095557)) and case g `switch1` ([100130](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261227-100130)). The `rest` part (064416), case d, Link, Exit and Encounter were not repeated: the only change to the mod since `FB84CB141E83` is the stun branch in `EnemyPuppet.Drive`. Before the reopening, rules 1 to 14 each passed in a run ending VERIFIED: the fight part (053029) and the `rest` part (064416), both on mod build `FB84CB141E83`. Driver `16BC0C3B2741` for the runs from 052019 to 062519, `E5012F208DF8` (the `dev ai fps` command added) for 063530 and 064416. Run 050807 was on the earlier mod build `7569E8CF88CD` (driver `28725B166E39`); the only change to the mod since is `NoInlining` on `ServerSteam.Send`. Command: `run-test.ps1 -Part Sandbox -Cases h -Seed 796719460 -RebuildMod`, with `NOAH_AI_PARTS=fight` (the fight only) or `rest` (thief, a player leaving, solo). Checker: `Assert-EnemyAi.ps1`, rules 1 to 14, each with an altered record it must refuse.

**What run [053029](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261227-053029) shows** (fight part, VERIFIED; rules 4 and 13 belong to the other part).

- The server's AI ran and neither player's game ran a think, from the first frame through the room change into the fight.
- With the server's messages withheld for 8,006 ms and the players changing places, the server started 4 attacks and changed target 6 times; both games did neither. Afterwards every attack compared followed 22 to 79 ms later, never at the wrong player. One was missing: P1's shooter. It was first written here that the shooter was flinching; that was wrong (see "Reopened").
- With no screen reported for 15 s, attacks that need the enemy on screen: 5 before, 0 during, 4 after.
- 104 target choices, none but the nearest player; each player was chosen while the two were at least 2 units apart.
- HP matched: 202 samples, 2 enemies lost HP, no difference.
- Frame rate and load: both games 16.7 ms a frame, the server 1.51 cores (step 04: 1.52 to 1.58).

**Do enemies attack more often on the fast server?** Nothing shows it; an effect of up to about half a second a pause is not excluded. All figures are from the end of one attack to the same enemy's next start.

| Shooter's pause | Pauses | Middle | Mean |
|---|---|---|---|
| Server, runs 050807, 052308, 053029 | 58 | 4,133, 3,249, 3,165 ms | |
| Solo, older records (nobody placed beside it) | 40 | 4,338 ms | |
| Server at 476 and 462 frames a second ([063530](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261227-063530)) | 23 | 2,953 ms | 3,261 ms |
| Server held at 59 and 60, same run and schedule | 23 | 3,268 ms | 3,431 ms |
| Solo, placed beside the shooter and healed every 6 s as P1 was ([065848](../SpacewarTest/Evidence/v0.5.2-b-replay/20261227-065848)) | 34 | 3,507 ms | 3,504 ms |

- The first two rows raised the question: 1.1 s apart, about 6 in 10,000 by chance.
- The frame rate does not explain it: fast minus 60 lies between -0.68 and +0.30 s in the mean (95 %). The rat: 4,416 ms (45 pauses) and 4,314 ms (48).
- The setting does: with Noah kept beside the shooter, solo minus the server at 60 is 0.07 s in the mean (95 %: -0.44 to +0.54 s).
- The shortest pause is 2.70 s everywhere, so the cooldown runs in real time.
- Commands: `NOAH_AI_PARTS=rhythm` (driver command `dev ai fps`) and `Probe-EnemyReplay.ps1 -Rhythm`.

**Shown only inside run [050807](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261227-050807), which as a whole ended FAIL** (the withheld messages were not dropped, rule 9 judged an attack that needs no screen, one check was set up wrongly, and the stop timed out in an uncleared room). Judged again offline with the checker, these held, and run [064416](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261227-064416) (`rest`, VERIFIED) has since repeated the thief, the leaving player (the last enemy turned 321 ms after P2's last line) and solo. Physics and HP are rules of the fight part, VERIFIED in 053029. The running skill re-aimed at another target is shown **only** by 050807. As judged there: the thief leaves both games only on the server's word; after P2's game ended every living enemy went for P1, the last 606 ms after P2's last line; a solo run in the same build has enemies that attack and hit; 11,888 physics steps, none but the forced ones saw a stand-in's collider; 685 HP samples without a difference; a running skill aimed at a character that is gone is given another target. Its one rule 7 line (P1 aimed C_25 at the partner, the server at P1) is the moment the drop test took P2's stand-in away and the server re-aimed.

| Run | What | Result |
|---|---|---|
| [041922](../SpacewarTest/Evidence/v0.5.2-b-replay/20261227-041922) | how a held enemy plays a skill (probe, step 04 build) | Failed, test fault: no enemy attacked first |
| [042124](../SpacewarTest/Evidence/v0.5.2-b-replay/20261227-042124) | same probe | Failed, test fault: the same |
| [042737](../SpacewarTest/Evidence/v0.5.2-b-replay/20261227-042737) | same probe | Failed, test fault: no rat in the room |
| [043023](../SpacewarTest/Evidence/v0.5.2-b-replay/20261227-043023) | same probe | No checks: a session held open for hand steps, recorded as FAIL (evidence rejected) |
| [043428](../SpacewarTest/Evidence/v0.5.2-b-replay/20261227-043428) | same probe | Exploration only |
| [043953](../SpacewarTest/Evidence/v0.5.2-b-replay/20261227-043953) | same probe | Exploration only |
| [044529](../SpacewarTest/Evidence/v0.5.2-b-replay/20261227-044529) | same probe | VERIFIED, 14 of 14 |
| [045057](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261227-045057) | case h, steps by hand | Failed: exploration, and "Timed out after 120s waiting for the server to stop" (Save & Quit is refused in an uncleared fight, S26) |
| [050807](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261227-050807) | case h, whole | Failed, 36 passed, 4 failed (above) |
| [052019](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261227-052019) | case h, fight | Lost, graphics driver (nvlddmkm 153 at 08:21:35), no check |
| [052308](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261227-052308) | case h, fight | Failed, 23 passed, 3 failed: Windows time sync moved the clock 4.6 s forward at 08:27:31 (rule 1), and two reading errors in the checker (rules 7 and 14), fixed. Judged again offline only rule 1 fails |
| [053029](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261227-053029) | case h, fight | VERIFIED, 40 passed |
| [053812](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261227-053812) | cases c and d together | Failed: c passed 75 of its checks, then d found no enemies because c had cleared the room it needs (the same as 20261226-160745) |
| [054414](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261227-054414) | case c | Lost before any check: P1's game was never started. Only the server's process ran and the launcher showed a "Host Co-op" message box, as in Exit 20261224-155256. A launcher fault, not this step |
| [054731](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261227-054731) | case c (fight) | VERIFIED, 79 passed |
| [055246](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261227-055246) | case d (enemy lists) | VERIFIED, 21 passed |
| [055723](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261227-055723) | case g, waves1 and switch1 (spawning) | VERIFIED, 68 passed |
| [060503](../SpacewarTest/Evidence/v0.5.1-b-encounter/20261227-060503) | `-Part Encounter` | VERIFIED, 24 passed |
| [061700](../SpacewarTest/Evidence/v0.5.1-b-link/20261227-061700) | `-Part Link` | VERIFIED, 37 passed. GPU at the start: never below 83 %, 2501 MiB free |
| [062519](../SpacewarTest/Evidence/v0.5.1-b-exit/20261227-062519) | `-Part Exit` | VERIFIED, 35 passed. GPU at the start: never below 3 %, 2291 MiB free |
| [063530](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261227-063530) | case h, rhythm measurement | VERIFIED, 18 passed. GPU at the start: never below 94 %, 16328 MiB free |
| [064416](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261227-064416) | case h, thief, leaving, solo | VERIFIED, 40 passed. GPU at the start: never below 36 %, 2191 MiB free |
| [065025](../SpacewarTest/Evidence/v0.5.2-b-replay/20261227-065025) | solo shooter measurement | Lost, graphics driver (nvlddmkm 153 at 09:50:44) while entering the run. GPU at the start: never below 16 %, 1806 MiB free |
| [065539](../SpacewarTest/Evidence/v0.5.2-b-replay/20261227-065539) | same | Failed, test fault: the probe could no longer read the enemy list after a field was added to it, and said the room had no shooter. GPU at the start: never below 100 %, 2244 MiB free |
| [065848](../SpacewarTest/Evidence/v0.5.2-b-replay/20261227-065848) | same | Exploration (a measurement): the figures above. GPU at the start: never below 19 %, 2742 MiB free |

Case e was not run: it measures whom a game deciding for itself targets, which this step stops while connected. Targeting is judged by case h.

**Damage until step 07.** Both games play every attack and each copy can hit only that game's own Noah. The server's stand-ins are never hit; the server learns of a death from a game's HP report. Flinching one game's copy cancels that swing only there.

**Not verified.**

- A running skill given another target when its own is gone: seen three times, only inside run 050807, which ended FAIL.
- An enemy put back after a knock: up to 5.12 units in one frame so far (run 055723; the known limit under Enemy AI, ends with step 11).
- Bosses (step 13). The boss is given the chosen target, but its test for being near a player still measures to the server's Noah, so it may not stop short of a player.
- The warning effect of a suicide enemy is not shown in the players' games. No suicide enemy was reached, and who is credited with its damage is untested.
- An enemy's hit reaction while it replays a server's attack.
- Notice time and patrol speed against solo.
- A cut link while living enemies are on the screen: Link's rooms held none.
- With the two players at nearly the same distance the target switches fast (step 08, below).
- The driver's `dev speed` command: never run in a game.
- Two PCs.

#### Reopened, 27 December 2026

**The first explanation was wrong, and an outside review found it.** Run 053029's one missing attack was written up as the shooter flinching. It was not: P1's game refused to start the attack ("could not run"), and rule 7 excused it with the death animation that came 0.5 s later. Run 055723 holds a second refusal and also ended VERIFIED. Looking further also turned up attacks left out because the copy's previous one was still running (055723, the second stage's jump attack), which turned out to be the test's doing (below).

**Fault 1: the refusal is a stun.** A knock from the combo's third Lilliput (ChrJan0) can leave a copy stunned in the game whose player hit it. The game starts no action for a stunned enemy. The server's enemy was not hit and attacks as before. Reproduced in runs 081845, 082705: every refusal came with the stun running, which is what the fix tests (the pose is usually the stun pose; one, C_26 in 082705, was still in the knock's `reactionS`). The ground mark, first suspected, is not the cause: these attacks have no ground or air requirement, and the platform counts as "not on the ground" on the server too.

- A stun ends by itself on a held copy: 4,185 to 4,376 ms from the hit on copies, 4,184 to 4,367 ms in a game alone. Both show two values about 0.18 s apart (about 4.19 s and 4.37 s); why is not established.
- Were the refused copies of 053029 and 055723 stunned? The records allow it and do not show it: C_23 was refused 2,769 ms after its flinch ended, C_20 about 860 ms after, both inside a 4.2 s stun. Neither record holds the stun's start and end.
- **The fix** (`EnemyPuppet.cs`): a stunned copy is left alone like a flinching one. It stays where it lies, then rejoins the server's place. An attack the server starts meanwhile is left out after 0.5 s and logged "this game's copy is stunned"; it is not forced. "Could not run" is then a real fault and fails cases c, d, g, h.
- **The partner** sees the server's enemy attack: the server's enemy is not stunned. That is step 11's known limit (hit reactions), which now names the stun.
- **Freeze** status: `IsFreeze`, which already holds a copy, reads the flag the game sets from that status (read in the game's code, not seen in a run). **Slow** makes a copy's attack last longer than the server's; a limit for the step that brings status effects.

**The left-out jump attacks are the test's doing, not a fault of the mod.** Case g froze both games (the developer `freeze on`) to count enemies while the server went on attacking. In 055723 the server jumped at 02:09.2, 02:13.9 and 02:18.6 and both games were frozen from 02:11.3 to 02:20.0: the first copy stood mid-jump, and the next two were left out as "another still running". Run 090542 repeated it (the first jump spans the freeze, 7,698 and 6,247 ms), and its next seven jumps ran about 3.8 s in both games against 3.7 s on the server. It was first taken for a landing that a placed copy never makes; that was wrong. Case g now holds the server too while it counts, "another still running" still never excuses an attack, and the mod is unchanged for it.

**Known limit for step 10 (a player's own menu).** By S38 the world runs on behind one player's menu. From the design note and this finding, not tested: the menu stops that game's clocks, so an attack under way there finishes late after the menu closes, and the server's later ones are left out until then. Step 10 compares a personal menu anyway and has to trace what happens when it closes.

**Why the server's rat and Vgl0 attacks end about 0.2 s sooner than a game's.** An attack that lands on a player's Noah runs longer by the game's hit pause (rat: 1,684 ms without a hit, 1,867 with, run 053029; Vgl0: 2,185 and 2,368, run 064416). The server's stand-ins are never hit: its rats take 1,670 ms, as a copy's that misses.

**Rule 7 now.** Over the whole record but for the withheld and drop periods; window -20 to +300 ms; one copy's start counts once; excused only by a flinch or stun running 120 ms after the server's start, or a copy dead or gone by then, from events; "could not run" and "another still running" never excused. A skill already running when a recorder first looked at its enemy is marked `first=1` and is not a start. It refuses ten altered records, among them a death 498 ms later, a flinch or stun that ended before, a start 150 ms early, one start used twice, a copy made before the start that did not play it, a start without the mark that no game plays.

**Two lessons.** An excuse must be true at the moment it excuses. A fault must be checked against what the test itself was doing at that moment before it is put down to the mod or the game.

**Today's recordings, judged again with the final rule** (those up to 064416 hold no flinch or stun events, so only deaths can excuse; "left out" and "refused" are the mod logs' lines):

| Run | Expected P1 / P2 | Started | Excused (dead or gone) | Missing | Left out | Refused | Rule 7 now | First verdict |
|---|---|---|---|---|---|---|---|---|
| 045057 | 84 / 84 | 84 / 84 | 0 | 0 | 0 | 0 | fails, 30 wrong aims | FAIL |
| 050807 | 52 / 50 | 51 / 49 | 1 / 1 | 0 | 0 | 0 | passes | FAIL |
| 052308 | 63 / 63 | 63 / 63 | 0 | 0 | 0 | 0 | passes | FAIL |
| 053029 | 57 / 57 | 56 / 57 | 0 | 1 / 0 | 4 lines | 1 | **fails** | VERIFIED, no longer holds |
| 063530 | 152 / 152 | 152 / 152 | 0 | 0 | 0 | 0 | passes | VERIFIED |
| 064416 | 17 / 15 | 16 / 14 | 1 / 1 | 0 | 0 | 0 | passes | VERIFIED |

The recordings from the throw step on hold flinch and stun events (excused: flinching / stunned / dead or gone, P1 then P2):

| Run | Expected P1 / P2 | Started | Excused | Missing | Rule 7 now |
|---|---|---|---|---|---|
| 081845 | 66 / 66 | 60 / 66 | 3/0/0, 0 | 3 / 0 | **fails** (refused stunned copies) |
| 082705 | 70 / 70 | 68 / 68 | 2/0/0, 0/2/0 | 0 | **fails** (2 refusals) |
| 083706 | 79 / 79 | 75 / 76 | 1/1/2, 0/1/2 | 0 | passes |
| 084612 | 72 / 72 | 69 / 67 | 1/0/2, 1/2/2 | 0 | passes |
| 085603 | 111 / 111 | 110 / 111 | 0/1/0, 0 | 0 | passes |
| 091522 | 131 / 131 | 128 / 131 | 2/1/0, 0 | 0 | passes |
| 090542 (g switch1) | 22 / 22 | 20 / 20 | 0, 0 | 2 / 2 | **fails** (the frozen test) |

The VERIFIED of 055723 (case g) no longer holds either: it has a refusal (a rat, the stun fault). Its left-out jumps are the frozen test's.

**Rule 14's failures in 085603 were a recording fault.** At four instants every enemy changed its target for one frame. The choice (`ai-target`) is one frame before the `target` line that carries the distances, and in between the other player's position arrived; the choice was right with the distances of its own frame. The distances are now written into `ai-target` and rule 14 judges that line (tolerance still 0.02), checks that every change in the game's `target` record has a choice, and refuses an altered choice of a player 0.05 farther. **The checker then crashed, and the record it needed was empty** (091522, 092609: `FAILED` at the end of steps.log, no rule line at all). A variable `$own` overwrote the parameter `$Own`; the driver's list for the new distances did not hold the server's stand-ins, so every `ai-target` line ended in an empty `candidates=`; and the player mapping expected the game's `target` line before the choice, when it comes a frame after. All three are test tools, none the mod. The first report of 091522 said rule 14 had passed: that was inferred from seeing no failed line, and was wrong. Now the choice line carries the chosen handle (`toh`) and the distances from the list the `target` line uses, the run stops in its first minute if they are missing, an exception while judging is a failed check naming the rules not judged, and the altered copies each run in their own process. Offline on 091522 and 092609 (distances filled in from the `target` lines) no change of target lacks a choice.

**Run 094937 (case g) stays FAIL.** Its record predates the mark, so it was judged by hand: in all three records the first `ai-action` of ge_01mns01_022 comes 11 to 12 ms after `ai-setup on` (P1 09:51:58.585, P2 09:51:59.903, server 09:52:01.309), so each recorder listed a shot already under way as a start, and both mod logs have it running 0.01 s after the server. With those three lines left out, 19 of 19 attacks started in each game and rule 7 passes offline.

**For step 08:** while both players run side by side, enemies flip between them for a frame at each position update, because the two positions arrive in different frames. No change now.

**Runs since the first throw step** (all case h but the last, case g; build 51739FDEADC2 is the same mod source as FB84CB141E83, built again after commit 155ab4d9, whose id is stamped into the file; E45CC2838728 has the stun fix):

| Run | Build | Result | Cause |
|---|---|---|---|
| 075842 | 51739FDEADC2 | FAIL | the first throw step did not reproduce (knock too short); no withheld period in that part |
| 080420 | 51739FDEADC2 | FAIL | platform room: nothing refused, not reproduced |
| 081334 | 51739FDEADC2 | FAIL | the test's own setup (enemies made tough were killed by the server) |
| 081845 | 51739FDEADC2 | FAIL | **reproduced:** 3 refusals of stunned copies; no trial for P2 |
| 082705 | 51739FDEADC2 | FAIL | **reproduced:** 2 refusals in P2's game; no solo stun (no Lilliputs); trials not counted |
| 083706 | E45CC2838728 | FAIL | no refusal; the stays-put check counted the knock's flight; one trial had no unhurt enemy |
| 084612 | E45CC2838728 | FAIL | no refusal; P1's throw at an attacking enemy was in a room that arrives cleared, where hits take no HP |
| 085603 | E45CC2838728 | FAIL | two standing throws had no open room left; rule 14 recording fault (above) |
| 090542 (g) | E45CC2838728 | FAIL | the test froze the games while the server attacked (above) |
| 091213 | E45CC2838728 | lost | graphics driver (nvlddmkm 153 at 12:12:51); neither pass nor fail |
| 091522 | E45CC2838728 | FAIL | P1's standing throw, tried last, had one enemy left and it was not stunned; rule 14 **not judged**: the checker crashed (below) |
| 092609 | E45CC2838728 | FAIL | all four throws counted; rule 14 not judged, the same crash |
| 093828 | E45CC2838728 | **VERIFIED** | the full fight on the final tools: all four throws counted, rules 1-3, 5-12 and 14 passed (4 and 13 belong to the other parts), 20 altered copies refused |
| 094937 (g) | E45CC2838728 | FAIL | the jump check passed (7 in a row, both games); one shot listed as missing was already under way when the server's recorder was switched on during the freeze, and both games had played it (their records show it 2.7 and 1.4 s earlier). The recording now starts before the switch makes the enemies |
| 095557 (c) | E45CC2838728 | **VERIFIED** | case c on the final build |
| 100130 (g) | E45CC2838728 | **VERIFIED** | `switch1`: 21 of 21 attacks started in each game, rule 7 passed, seven jump attacks in a row started and ended in both |

**The GPU at the start of those runs** (free MiB, lowest load): 075842 4 %, 1,637 (busy); 080420 0 %, 4,107 (busy); 081334 77 %, 2,022 (busy); 081845 100 %, 3,127 (busy); 082705 0 %, 17,048; 083706 90 %, 16,607 (busy); 084612 0 %, 16,995; 085603 0 %, 17,046; 090542 0 %, 16,902; 091213 0 %, 16,964 (the lost run); 093828 0 %, 16,820; 095557 0 %, 16,843; 100130 0 %, 16,844. The cause of lost runs stays unknown.

**Encounter 060503 judged again, as far as it goes.** It holds no combat record, so rule 7 cannot be applied: starts, deaths and flinches are not known. Its mod logs hold no refusal and no "another still running", and one attack left out as 1.11 s old, which the record does explain: P2 came into ma_0102_C_06_01 while the server's enemy was already attacking, its game made the copy (`made ge_0102_C_41 ... old=1`) and left the attack out right after. That is by design. Rule 7 excuses the same only when the game's copy was made after the server's start of that attack (its `spawn` line, with none before). The Encounter scenario itself has since gained the recorder and rule 7: changed, no parse errors, **not run**. Its first run is the next time Encounter is due (the full regression at the latest).

**The attacker with no HP in 064416** was left by the test's developer clear (it sets HP 0 without a death reaction). In all of the day's server records, no enemy killed normally (191 deaths) starts an attack afterwards. The second outside review, which accepted the step, found the same thing in the closing run 20261227-093828: on the server, ge_0101_C_23 starts an attack 807 ms after the developer clear set it to 0 HP. Both games had removed their copy by then and play nothing. It is a property of the test command. A check that uses the developer clear must not count attacks after it.

### v0.5.2-b step 06: validate attacks from both players

**Result (28 December 2026, sandbox, one PC, mod build `3FDE652656EC`):** both to-dos of the step are met. Each real hit of either player counts once, and a repeated, late or previous-room report takes nothing. The closing runs pass, and no run on this build found a fault in the mod. What is not verified is in the [list at the end](#not-verified-step-06). The proof is put together from these runs:

| Run | What it shows | Checks |
|---|---|---|
| [211312](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261227-211312) | case i, the closing fight and forged run, both players | 151 passed |
| [205349](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261227-205349) | case g, `waves2` and `switch2` (P2's follow-up wave and Monster House) | 66 passed |
| [210009](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261227-210009) | case g, `waves1`, `switch1`, `solo` | 81 passed, 1 failed: an altered copy, judged again after its correction |
| [195524](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261227-195524) | case c, all three games clear the fight room by fighting | 81 passed |
| [212919](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261227-212919) | case h, `rest`: the thief, a player leaving, out of co-op | 47 passed |

The other runs below are history. [210946](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261227-210946) was lost to the graphics driver (`nvlddmkm` 153 at 00:11:06 local), neither a pass nor a fail; it was repeated once, as 211312.

Command: `run-test.ps1 -Part Sandbox -Cases i -Seed 796719460 -RebuildMod`, parts by `NOAH_HIT_PARTS` (`fight`, `forge`). Checker: `Assert-Hits.ps1`; design in [PERSISTENT-SESSION.md](PERSISTENT-SESSION.md#attacks-and-hits-on-enemies-v052-b-step-06).

**Fight records, judged again with the final checker.** Hits are those the server accepted. "First" is what the run said at the time, with the checker of that moment. 174114 is left out (recorded with `spare` on); 172644 and 173403 are recorder runs from before the mod change and hold no verdicts.

| Run | Mod build | Hits P1 / P2 | Kills P1 / P2 | Refused | Failures now | First |
|---|---|---|---|---|---|---|
| [181434](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261227-181434) | `736918D2C693` | 910 / 958 | 5 / 4 | 3 | 11 | FAIL, 10 |
| [183250](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261227-183250) | `83242370CA99` | 3,142 / 3,195 | 8 / 1 | 0 | 2: P2 no overkill; no hit in flight | FAIL, 1,954 |
| [184849](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261227-184849) | `83242370CA99` | 1,825 / 1,709 | 5 / 5 | 0 | 1: no hit in flight | FAIL, 1 |

- 181434: 6 failures are the reused-enemy fault below, 4 say neither player had a status tick or accessory explosion (test setup), 1 is the missing hit in flight. Its three "not alive" refusals were that fault, not hits in flight. Its altered copy for a hit with no attack has nothing to alter and does not fail.
- 183250: the 1,954 were accessory explosions, which carry no attack; the checker did not know that yet.
- Identity, in all three: every accepted hit with an attack and an impact number belongs to one skill handle and back within its visit, of the announced Lilliput, and a cast of the sender's own (P1 980 and 683, P2 917 and 609 in 183250 and 184849).
- "In flight" now means refused as not alive while the other player's accepted hit had brought that enemy to 0 at most 1 s before. A refusal as not alive of an enemy the server still has is a failure.
- Controls: each rule has an altered copy of the records that it refuses, 20 in all, all refused on 183250 and 184849.

**Mod fault found by 181434, fixed.** The game can give a new enemy the object and handle of a dead one. Three hits of P2 on the new enemy were told under the dead one's record. Fixed in `ServerEnemies` (the older copy is retired) before 183250; not seen since.

**Forged and late, run [184849](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261227-184849)** (all passed): the same hit packet again (`late`), the same attack packet again (`late`), the same impact under a new counter (`repeat`), an attack nobody told and the other player's attack number (`unknown attack`), the other player's slot, a hit from the previous room and one from the same room left and entered again (`from another room`), and a hit after the enemy's death (`enemy not alive`). Each left every server HP as it was, raised its counter by one and left the sender's copies as the server's. Hits sent just after arriving were taken. A repeated tick packet was not run there (see the run on `3FDE652656EC`). A tick has no impact number, so only the packet counter stops its repeat.

**Later source.** `ServerHits.cs` gained two comment lines after those runs (built without debug information, with and without them, the DLL was byte for byte the same). `ServerEnemies.cs` then changed, giving build `3FDE652656EC`. All closing runs used that build. A comment in `ServerHits.cs` was corrected after them (accessory hits do have an impact handle). A build of the corrected source on the same commit (`b34552b5`, 0 warnings) was compared with the tested DLL byte for byte: the same size, and only the build's own identifiers differ (time stamp, module ID, debug file ID and checksum; 70 bytes). The program is the same. The DLL also carries the number of the commit it was built on, so a build of the same source on another commit has another hash.

**Traps against enemies: not verified.** The game's Monster House element gimmick found no gimmick object in the room (183250); a trap copied from a trap room and put under an enemy made no impact in any of the three worlds (184849).

**Hits that took no HP in older records are not a mod fault.** Of 893 single hits by Lilliputs, 110 were in rooms already cleared (none takes HP), 19 on enemies under 1 s after their spawn line (19 of 57) and all 726 others took HP. No scenario judges a hit in a cleared room.

**What the server does not refuse** (until step 11, and by design): guard, invulnerability, critical and amount are the hitting game's; there is no age limit; the distance from the server's enemy is recorded only; a forged report naming another living enemy of the same room cannot be told from a true one. A hit of over 9,999 (the game's own limit) is refused. A flag keeps the server's enemy at 1 HP when the calls add up to at least the copy's HP and it lived; a heal in the same batch would set it too, which is then what the sender saw.

**Copies that end without a hit.** The reports by HP difference are gone. A copy that dies or loses HP without a damage call (a fall, a set HP, its own ending) is not told: the server decides for its enemy, and makes the copy again (at most 3 times in 10 s) if it still lives. Thieves and exploding enemies report the player's own hits like any other.

#### P1's game crashing while starting

[190300](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261227-190300) and [191153](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261227-191153) stopped before the fight: P1's game ended about a second after the test driver was ready. Both Unity logs held 1,566 "is missing" messages (a normal start has none). Then P1's game alone was started again and again (no server, no P2; isolated saves, personal saves unchanged, original plugins back). "Bad" is a crash in `UnityPlayer.dll` in the Windows event log, `c0000005`; no start showed "is missing".

| Variant | Mod / driver | Starts | Bad |
|---|---|---|---|
| A: current | `912B95C0115D` / `141A4B348C2C` | 5 | 4 |
| B: with the two trap commands back in the driver | `912B95C0115D` / `8D21C42A8B62` | 5 | 2 |
| C: step 05 as committed (`b34552b5`), no hit code | `569D2BB1B855` / `3C0CC657CD0F` | 5 | 2 |
| D: current, driver not switching off real controllers | `912B95C0115D` / `E58F3C1E2001` | 10 | 6, five of them after the town was reached |

- Step 06 is not the cause: C crashes too. D shows that switching the controller off inside the game is not what crashes.
- **The game often crashes when it sees a DualSense itself.** Of 110 runs of 26 and 27 December with a P1 trace, four saw a "DualSense Wireless Controller": 115456 and 120100 of 26 December (`UnityPlayer.dll` crashes at 15:00:07 and 15:01:48 local, offsets ed3d12 and ed3d16), and 190300 and 191153. The other 106 all reached play. From 22:03 on 27 December there were 17 crashes, offset ed3d16 in 8 of them. The last good run (184849) saw only an "Xbox Controller", DS4Windows' stand-in; Windows shows a game controller device arriving at 22:00:36. Whether the unmodified game crashes too is not known.
- A test run needs the DualSense off, or DS4Windows standing in for it; `run-test.ps1` refuses otherwise. DS4Windows was still listed as a process at 22:27, during the crashes, so the check also asks for its virtual Xbox controller.
- With the DualSense off, five launches in a row started (194129, 195524, 200230, 200912, 201647), and the Windows event log holds no `UnityPlayer.dll` crash since 22:40.
- The Windows log also holds seven graphics driver errors (153) between 22:19 and 22:31, during the repeated starts, and none during the five launches after 22:40. Two of them (22:19:46 and 22:19:48) fall together with one of the 17 crashes (22:19:48); the other five are 13 s or more from any. The other 16 crashes had none, so these errors do not explain them. Another game was running at the time.
- A start now fails as soon as the game's process has gone, instead of after 150 s.

#### Closing fight and forged hits: [211312](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261227-211312)

Personal saves unchanged, original plugins restored.

- **Every hit judged once.** P1's game sent 1,094 hits and P2's 1,135, and the server judged every one: 1,090 and 1,133 accepted, nothing counted twice, no wrong sum. Six were refused as not alive, each 7 to 112 ms after a recorded kill; five of them were past the other player's kill (P1 four, P2 one).

Hits by kind, P1 / P2. A hit can be of several kinds, so the rows overlap and do not add up to the total.

| Kind | P1 | P2 | What it means |
|---|---|---|---|
| Normal | 320 | 371 | hit of a normal attack |
| Projectile | 34 | 39 | made by a projectile |
| Multi-hit | 21 | 29 | times one attack hit one enemy twice or more |
| Skill | 46 | 35 | hit of an attack other than a normal one |
| Status | 70 | 82 | hit carrying a status effect |
| Lingering | 22 | 47 | hit with no attacking character behind it |
| Damage over time | 424 | 424 | tick of a status effect, no attack |
| Accessory | 300 | 303 | made by an accessory's own effect |
| Combos | 56 | 66 | times three different attacks of one Lilliput hit within 4 s |
| Overkill | 4 | 10 | more damage than the enemy had left |
| Kills | 5 | 10 | hits that took the last HP |

952 is how often both players hit one enemy within 500 ms of each other.

- **Hits without an attack number: 724 of 1,090 and 727 of 1,133, together 1,451 of 2,223 (65.3 %).** They are the 848 status ticks and the accessory hits. An accessory's hit still has an impact handle, so the server refuses a repeat of it; only the ticks lack one and depend on the message counter alone. The server cannot tell where damage without an attack number came from.
- **Forged, from each player's own packets:** the same hit, tick and attack packet again (`late`); the same impact and the same accessory hit under a new counter (`repeat`); an attack nobody told and the other player's attack number (`unknown attack`); the other player's slot; a hit from the previous room and from the same room left and entered again (`from another room`); and a hit after the enemy died of that player's hits (`enemy not alive`). Each left the server's HP as it was, raised its counter by one and left the sender's copies as the server's.
- **A reused enemy record made again: not reached** in either game, in this run or the other closing runs.

#### Closing regressions

- **Case g, [205349](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261227-205349) and [210009](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261227-210009).** After the follow-up wave's list check, its enemies are put on the floor, where the bot needs no climbing, and the server holds them there. All four died by the fighter's own hits on the server, P2's in `waves2` and P1's in `waves1`, with no developer clear. Both Monster House parts and `solo` passed. The one failure in 210009 was the altered copy "a local creation": it removed only one of two spellings of the "made" line, so the copy still looked told. It now removes every "made" line of that enemy; the recording judged again has no failure and all altered copies of `waves1` and `switch1` are refused.
- **Case h, [212919](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261227-212919).** The server holds the thief's room still until both players are in it and have the thief. It then fled on the server, and in each player's game it was made once and ended once, when the server said so.
- **Case c** is 195524, on the same mod build.

#### Outside review of `9b18a7d6`

The review kept the implementation and did not accept 100 %. It was right on every point:

- The text said every hit names its attack. Most do not (see above). Ours also said accessory hits have no impact handle; they do.
- 194129 finished with two failed checks, both the test's. 211312 is a run with none.
- P2's Monster House had not been judged and P2's follow-up wave not repeated: both are in 205349.
- The bot's failure on the follow-up wave was unexplained. In 201647 it fell to the floor after its first jump and then jumped 59 times from there, at most to y 1.79, for a target at y 3.00, and never reached a ledge; in 200230 it climbed with 8 jumps. It was the bot's climbing, and no hit was possible.
- Corrected scripts had not run in a game: they ran in the closing runs.

Changes, all to tests and notes; the mod is unchanged: the follow-up wave is fought on the floor, the forged part runs for both players, the kill stage asks for a late hit refused from each player, the thief's room is held, and the "a local creation" copy is corrected.

#### History: the first run on `3FDE652656EC`

[194129](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261227-194129), with the DualSense off. 114 checks passed, 2 failed, both by the test and not the mod; personal saves unchanged, original plugins restored.

- **Fight.** 1,017 hits taken for P1 and 994 for P2, kills 15 and 6. The run said 32 failures, all `cleared`: the kill stage's second round adds enemies to a room the server has by then cleared, and the checker refused every hit there. The rule now allows such a hit only on the test's own `dev_` enemies (the players' games had not cleared the room, so those hits still pass the "once" rule). Judged again: 0 failures, and all 20 altered copies refused.
- **A hit on its way past the other player's kill: once.** P1's hit on `dev_0011` reached the server 150 ms after P2's kill, was refused as not alive and took no HP. None in P2's direction.
- **Repeated tick packet: once, P1 only**, refused as `late`, no HP taken. The other forged packets passed as in 184849.
- **The hit delayed past the kill failed to set up**: P1 hit no enemy after the room was entered again, so there was no dead enemy to report a hit on. The evidence for it is 184849, where it passed (`ServerHits.cs` has changed since only in comments), and the real case above. The stage was corrected, and ran for both players in 211312.
- **A reused record made again: not reached** in either game.

**The server cleared a room that neither player's game did: the test's own doing.** Room `ma_0101_C_02_01`: the server's game called `ClearContent` as its last enemy died; neither player's game did, although every wave the server also has (both of the room's, the thieves', `dev_wave_0001` and `dev_wave_0007`) was ended there. Disassembly: the clear (`MainState.Update`, `IsEndGenerateGroupAll`) wants every content wave ended; `UpdateWaveGenerate` ends a wave only once it runs, is popped and every record in it has state `End`. The test registers each added enemy in a player's game as a wave of its own (`dev_wave_0002` to `0006`, `0008` to `0012`), which the server never starts, so those never end. It is not the replaced-copy change: a record whose handle is cleared does count as alive until ended, but `Follow` ends it (server dead) or makes it again (server alive) in the next frames.

**Case c, same build: [195524](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261227-195524)**, 81 checks passed, personal saves unchanged, original plugins restored. All three games cleared `ma_0101_C_02_01` by fighting, with no forced death, and in each two characters had been given to a second enemy.

**Case h, parts `rest`: [200912](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261227-200912)**, 39 checks passed, 1 failed, personal saves unchanged, original plugins restored. The failed one is the test's timing: P1's game was in a scene of its own when the server changed rooms and followed 10 s later, and the thief had by then run off (13 s after appearing, as in step 05's 093828). The three thief checks it skipped hold on the record: the thief fled on the server, and in each player's game `ge_0101_A_11` was made once, ran `en_Thi0_esc` and ended once "because it was fled on the server".

**Case g, first run: [200230](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261227-200230)**, 19 passed, 3 failed, none by the mod. The part took HP from a player's copy by a developer command (`dev hurt`), which step 06 by design no longer reports to the server, so there was no sample with a hurt enemy (two failures). It now takes the HP on the server (`hit weaken`), which shows the server's HP reaching the copies. That a player's own loss of HP reaches the server is now case i's job, by real hits. The third: `waves2` uses the same room as `waves1`, so right after it the server cannot "move" there. What passed stays valid on this build: the copy made again after five departures, the follow-up wave (all four of its enemies died by two or three of P1's hits each, on the server and in both games), every list matching and all three games clear.

**Case g, second run: [201647](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261227-201647)**, parts `waves1`, `switch1`, `switch2`, `solo`; 59 passed, 11 failed, personal saves unchanged, original plugins restored. No failure shows a fault in the mod.

- `waves1` (2 failed): the bot could not climb to the follow-up wave and landed no hit on it, and the part fell back to a developer clear in P1's game. Such a clear is not told to the server, so P1's copies ended and were made again, as designed. The HP part passed.
- `switch1` (1 failed): an unfinished wave of the room before stayed listed in the Monster House, so the test waited for it and asked for a clear of a room already clear. The room's own two waves had ended in all three, and `Assert-Spawn.ps1` passed. The check now counts only the judged room's waves; judged again offline, it is clear.
- `switch2` (8 failed): **not judged**. `switch1` had already used the room. A part now refuses a room used earlier in the same launch with one plain failure.
- `solo` passed.

#### What changed before that run

- The kill stage now spawns six enemies, puts them on the floor in all three worlds (`dev hit move`) and makes one player's link 300 ms slow, P2's and P1's in turn (`move slow`). These are the player's real packets, held both ways and sent on in order, not forged ones. The driver now also keeps a held packet's reliable flag and order.
- A stale record (its actor given to a later enemy) is now left alone by the ended, removal and "still on its way out" paths of `ServerEnemies.Follow`, and made again if the server's enemy lives. The game's `GenerateEnemy` does nothing for a record that still holds a valid handle, so the handle is cleared before such a record is made again and when a later record takes the character. A record whose character has not appeared when it is made is taken over once it has. This changed the mod after the runs up to 184849, so the fight, the forged part and cases c, g and h ran on the new build. In case c, two characters went to a second enemy and both games cleared the room. Making a reused record again was not reached (case i counts it).

#### Not verified (step 06)

- Trap damage against enemies.
- A reused enemy record made again: not reached in any run.
- A link cut while a fire burns (a player whose link is lost waits without control until safe entry, S41).
- Where damage without an attack number came from: the server takes the sender's word.
- The case g refusal of a room already used in the same launch: tried outside a game only.
- The older two-game mode (by reading the code only: the new paths need a followed server).
- Two PCs.

## Enemy AI (v0.5.2-b)

**Disconnected character (S52).** Drop each client in turn with recorded HP and gear. Verify immediate disappearance and exclusion from targeting, collisions, damage, attacks and interactions. Check combat restrictions and outstanding loot under S26–27 against the native baseline.

Only the server decides enemy actions. Neither player's game runs its own.

1. Confirm the server and a solo game run enemy AI. On both connected clients, check that the original `EnemyController.UpdateEnemyThink` is skipped before the first update and during room changes.
2. In a test build, withhold enemy updates for at least one second while keeping the session connected. Record both games and each client's AI calls. Confirm the server keeps making decisions and neither client independently retargets or starts a new attack. Distinguish animation already in progress from a new decision.
3. Restore updates. Verify both clients follow the server again and compare IDs and HP after settling. Score visual smoothing separately. End the session and confirm local AI works again in solo play.
4. Targeting (D9): let each player approach alone. Both must attract enemies; the server's own Noah never does. Test equal distances, a hit pulling an enemy to the attacker, switching targets and losing a target.

Record the build and evidence. A role check alone does not verify a live packet gap.

For item 4 (step 08), seen while testing step 05 and not changed: in run 20261227-050807, 256 of 432 target switches came within 50 ms of the previous one. They came with the two distances nearly equal: of 250 quick switches in the `target` lines the distances differed by 0.03 in the middle and 0.31 at most. Both Noahs on one spot gives that, and so do opposite sides of the enemy at the same distance. The target is the nearest player at every choice, with nothing that holds it when the two distances are nearly equal.

**Known limit of step 05, ended by step 11 (hit reactions).** A hit flinches or throws back the enemy only in the attacker's game, while the server's enemy goes on unaffected. That copy is left alone until its reaction ends and then put at the server's place in one frame. In run 20261227-053029 P1's hits threw a rat (C_21) and the shooter (C_23) back in P1's game only: at 05:34:44.9 UTC they stood 4.8 and 4.1 units from the server's place and were placed back 4.80 and 4.33 units. The 0.84 units seen in shorter fights is not a maximum, and nor is the largest seen so far, 5.12 units (run 055723). A knock that ends in a stun does the same: only the game whose player hit sees its copy stunned, the server's enemy is not, so the partner sees it go on attacking. Step 11 has to make the stun the server's too.

## Hit reactions (v0.5.2-b)

The server decides whether an enemy hit by either player flinches, is knocked back or keeps attacking, and both games show the same reaction. Before the third copy a guest's hit only lowered the enemy's HP in the host's game, and hit reactions were never copied.

1. Hit the same enemy from P1, then from P2. In both windows, check that the enemy flinches or is knocked back the same way and its attack is interrupted in all three processes, not only in the attacker's game.
2. Check a boss and an enemy that does not flinch: neither game shows a reaction the server did not play.
3. Check brief invincibility after a hit, and the Treacherous Gloves' forced reaction on a back attack.
4. Let an enemy hit each player. The partner sees that Noah's hurt animation. Damage is applied once, in the hit player's own game.

Do not hook `CharacterBehaviour.OnReaction` to observe reactions: a logging hook on it crashed both games at the first hit.

## Animation, facing and visibility (v0.5.2-b)

Pretty much every animation one player sees must play the same way on the other player's screen, sent through the server. Film both windows and compare them frame by frame.

1. **Each Noah:** idle, running, jumping, attacks and combos, skills, hurt, falling, facing each way. A left-facing partner must never look turned away (fixed before the third copy; [Facing](PERSISTENT-SESSION.md#one-shared-world-what-each-game-shows-2026-12-13)). Verify downed and revived poses in v0.5.4-b.
2. **Lilliputs:** summons, attacks and skills on both screens.
3. **Enemies and bosses:** every action the server plays, including attacks, skills, hit reactions and deaths. Before the third copy only normal attacks and skills were copied.
4. **Visibility:** the other Noah hides and reappears cleanly on room changes and loads, as the same instance within a stage. The server's own Noah never appears on either screen.
5. **Skins:** each player appears in their own skin, including after a skin change (open before the third copy: the partner could appear in your skin).

## Server-only spawning (v0.5.2-b)

Only the server spawns enemies. Both players' games have their own spawning disabled and show what the server sends. There is no mirrored-spawning fallback: a failure is fixed on the server.

1. Test an ordinary wave, a flying enemy and a boss that summons additional enemies. Trigger each encounter from P1, then from P2, and inspect both games and the server log, including repeated summons.
2. Check that the server's own Noah never triggers a wave, and that a trigger spot outside the server's camera still works when a player walks into it.
3. Confirm one copy in each player's game per server enemy through each wave using the controlled checks below. Record spawn and removal events on all three processes. Equal counts alone can hide a missing enemy and a duplicate.
4. Verify movement, hits from both players, HP, deaths, loot and room clear. Check that each reward is granted once and that no leftover enemy in a player's game blocks the exit.
5. Record the build, evidence and outcome for each case. Repeat these checks after combat and run sync are integrated.

Judge movement by whether each player's game follows the correct enemy. Evaluate visual smoothness separately because network updates can arrive unevenly under either spawning model.

### Controlled replication checks

For the server beside both players' games, use the three-list comparison of [v0.5.2-b step 02](#v052-b-step-02-compare-the-three-enemy-lists). The commands below compare only two games in the older hosting mode, where a player's game runs the world.

Rebuild the test driver for every sandbox copy. With the encounter already running, use the first command after spawns settle, after each summon and after damage from each player. Use the second after the last death before leaving the room. Neither command launches games, starts bots or changes the spawning model.

```powershell
pwsh -NoProfile -File SpacewarTest/Scenarios/Test-Spawns.ps1 -ReplicationOnly
pwsh -NoProfile -File SpacewarTest/Scenarios/Test-Spawns.ps1 -ReplicationOnly -ExpectClear
```

Save the JSON for each checkpoint. Check the live ID list against the preceding snapshot to confirm new summons appear and killed enemies disappear. The live check requires at least one active, living enemy. The clear check requires zero in every process. Both require complete reports in the same known room, unique IDs and matching names and HP per ID. Missing IDs, extra copies in either player's game and mismatches block a pass. The reports are sequential, so repeat a sample taken during a transition after all processes settle. Investigate persistent differences. Missing evidence is inconclusive.

These snapshots cannot prove that the players' own spawning is disabled or capture every short-lived enemy. Use the spawn logs and gameplay checks above as well.

## Native revival and run endings (v0.5.3-b)

1. Record a solo baseline with and without a native extra life. Capture the activation prompt if present, `Continue` count, death and recovery states, and return to control. Use a [Revival perk or Resurrection Doll](PASSIVES-AND-SKILLS.md).
2. Repeat on P1 and P2 separately. Compare each player's own input, timing and extra-life consumption with solo play. The other player's count must stay unchanged. A pending or successful revival must never force results, rewards or a town transition.
3. Trace the observed `Dead` and `RunEnding` signals separately from the confirmed run outcome. Verify both players follow an actual clear or failure through results and town once. Record which native signal confirms the ending. Do not infer defeat from elapsed time. The server's own Noah never dies, revives or ends a run.

This milestone synchronizes the outcome. Spectating, leadership changes and the all-down rule are tested in v0.5.4-b.

## Shared loot (D4)

**Partly built before the third copy; rebuild on the server.** The existing chest code awards each pickup to the host or the guest (`ChestSync.cs`). On the third copy the server places chests and awards each pickup by player ID, so steps 1 and 2 test the rebuilt code, not only regressions. Step 3 is the remaining individual-rewards check. In every step, the server's own Noah never opens a chest or receives a drop. Use a separate row in the test results for each category, item ID and collection order. Record the build, both players' outcomes and supporting logs. Fix and retest missing or duplicate grants. Keep D4 open until every shared and individual category passes in the sandbox.

1. Open an unlocked normal, rare, super rare and large chest in the sandbox. Alternate who opens each chest. Compare the contents and placement IDs in both games and on the server using the item reports and chest logs.
2. Have both players attempt to collect the same drop. Check that only one player receives it and it disappears in both games. With two identical drops, confirm the second placement remains collectible.
3. List the item IDs for boss rewards, quest items and other key items. Record both players' inventories or progression before and after each grant. Test P1 first and P2 first wherever collection order applies. Verify each player receives their own reward once. Flag untested IDs for review.
4. Record locked chests and shops separately. An ordinary chest pass does not verify key spending or purchases. Whether in-run shop stock is shared is still open.

## Gold and passives (D10)

**S45, v0.5.2-b.** Disconnect each player in turn. Verify that only the remaining player earns new rewards. Verify personal delivery in v0.5.3-b. In v0.5.5-b, check that a waiting player remains ineligible and sharing resumes at safe entry without backfill.

For v0.5.2-b, run checks 1–4 with both players participating. The server counts every coin and referees the town chicken.

1. Kill enemies near each player in turn, including far from the server's own Noah. Every coin either player collects counts once, and each player gets half. The server's own Noah never collects or keeps gold.
2. Reach the town chicken with P1 first, then with P2 first, and with both at once. It pays out once, split 50/50.
3. Give the players different GoldUp values. Each player's bonus applies only to their own half. Check the no-hit chest bonus (+100 to each qualifying wearer, judged on their own hits) and the low-HP herb per player.
4. Wallets stay separate after the split. Starting keys, shop discounts and conversions use each player's own passives, never the server profile's.
5. Repeat with either player absent. For each 100 gold collected before bonuses, expect 50/50 before disconnect, 100/0 for the remaining player and the absent player during absence and while waiting, then 50/50 after safe re-entry in v0.5.5-b. Check the active player's own loot and boss rewards. In v0.5.3-b verify previously earned rewards arrive once and missed rewards are never backfilled.

## Player rewards (D3)

For v0.5.3-b, use isolated sandbox profiles with recorded starting balances and progression. Include a confirmed clear and a confirmed failure in the three consecutive run checks. Verify each player follows a confirmed clear while alive. The server's profile gains nothing.

1. Record what each player earned and the bonuses that apply to that player for the outcome. Use different bonuses where possible to detect swapped values.
2. Compare both results screens with the expected individual payouts. Check both players return to town.
3. Reload both profiles and compare each save with its own starting state and expected changes. Check that each payout was applied once, unrelated progress is intact, neither player's results overwrote the other's and the server never wrote to either save.

For v0.5.5-b, repeat with disconnections and crashes around the results screen. Verify recovery before and after a payout is saved, including a second reconnect. Record missing or duplicate rewards as failures.

## Downed players (v0.5.4-b)

Use isolated profiles. Capture phase logs, both cameras, the server log, wave IDs and enemy reports. Record the room and player state before and after each transition.

1. Repeat the [native revival checks](#native-revival-and-run-endings-v053-b). A player who self-revives keeps control without entering spectator mode, handing off leadership or receiving another revival for that fall at the next boss.
2. With no extra life left, down P1. Confirm P1 watches P2 and the server keeps the world running. Only the survivor draws aggro. Have P2 choose exits across multiple rooms without waiting for the spectator to gather or take a stone.
3. Trigger a wave by walking into it, then clear a wave that starts another wave. Verify the server processes each trigger once. Run the [replication checks](#controlled-replication-checks) for each wave and the boss. Confirm only the server runs enemy AI.
4. Clear the boss. Verify one revival, normal cameras and P1-led exits again. Repeat with only P2 down and confirm P1 keeps leading.
6. Under S12, S52 and S53, preserve downed state without a free revival. Verify that being downed alone never resets the encounter. Repeat with live return in v0.5.5-b.
5. Apply simultaneous lethal damage with zero, one and two players eligible for native revival. Wait for both outcomes. If one revives, that player leads while the other spectates. If both revive, both keep playing. Only if both remain down should a single shared defeat trigger results.

## Two-PC playtests and bugs

Before a major public release, play with another person on separate PCs. Verify the features in scope, including Steam discovery, invitations and recovery from real network interruptions when available. Keep anything the sandbox cannot exercise explicitly unverified until tested.

Record issues found during these sessions in the [roadmap Bugs section](https://deadslashs.github.io/little-noah-coop-roadmap/#bugs). Include the build, steps, expected behavior, what each player saw, open or resolved status and the retest result. Keep raw logs, save files and player identifiers private. Mark a report resolved after reproducing the scenario on a fixed build and confirming the fix. Keep sandbox failures with the relevant development task.

### v0.5.2-b step 07: apply damage and healing once

**28 December 2026.** Build: mod `96C05E9F3223`, test driver `AD8BF5A414D8`, launcher `9FC872DC09B7`, built on `0e57530d` (the DLL carries the commit, so the same source built after a commit has another hash). Seed 796719460.

**Change.** Each game tells the other what happened to its own Noah ([ServerHurt.cs](../NoahCoop/ServerHurt.cs), messages 29 and 30, protocol 13); the partner gets the game's own number, hit flash, sound, invincibility blinking and status effect; the server records a lethal hit and a revival on their own lines. Design in [PERSISTENT-SESSION.md](PERSISTENT-SESSION.md#damage-and-healing-of-a-player-v052-b-step-07). One fault of the mod found and fixed on the way: the server passed the new message on with its whole receive buffer and the partner dropped it.

**Test.** Sandbox case `j` ([DamageSandbox.ps1](../SpacewarTest/Scenarios/DamageSandbox.ps1), checker [Assert-Damage.ps1](../SpacewarTest/Scenarios/Assert-Damage.ps1), recorder `HurtAudit.cs`), parts by `NOAH_DMG_PARTS`: `strike`, `status`, `heal`, `lethal`, `solo`. Developer commands move and hold enemies and players and set HP; no command deals damage.

**Result, run [003114](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261228-003114)** (all parts, 18.7 min): 124 checks passed, 2 failed, personal saves unchanged, plugins restored. The 2 failed checks are three complaints of the checker's blinking rule: one blink recorded before the struck game had begun recording, two at a time when the other game was in town. With both cases excluded, the checker re-run offline on the recorded files of all four co-op parts gives no failure.

- **Strikes.** An enemy's own attack took HP from P1 twice and from P2 twice (`ge_0101_C_10`, a rat), each once, in the struck game only; one swing took HP from both. The partner's copy and the server reached the same HP: 1 to 137 ms to the partner (medians 33 to 66 by part), 0 to 135 ms to the server.
- **Hurt feedback on the partner's screen:** number, hit flash, pose, `damage` effect and blinking. Blinking started 93 to 137 ms and ended 86 to 164 ms after the struck game's.
- **Invincibility:** a second hit inside the window took nothing (once on each player), later hits did. From the hit to the end of the protection: co-op 1632 to 1682 ms, solo 1648 and 1666 ms.
- **Status:** a burn from `ChrGag0_E` ticked 4 times on each player and ended; the effect showed on the partner's copy and ended with it.
- **Healing:** a herb (`idr0001`) healed 30 to 70 and 90 to 100, never above the most HP, and the partner and server followed.
- **Lethal hit:** recorded once for each player with enemy, amount, HP and room. With the extra life `acc_0630` P2's record shows the lethal hit and then the revival, and the server's run went on in its room. P2 kept being attacked after P1 fell.
- **Refused or dropped** (both players each): the same message again, a message for the other player's Noah and a hit from the previous room are refused by the server; a number more than a second late is not shown. **By design not refused:** a lethal hit or a revival of the same run that arrives after its room was left. It is still recorded, marked "the server has left it", so that the history of the run is complete.
- **Solo:** 3 hits taken, herb 30 to 70, no messages.
- **The checker fails** 12 altered copies of the records (hit also on the partner's copy, taken twice, HP change not told, no number, no flash, no blinking, partner or server HP unchanged, never judged, number dropped, loss inside the protection, false lethal) and passes an untouched one.

**The step, sentence by sentence.** Unless said otherwise the build is mod `96C05E9F3223`, driver `AD8BF5A414D8`.

| Sentence | Proven by | Not reached |
|---|---|---|
| "Compare server enemy HP with both screens after alternating and simultaneous hits." | Offline, records of run [211312](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261227-211312) (step 06, mod `3FDE652656EC`); the condition is below. Step 07 changed nothing in how enemy hits are counted | Not measured again on step 07's build |
| "Let an enemy strike each Noah in turn." | Run [003114](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261228-003114), `strike`: a rat's own attack, P1 twice, P2 twice, one swing on both | Enemies and players were put in place by developer commands |
| "Apply player damage once in the struck player's own game." | [003114](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261228-003114): all co-op parts; offline, 44 changes of HP on the two Noahs (hits, ticks, heals), none on a partner's copy, none without a message, all accepted by the server. A forged repeat, wrong player, previous room and late number are refused or dropped | Several hits on one player within half a second (no two were that close); a lost or reordered network |
| "Show matching party HP and hurt feedback to the partner." | [003114](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261228-003114): the partner's HP right in the 41 cases where both were in one room, 1 to 137 ms later (the other three: P2 elsewhere, dropped as `another_room`); number, flash, pose, `damage` effect and blinking | Whether it looks right to a person |
| "Check healing, brief invincibility and status expiry." | [003114](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261228-003114): herb `idr0001`, never above the most HP; protection 1632 to 1682 ms (solo 1648, 1666); a burn of 4 ticks on each player that ends on both screens. [005518](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261228-005518): a clearing accessory healed both, 40 to 50 | Poison or any other status; a status that stage 1 gives without a developer placing the enemy (`ChrGag0_E` was placed); a status from a trap; heal on kill and `HealUp` (no source found); the potion button (this save carries none) |
| "Record lethal hits separately from run outcomes." | [003114](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261228-003114): one `lethal hit` line for each player with enemy, amount, HP, room and time; one `revived` line after P2's, the extra life from the accessory `acc_0630` given by a developer command; the server's run stayed in its room and P2 was attacked on | A lethal fall, trap or status tick; where enemies aim between the death and the removal of the character |
| "Native revival and results follow in v0.5.3-b, downed players in v0.5.4-b." | Nothing changed there; what happens is under findings | A revival's and a results screen's look |

Also not reached anywhere: traps and falls against a player, critical hits on a player (none carried the mark), two PCs.

**Targeted regressions** for what everyone uses (the movement message carries the pictures, the protocol number is 13): `-Part Move` [010208](../SpacewarTest/Evidence/v0.5.1-b-move/20261228-010208), 36 checks passed; `-Part Access` [010749](../SpacewarTest/Evidence/v0.5.1-b-access/20261228-010749), 38 checks passed. Both on the same build

**Findings, nothing changed.**

- **Heal on clear works natively solo; in co-op it waits for the room clear reaching the players' games (step 12).** With the accessory `acc_0600` and 40 HP, a clear gave 50 to both players in run [005518](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261228-005518), where their games cleared the room, and left both at 40 in run [003114](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261228-003114), where only the server recorded the clear (`event=clear`, `ClearContent`) and P1's and P2's games recorded none before the room was left. Not a healing fault.
- **After a death without an extra life** the fallen player's own game is in town 3 s later with full HP, and the server removes that character about 12 s after the hit ("its player is not in this room"). P2 plays on. Revival and results are v0.5.3-b, downed players v0.5.4-b.
- **Heal on kill and raised healing have no source to test with.** No accessory and no passive in the game's tables has an effect of type `DefeatHeal` or `HealUp` (both looked up in run [005518](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261228-005518)). The game's code for heal on kill (`BattleCharaData.OnDefeatChara`) heals the Noah it is called on, by chance; who it is called on when the partner kills was not established. Other sources than those two tables, if any, were not looked at.

**Open for step 12 (match clear state), which owns room clears.** Why a player's game sometimes does not clear a room the server has cleared is not known. In run 003114 every wave of the room had ended in P1's and P2's records (`wv_0101_C_02_01`, `_02`, `_Thi` and the test's `dev_wave_0001`, `0004`, `0005`) and neither game cleared; in run 005518, with one test wave (`dev_wave_0001`), both did. The test-added waves are the likely difference (compare step 06, run 194129: waves the server never starts) but that is not shown; in run 195524, case `c`, all three games cleared a room by fighting. To settle it: a room no `dev` enemy was ever added to in that launch, the last enemy killed by a real hit, and the moment each of the three games clears. Nothing about the room clear was changed in step 07.

**First sentence of the step (server enemy HP against both screens), offline from run [211312](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261227-211312), fight records.** The condition: only samples taken at least 600 ms after the last change of that enemy's server HP and at least 600 ms after that game's own last hit on it, not within 100 ms before the next change, not within 2 s of the test's `weaken` or `tough`, living enemies only. 367 samples of P1 and 345 of P2 (72 and 57 after both players had hit within 8 s): none differs. Without the two exclusions for the game's own hits and the test's settings, P2 has 9 that differ at 600 ms; three of them are one instant (1798406166366), where the test's refill to 30000 had reached the server and P2's copy still showed 20.

**Runs.** "Jobs" is the engine's two graphics job settings in `LittleNoah_Data\boot.config` of the two playable test copies (the game ships with them on). GPU figures were not taken at the first three starts.

| Run | Local start | Jobs | Lost to the driver | What happened |
|---|---|---|---|---|
| [222528](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261227-222528) | 01:25 | on | no | FAIL: the test driver did not register the new `dev dmg` command (fixed) |
| [223822](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261227-223822) | 01:38 | on | yes | `nvlddmkm` 153 |
| [224010](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261227-224010) | 01:40 | on | yes | `LittleNoah.exe` then crashed in `UnityPlayer.dll` (offset d9bd30, 01:40:52) |
| [225758](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261227-225758) | 01:57 | on | yes | GPU 28 %, 7,446 MiB used, 16,877 MiB free; Path of Exile and DS4Windows running. The game saw a "DualSense Wireless Controller" behind DS4Windows' Xbox pad, and started |
| [230331](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261227-230331) | 02:03 | off | no | P1's game crashed while starting (`UnityPlayer.dll`, `c0000005`, offset 40b1d0); last Player.log line a failed d3d11 texture view (80070057). GPU 0 %, 2,526 MiB used. DualSense seen |
| [230523](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261227-230523) | 02:05 | off | no | the same crash, same offset. GPU 30 %, 5,950 MiB used |
| [230846](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261227-230846) | 02:08 | on | no | the same crash, same offset, with the game as shipped. GPU 23 %, 6,415 MiB used |
| [231159](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261227-231159) | 02:11 | on | no | the same crash, same offset |
| [232016](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261227-232016) | 02:20 | on | no | first run into the fight: the strikes were tried in a cleared room, where the game takes no HP from a Noah |
| [232638](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261227-232638) | 02:26 | on | no | 55 checks passed, 19 failed; mod `1DE7C1037043` |
| [234636](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261227-234636) | 02:46 | on | no | 29 passed, 1 failed: a slip of the test; the strikes passed |
| [235154](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261227-235154) | 02:51 | on | no | 120 passed, 8 failed: blinking and status pictures missing on the partner (added after it) |
| [001351](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261228-001351) | 03:13 | on | no | stopped: stronger enemies the test had left in the room killed both players; showed the blinking ending 0.6 s late (fixed) |
| [003114](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261228-003114) | 03:31 | on | no | the result above |
| [005144](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261228-005144) | 03:51 | on | yes | `heal,solo` only: `nvlddmkm` 153 before the fight |
| [005518](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261228-005518) | 03:55 | on | no | `heal,solo` only: VERIFIED, 36 checks passed, 0 failed |

**Graphics jobs: tried and dropped.** The first two starts with them off crashed at offset 40b1d0, and the next two as shipped crashed the same way, so the setting is not the cause of that crash. It was never tried on a start that got as far as play. The trial's code was taken out again; the copies are as shipped.

**The starting crash.** A lead, not proof: in all four crashed starts the last line of P1's trace is "A real controller is left out: DualSense Wireless Controller" less than 2 s before the crash, and every start since the controller was turned off has worked. Offset 40b1d0 is in the Windows event log only since 02:03 on 28 December (four starts). The mod and driver builds are those of 225758, which reached the town at 01:59 with the same two pads. What changed is not known.

**Base rate of lost runs.** Since 26 December 17:00, among runs with a game trace and before tonight's step 07 runs: 8 of 89 have `LOST` in their steps.log. Of the 16 step 07 runs above, 4 were lost to the driver.

**Not verified.** What the table's right column lists; a disconnect during a status.

#### Outside review of `fc1c7fc0`

**28 December 2026: accepted at 100 %, two minor points, both corrected the same day without a new run.**

- **Messages from the previous room.** The roadmap said that all of them are refused. A lethal hit and a revival are kept on purpose ([ServerHurt.cs](../NoahCoop/ServerHurt.cs), `ofRun`); the roadmap and the result above now say so. The code is unchanged. That a late one is kept is read from the code: no run delayed one past a room change.
- **One swing on both players.** The check accepted any two losses within 500 ms. It now asks that both name the same enemy and fall in the same attack of that enemy in the server's record (`Test-NoahOneSwing` in [Assert-Damage.ps1](../SpacewarTest/Scenarios/Assert-Damage.ps1)). Judged again offline on run [003114](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261228-003114), part `strike`: two swings hit both players, from attacks of `ge_0101_C_10` that the server started at 1798418108309 and 1798418123710, with the losses 7 and 3 ms apart. The other 61 of the 63 pairs of a P1 loss and a P2 loss are told apart (38 two enemies, 23 two attacks). Four altered copies are refused for their own reason and the untouched one passes. The changed script has not run in a game yet; it does with the next run of case `j`.

### v0.5.2-b step 08: target switches and the pull on hit

**28 December 2026.** Built on `4c3b1500`; protocol 13 unchanged. Build of the runs that close the step: mod `D4D1BFF0E11C`, test driver `8D0D2512D976`, launcher `3A52A43710A8`.

**Change.** Only the server's choice of target changed ([ServerEnemyAi.cs](../NoahCoop/ServerEnemyAi.cs), one line in [ServerHits.cs](../NoahCoop/ServerHits.cs)).

- An enemy goes for the player who has done the more damage to it in the last 3 s: hits of the player's own attack, companion or accessory and ticks of their statuses, each by the HP really taken off.
- The one it goes for keeps it until the other has done more than 25 % more in that time, or until the holder has no such damage left. A pull takes it from the other player at most once a second.
- Without damage it keeps its target until the other player is more than 0.5 closer.
- A target that is dead, gone or in another room is dropped at once, with what it dealt.

**Decisions on the way, 28 December.** The first build gave the enemy to the newest attacker; the user decided for the one who does more damage, and then that burning counts by the damage it does (it did not count at first). The 25 % keeps two players who hit about equally from swapping the enemy every second: replaying the accepted hits and ticks of 14 enemies that two players had hit (mostly the bot fight of run [211312](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261227-211312), so one kind of play) gives these switches:

| Lead the other needs | Switches by pull | Less than 2 s apart | The weaker one stays the target at most |
|---|---|---|---|
| 0 % | 213 | 103 | 1.0 s |
| 10 % | 184 | 70 | 1.1 s |
| 25 % | 156 | 41 | 1.4 s |
| 50 % | 125 | 17 | 1.8 s |

**Test.** The checker ([Assert-Aim.ps1](../SpacewarTest/Scenarios/Assert-Aim.ps1)) works out from the recorded distances, hits, ticks and times whom each enemy has to go for, reads nothing the mod says about why, and has to refuse altered copies of the records, each for its own reason. It judges two runs:

- **Two attackers and fire:** the fight of sandbox case `i` ([HitSandbox.ps1](../SpacewarTest/Scenarios/HitSandbox.ps1), part `fight`): both bots hit the same enemies for minutes with the exploding accessory and the one that raises the chance of fire.
- **One thing at a time:** sandbox case `k` ([TargetSandbox.ps1](../SpacewarTest/Scenarios/TargetSandbox.ps1)), one rat with much HP; players and enemy are placed with developer commands, every hit is a player's own attack.

**The fight**, run [074732](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261228-074732): 33 enemies, 16,071 choices judged, 0 against the rule (offline, with the two judge faults below fixed). Every accepted hit counted once.

| Situation | How often |
|---|---|
| P1 had done more while both hit, and got or kept the enemy | 484 |
| P2 the same | 577 |
| P1 took the enemy because P2's damage ran out | 30 |
| P2 the same, from P1 | 41 |
| Fire alone held an enemy (records, 0.1 s apart) | 418 |
| Real hits outdid a fire | 5 |
| Changes of target by a pull; the closest two of one enemy | 151; 999 ms |

The run itself ended FAIL on two faults of the judges, neither of the game. The target judge tried only 2.9 and 3.1 s inside its 0.1 s allowance for a hit's end; in 3 moments a hit was 3.001 to 3.008 s old and only the lengths between gave the right sum (105 to 77, 15 to 10, 70 to 54). It now tries every length at which what counts changes. The hit matcher of step 06 met a second, empty touch of one impact (no damage called) on a copy made again just after its killing hit, and called 2 hits uncounted; it now takes the impact that called damage, and a second impact with damage still fails (one more altered copy). Both judges pass the saved records, and the hit matcher still passes run [211312](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261227-211312).

**Case `k`, the closing run** is run [081131](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261228-081131): all parts on the closing build, 69 checks passed, 1 failed, saves unchanged, plugins restored, stopped cleanly. No wrong target. Every altered copy that case `k` has material for was refused.

| Part | What it shows | Outcome |
|---|---|---|
| `pull` | each player, 1.5 units farther off than the other, hits 3 times | passed; 6 pulls and 6 returns |
| `near` | the distances are swapped, the enemy approached from each side, ties | passed; the enemy kept its target beside a slightly nearer player in 167 records |
| `moving` | a player walks past the other | **1 check failed on a count, not on a target**: the enemy kept its target beside a slightly nearer player in 11 records (about 1.1 s) where the test asked for 20 ([071108](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261228-071108) had exactly 20 and passed). The holding itself is shown by `near` of the same run. The minimum was then set to 5 records, what the part has to show at all, since how long walking players stay that close depends on timing; a held target against the rule still fails. Not rerun |
| `chase` | the player who pulled walks away | target checks passed; P2 9 units off: the enemy was 8.5 from them when the pull ended; P1 9.66 off: 9.66 |
| `attacks` | the enemy acts: whom each attack starts at and which way it faces, server and both games | passed: 10 attacks (5 left, 5 right), 5 at each player, facing the same side everywhere |
| `gone` | the target dies; then the link of a player who has pulled is cut | passed: the other player was taken 0 ms after the target was gone (2 times) |

**The step, sentence by sentence.**

| Sentence | Proven by | Not reached |
|---|---|---|
| "Have enemies pursue the nearest living participant. A hit briefly draws attention to the attacker." | `k`: `near`, `moving`, `pull`, `gone`; the fight of 074732 | Bosses (step 13) |
| "Swap distances, approach from opposite sides, test ties and remove the current target. Match target IDs and attack direction on both screens." | `k`: `near`, `attacks`, `gone`; offline, the old code's records are refused (run [050807](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261227-050807)) | A target leaving the room is covered only by the cut link |
| "Measure the pull duration and return to nearest-player targeting. Keep the tuning question visible until playtesting settles it." | Below | The playtest |

**Pull time, measured** (run [081131](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261228-081131), `pull`, against the server's record): from a hit to the enemy turning to the attacker 0 to 1 ms (6 times); from the last hit to the enemy turning back to the nearer player 3000 to 3002 ms (6 times). The player who pulled stood 1.5 units farther off than the other. In the fight, where hits of both overlap, the returns were 3.2 to 3.5 s after the last hit (3 times).

**Tuning values, open until a playtest:**

- **How long damage counts: 3 s** in the code; the other candidate is about 6 s. Measured offline from the server's `action` lines of 73 record files of 27 and 28 December, from one attack start of an enemy to its next: rat 6.1 s in the middle (half of them 5.6 to 7.8, n 1037), `ChrGag0` 5.4 (4.7 to 6.2, n 465), `ChrVgl0` 6.0 (n 67), `ChrBlc0` 4.7 (n 51), `ChrMal0` 4.0 (n 14), `ChrHtm0` 4.4 (n 14). Hardly any came within 3 s (only `ChrHtm0`, 5 of 14). So with 3 s a single hit decides whom the next attack goes at in roughly half the cases (3 of about 6 s, if the hit falls at any time in between: an estimate, not measured), with 6 s nearly always. Several hits in a row keep the pull up in both. The ordinary fights of runs [195524](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261227-195524) and [211312](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261227-211312) agree for rats (5.5 to 9.3 s, about 5.9 in the middle, none within 3 s; only about a dozen usable gaps).
- **The lead of 25 %**, the **second** between two takeovers, and the **margin of 0.5** in distance.

**Also seen.**

- An enemy finishes a skill already running at its old target; the next one goes at the new one. Attacks faced their target in the server and both games. The rat's charge (`en_Rat0_atk01`) did not turn 1 time in 10 on each side, identically everywhere; solo records show the same (about 19 of 52 sightings, at one sample a second), so it is the game's own.
- A rat walks about 0.3 units a second, so within a 3 s pull it barely gets closer to a puller far away. In the chase measurement of runs [060811](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261228-060811) and [081131](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261228-081131) the player who had pulled walked off: when the pull ended the enemy was still 8.5 units from P2, who had got 9 away, and 9.66 from P1, who had got 9.66 away. Movement is a measurement here, not a pass rule.
- Offline, with the margin of 0.5 and no hits, the longest time a farther player stayed the target was 33.6 s (run [085603](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261227-085603), enemy 19.1). Both players stood still then, and the other was never more than 0.38 nearer.
- Only one enemy kind in the game's data moves before it thinks (`AI_Kma0_01_Uq`).
- An enemy that is looking for someone goes for the nearest player only and does not ask whether it can see the other (seen in run [091522](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261227-091522), enemy 20.1, 3 s). The user accepted this.
- A staged series of hits, one player then the other doing more, was tried in case `k` and dropped: each swing walks the character about 0.3 units forward, so after 3 or 4 it had passed the enemy. The fight above is where two attackers are judged.
- **A fault found by the enemy-behaviour run and fixed:** an enemy that was dead but still falling changed its target every frame (run [061526](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261228-061526); run [062615](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261228-062615) VERIFIED after the fix).

**For later steps.**

- **Step 09 (link loss):** a player who goes silent counts as gone only after 2 s, so an enemy can keep such a target for up to that long.
- **Step 10 (shared pause):** the pull runs on real time, so it runs out during a shared pause. Safety pauses while a player is under attack are that step's question too.
- **Whom an enemy can notice:** decided as built (nearest player only, no sight rule); nothing open.

**Targeted regressions**, because the choice of target, the record of enemy behaviour and rule 14 changed.

- Enemy behaviour (case `h`, part `fight`): run [062615](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261228-062615) VERIFIED, 66 passed (newest-attacker rule). On the damage rule, run [070001](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261228-070001): 47 passed, 2 failed, not repeated. Rule 14 failed because the test did not hand the checker the hit records; judged again from the saved records it has 0 failures. Rule 1 failed on a 3.07 s gap in all three recordings: Windows corrected the PC's clock by 2.07 s in the middle of it (System log, 10:07:31).
- Ordinary combat (case `c`): run [063643](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261228-063643) VERIFIED, 81 passed. Not repeated after the damage rule: how a hit is judged did not change.
- Validation of hits (step 06): the fight of run [074732](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261228-074732) on the final build, every hit of both players counted once.
- Strikes (case `j`, part `strike`): run [064241](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261228-064241), 80 passed, 2 failed. The shared-swing check of step 07's review passed live for the first time (one attack of `ge_0101_C_10`, the two losses 6 ms apart). The 2 failures: no second swing fell into the protection in this run; shown in [003114](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261228-003114).

**Runs.**

| Run | Local start | Lost to the driver | What happened |
|---|---|---|---|
| [054848](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261228-054848) | 08:48 | no | FAIL, 35 passed, 3 failed: the test waited for a cut link's control to come back, and two altered copies were not refused; newest-attacker rule |
| [060054](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261228-060054) | 09:00 | yes | |
| [060541](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261228-060541) | 09:05 | yes | |
| [060811](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261228-060811) | 09:08 | no | FAIL, 41 passed, 3 failed: two expectations of how far an enemy walks, and the stop refused in an uncleared room; every target check passed |
| [061526](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261228-061526) | 09:15 | no | case `h`: FAIL, the fault above |
| [062615](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261228-062615) | 09:26 | no | case `h`: VERIFIED |
| [063643](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261228-063643) | 09:36 | no | case `c`: VERIFIED |
| [064241](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261228-064241) | 09:42 | no | case `j` `strike`: FAIL, the two chance misses above |
| [070001](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261228-070001) | 10:00 | no | case `h`: FAIL, see above |
| [071108](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261228-071108) | 10:11 | no | case `k`, then with staged two-player hits and fire: FAIL, 81 passed, 8 failed, all of the test itself; no wrong target |
| [073035](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261228-073035) | 10:30 | no | case `k`, ended after `pull`: FAIL, 27 passed; two staged situations did not happen (the walking characters); no wrong target |
| [074732](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261228-074732) | 10:47 | no | case `i`, `fight`: FAIL, 121 passed, 2 failed, both judge faults above; the result above |
| [081131](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261228-081131) | 11:11 | no | case `k`, closing run: FAIL, 69 passed, 1 failed, the count in `moving` |

**Last checks, after the runs.** The target checker over every kept record of case `k`, the fight of 074732 and case `h` of 070001: 0 choices against the rule, except 1 in the `pull` record of 054848, made by the newest-attacker build, at the one moment the newest attacker had done less. The hit matcher over the fights of 211312 and 074732: 0 failures, 21 altered copies refused. Rule 14 over the case `h` records of 062615 and 070001: 0 failures. A clean build of the mod and the test driver gives the hashes of the closing runs (`D4D1BFF0E11C`, `8D0D2512D976`).

#### Not verified (step 08)

- Bosses (step 13). Poison and statuses other than fire. An enemy that leaves the room with its target.
- A tick is told by the game of the player whose status it is, and the server takes its word (the known limit of step 06).
- A shared pause, two PCs, and how it feels: the tuning values wait for a playtest.
- The stronger-player and fire situations come from bot fights, one kind of play.

### v0.5.2-b step 09: remove a disconnected fighter

**Result (28 December 2026): sandbox VERIFIED** on `NoahCoop.dll` `F5EEFE071FE9`, `NoahTestDriver.dll` `814C48AAF8A0` and launcher `B6F327BC9CB8`, in run [094341](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261228-094341) (62 checks passed, 0 failed, 0 errors across all three logs, saves unchanged, plugins restored). Rules: S12, S32, S51, S52, D5.

**What changed.**

- **Immediate disappearance on the remaining player's screen** ([ServerRoute.cs](../NoahCoop/ServerRoute.cs), [PlayerLink.cs](../NoahCoop/PlayerLink.cs), [PlayerLook.cs](../NoahCoop/PlayerLook.cs), [SecondPlayer.cs](../NoahCoop/SecondPlayer.cs)): `RouteLink` tracks active participants (`TakesPart`) from `N S 1 8` (`players=...`) and calls `PlayerLink.Exclude` immediately when the other player leaves play, hiding the remote Noah, disabling its `EnemyHpGauge` (`HideGauge`), releasing its Lilliputs and clearing its effects without waiting for the 2 s movement timeout. In-flight movement, look and hurt packets (`14`, `17`, `30`) from a non-participating slot are dropped.
- **Stop outgoing combat traffic on link loss** ([ServerHurt.cs](../NoahCoop/ServerHurt.cs), [RemoteEffects.cs](../NoahCoop/RemoteEffects.cs), [ServerEncounters.cs](../NoahCoop/ServerEncounters.cs), [ServerEnemies.cs](../NoahCoop/ServerEnemies.cs)): `RouteLink.Cut` stops outgoing hurt, effect and switch reports on the disconnected game, and `ServerEnemies.Forget` also clears `EnemyPuppet`.
- **Explicit server-side rejection & immediate collider cleanup** ([ServerSlots.cs](../NoahCoop/ServerSlots.cs), [ServerLinks.cs](../NoahCoop/ServerLinks.cs), [ServerHits.cs](../NoahCoop/ServerHits.cs), [ServerHurt.cs](../NoahCoop/ServerHurt.cs), [ServerEncounters.cs](../NoahCoop/ServerEncounters.cs), [ServerPlayers.cs](../NoahCoop/ServerPlayers.cs)): `RemoveCharacter` disables stand-in colliders and rigidbodies before `DeactiveChara`. Gameplay packets arriving while `Holder` is null are classified (`link lost`, `waiting`, `link closed`, `not taking part`), rate-limited in the server log, counted in `Refused`, and recorded via `Judged` / `HurtJudged`.

**Test.** Sandbox case `l` ([DisconnectSandbox.ps1](../SpacewarTest/Scenarios/DisconnectSandbox.ps1)), judged by [Assert-Disconnect.ps1](../SpacewarTest/Scenarios/Assert-Disconnect.ps1) with altered-copy negative controls for every rule (`steam`: 4 controls; `drop-p2` and `drop-p1`: 10 controls each; 24 altered copies refused in run [094341](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261228-094341)). Command: `run-test.ps1 -Part Sandbox -Cases l -Seed 796719460` (room `ma_0101_C_02_01`).

| Part | What it shows | Outcome (run [094341](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261228-094341)) |
|---|---|---|
| `steam` | real server Steam login outage during live combat (`failsteam logoff` + `refuse 50`, ~22 s) with working gameplay links (S32) | passed: 0 drops, `part1=True part2=True leader=1`, both visible (`othermodel=Pfb_ChrNoa0(Clone)`), both targeted (`aimP1=80`, `aimP2=173`), both landed accepted damaging hits (`hitsP1=1`, `hitsP2=1`), unauthenticated hello declined while Steam away, Steam reconnected without restart |
| `drop-p2` | P2 drops mid-attack (`link cut 12` -> `Lost` -> `link late` -> `Waiting`); exact HP & gear snapshot (`dev gear`: `70/140`, skin, 4 Lilliputs, `acc_0010`, `icr0001`) | passed: server `p2=none`, `kept2=True`, `leader=1`; P1 `othermodel=none gauge=none made=0 colliders=0 noahs=1 looping=0`; P2 paused (`dt=0.0000`, `SystemMenu`); late hit refused (`link_lost`), waiting hit/hurt/encounter/movement refused (`waiting`); exact HP (`70/140`, no free heal) & gear preserved on P2 and server; P1 kept fighting (`aimAfter=243`, `aimDropped=0`, `attacksAtDropped=0`, `acceptedDropped=0`, `remainingHits=2`) |
| `drop-p1` | P1 drops mid-attack while traffic keeps flowing (`link mute on` -> `Lost` -> `Waiting` -> `link cut on` 10 s expiry -> `link_closed`); exact HP & gear snapshot (`dev gear`: `70/140`, skin, 4 Lilliputs, `acc_0010`, `icr0001`, `110` mana) | passed: P2 excluded P1 immediately on `TellAll` (`[players] P1 is excluded: no longer taking part`) and took lead (`leader=2`, `"The host lost connection. You lead for now."`); server `p1=none`, `kept1=True`; P2 `othermodel=none gauge=none made=0 colliders=0 noahs=1 looping=0`; P1 paused; hits refused across all three states (`link_lost`, `waiting`, `link_closed`), waiting hurt/encounter/start refused; exact HP (`70/140`) & gear preserved; P2 kept fighting (`aimAfter=661`, `aimDropped=0`, `attacksAtDropped=0`, `acceptedDropped=0`), finished wave 1 (enemy lowered to 20 HP after the tanking phase), spawned and cleared wave 2 at normal HP, and cleared the room alone (`cleared=1`) |

**Targeted regressions** on the closing build (`NoahCoop.dll` `F5EEFE071FE9`, `NoahTestDriver.dll` `814C48AAF8A0`, launcher `B6F327BC9CB8`), for the touched link, routing, partner-display and combat paths:

- Link loss, town & run recovery, crashes and exits (`-Part Link`): run [095437](../SpacewarTest/Evidence/v0.5.1-b-link/20261228-095437) VERIFIED, 37 passed, 0 failed, 0 errors, saves unchanged.
- Ordinary two-player combat (`-Part Sandbox -Cases c -Seed 796719460`): run [100122](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261228-100122) VERIFIED, 81 passed, 0 failed, 0 errors, saves unchanged.
- Not repeated: `ServerEnemyAi.cs` was not modified in step 09; Step 08's `case k` and `case h` results remain valid.

**Runs.**

| Run | Local start | Lost to the driver | What happened |
|---|---|---|---|
| [092449](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261228-092449) | 12:24 | no | case `l`, first run: FAIL, 42 passed, 2 failed — both test-script bugs (`@(Since ...)` double-wrapped empty array to count 1 in `steam`, and `Wait-Links` regex omitted `lost1=False` though P1 had already reconnected as waiting); 0 mod errors |
| [093446](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261228-093446) | 12:34 | no | case `l`, second run: FAIL, 61 passed, 1 failed — P2 killed wave 1 so wave 2 spawned 4 enemies still at `hit tough 30000`; 0 mod errors |
| [094341](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261228-094341) | 12:43 | no | case `l`, closing run: **VERIFIED**, 62 passed, 0 failed |
| [095235](../SpacewarTest/Evidence/v0.5.1-b-link/20261228-095235) | 12:52 | yes | `-Part Link`: LOST (`nvlddmkm` 153 at 12:53:09); left `NoahCoop-host.txt` |
| [095353](../SpacewarTest/Evidence/v0.5.1-b-link/20261228-095353) | 12:53 | no | `-Part Link`: FAIL at startup precheck due to leftover `NoahCoop-host.txt` from 095235 (cleaned by finally) |
| [095437](../SpacewarTest/Evidence/v0.5.1-b-link/20261228-095437) | 12:54 | no | `-Part Link` regression: **VERIFIED**, 37 passed, 0 failed |
| [100122](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261228-100122) | 13:01 | no | `-Part Sandbox -Cases c` regression: **VERIFIED**, 81 passed, 0 failed |

#### Not verified (step 09)

- Nonzero gold and potion counts on disconnect (both players had `0` gold and `0` potions, and P2 had `0` mana, in the closing run). Note also that `DisconnectSandbox.ps1` waits 250 ms after observing link loss before setting its checker cutoff; manual inspection of the server log from the detection timestamp confirmed 0 invalid targets, attacks, or accepted hits in that window.
- Live return into an active run and restoring the disconnected player's state on safe return (v0.5.5-b).
- Downed-state preservation on disconnect and no free revival from downed (v0.5.4-b).
- Both players disconnecting / last active player disconnecting encounter reset (S47, S53; v0.5.5-b).
- Boss fights (step 13) and real two-PC latency / real network drops (v0.5.6-b).

### v0.5.2-b step 10: check safety pauses under attack

**Result (28 December 2026): sandbox VERIFIED** on `NoahCoop.dll` `7049D3193F91`, `NoahTestDriver.dll` `4FC396EE8731` and launcher `0E51C6B88E32`, in run [163655](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261228-163655) (30 checks passed, 0 failed, 34/34 altered-copy controls refused, 0 errors across all three logs, saves unchanged, plugins restored). Rules: S07, S17, S38, S39.

**What changed.**

- **Immediate pause and hold transitions** ([ServerMode.cs](../NoahCoop/ServerMode.cs), [ServerReadiness.cs](../NoahCoop/ServerReadiness.cs)): added `ServerMode.CombatHeld` covering shared pauses, empty-session freezes, failed-save holds and retries, unknown blocking menus, other server holds, and `GameStateType.Menu`. Added `UrgentPause` to bypass the 0.5 s `Tick()` throttle when a shared pause, failed-save hold, empty freeze, or unknown menu begins or ends, running `HoldClocks()`, `FollowVotes()`, and `SayWaits()` on the same frame. `ClosePrompts()` now inspects open menus immediately so unknown windows that leave time running (`TutorialMenu` with `bDisableTimeStop == true`) stop world clocks in ~24–33 ms instead of waiting ~1.5 s, while keeping the 1 s grace period before closing known tutorial prompts.
- **No unfrozen combat gap during failed-save retries** ([ServerReadiness.cs](../NoahCoop/ServerReadiness.cs)): `HoldClocks()` now also stops `TimeManager` (`TimeGroup.Window, 0`) while `savePaused || saveRetrying`, closing the 2–8 s window where the server previously lifted `SystemMenu` to retry a locked checkpoint save while enemies could still act.
- **Combat-time clock for damage pull and attack ages** ([ServerEnemyAi.cs](../NoahCoop/ServerEnemyAi.cs), [ServerSlots.cs](../NoahCoop/ServerSlots.cs)): added `CombatTime()`, ticked each frame from `ServerSlots.Tick()` and gated on `!ServerMode.CombatHeld`, so the 3 s damage pull and mid-swing attack ages pause across shared pauses and safety holds while keeping exact 3.00 s timing in live play. `Routine(EnemyController)` also returns `false` immediately while `ServerMode.CombatHeld`.
- **Clean stale-skill cancellation across personal menus (review follow-up)** ([NativeSkill.cs](../NoahCoop/NativeSkill.cs), [ServerEnemyAi.cs](../NoahCoop/ServerEnemyAi.cs), [LinkHold.cs](../NoahCoop/LinkHold.cs), [EnemyPuppet.cs](../NoahCoop/EnemyPuppet.cs)): review of run [155811](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261228-155811) found that opening a personal menu mid-attack left the local puppet frozen mid-swing; when the menu closed ~9 s later, snapping the puppet to the server's new position let that outdated attack deal phantom damage (10 HP) while the server's enemy was idle. Added bit 16 (`Running`) to packet 26 (`Actions`), exposed `LinkHold.Paused` so server-wide holds are strictly distinguished from local personal menus, and added `NativeSkill.Cancel(BattleCharaData)` (`BattleSkill.OnReaction` + `ResetData` in place) + `EnemyPuppet.ClearStale` (`ExitAction`, `ResetRequestAction`, `Stand`). Whenever a local personal menu causes an enemy's local skill to fall > 0.5 s behind or the server moves on, the stale local skill is aborted cleanly before the menu closes, missed attacks during the menu are skipped cleanly (`missed during personal menu`), and post-menu attacks resume in sync without affecting shared pauses or safety holds.
- **Refuse hits and encounter triggers during holds; freeze client puppets cleanly** ([ServerHits.cs](../NoahCoop/ServerHits.cs), [ServerEncounters.cs](../NoahCoop/ServerEncounters.cs), [EnemyPuppet.cs](../NoahCoop/EnemyPuppet.cs), [LinkHold.cs](../NoahCoop/LinkHold.cs), [Plugin.cs](../NoahCoop/Plugin.cs)): server hit (`25`) and encounter (`18`) handlers refuse packets with `world is paused` while `ServerMode.CombatHeld` (still accepting attack announcements `28` harmlessly so an attack started right before a pause can land cleanly after resume). `EnemyPuppet` keeps reporting on-screen enemies (`27`) so a personal menu never blinds the server, while gating puppet driving on `!frozen` (`battleDt <= 0 || serverHold`). `LinkHold.Tick()` now runs immediately after `PlayerLink.Tick()` without a 0.1 s pre-room throttle, so a client finishing a room load into an active safety hold pauses on arrival.

**Test.** Sandbox case `m` ([PauseSandbox.ps1](../SpacewarTest/Scenarios/PauseSandbox.ps1)), judged by [Assert-Pause.ps1](../SpacewarTest/Scenarios/Assert-Pause.ps1) with 34 altered-copy negative controls (`personal`: 8, `shared`: 8, `unknown`: 6, `failsave`: 6, `solo-depart`: 6; 34/34 refused in run [163655](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261228-163655)). The updated checker was also verified offline against the pre-fix run [155811](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261228-155811), rejecting it on both `stale-attack-cleared` and `no-phantom-dmg`. Command: `run-test.ps1 -Part Sandbox -Cases m -Seed 796719460` (rooms `ma_0101_C_02_01/0` and `ma_0101_A_02_01/1`).

| Part | What it shows | Outcome (run [163655](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261228-163655)) |
|---|---|---|
| `personal` | P1 opens native personal menu (`Plus`) mid-attack while P2 keeps fighting; stale pre-menu skill aborts cleanly, missed attacks skip, post-menu attacks sync with zero phantom damage (S38) | passed: P1 frozen (`state=Menu dt=0.0000`, `p1DmgDuring=0`) while server & P2 kept running (`aimDuring=60`, `p2HitsDuring=1`); stale `en_Rat0_atk01` aborted during menu (`ended stale ... fell behind`), missed mid-menu attack skipped (`missed during personal menu`); after close `staleEnds=0`, `phantomDmg=0`, all `srvPostAtk=3` post-menu server attacks reproduced on P1 within 38–59 ms (`missedPost=0`; one legitimate hit inside attack #5's live server window), `p1HitsAfter=4`, `refusedSkills=0`, `dups=0` (8/8 controls) |
| `shared` | 1-player ask keeps world running; 2-player shared pause under attack, countdown cancel, forged hit, and 3 s damage-pull survival across a 14.4 s pause (S38, S39) | passed: 1-player `shared=Asked` kept `dt>0`; agreed pause froze all three (`holdMs=14436`, `actsHold=0`, `accHold=0`, `hpHold=0`, `dmgHold=0`); forged hit refused (`rejPaused=1`, `world_is_paused`); right after resume P2's pull held (`to=P2` with `d1=0.563` vs `d2=1.723`) and flipped cleanly to nearest `to=P1` 1,703 ms later (17,805 ms wall time after hit); `hitsAfter=3`, `dups=0` (8/8 controls) |
| `unknown` | Unknown `TutorialMenu` (`bDisableTimeStop == true`) opens mid-attack on the server (S17) | passed: clocks stopped in `detectMs=24` ms with nothing auto-pressed; both clients paused (`waits=menu dt=0.0000`); `actsHold=0`, `accHold=0`, `hpHold=0`, `dmgHold=0`, `rejPaused=1` (`world_is_paused`); clean resume after closure (`hitsAfter=3`, `dups=0`) (6/6 controls) |
| `failsave` | `SaveData00.sav` locked read-only across room jump to room 2: auto-retries, P2 finishes room load directly into active `waits=save` hold, failing manual Retry stays frozen, unlocked Retry saves and resumes (S07) | passed: P1 followed into room 2 and landed hit `k=43` during auto-retries; after 4th failure server clocks stopped (`dt=0.0000`, `runs=Popup+Window`), P2 closed personal menu and loaded directly into room 2 paused (`waits=save state=Menu dt=0.0000`, 0 damage); forged hit refused (`rejPaused=1`); failing manual Retry kept all `retrySrv=4` server and `retryCli=8` client samples at `dt=0.0000` (`actsHold=0`, `accHold=0`, `hpHold=0`, `dmgHold=0`); unlocked Retry verified checkpoint A gen 3 and resumed cleanly (`hitsAfter=3`, `dups=0`) (6/6 controls) |
| `solo-depart` | P2 departs during shared pause; P1 solo pauses under timed attack; unknown menu -> P1 departs -> menu closes -> empty-session freeze handoff (S11, S17, S38, S39) | passed: departing P2 unstranded immediately (`state=Main free=True`); ready P1 resumed automatically; solo pause froze directly (`SoloAskedLines=0`, `actsSolo=0`, `rejSolo=1`, `soloHitsAfter=2`); unknown-menu closure in empty session handed off directly to `empty=True frozen=True state=Menu dt=0.0000 ready=True` (`actsHandoff=0`, `hpHandoff=0`, `dups=0`) (6/6 controls) |

**Targeted regressions** on the closing build (`7049D3193F91`, `4FC396EE8731`, `0E51C6B88E32`), plus `Controls` and `Decide` on `0A1FF4B398FA` (whose `ServerMode`/`ServerReadiness` code is identical to `7049D3193F91`):

- Step 08 target switches and 3 s pull timing (`-Part Sandbox -Cases k -Seed 796719460`, build `7049D3193F91`): run [164437](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261228-164437) **VERIFIED**, 70 passed, 0 failed (pull response `0..1 ms`, return to nearest `3001..3002 ms` over 5 trials).
- Ordinary two-player combat (`-Part Sandbox -Cases c -Seed 796719460`, build `7049D3193F91`): run [165400](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261228-165400) **VERIFIED**, 81 passed, 0 failed.
- Shared pause in town and run, personal menus, safety priority, Steam outage, and countdowns (`-Part Pause`, build `7049D3193F91`): run [165857](../SpacewarTest/Evidence/v0.5.1-b-pause/20261228-165857) **VERIFIED**, 38 passed, 0 failed.
- Host controls, failed saves, P1/P2 retries, and rollback approval (`-Part Controls`, build `0A1FF4B398FA`): run [151019](../SpacewarTest/Evidence/v0.5.1-b-controls/20261228-151019) **VERIFIED**, 27 passed, 0 failed.
- Unknown windows, known tutorial auto-close, empty-session unknown window, and server Noah isolation (`-Part Decide`, build `0A1FF4B398FA`): run [151738](../SpacewarTest/Evidence/v0.5.1-b-decide/20261228-151738) passed all 33/33 unknown-window, known-prompt, empty-handoff, and server-Noah isolation checks (the 3 failures were `DecideCombat.ps1`'s pre-v0.5.2-b expectation that server enemies skip all turns; server Noah still ignored all 3 hits with `hp 100/100`).

**Runs.**

| Run | Local start | Lost to the driver | What happened |
|---|---|---|---|
| [140608](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261228-140608) | 17:06 | no | case `m`, first run (without `-RebuildMod`, ran old `F5EEFE071FE9`): FAIL, 9 passed, 2 failed — test regex bugs (`$runClock` and stripped UTC in `Log-Utc`) |
| [141032](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261228-141032) | 17:10 | no | case `m` (build `0A1FF4B398FA`): FAIL, 13 passed, 1 failed — `m:unknown` voted for shared pause during the unknown menu, which legitimately queued a shared pause on close |
| [141545](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261228-141545) | 17:15 | yes | case `m`: LOST (`nvlddmkm` 153 at 17:16:18 during startup) |
| [141704](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261228-141704) | 17:17 | no | case `m` (`0A1FF4B398FA`): FAIL, 25 passed, 4 failed — `m:failsave` whiffed room-2 pre-hold swing, `m:solo-depart` enemy stood near doorway, and room 2 was left uncleared for Stop Hosting |
| [142753](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261228-142753) | 17:27 | no | case `m` (`0A1FF4B398FA`): FAIL, 29 passed, 1 failed — single post-resume `Link 'P1'` snapshot in `m:failsave` landed on a 50 ms native hitstop frame (`dt=0.0000`) |
| [143531](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261228-143531) | 17:35 | no | case `m` (`0A1FF4B398FA`): FAIL, 10 passed, 1 failed — redundant status + 1.2 s settle in `m:shared` sent P1's cancel 30 ms after the 3.0 s countdown finished |
| [144002](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261228-144002) | 17:40 | no | case `m` (`0A1FF4B398FA`): FAIL, 29 passed, 1 failed — `m:failsave` post-resume swing picked a non-rat enemy that moved away before the swing |
| [144802](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261228-144802) | 17:48 | no | case `m` (`0A1FF4B398FA`): VERIFIED, 30 passed, 0 failed (raw-log audit then found P2 was closer than P1 at resume in `m:shared`, so `Assert-Pause.ps1` and `PauseSandbox.ps1` were tightened to require `d1 + 0.5 < d2`) |
| [145534](../SpacewarTest/Evidence/v0.5.1-b-pause/20261228-145534) | 17:55 | no | `-Part Pause` (`0A1FF4B398FA`): FAIL, 32 passed, 1 failed — real Steam server disconnect (`result 3`) set `ready=False` just before final `Wait-Links`; pause itself still worked |
| [150258](../SpacewarTest/Evidence/v0.5.1-b-pause/20261228-150258) | 18:02 | no | `-Part Pause` regression (`0A1FF4B398FA`): VERIFIED, 38 passed, 0 failed |
| [151019](../SpacewarTest/Evidence/v0.5.1-b-controls/20261228-151019) | 18:10 | no | `-Part Controls` regression (`0A1FF4B398FA`): **VERIFIED**, 27 passed, 0 failed |
| [151738](../SpacewarTest/Evidence/v0.5.1-b-decide/20261228-151738) | 18:17 | no | `-Part Decide` regression (`0A1FF4B398FA`): 33 passed, 3 failed (all 3 are pre-v0.5.2-b `enemy turns skipped` assertions; all 33 unknown/known-window and isolation checks passed) |
| [152304](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261228-152304) | 18:23 | no | case `m` (`0A1FF4B398FA`, tightened `d1 + 0.5 < d2` pull check): VERIFIED, 30 passed, 0 failed (31/31 controls) |
| [153120](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261228-153120) | 18:31 | no | `-Part Sandbox -Cases ck` (`0A1FF4B398FA`): FAIL, 74 passed, 19 failed — caught real `CombatTime()` bug (`Battle dt > 0` froze pull timer under `dev freeze on` / hitstops), and running `c` after `k` left `dev ai on` active |
| [154323](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261228-154323) | 18:43 | no | `-Part Sandbox -Cases k` (`FEBE48036597`, after `CombatTime()` fix): VERIFIED, 69 passed, 0 failed |
| [155255](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261228-155255) | 18:52 | no | `-Part Sandbox -Cases c` (`FEBE48036597`): VERIFIED, 81 passed, 0 failed |
| [155811](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261228-155811) | 18:58 | no | case `m` (`FEBE48036597`): VERIFIED on old checker, 30 passed, 0 failed — review then found stale pre-menu `en_Rat0_atk01` lingered on P1 across menu close and dealt 10 phantom damage; fixed with `NativeSkill.Cancel` + `EnemyPuppet.ClearStale` |
| [162903](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261228-162903) | 19:29 | no | case `m` (`7049D3193F91`, after personal-menu stale-skill fix): FAIL, 29 passed, 1 failed — `m:personal` passed 100% (`staleEnds=0`, `phantomDmg=0`, 8/8 controls), `m:shared` whiffed its 2 post-resume swings (`hitsAfter=0`) |
| [163655](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261228-163655) | 19:36 | no | case `m`, closing run (`7049D3193F91`): **VERIFIED**, 30 passed, 0 failed (34/34 controls) |
| [164437](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261228-164437) | 19:44 | no | `-Part Sandbox -Cases k` regression (`7049D3193F91`): **VERIFIED**, 70 passed, 0 failed |
| [165400](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261228-165400) | 19:54 | no | `-Part Sandbox -Cases c` regression (`7049D3193F91`): **VERIFIED**, 81 passed, 0 failed |
| [165857](../SpacewarTest/Evidence/v0.5.1-b-pause/20261228-165857) | 19:58 | no | `-Part Pause` regression (`7049D3193F91`): **VERIFIED**, 38 passed, 0 failed |

#### Not verified (step 10)

- Live return into an active run and S47/S53 encounter resets after disconnect/pause (v0.5.5-b).
- Downed-player state during safety pauses (v0.5.4-b).
- Flinches, knockback, and stun transitions across pauses (step 11; mid-pause transitions remain unverified in step 11 as well).
- Enemy projectiles already spawned in flight before a personal menu opens (only melee/skill actions on `BattleSkill`/`CharacterBehaviour` were exercised in `m:personal`).
- Boss fights under safety pauses (step 13) and real two-PC network latency / packet loss across pause boundaries (v0.5.6-b).

### v0.5.2-b step 11: match flinches and knockback

**Result: PASS (sandbox verified, 2026-12-28 / 2026-12-29).** The server now decides enemy hit reactions, knockback, attack interruptions, invulnerability refusals, and native stun accumulation for hits from either player, and replays them reliably to both clients while clients suppress unauthorized local reactions on surviving hits. No Harmony hook is placed on `CharacterBehaviour.OnReaction` (avoiding the IL2CPP crash); all observations use state, animation, and mod hook logs.

**Implementation.**
- `NoahCoop/ServerHits.cs`: expanded Packet 25 (`HitSize` 55 -> 114 bytes) with native hit-reaction and stun metadata (`ReactionId`, `Way`, `PullPos`, `ActionPower`, `SkillWeightType`, `ReactFlags`, `ActionWeightPower`, `BreakValue`, `StatusSetId`, plus Treacherous Gloves `BattlePassiveType.ForceReaction` on back attacks). On clients, `Hitting` mutates `List<BattleCharaData.HitInfo.HitData>._items` in place (`SuppressLocalReaction`) for surviving hits (`estHp > (int)hit.Value`, matching Little Noah's native truncation in `UpdateHit`) so unauthorized local reactions and stuns never fire while local killing blows stay on Little Noah's native `OnDead` path. On the server, `EnemyDamage` checks native invulnerability (`c.IsNoHit() || c.mNoHitInterval > 0f || c.BtlSkill.IsInvulnerable()`) and refuses combat hits as `enemy is invulnerable`; accepted surviving hits enqueue reactions drained in the `BattleCharaData.PreUpdateCharacter` postfix (`AfterPreUpdate`), which resolves armor/super-armor/light-attack no-reaction/Treacherous Gloves/guard, calls `body.OnReaction(ref rp)` (with `bRotate = false`) or `body.OnGuardReaction(ref grp)`, `NativeSkill.OnReaction(c)`, and `StatusEffect.OnReaction()`, broadcasts reliable Packet 31 (`EnemyPuppet.ReactionSize = 88`), and accumulates `BreakValue * 100f` into `seset_break`. `AfterPreUpdate` also clears a pre-launch `mRequestGround` false landing on `Blow` reactions if an extra `Update` runs before the first `FixedUpdate`.
- `NoahCoop/ServerMode.cs`: headless `-batchmode -nographics` disables VSync, which previously let the server spin at ~450 FPS (~7 `Update`s per `FixedUpdate`), causing `CharacterBehaviour.PreUpdateCharacter` to abort `Blow` reactions in 4–6 ms before physics lifted the enemy and snapping clients back 3.57–3.65 units. Server mode now restores Little Noah's native 60 FPS cadence (`QualitySettings.vSyncCount = 0; Application.targetFrameRate = 60;`).
- `NoahCoop/EnemyPuppet.cs`, `NoahCoop/ServerEnemyAi.cs`, `NoahCoop/ServerRoute.cs`, `NoahCoop/NativeSkill.cs`: Packet 26 adds `Stunned` (bit 32), `Reacting` (bit 64), and `Invulnerable` (bit 128). Packet 31 is routed to `EnemyPuppet.ReceiveReaction` and drained inside `PreUpdateCharacter`, holding position sync while reacting or stunned and discarding stale reactions after a personal menu (`ClearStale`); when a reaction ends, `Drive` discards stale mid-reaction buffered `Place` entries and waits up to 0.25 s for post-reaction server positions so a landed client copy never snaps back into mid-air (`y=0.47`, `ground=0`) when rejoining. `SyncStun` mirrors native `StatusEffectType.Stun` begin/end via `AddStatusEffect`/`RemoveStatusEffect`; `SyncInvulnerable` mirrors server invulnerability via native `c.SetNoHit(bool)` so client swings against an invincible enemy produce zero local HP drops or damage popups; `NativeSkill.OnReaction(c)` invokes only `BattleSkill.OnReaction()` in place.

**Follow-up review fixes (2026-12-29).** After the Step 11 review flagged (1) local HP drops and damage popups on P1 during server invincibility in `20261228-222245`, (2) airborne `Blow` post-reaction snapback (`Y=0.47/0.48`, `ground=0` on P1/P2 vs `Y=0.01`, `ground=1` on server) caused by stale mid-reaction `Place` entries in `EnemyPuppet.Drive`, (3) `Mathf.CeilToInt(hit.Value)` vs Little Noah's native `(int)hit.Value` truncation on near-lethal hits, and (4) regressions not all verified on the final build (including `-Cases j` setup failures):
- Added Packet 26 bit 128 (`Invulnerable`) -> `EnemyPuppet.SyncInvulnerable` (`SetNoHit`), post-reaction `Place.Reacting` filtering/wait in `EnemyPuppet.Drive`, and `(int)hit.Value` in `ServerHits.cs`.
- Tightened `Assert-Reaction.ps1` with vertical landing drift (`|dy| <= 0.15`), grounded-state matching, 2D drift reporting, client local-HP-drop and damage-popup checks during invincibility, and 3 new negative controls (24 total). Verified offline that the tightened checker rejects the prior `20261228-222245` recording on both `interrupt` (all four `Blow` landings: `kb-ydrift` `0.40..0.47`, `kb-ground` airborne) and `invul` (`invul-local-dmg`: 4 local reductions, `invul-popup`: 2 damage popups).
- Fixed two test-setup defects in `SpacewarTest/Scenarios/DamageSandbox.ps1` (keeping bystanders far from gargoyles and topping up HP during the 75–90 s `j-status` wait so neither player accidentally dies to town, and pulling Noah back into the rat pack after knockback in `j-strike` so overlapping hits exercise post-hit protection) without altering `NoahCoop` or `Assert-Damage.ps1`.

**Builds (closing run and all regressions).** Launcher `3DA24F5EFD87`, `NoahCoop` `E4B38168E5BA`, `NoahTestDriver` `F80DDB4917FE` (0 warnings, 0 errors; CRLF preserved on all `NoahCoop/*.cs`).

**Command.**
```powershell
pwsh -NoProfile -File .claude\skills\little-noah-coop\scripts\run-test.ps1 -Part Sandbox -Cases n -Seed 796719460 -DirectPad
```

**Closing run ([042040](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261229-042040), 07:20–07:28 local): VERIFIED, 51 passed, 0 failed, 24/24 altered-copy negative controls refused, 0 errors/exceptions across all three logs, personal saves unchanged, original plugins restored.**

| Part | Scenario | Observed across server, P1, and P2 |
|---|---|---|
| `interrupt` | P1 & P2 interrupt attacking `ChrRat0_E` (`rct_A_S01`, `Normal`) and launch standing rat (`rct_A_F01`, `Blow`) in opposite directions | 4 server reactions (P1 2, P2 2), 2 attack interruptions (P1 1, P2 1) cancelled cleanly in all 3 games, 0 unauthorized client reactions. `Normal` knockback: `+0.45` (`441/449/463 ms`) and `-0.45/-0.46` (`450/467/483 ms`). `Blow` launches: P1 `0.94 -> 4.59` (`+3.65`, `834 ms`) on server vs `4.60` (`+3.66`, `833/837 ms`) on P1 and P2; P2 `1.46 -> -2.21` (`-3.67`, `836 ms`) on server vs `-2.22/-2.21` (`-3.68/-3.67`, `833/834 ms`) on P1 and P2. Every `Normal` and `Blow` reaction ended grounded (`ground=1`, `Y=0.01`) across server, P1, and P2: `maxEndXDrift=0.01`, `maxEndYDrift=0.00`, `maxEnd2DDrift=0.01`, `maxDurDiff=33 ms`, post-reaction rejoin drift `0.00–0.01` units. 9/9 negative controls refused. |
| `invul` | Server sets native `SetNoHitInterval(4.0f)` on `ge_0101_C_10`; P1 swings naturally twice during invul, sends a forged combat hit during invul, then swings twice after expiry | Both natural swings during invincibility caused 0 local enemy HP drops, 0 damage popups, and 0 reactions on P1, P2, and server; the forged hit was refused on the server as `enemy_is_invulnerable` (0 accepted during window); 2 hits, 2 damage popups, and 2 reactions resumed cleanly after expiry. 5/5 negative controls refused. |
| `stun` | P1 builds native `seset_break` stun on `ge_0101_C_10` | 1 complete server stun (`1798518341032..1798518345463`, `4.43 s`), mirrored to P1 (`+40 / +21 ms`) and P2 (`+41 / +32 ms`), landing at `x=0.89`, `y=0.01/0.00` across all 3 processes, 0 server attacks while stunned. 3/3 negative controls refused. |
| `hurt` | Enemy strikes P1 (observed by P2), then enemy strikes P2 (observed by P1) | P1 took 1 hit (`protected=1`, own `reaction*` anim), P2 displayed P1's partner `reaction*` anim (`5` samples) and flash/popup with 0 bystander damage; P2 took 1 hit, P1 displayed P2's partner `reaction*` anim (`4` samples) and flash/popup with 0 bystander damage. 3/3 negative controls refused. |
| `noflinch` | Heavy-armor `ChrBrw0_E` (`ArmorPower=Lv4`, `dev_0001`): front hits, then back attacks with Treacherous Gloves (`acc_1090`) | 5/5 front hits dealt damage with `kind=0` and 0 reactions on server, P1, and P2. After equipping `acc_1090`, 4/4 back attacks forced grounded reactions (`ground=1`, `Y=0.01`) on all 3 processes (`-0.00 -> -0.45 -> -0.92 -> -1.38 -> -1.85` on server & P2, `-1.85` on P1; `0.00–0.01` unit drift). 4/4 negative controls refused. |

**Targeted regressions (all on the exact closing build `E4B38168E5BA`).**
- Ordinary two-player combat and room clear (`-Part Sandbox -Cases c`): run [042855](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261229-042855) **VERIFIED**, 81 passed, 0 failed.
- Enemy targeting and 3-second damage pull (`-Part Sandbox -Cases k`): run [043411](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261229-043411) **VERIFIED**, 70 passed, 0 failed.
- Safety pauses and personal-menu recovery (`-Part Sandbox -Cases m`): run [044321](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261229-044321) **VERIFIED**, 30 passed, 0 failed.
- Attack and hit validation + forged packets (`-Part Sandbox -Cases i`): run [060227](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261229-060227) **VERIFIED**, 194 passed, 0 failed, 0 errors across all three logs.
- Player damage and hurt display (`-Part Sandbox -Cases j`): full 5-part run [054019](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261229-054019) passed 134/136 with 0 errors across all three logs (`j-status` P1 & P2, `j-heal`, `j-lethal`, `j-solo`, and `j-strike` single/shared/forgery/late checks all passed; only `j-strike`'s rat-pack knockback spacing missed overlapping protection), followed by focused `NOAH_DMG_PARTS=strike` run [062117](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261229-062117) **VERIFIED**, 85 passed, 0 failed (1 hit refused by post-hit protection on P1 and 1 on P2, both late damage-number drops passed, all altered-copy controls refused, 0 errors across all three logs).

**Runs.**

| Run | Local start | Lost to the driver | What happened |
|---|---|---|---|
| [180727](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261228-180727) | 21:07 | no | Native baseline probe (`rct_A_F01` `Blow` moved `-1.62 -> -5.23`, `3.61` units over `818 ms` in solo-like play) |
| [181551](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261228-181551) | 21:15 | no | Early Step 11 probe (development build) |
| [182038](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261228-182038) | 21:20 | no | Early Step 11 probe (development build) |
| [183306](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261228-183306) | 21:33 | no | Early Step 11 probe (development build) |
| [190520](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261228-190520) | 22:05 | no | Case `n` (`noflinch`): FAIL — `dev spawn ChrBrw0_E` timed out in `Reserve` because `LoadChara` was not called before `RegistChara`; fixed in `CombatAudit.cs` |
| [193535](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261228-193535) | 22:35 | no | Direct `Run-Hidden.ps1` without `NOAH_SANDBOX_SEED=796719460`: `ma_0101_C_02_01` arrived `cleared=1` (0 hits registered) |
| [194350](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261228-194350) | 22:43 | no | Case `n` (`interrupt,invul`, build `52DED2C78595`): 28 passed, 0 failed; `ai-react-drop` pinpointed `Blow` exiting in `UpdateMoveSpeedAnim` |
| [195236](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261228-195236) | 22:52 | no | Case `n` (`interrupt,noflinch`, build `52DED2C78595`): 33 passed, 0 failed; `ChrBrw0_E` spawned in 2 frames, `PlayActInfo` showed `gndend=1, emx=0` |
| [200120](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261228-200120) | 23:01 | no | Full 5-part case `n` (build `A68FB5EB89BC`, old checker): 46 passed, 0 failed — independent raw-log audit caught uncapped ~450 FPS headless server aborting `Blow` in 4–6 ms (`rejoined` snapback `3.57 / 3.65` units); tightened `Assert-Reaction.ps1` rejected `200120` with 14 failures |
| [201552](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261228-201552) | 23:15 | no | Full 5-part case `n` (build `3FAC078D5C92`, native 60 FPS server + Blow guard + tightened checker): FAIL, 47 passed, 1 failed — P2 `Blow` matched (`-3.63` vs `-3.60/-3.59`, `0.03–0.04` drift), P1 `standing` swing whiffed without retry (`ReactionSandbox.ps1` only retried `interrupt`) |
| [202357](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261228-202357) | 23:23 | no | Full 5-part case `n` (build `3FAC078D5C92`, standing retry added): VERIFIED, 48 passed, 0 failed (`maxEndXDrift=0.04`, `maxDurDiff=27ms`, 21/21 controls) |
| [203209](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261228-203209) | 23:32 | no | `-Cases i` regression (`3FAC078D5C92`): FAIL, 157 passed, 3 failed — 35 Wave-2 hits refused as `enemy_is_invulnerable` during `dev freeze on`, plus P2 bot slid off `ma_0101_C_03_01` platform |
| [205548](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261228-205548) | 23:55 | no | `-Cases i` regression (`F37838E3F8E5`, after removing `ActionState.IsDisableHit()`): FAIL, 171 passed, 3 failed — proved Wave-2 spawn-in `mNoHitInterval` stayed frozen during test-only `dev freeze on` on server alone (34 refusals) and P2 again slid off `ma_0101_C_03_01` platform |
| [211534](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261228-211534) | 00:15 | no | `-Cases i` regression (`F37838E3F8E5`, driver `ACB704F8F3F1`): 179 passed, 1 failed — 0 hit-validation failures across 2,056 hits, all forged packets refused, 11,932 targeting samples passed; only `Assert-Aim` `(return)` control missed due to 1 natural return sample |
| [213315](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261228-213315) | 00:33 | no | `-Cases j` regression (`F37838E3F8E5`): 127 passed, 6 failed — pre-existing protection/timing non-occurrences and `dev_0001..0004` re-entry registration after accidental `j-status` death; 0 Step 11 regressions |
| [215348](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261228-215348) | 00:53 | no | `-Cases k` regression (`F37838E3F8E5`): VERIFIED, 70 passed, 0 failed |
| [220302](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261228-220302) | 01:03 | no | `-Cases m` regression (`F37838E3F8E5`): VERIFIED, 30 passed, 0 failed |
| [221020](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261228-221020) | 01:10 | no | `-Cases c` regression (`F37838E3F8E5`): FAIL, 64 passed, 1 failed — caught killing-blow bug where `SuppressLocalReaction` stripped `ReactionData` on P1's fatal hit against stunned `ge_0101_C_16`, skipping `OnDead` and triggering a 1-frame remake + double coin drop; fixed in `ServerHits.cs` |
| [221739](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261228-221739) | 01:17 | no | `-Cases c` regression (`FA20A1E2A962`, after killing-blow fix): VERIFIED, 81 passed, 0 failed |
| [222245](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261228-222245) | 01:22 | no | Full 5-part case `n` (`FA20A1E2A962`, old checker): VERIFIED 48/48 on old checker — review then caught local damage/popups during invul and `Blow` post-reaction vertical snapback (`Y=0.47/0.48, ground=0`); tightened checker later rejected `222245` on both |
| [042040](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261229-042040) | 07:20 | no | Full 5-part case `n`, closing run (`E4B38168E5BA`, tightened checker): **VERIFIED**, 51 passed, 0 failed (24/24 negative controls, `maxEndXDrift=0.01`, `maxEndYDrift=0.00`, `maxEnd2DDrift=0.01`, all grounded, `localDmgDuring=0`, `popupsDuring=0`, 0 errors) |
| [042855](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261229-042855) | 07:28 | no | `-Cases c` regression (`E4B38168E5BA`): **VERIFIED**, 81 passed, 0 failed |
| [043411](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261229-043411) | 07:34 | no | `-Cases k` regression (`E4B38168E5BA`): **VERIFIED**, 70 passed, 0 failed |
| [044321](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261229-044321) | 07:43 | no | `-Cases m` regression (`E4B38168E5BA`): **VERIFIED**, 30 passed, 0 failed |
| [045039](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261229-045039) | 07:50 | no | `-Cases j` regression (`E4B38168E5BA`, pre-setup-fix): FAIL, 125 passed, 17 failed — isolated two `DamageSandbox.ps1` setup bugs (bystander killed during `j-status` wait cascading into `j-heal`/`dev_0001..0004`, and rats not overlapping post-hit protection) |
| [051543](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261229-051543) | 08:15 | yes | `-Cases j` (`E4B38168E5BA`): LOST (`nvlddmkm` 153 at 08:16:58) |
| [051802](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261229-051802) | 08:18 | no | `-Cases j` (`E4B38168E5BA`): FAIL, 129 passed, 8 failed — `j-heal` passed with 0 errors across all 3 logs; remaining misses were test wait caps and rat-pack density |
| [054019](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261229-054019) | 08:40 | no | `-Cases j` (`E4B38168E5BA`): 134 passed, 2 failed — `j-status` (P1 & P2), `j-heal`, `j-lethal`, `j-solo`, and `j-strike` single/shared/forgery/late checks all passed with 0 errors across all 3 logs; only `j-strike`'s rat-pack knockback spacing missed overlapping protection |
| [060227](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261229-060227) | 09:02 | no | `-Cases i` regression (`E4B38168E5BA`): **VERIFIED**, 194 passed, 0 failed, 0 errors across all 3 logs |
| [062117](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261229-062117) | 09:21 | no | `-Cases j` (`NOAH_DMG_PARTS=strike`, `E4B38168E5BA`, after `DamageSandbox.ps1` knockback reposition fix): **VERIFIED**, 85 passed, 0 failed (P1 & P2 protection hits refused, both late drops passed, 0 errors across all 3 logs) |

#### Not verified (step 11)

- Resistant boss reactions and boss stun resistance (step 13).
- Enemy guard reactions (`OnGuardReaction` / guard break): Packet 31 kind 2 and server guard resolution are implemented, but no guarding enemy was exercised in `ma_0101_C_02_01`.
- Flinch, knockback, and stun transitions spanning shared pauses, safety holds, or personal menus (beyond `EnemyPuppet.ClearStale` discarding stale queued reactions after a personal menu).
- Reactions triggered by environmental traps or enemy-to-enemy hits (only player and Lilliput hits were exercised).
- Downed-player hurt and revival animations (v0.5.4-b), live re-entry mid-reaction (v0.5.5-b), and two-PC network latency / packet loss (v0.5.6-b).

### v0.5.2-b step 12 — Resolve waves, kills and room clears (D5, D9)

**Result: PASS (sandbox verified, 2026-12-29).** Only the server now advances waves, resolves kills and out-of-bounds enemy removals, triggers Monster House switches, and clears rooms. Clients never start a wave early (closing the Step 04 Monster House `wav_mns` lead), never clear a room before the server confirms the clear or before local dying enemies finish their death burst, lock and unlock doors in lockstep with the server, heal reliably with `ClearHeal` (closing Step 07's open item), fire exactly one `death` and one `deadeffect` (drop burst) per kill (fixing a pre-existing double-drop bug where `DeadEffect()` ran twice on server-killed copies), and refuse any unauthorized room change on the server (closing Step 03's doorway bug) while preserving all native scripted moves.

**Native scripted moves catalogued before guarding `GameStateTarget.Reserve` (`Game.Gameplay.dll` disassembly).**

| Caller | Target type | Condition in `ServerNoah.GuardRoomMove` |
|---|---|---|
| `GameManager.StartGame` | `MapJump` (`bLoadData=true`) | Allowed (`!IsGameStarted() \|\| IsLoading() \|\| mj.bLoadData`) |
| `EnterDungeonState` / `EnterStageState` | `EnterDungeon`, `EnterStage`, `MapJump` (`bEnterDungeon \|\| bEnterStage`) | Allowed (`state != Main`, `bEnterDungeon \|\| bEnterStage`) |
| `NextStageState` | `NextStage`, `MapJump` (`bEnterStage=true`) | Allowed (`state != Main`, `bEnterStage`) |
| `DeadState` / `BossModeEnterState` | `EndDungeon`, `Event`, `MapJump` | Allowed (`state != Main`) |
| `GameTrigger.RunTigger` (cutscene/event) | `Event`, `MapJump`, `Warp` | Allowed outside `Main`; guarded in `Main` unless `AuthorizedMove` |
| `ServerMode` checkpoint resume | `MapJump` (`ReserveStageMapJump`) | Wrapped in `ServerNoah.RunAuthorized(...)` |
| `DoorObjectBehavior.DoorIn` / `MainState.Update` (`FuncitonPointIn door_N`) / `MapWindow.OnClick` | `MapJump`, `NextStage`, `Warp` in `GameStateType.Main` | **Refused on server** (`roomMovesRefused++`) unless `AuthorizedMove`, `MakingTemplate`, `StageAuditActive`, or `BossAuditActive` |

**Implementation.**
- `NoahCoop/ServerNoah.cs`, `NoahCoop/ServerMode.cs`: added `AuthorizedMove`, `RoomMovesRefused`, `RunAuthorized(Action)`, and `[HarmonyPrefix]` `GuardRoomMove` on `GameStateTarget.Reserve` refusing any unauthorized `MapJump`/`NextStage`/`Warp` in `GameStateType.Main` on the server while keeping every native scripted move above working; wrapped checkpoint resume (`ReserveStageMapJump`) in `ServerNoah.RunAuthorized(...)`.
- `NoahCoop/ServerEnemies.cs`: expanded Packet 24 header (`Head = 61 + RoomAddress.Size`) with `roomFlags` (`RoomCleared = 1`, `DoorsOpen = 2`, `HasSwitch = 4`), `switchId`, and `elementId`. On the server, `EnemyState` checks both `PlacementObjectManager.BehaviorList` (`LockingDoor` / `MonsterDoor` active barriers) and `DoorObjectManager.mList` for `DoorsOpen`, emits `HasSwitch` only once `po.bActivate && (mnsWave == null || mnsWave.bRun)`, and removes airborne enemies that fall out of bounds (`y < -30f` or `y < MinY - 12f` for `>= 2 s`) via `gm.DeadChara(c.Hdl)` (`ServerEnemies.Gone`, 0 drops). On clients, `UpdateWaveCondition` mirrors all three wave flags (`bRun`, `bPoped`, `bEnd`) from the server, `UpdateWaveGenerate` is prefixed to return `false`, `IsEndGenerateGroupAll` returns `true` only when the server sent `RoomCleared` and `HasActiveLocalEnemy(Manager)` is `false` (waiting for any local dying enemy to finish its death animation + `DeadEffect` + `DeadChara`, matching native solo order before `MainState.Update` calls `ClearContent()`, `DeleteObjectCategory(LockingDoor/MonsterDoor)`, `DoorObjectManager.UpdateAppear()`, and `ClearHeal`), and `Follow` mirrors server-confirmed Monster House switches and door locks/unlocks strictly after the server.
- `NoahCoop/ServerEncounters.cs`: on clients in a server room (`!ApplyingFromServer`), `BeforePlacementAction` (`MH_Switch`) sends Packet 18 and returns `false` (`__result = true`), `BeforeMonsterHouseClick` (`MH_Switch_S`) sends Packet 18, calls `DeactivateMenu()`, sets `bExit = true` (exiting `GameStateType.Menu` cleanly back to `Main`), and returns `false`, and `GuardActivateMHSwitch` blocks local activation until `SyncSwitchFromServer` runs after Packet 24 confirms it.
- `NoahCoop/ServerHits.cs`, `NoahCoop/ServerEnemies.cs`: fixed pre-existing double-drop bug where `ServerHits.EnemyDamage` and `ServerEnemies.Kill` called `c.DeadEffect()` without `gm.DeadChara(c.Hdl)`, causing `BattleCharaData.UpdateCharacter` to call `c.DeadEffect()` a second time on the next frame (which previously gave P2 `600` gold for a `300`-gold thief and `1490` vs `770` total gold in `-Cases c`). Calling `gm.DeadChara(c.Hdl)` immediately after `c.DeadEffect()` ensures exactly one drop burst per kill.
- `SpacewarTest/GameDriver/CombatAudit.cs`, `EncounterAudit.cs`, `Driver.cs`: hooked `BattleCharaData.DeadEffect` (`event=deadeffect`), added `dev doors` (inspecting `StageManager.mCurrentMapData.doorList`, `PlacementObjectManager.BehaviorList` `LockingDoor`/`MonsterDoor` barriers, `DoorObjectManager.mList`, switches, and `ServerNoah.RoomMovesRefused`) and `dev faildoor` (warping server Noah onto `door_N` without `AuthorizedMove`), wrapped explicit test `room`/`mapjump`/`nextstage` commands in `ServerNoah.RunAuthorized(...)`, and fixed driver `Thin`/`ClearTick` to call `gm.DeadChara(c.Hdl)` after `c.DeadEffect()`.
- `SpacewarTest/Scenarios/ClearSandbox.ps1`, `Assert-Clear.ps1`, `Assert-Run.ps1`, `CombatSandbox.ps1`: added Case `o` (`waves-p1`, `oob-p2`, `doorguard`, `mh`) and offline checker with 27 altered-copy negative controls.

**Builds (closing run and all regressions).** Launcher `B469DC2F32D4`, `NoahCoop` `1DBEC4D10418`, `NoahTestDriver` `CDAFA7F7EF2A` (0 warnings, 0 errors; CRLF preserved on all modified `NoahCoop/*.cs`).

**Command.**
```powershell
pwsh -NoProfile -File .claude\skills\little-noah-coop\scripts\run-test.ps1 -Part Sandbox -Cases o -Seed 796719460 -DirectPad
```

**Closing run ([073316](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261229-073316), 10:33–10:41 local): VERIFIED, 61 passed, 0 failed, 27/27 altered-copy negative controls refused, 0 errors/exceptions across all three logs, personal saves unchanged, original plugins restored.**

| Part | Scenario | Observed across server, P1, and P2 |
|---|---|---|
| `waves-p1` | Multi-wave fight room `ma_0101_C_02_01` with Serenity Bandage (`acc_0600`, `ClearHeal`) equipped on P1 & P2; P1 kills waves and final enemy, plus late hit after kill | 3 waves, 9/9 enemies spawned and killed; `minWaveDelay=28 ms` (0 ms early lead), `clearDelay=(P1=777 ms, P2=28 ms)` (P1 waited cleanly for its last enemy's local death animation + `deadeffect` before `ClearContent`), 1 `death` and 1 `deadeffect` per kill in all 3, `refusedDead=1` (`enemy_not_alive`), 0 living enemies in clear census; doors locked `0/3` during fight (`closed=3`) and unlocked `3/3` (`[door_0,door_1,door_3]`, `cleared=1`) in all 3; `ClearHeal` healed both P1 (`60 -> 70`) and P2 (`60 -> 70`). 11/11 negative controls refused. (Prior run `071552` on `75A86DE1A63D` also demonstrated same-frame 4 ms simultaneous P1+P2 killing blow on `ge_0101_C_10` with P1 accepted `10->0`, P2 refused `enemy_not_alive` 4 ms later, and late hit refused 1.5 s later.) |
| `oob-p2` | Fight room `ma_0101_A_02_01`; one enemy (`ge_0101_A_11`) moved to `0.00,-35.00` on server, P2 kills the remaining 4 enemies and delivers the final blow | Server removed `ge_0101_A_11` out of bounds (`Gone`, `removed` in all 3, 0 `death`, 0 `deadeffect`, 0 drops); waves advanced normally (4 waves total), P2 delivered final kill (`ge_0101_A_07`), 1 `death` and 1 `deadeffect` per killed enemy in all 3, `minWaveDelay=20 ms`, `clearDelay=(P1=20 ms, P2=776 ms)`, 0 living enemies in clear census, doors `0/2 -> 2/2` (`[door_0,door_1]`, `cleared=1`) in all 3. 4/4 negative controls refused. |
| `doorguard` | Cleared stage room `ma_0101_A_02_01` with open doors `[door_0,door_1]`; `dev faildoor` warps server Noah onto `door_0` (`-7.00,0.00`) without `AuthorizedMove` | Server logged `event=exit type=MapJump ... refused=1` and `Server Noah refused an unauthorized room change (MapJump)`, `RoomMovesRefused 0->1`, all 3 processes stayed in `stg_0101_n/ma_0101_A_02_01/1`; subsequent authorized `dev room` transitioned all 3 cleanly. 4/4 negative controls refused. |
| `mh-p1`, `mh-p2` | Distant Monster Houses (`13.3` units beyond server camera, `inCam=False`): P1 activates `MH_Switch` (`po_mns_02` in `ma_0102_A_mns_01`), P2 activates `MH_Switch_S` (`po_mns_07` in `ma_0102_A_emh_01`, element `Ice` via `MonsterHouseMenu`) | Idle server Noah blocked (`idleBlocked 0->1->2`), 7/8 forged invalid requests and duplicates rejected, 0 unknown-menu server pauses, **0 ms early wave lead** (`minWaveDelay=22 ms` in `mh-p1`, `19 ms` in `mh-p2`), 10/10 enemies each had 1 `death` and 1 `deadeffect` across all 3, switches `[po_mns_02:1]` and `[po_mns_07:1]` synced in all 3, 0 living enemies in all 3 clear censuses. 8/8 negative controls refused. |

**Targeted regressions (all on the exact closing build `1DBEC4D10418`).**
- Ordinary two-player combat and room clear (`-Part Sandbox -Cases c`): run [074129](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261229-074129) **VERIFIED**, 81 passed, 0 failed; also confirmed the double-drop fix with identical `770` gold on both P1 and P2 (vs P2's `1490` before Step 12).
- Server-only enemy spawning, waves, Monster House switch & solo control (`-Part Sandbox -Cases g`): `waves1` in [074622](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261229-074622) passed 46/46 (`ma_0101_C_01_01` is not in seed `796719460`'s stage graph); `switch1,solo` in [075202](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261229-075202) passed 24/25 with **`WaveLeads count=0`** (eliminating Step 04's 3–4 ms / 2 s early `wav_mns` leads; the 1 `rule 5` note on `ge_01mns01_028` was `Clear-Monster`'s `dev clear` killing a wave-2 enemy 49 ms after spawn before the 100 ms Packet 24 tick, so clients cleanly skipped spawning an already-killed record).
- Native encounters, Monster House retries/link-cut, and `Advance-Stage` (`-Part Encounter`): run [080206](../SpacewarTest/Evidence/v0.5.1-b-encounter/20261229-080206) passed all 27 encounter, `MH_Switch`/`MH_Switch_S`, retry (`refused`/`lost 2`), `Advance-Stage` (`stg_0101_n -> stg_0102_n`), idle-Noah, forged/duplicate, and save-integrity checks (2 non-encounter harness/aim notes: `Driver` returned void on `dev ai on`, and 1 un-held edge-room aim diff on `ge_0101_C_29`).
- Attack and hit validation + forged packets (`-Part Sandbox -Cases i`): focused `NOAH_HIT_PARTS=forge` run [093307](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261229-093307) **VERIFIED**, 109 passed, 0 failed (earlier full `-Cases i` run `080755` was marked `LOST` by a GPU driver reset `nvlddmkm 153` after 144 passed checks).
- Enemy targeting and 3-second damage pull (`-Part Sandbox -Cases k`): run [091218](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261229-091218) **VERIFIED**, 70 passed, 0 failed.
- Safety pauses and personal-menu recovery (`-Part Sandbox -Cases m`): full run [090441](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261229-090441) passed 28/30 (`personal`, `shared`, `unknown`, `solo-depart`, and failed-save freeze counts passed; under busy GPU load P1's pre-hold setup swing missed `k=-1`), followed by focused `NOAH_PAUSE_PARTS=failsave` run [092337](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261229-092337) **VERIFIED**, 19 passed, 0 failed.
- Hit reactions, knockback, invincibility, stun & hurt (`-Part Sandbox -Cases n`): full run [085632](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261229-085632) passed 50/51 (`interrupt`, `noflinch`, `invul`, `stun`, P1 hurt + bystander P2 unhit, P2 hurt; 1 bystander clip on P1 during P2 hurt) plus focused `NOAH_REACT_PARTS=hurt` run [092755](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261229-092755) 19/20 (P2 hurt + bystander P1 unhit, P1 hurt; 1 bystander clip on P2) — zero reaction regressions across all 5 parts.

**Runs.**

| Run | Local start | Lost to the driver | What happened |
|---|---|---|---|
| [070334](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261229-070334) | 10:03 | no | First full Case `o` (`E3A37389CD79`): FAIL, 56/63 — passed `doorguard` and `mh-p1`, caught `MonsterHouseMenu.OnClick` missing `bExit = true` (left P2 stuck in `state=Menu` on `mh-p2`), revealed regular room door locks are `LockingDoor`/`MonsterDoor` barriers in `PlacementObjectManager.BehaviorList`, and caught two test-script setup issues (`party hp 60` pinning HP after native `ClearHeal 60->70`, and `clear 10 stay` stranding P2 on `y=2.32` in `oob-p2`) |
| [071552](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261229-071552) | 10:15 | no | Full Case `o` (`75A86DE1A63D`, after `bExit = true`, `LockingDoor` door tracking, `dmg hp 60`, floor positioning): **VERIFIED**, 60/60 (same-frame 4 ms P1+P2 simultaneous killing blow refused as `enemy_not_alive`, `ClearHeal 60->70` both players, doors `0/3->3/3` and `0/2->2/2`, `doorguard`, `mh-p1`/`mh-p2` 0 ms wave leads); offline re-check with stricter wave-reset checker passed all 5 parts (26/26 controls) |
| [072511](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261229-072511) | 10:25 | no | `-Cases c` regression (`75A86DE1A63D`): FAIL, 64/65 — confirmed double-drop fix (identical `770` gold on P1 and P2) and caught P1 clearing 0.7 s before its own final enemy (`23.1`) finished its death animation (`HasLivingLocalEnemy` checked `!IsDeath()` instead of active presence); fixed with `HasActiveLocalEnemy` and added `clear-before-death`/`clear-before-deadeffect` rule to `Assert-Clear.ps1` |
| [073052](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261229-073052) | 10:30 | yes | Case `o` (`1DBEC4D10418`): LOST (`nvlddmkm` 153 at 10:32:08) |
| [073316](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261229-073316) | 10:33 | no | Full Case `o`, closing run (`1DBEC4D10418`): **VERIFIED**, 61/61, 27/27 negative controls refused, 0 errors/exceptions across all 3 logs |
| [074129](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261229-074129) | 10:41 | no | `-Cases c` regression (`1DBEC4D10418`): **VERIFIED**, 81/81, identical `770` gold on P1 & P2 |
| [074622](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261229-074622) | 10:46 | no | `-Cases g` (`waves1,fliers,switch1,solo`, `1DBEC4D10418`): `waves1` passed 46/46; stopped at `fliers` because `ma_0101_C_01_01` is outside seed `796719460`'s stage |
| [075202](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261229-075202) | 10:52 | no | `-Cases g` (`switch1,solo`, `1DBEC4D10418`): 24/25 passed, **`WaveLeads count=0`**, `solo` passed; 1 `rule 5` note (`ge_01mns01_028` killed by `dev clear` 49 ms after spawn before Packet 24 tick) |
| [075751](../SpacewarTest/Evidence/v0.5.1-b-encounter/20261229-075751) | 10:57 | no | `-Part Encounter` (`1DBEC4D10418`): FAIL (harness regex anchor `^dev:` in `TriggerEncounters.ps1` `Recorder` on timestamped server trace) |
| [080011](../SpacewarTest/Evidence/v0.5.1-b-encounter/20261229-080011) | 11:00 | no | `-Part Encounter` (`1DBEC4D10418`): FAIL (array-to-bool coercion on line 42 of `TriggerEncounters.ps1`) |
| [080206](../SpacewarTest/Evidence/v0.5.1-b-encounter/20261229-080206) | 11:02 | no | `-Part Encounter` (`1DBEC4D10418`): 27/29 passed — all encounter, `MH_Switch`/`MH_Switch_S`, retry/link-cut, `Advance-Stage`, idle-Noah, forged/duplicate, and save checks passed |
| [080755](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261229-080755) | 11:07 | yes | `-Cases i` (`1DBEC4D10418`): LOST (`nvlddmkm` 153 at 11:42:47) after 144 passed checks |
| [085632](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261229-085632) | 11:56 | no | `-Cases n` (`1DBEC4D10418`, busy GPU): 50/51 passed (`interrupt`, `noflinch`, `invul`, `stun`, P1 hurt + P2 hurt; 1 bystander clip on P1 during P2 hurt) |
| [090441](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261229-090441) | 12:04 | no | `-Cases m` (`1DBEC4D10418`, busy GPU): 28/30 passed (`personal`, `shared`, `unknown`, `solo-depart`, freeze checks passed; P1 setup swing missed `k=-1` before `failsave`) |
| [091218](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261229-091218) | 12:12 | no | `-Cases k` regression (`1DBEC4D10418`): **VERIFIED**, 70/70 |
| [092135](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261229-092135) | 12:21 | yes | `-Cases m` (`NOAH_PAUSE_PARTS=failsave`, `1DBEC4D10418`): LOST (`nvlddmkm` 153 at 12:22:37) |
| [092337](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261229-092337) | 12:23 | no | `-Cases m` (`NOAH_PAUSE_PARTS=failsave`, `1DBEC4D10418`): **VERIFIED**, 19/19 |
| [092755](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261229-092755) | 12:27 | no | `-Cases n` (`NOAH_REACT_PARTS=hurt`, `1DBEC4D10418`): 19/20 passed (P2 hurt + bystander P1 unhit, P1 hurt; 1 bystander clip on P2) |
| [093152](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261229-093152) | 12:31 | yes | `-Cases i` (`NOAH_HIT_PARTS=forge`, `1DBEC4D10418`): LOST (`nvlddmkm` 153 at 12:32:27) |
| [093307](../SpacewarTest/Evidence/v0.5.2-b-sandbox/20261229-093307) | 12:33 | no | `-Cases i` (`NOAH_HIT_PARTS=forge`, `1DBEC4D10418`): **VERIFIED**, 109/109 |

#### Not verified (step 12)

- Reward grant allocation, wallet splits, chest pickup races, and permanent award delivery (Steps 17–21 and v0.5.3-b; Step 12 verifies one `death` and one `deadeffect` drop burst per kill).
- Monster House door lock/unlock counts inside a stage-graph Monster House room (`mh-p1` and `mh-p2` used `MapJump` Monster Houses `ma_0102_A_mns_01` and `ma_0102_A_emh_01` where `mCurrentMapData.doorList` is empty, while stage rooms `ma_0101_C_02_01` and `ma_0101_A_02_01` verified `LockingDoor` lock->unlock `0/3->3/3` and `0/2->2/2`, and `mh-p1`/`mh-p2` used server `dev clear` because `MapJump` rooms outside the current stage ignore client damage).
- Boss-room wave/summon clears and boss exit doors (Step 13).
- Natural gameplay fall out of bounds without developer positioning (tested via `dev hit move <gen> 0 -35` on server).
- Live re-entry into an active wave or mid-clear room (v0.5.5-b) and real two-PC network latency / packet loss (v0.5.6-b).
