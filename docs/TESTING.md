# Testing the co-op mod on one PC

How the mod is tested: two copies of the game on one PC, played by bots, filmed and logged. Everything here is **for testing only**. None of it ships in the installed mod: the test driver, the fresh test save, the bots and the test commands live in `SpacewarTest/` and in the test copies of the game.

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
| `enemies` | Every enemy: mod sync id, position, HP, death flags. |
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
| `Test-Spawns.ps1` | Bots clear rooms while both games are compared: live enemies per room and the chests. Pictures on any difference. |
| `Test-RoomClear.ps1` | Both games agree on when a room is cleared, and on its chest. |
| `Test-Leave.ps1` | Leaving a room together: the guest follows, the host walks to the exit. Filmed. |
| `Test-Events.ps1` | The summon stone from each side, facing, attacks both ways, and the "gather together" banner. Filmed. |
| `Test-Effects.ps1` | Effects of the summon stone and of each Noah's swings show in both games. Filmed. |
| `Test-Pose.ps1` | Both Noahs facing each way, running, jumping and attacking, with model-tree reports. |
| `Test-Fliers.ps1` | Every live enemy's position in both games every 2 s, to spot enemies stuck in walls or ledges. |
| `Test-Stages.ps1` | A long play-through (up to 35 minutes): stage, room, kills, gold, refused exits and fall rescues every 30 s. |

Building blocks:

| Script | Does |
| --- | --- |
| `Start-Run.ps1` | Launch both games from the fresh save and walk the host into Floating Ruins. |
| `Send-Command.ps1 -Role Host\|Guest -Action '<command>'` | Send one driver command. `-Frame` saves a screenshot from inside the game. |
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

## Before each milestone is done

Each milestone in [PERSISTENT-SESSION.md](PERSISTENT-SESSION.md#9-testing) needs a passing one-PC test and then one real two-PC session.
