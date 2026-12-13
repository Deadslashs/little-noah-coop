# Testing the co-op mod on one PC

How the mod is tested: two copies of the game on one PC, played by bots, filmed and logged. Everything here is **for testing only**. None of it ships in the installed mod: the test driver, the fresh test save, the bots and the test commands live in `SpacewarTest/` and in the test copies of the game.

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
| Launcher | `SpacewarTest/Start-Dual.ps1` | Installs the mod and the test driver into both copies, starts both games and places the windows side by side. |
| Test driver | `SpacewarTest/GameDriver/` (`NoahTestDriver.dll`, a separate BepInEx plugin) | Gets both games into play, runs the bots and the test commands, writes `trace.log`. Only in the test copies. |
| Connection | `SpacewarTest/GameDriver/DualTransport.cs` | The two games talk over UDP on the PC itself (`127.0.0.1`, a random port), carrying the same messages as Steam would. `-SteamBridge` sends them through a Steam relay instead. |
| Fresh save | `SpacewarTest/FreshSave` (not in git) | The save both games start from. See [The fresh save](#the-fresh-save). |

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

A test passes only with **0 exceptions** in both games' mod logs.

### Test scripts

The test scripts are in `SpacewarTest/Scenarios/`. Each one launches both games from the fresh save and walks into a run (unless given `-NoLaunch`), then prints what it found. Pictures and copied logs go to `SpacewarTest/Results/<test>` (not in git).

```powershell
pwsh -NoProfile -File SpacewarTest\Scenarios\Test-Spawns.ps1 -Seconds 150
```

| Script | Checks |
| --- | --- |
| `Test-Spawns.ps1` | Bots clear rooms while the script compares live enemy IDs, names, HP and chests. Flagged snapshots are diagnostic because the games are sampled in sequence. Use the controlled checks below for host-only spawning. |
| `Test-RoomClear.ps1` | Both games agree on when a room is cleared, and on its chest. |
| `Test-Leave.ps1` | Leaving a room together: the guest follows, the host walks to the exit. Filmed. |
| `Test-Events.ps1` | The summon stone from each side, facing, attacks both ways, and the "gather together" banner. Filmed. |
| `Test-Effects.ps1` | Effects of the summon stone and of each Noah's swings show in both games. Filmed. |
| `Test-Pose.ps1` | Both Noahs facing each way, running, jumping and attacking, with model-tree reports. |
| `Test-Fliers.ps1` | Every live enemy's position in both games every 2 s, to spot enemies stuck in walls or ledges. |
| `Test-Stages.ps1` | A long play-through (up to 35 minutes): stage, room, kills, gold, refused exits and fall rescues every 30 s. |
| `Test-SteamServer.ps1` | v0.5.0-b: the server's anonymous Steam login next to P1's signed-in client under Little Noah's App ID, with messages both ways, in both startup orders; the server stays signed in after P1's client closes. Evidence in `SpacewarTest/Evidence/v0.5.0-b-steam/` (Steam IDs masked). |
| `Test-ServerSave.ps1` | v0.5.0-b: one copy without graphics, from the fresh profile, to town and the first dungeon, stopped as in a crash, then reloaded from its own save; checks the stage and room match and P1's real save is unchanged. Evidence in `SpacewarTest/Evidence/v0.5.0-b-save/`. |

Building blocks:

| Script | Does |
| --- | --- |
| `Start-Run.ps1` | Launch both games from the fresh save and walk the host into Floating Ruins. |
| `Send-Command.ps1 -Role Host\|Guest -Action '<command>'` | Send one driver command. `-Frame` saves a screenshot from inside the game. |
| `EnemyReplication.ps1` | Compares the enemy reports of two games from the same room (IDs, names, HP, missing or extra enemies). Used by `Test-Spawns.ps1`. To be extended to compare the server with both players' games (v0.5.2-b). |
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

## Limits of the one-PC test

- Both games are on one PC, so the connection is near-instant. Lag and lost messages need a real two-PC session, or the planned lag option above.
- The bots are slower and clumsier than people: they take longer to close a gap, and some ledges need `pull`.
- Each game has its own camera, so the same moment can look different in the two windows even when both games agree.
- A v0.5.x-b sandbox runs three copies of the game on one PC (two players and the server). That is heavier than the real setup, where P2's copy runs on another PC, so judge CPU, memory and frame times on the real setup too.

## Before each milestone is done

**Sandbox verification completes a development milestone.** Use two isolated game instances on one PC. A second physical PC is optional during development.

| Status | Evidence |
| --- | --- |
| Planned | Work is queued. |
| In development | Implementation is underway. |
| Implemented | The code is in place. Verification is pending. |
| Sandbox verified | The milestone passed its [acceptance criteria](PERSISTENT-SESSION.md#8-milestones) on both instances. Development can proceed. |
| Real-world verified | Two people on separate PCs also confirmed the behavior on the recorded build. |

For each sandbox pass, record the build, date, scenario, expected result, actual result and evidence for both players. Run bots where applicable, compare both logs and inspect both windows. Check both saves when progress, rewards or recovery are involved. Include simulated latency once supported and record the settings. Identify any coverage gaps. A clean exception count alone cannot establish a pass.

For example, v0.5.2 needs a full stage with no remote Noah despawn or respawn during in-stage room changes. Check both actor logs as well as the visuals. A single successful transition is insufficient.

**Third-copy milestones (v0.5.x-b)** need three isolated processes on one PC: P1's game, P2's game and the background server, each with its own profile. Evidence covers both game windows, the server log, both player saves and the server's world save. Apply the [third-copy checks](#third-copy-checks-v05x-b) as each feature becomes available.

## Third-copy checks (v0.5.x-b)

Record the build, the startup order and all three processes for each check. A pass needs both player saves and the server's world save to match what was expected.

**Server startup**
- The server logs into Steam anonymously and never takes a player slot.
- It starts from a fresh profile seeded only with the world data it needs from P1, reaches town and an eligible dungeon without test commands, and runs with nobody at the controls through tutorials, story prompts, loading screens and pauses.
- It reloads its own save after a restart. P1's save files stay unchanged, and the server never writes to either player's save.
- Its own Noah never affects targeting, collisions, loot, exits, camera checks or defeat.
- It plays no audio. No-graphics mode does not turn sound off: on 2026-12-14 the server still loaded Windows audio (`MMDevApi.dll`, `AUDIOSES.DLL`). Check that the server process opens no audio session and never appears in Windows' volume mixer.

**Connections**
- Both players connect with stable identities, and the server never counts as a third player.
- P2 keeps playing after P1's game closes, then the reverse. A player who returns rejoins the live world without rolling it back.
- A repeated or failed launch never starts a second server for the same session.

**Recovery** (from v0.5.3-b, once checkpoints exist)
- Close each client, cut P1's internet, crash the server, and restart P1's PC. After each, both players agree on the room and state, with no duplicate loot, rewards or players.
- Interrupt a checkpoint write: the server restores the previous valid copy and shows how much progress was lost.
- Interrupt combat, a room change and a payout, and reconnect twice. End session saves and stops the server cleanly.

**Before release**
- Play a full stage, a boss, loot and the return to town. Compare both windows, all logs and all saves.
- Measure CPU, memory and responsiveness on P1's PC during a boss fight.
- Repeat on two PCs over Steam. A crash, failed restore, missing evidence, duplicate reward or stranded player blocks the release.

## Enemy AI in v0.5.3

Run this check with mirrored spawning and repeat on the integrated host-only build if adopted. Passing the spawning experiment is independent of this requirement.

1. Confirm a solo game and the host can run enemy AI. On a connected guest, check that the original `EnemyController.UpdateEnemyThink` is skipped before the first snapshot and during room changes.
2. In a test build, withhold enemy updates for at least one second while keeping the session connected. This exceeds the former 450 ms fallback. Record both games and the guest's AI calls. Confirm the host keeps making decisions and the guest never independently retargets or starts a new attack. Distinguish animation already in progress from a new decision.
3. Restore updates. Verify guest actions follow the host again and compare IDs and HP after settling. Score visual smoothing separately. End the session and confirm local AI works again in solo play.

Record the build, spawning model and evidence. A role check alone does not verify a live packet gap.

## Server-only spawning (v0.5.2-b)

Only the server spawns enemies. Both players' games have their own spawning disabled and show what the server sends. There is no mirrored-spawning fallback: a failure is fixed on the server.

1. Test an ordinary wave, a flying enemy and a boss that summons additional enemies. Trigger each encounter from P1, then from P2, and inspect both games and the server log, including repeated summons.
2. Check that the server's own Noah never triggers a wave, and that a trigger spot outside the server's camera still works when a player walks into it.
3. Confirm one copy in each player's game per server enemy through each wave using the controlled checks below. Record spawn and removal events on all three processes. Equal counts alone can hide a missing enemy and a duplicate.
4. Verify movement, hits from both players, HP, deaths, loot and room clear. Check that each reward is granted once and that no leftover enemy in a player's game blocks the exit.
5. Record the build, evidence and outcome for each case. Repeat these checks after combat and run sync are integrated.

Judge movement by whether each player's game follows the correct enemy. Evaluate visual smoothness separately because network updates can arrive unevenly under either spawning model.

### Controlled replication checks

Rebuild the test driver for both sandbox copies. With the encounter already running, use the first command after spawns settle, after each summon and after damage from each player. Use the second after the last death before leaving the room. Neither command launches games, starts bots or changes the spawning model.

```powershell
pwsh -NoProfile -File SpacewarTest/Scenarios/Test-Spawns.ps1 -ReplicationOnly
pwsh -NoProfile -File SpacewarTest/Scenarios/Test-Spawns.ps1 -ReplicationOnly -ExpectClear
```

Save the JSON for each checkpoint. Check the live ID list against the preceding snapshot to confirm new summons appear and killed enemies disappear. The live check requires at least one active, living enemy. The clear check requires zero on both sides. Both require complete reports in the same known room, unique IDs and matching names and HP per ID. Missing IDs, extra guest copies and mismatches block a pass. The reports are sequential, so repeat a sample taken during a transition after both games settle. Investigate persistent differences. Missing evidence is inconclusive.

These snapshots cannot prove independent guest spawning is disabled or capture every short-lived enemy. Use the prototype configuration, spawn logs and gameplay checks above as well.

## Native revival and run endings in v0.5.3

1. Record a solo baseline with and without a native extra life. Capture the activation prompt if present, `Continue` count, death and recovery states, and return to control. Use a [Revival perk or Resurrection Doll](PASSIVES-AND-SKILLS.md).
2. Repeat on host and guest separately. Compare each player's own input, timing and extra-life consumption with solo play. The other player's count must stay unchanged. A pending or successful revival must never force results, rewards or a town transition.
3. Trace the observed `Dead` and `RunEnding` signals separately from the confirmed run outcome. Verify both players follow an actual clear or failure through results and town once. Record which native signal confirms the ending. Do not infer defeat from elapsed time.

This milestone synchronizes the outcome. Spectating, leadership changes and the all-down rule are tested in v0.5.4.

## Shared loot (D4)

**Partially implemented.** Steps 1 and 2 check existing shared loot for regressions. Step 3 is the remaining Next task. Use a separate row in the test results for each category, item ID and collection order. Record the build, both players' outcomes and supporting logs. Fix and retest missing or duplicate grants. Keep D4 open until every shared and individual category passes in the sandbox.

1. Open an unlocked normal, rare, super rare and large chest in the sandbox. Alternate who opens each chest. Compare the contents and placement IDs in both games using the item reports and chest logs.
2. Have both players attempt to collect the same drop. Check that only one player receives it and it disappears in both games. With two identical drops, confirm the second placement remains collectible.
3. List the item IDs for boss rewards, quest items and other key items. Record both players' inventories or progression before and after each grant. Test host first and guest first wherever collection order applies. Verify each player receives their own reward once. Flag untested IDs for review.
4. Record locked chests and shops separately. An ordinary chest pass does not verify key spending or purchases.

## Guest rewards (D3)

For v0.5.3, use isolated sandbox profiles with recorded starting balances and progression. Include a confirmed clear and a confirmed failure in the three consecutive run checks. Verify the guest follows a confirmed clear while alive.

1. Record what each player earned and the bonuses that apply to that player for the outcome. Use different bonuses where possible to detect swapped values.
2. Compare both results screens with the expected individual payouts. Check both players return to town.
3. Reload both profiles and compare each save with its own starting state and expected changes. Check that each payout was applied once, unrelated progress is intact and the guest's results did not overwrite the host's.

For v0.5.5, repeat with disconnections and crashes around the results screen. Verify recovery before and after a payout is saved, including a second reconnect. Record missing or duplicate rewards as failures.

## Downed players in v0.5.4

Use isolated profiles. Capture phase logs, both cameras, wave IDs and enemy reports. Record the room and player state before and after each transition.

1. Repeat the [native revival checks](#native-revival-and-run-endings-in-v053). A player who self-revives keeps control without entering spectator mode, handing off leadership or receiving another revival for that fall at the next boss.
2. With no extra life left, down the host. Confirm the host watches the guest and the world keeps running. Only the survivor draws aggro. Have the guest choose exits across multiple rooms without waiting for the spectator to gather or take a stone.
3. Trigger a wave by walking into it, then clear a wave that starts another wave. Verify the host processes each trigger once. Run the [replication checks](#controlled-replication-checks) for each wave and the boss. Confirm the host still runs enemy AI.
4. Clear the boss. Verify one revival, normal cameras and host-led exits again. Repeat with only the guest down and confirm the host keeps leading.
5. Apply simultaneous lethal damage with zero, one and two players eligible for native revival. Wait for both outcomes. If one revives, that player leads while the other spectates. If both revive, both keep playing. Only if both remain down should a single shared defeat trigger results.

## Two-PC playtests and bugs

Before a major public release, play with another person on separate PCs. Verify the features in scope, including Steam discovery, invitations and recovery from real network interruptions when available. Keep anything the sandbox cannot exercise explicitly unverified until tested.

Record issues found during these sessions in the [roadmap Bugs section](https://deadslashs.github.io/little-noah-coop-roadmap/#bugs). Include the build, steps, expected behavior, what each player saw, open or resolved status and the retest result. Keep raw logs, save files and player identifiers private. Mark a report resolved after reproducing the scenario on a fixed build and confirming the fix. Keep sandbox failures with the relevant development task.
