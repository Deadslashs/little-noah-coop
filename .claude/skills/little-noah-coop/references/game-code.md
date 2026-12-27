# The game's code and the mod's

Unity 2020.3, compiled to native code (IL2CPP); the mod is a BepInEx plugin with Harmony patches, .NET 6.

## Rules that prevent crashes

- **Never patch a method that takes a struct larger than 8 bytes by value** (`Vector3`, `IntKey128` and so on). It has crashed the game. `native-type.ps1` marks them. Patch a safe caller, or read the state every frame. One old test patch breaks this rule (`FailureAudit.cs` on `GameTrigger.RunTigger`) and has run many times; that is luck, not a precedent. For switches the driver has `dev trace on`, which logs `call=object-action`.
- **Never patch `CharacterBehaviour.OnReaction`.** A logging prefix crashed both games at the first hit.
- Do not switch controllers off or on while a game runs. Two crashes followed that; the link is unproven.
- After a kill sent from elsewhere, use the game's `BattleCharaData.DeadEffect()`. HP 0 and a dead flag alone leave a walking, invincible enemy.

## Look before building

1. `native-type.ps1 -Find <word>` for the game's own system. Its method and field names are readable, the bodies are not.
2. For what a method actually does: a note in `docs/PERSISTENT-SESSION.md` first; then a logging patch on a safe method in the test driver; then disassembly. `SpacewarTest/Evidence/v0.5.2-b-step03/tools/dis`, if it is there, is a small reader for `GameAssembly.dll`. Keep addresses and a description in your own words. No game code or disassembly goes into the repo.
3. Check it live in isolation, then reuse it. Write down why, if you replace it.

## Facts that cost time to learn

- **Enemy objects are reused.** A second wave can get a dead enemy's object with the same handle (`index.version`). A handle, a Unity object or an instance ID is not an identity. The enemy's own record is safe: the call that removes the enemy ends the record and clears its handle at once. Anything else that kept the handle (a list of ours, a recorder) has to drop it itself.
- **The reused object also takes the old handle.** `EnemyGenerator.GenerateEnemy` does nothing for a record that still holds a valid handle, so clear `CharaHdl` before making a record again whose character a later enemy took.
- **A hit's identity:** `SkillHdl` is new at each skill start, `HitHdl` at each impact. An accessory explosion has a `HitHdl` but no skill behind it; a status tick has neither (0.0).
- **Across processes, an enemy is its generator record** (`gen=ge_0101_C_12`) in the same full room address: stage, map, room key, seed and the rest. Handles and life numbers (`20.1#2`) differ per process. Enemies spawned by an event have no record.
- **Every enemy, boss summons included, is made by `EnemyGenerator`**: `UpdateWaveCondition` starts the waves and `UpdateCharaGenerate` makes the enemies, on room entry and then every frame. In a co-op run only the server lets them run (`ServerEnemies.cs`, v0.5.2-b step 04).
- **`BattleCharaData.OnDead(attacker)` runs the attacker's on-kill perks.** Naming a stand-in throws, and naming this game's Noah fires that player's perks for somebody else's kill. A kill ordered from elsewhere names nobody (`null`).
- **A room outside the run's stage, reached by the game's map jump, arrives already cleared.** Players' hits take no HP there and it proves no fight. Monster Houses arrive that way too, but their switch still starts a wave: judge them by waves and lists.
- **The thief flees by its own game's decision.** Until step 05 it can leave one game while the server still has it, and is then made again.
- **A room is clear only when the game says so** (`ClearContent`, `cleared=1`). Between two waves the enemy list is empty too.
- **Each game is written for one player.** Anything called "the player" (`GameManager.PlayerController`) is that process's own Noah. On the server that is the hidden Noah nobody plays, who must not be targeted, hit, pick up or trigger anything (S09). Look for this wherever server behaviour surprises you.
- **Doors and supplies fire on position, not on collision.** The player character sets off a doorway zone even with its colliders off, and gets the run's starting supply once it passes a point in the first room.
- **Moving Noah between rooms**: arrive at a door's own spot (`toDoor_N`). Keeping the old position can land outside the room with the camera left behind, and an enemy outside the camera may not attack.
- **Enemies the game has not placed yet** spend their first moment elsewhere. Wait for that to end before measuring distances.
- **Two hosting modes share files.** The older one (P1's game is the host) and the server. Before testing a change, find out which of them reaches the line you changed.

## Changing it

- C# files use CRLF line endings; keep them. The Edit tool does, `sed` and heredocs may not.
- Test help belongs in the driver, off unless asked for. If the mod itself has to change for a measurement, stop and say why first.
- The driver reads some of the mod's private fields by name (`Mod("WorldSync")` in `Driver.cs`, for example). Before renaming a field, grep the driver for it, or a command goes silent.
- Normal hosting must stay the same when no test driver is present. That is a check, not an assumption.
- Build: `run-test.ps1` rebuilds the driver by itself. By hand: `dotnet build SpacewarTest/GameDriver/NoahTestDriver.csproj -c Release -p:SkipDeploy=true "-p:GameDir=$PWD"`. Without `SkipDeploy` a build goes into the installed game.
