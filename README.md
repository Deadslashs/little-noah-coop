# Little Noah Co-op

An unofficial online co-op mod and launcher for **Little Noah: Scion of Paradise** (Steam, Windows).

The [published co-op roadmap](https://deadslashs.github.io/little-noah-coop-roadmap/) is the single source of truth for priorities, milestone order and reported progress. Local HTML copies may differ.

Two players, two PCs, one Steam friends lobby. Each player controls their own Noah in their own game, with the game's own camera, controls, audio and HUD. The host's game decides the room, chests and enemies, and the guest follows. No screen streaming: only small gameplay messages cross the connection.

> **Status:** early and experimental. The current release is **v0.3.10**, and **v0.4.0** is in development. Expect bugs and desyncs, and keep backups of your saves.
> The long-term goal is seamless co-op: one persistent session the two of you play through together.

## What works today (v0.3.10)

- Host and join through a Steam friends lobby (2 players). Steam relays the connection, so there's no port forwarding.
- You see your teammate's Noah moving, facing the right way and showing character effects in your game.
- Your teammate's Steam name and HP appear over their Noah. Host labels are gold, guest labels are blue.
- You see your teammate's equipped Lilliputs.
- Teammate damage numbers appear in their label color. Your own keep the game's original colors.
- The guest can follow the host into the host's room (experimental, still being verified across two PCs).
- The launcher installs BepInEx, installs or repairs the mod, and updates itself from GitHub Releases.

**Not yet shared:** enemies, loot placement and campaign progress are still simulated separately in each player's game, and damage reports from your teammate are visual only. Synchronized enemies and chests are being built for v0.4.0. See [ARCHITECTURE.md](ARCHITECTURE.md).

## Requirements

- Windows x64 and Little Noah: Scion of Paradise on Steam.
- Both players signed in to Steam, with the game installed and the **same mod version**.
- Internet access the first time you install, to download BepInEx.

## Install

1. Close the game.
2. Download `NoahCoop-<version>-Windows-x64.zip` from the [latest release](https://github.com/Deadslashs/little-noah-coop/releases/latest).
3. In Steam, right-click **Little Noah** and choose **Manage → Browse local files**.
4. Extract the zip there, so `NoahCoopLauncher.exe` sits next to `LittleNoah.exe`.

The first time you click **Host a lobby** or **Join friend**, the launcher downloads and checks the official **BepInEx 6 IL2CPP build 793** from builds.bepinex.dev, then installs the mod.

## Play

**Host**
1. Run `NoahCoopLauncher.exe` and click **Host a lobby**. The game starts through Steam.
2. In game, the lobby panel shows a numeric **lobby ID**. Click **Copy lobby ID** (or press Ctrl+C) and send it to your friend.
3. Enter a playable room.

**Guest**
1. Run `NoahCoopLauncher.exe`, paste the host's lobby ID, and click **Join friend**.
2. The game starts and connects to the host. The launcher tries to start a guest profile in an empty save slot (Normal difficulty) and load into the host's room. If all your slots are full, pick a profile yourself.

### In-game controls

| Action | Keyboard | DualSense / controller |
|---|---|---|
| Open the host panel | F7 | Hold L1 + R1, tap D-pad Up |
| Open the join panel | F6 | Hold L1 + R1, tap D-pad Down |
| Leave the lobby | F5 | Hold L1 + R1, tap D-pad Left |
| Shared pause: ask, agree, go on, or take it back | F2 | Hold L1 + R1, tap D-pad Right |
| Copy lobby ID (host panel) | Ctrl+C | Triangle |
| Paste lobby ID (join panel) | Ctrl+V | Square |
| Join (join panel) | Enter | Cross |
| Say you are ready, or not (P2, lobby panel in town) | R | Square |
| Shared pause (lobby panel) | Click **Pause** | Cross |
| Close the panel | Esc | Circle |

In the join panel on a controller, D-pad Up/Down picks a digit, Right adds it and Left erases.

## Updating

In release mode the launcher checks GitHub Releases each time it opens. When a newer version is available, close the game and click **Install update**. The launcher downloads and checks the zip, replaces the launcher and the mod, then reopens. Saves and mod settings are kept. **Both players should update before playing together.**

## Uninstall

Delete these from the game folder: `NoahCoopLauncher.exe` and `BepInEx\plugins\NoahCoop\`. To remove BepInEx as well, also delete `winhttp.dll`, `doorstop_config.ini`, `.doorstop_version`, `changelog.txt` and the `BepInEx` and `dotnet` folders. Steam's **Verify integrity of game files** does not remove mod files.

## Building from source

The repository lives inside the game's install folder. `.gitignore` is an allow-list, so only the mod's own source and docs are tracked, never game files.

| Folder | Contents |
|---|---|
| `NoahCoop/` | The BepInEx IL2CPP plugin (.NET 6). Building `NoahCoop.csproj` also copies the DLL into `BepInEx/plugins/NoahCoop/`, replacing the installed mod. |
| `NoahCoopLauncher/` | Launcher, mod installer and self-updater (Windows Forms). |
| `SpacewarTest/` | Tools for testing two game instances on one PC over Steam. |

To build the plugin you need the .NET SDK, and BepInEx must have been run once (it generates `BepInEx/interop/`):

```powershell
dotnet build NoahCoop/NoahCoop.csproj -c Release
```

**Protect local builds.** Build the new launcher with PowerShell 7 using `./NoahCoopLauncher/Build.ps1`. Back up the existing launcher and copy just `NoahCoopLauncher/bin/NoahCoopLauncher.exe` beside `LittleNoah.exe`. Run `.\NoahCoopLauncher.exe --dev` each time you test a local plugin. Older launchers may ignore this flag. Rebuild older plugins once to add version metadata.

Opening the launcher normally selects **release mode**. Hosting or joining restores the bundled plugin if its SHA-256 differs, even when the version number matches. See [package checks](docs/TESTING.md#launcher-package-checks).

## Disclaimer

This is a fan project. It is not affiliated with or endorsed by Cygames. It contains no game files or assets: you need your own copy of the game. Use it at your own risk and keep backups of your saves.
