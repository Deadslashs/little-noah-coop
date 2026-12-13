# Native co-op architecture

Both PCs run Little Noah. Each player controls a local Noah with the game's own camera, controls, audio, equipment and HUD. The host determines the room, chest contents, pickup ownership and synchronized enemy state. The guest renders that state locally. No screen images, audio or save files cross the connection.

## Launcher modes and packaging

The launcher defaults to release mode. It checks GitHub for updates and verifies the installed plugin against the bundled SHA-256 before hosting or joining. A mismatch triggers backup and replacement after the game closes. Extra copies are disabled. The legacy PluginVersions.txt table only labels old builds. It cannot authorize them.

Development mode (`--dev`) skips release checks, update recovery and plugin repair. An interrupted update blocks launch. Back up local work before recovering in release mode. Development trusts a local NoahCoop assembly with a three-part file version and rejects missing, unreadable or duplicate builds. Both modes still check BepInEx and compare the selected version with the running game's log. Restart after rebuilding the same version because the log records no hash.

`NoahCoop/Plugin.cs` supplies the BepInEx version and DLL file version. `NoahCoopLauncher/Build.ps1` builds with SkipDeploy, reads that file version and hashes the same DLL it embeds and packages. Generated BuildInfo supplies the launcher assembly version, update comparison and repair digest. The updater verifies the downloaded ZIP separately against the GitHub asset digest. Building a package does not publish a release.

## Roles

| Responsibility | P1 host | P2 joiner |
| --- | --- | --- |
| Steam | Creates a two-person friends lobby and shares the ID | Joins with that ID |
| Room | Publishes dungeon, seed, stage and map identifiers | Follows the host and starts near P1 |
| Movement | Controls P1 and displays P2 from snapshots | Controls P2 and displays P1 from snapshots |
| Lilliputs | Equips P1's own drops | Equips P2's own drops |
| Chests | Checks requests and publishes the contents | Requests an opening and reconstructs the host's drops |
| Generated enemies | Runs enemy AI and publishes position, facing, actions, HP and death | Applies snapshots and reports damage from local combat |

The [v0.3.9 release](https://github.com/Deadslashs/little-noah-coop/releases/tag/v0.3.9) distinguished human co-op from its optional AI companion. Human players had separate parties. The companion used the host run and followed a pickup-turn rule. Human co-op retains the separate parties without that rule.

## Steam and room membership

SteamLobby uses the game's existing Steamworks library and Little Noah AppID 1883260. Protocol 4 checks the connected peer before gameplay. The mod uses separate channels for handshake, poses, effects, health, party, damage text, chest messages and enemy state. Both players need matching builds.

OnlinePlayers sends the local pose up to 30 times per second. Each client draws the other Noah as a remote actor. GuestEntry follows the host's room address. The launcher guest flow can create a guest profile in an empty slot. Campaign saves remain local. Room following and a shared encounter do not merge two profiles.

## Host decisions

ChestSync checks the room, placement, distance and item ID before granting a guest request. The host publishes one shared set of drops for ordinary unlocked chests (normal, rare, super rare and large). Each pickup has one owner, tracked by placement ID. Consuming one Ratty does not remove another Ratty from the same chest.

**D4 is partially implemented.** Shared chest contents and pickup ownership work. The [remaining sandbox checks](docs/TESTING.md#shared-loot-d4) cover individual grants of boss rewards, quest items and other key items. Mission objects, shops and locked chests fall outside the ordinary chest protocol. Exclusion alone does not establish that both players received a reward.

PartySync exchanges equipped summon IDs for displaying the other party. CompanionBag uses separate temporary battle data for that representation and restores the local player's managers after updating it. The local inventory and HUD stay with the local player.

WorldSync matches enemy generator IDs inside a room. The host sends snapshots. A guest reports observed hit damage. The host checks peer, room, sequence, target and distance before applying a change. This is a cooperative trust model. The host does not recompute every damage roll. Local predictions, scripted actors, events and independent profile progress can still diverge.

For v0.5.3, `WorldSync.Think` permits `EnemyController.UpdateEnemyThink` only offline or on the session host. Connected guests skip this decision loop before the first snapshot, during room transitions and throughout packet gaps. A session ending restores offline behavior. The rule applies with mirrored or host-only spawning. It does not freeze animation or physics. Position smoothing remains a separate rendering task.

## Run endings and native revival (planned)

Each player's game handles its own extra lives, including activation and consumption. The current session tracker maps both `Dead` and `EndDungeon` to `RunEnding`. Treat that as an observation. A death flag or tracked phase alone cannot authorize results, rewards or a return to town.

In v0.5.3 the host synchronizes an already confirmed clear or failure. While a native revival is unresolved, keep the run open. A successful revival returns that player to play without a payout or a co-op revival. See the [sandbox checks](docs/TESTING.md#native-revival-and-run-endings-in-v053).

In v0.5.4 the host determines defeat from both players' confirmed downed states. Resolve native revival independently for both players even on simultaneous lethal hits. Only a player who remains down enters the spectator system. When everyone is down and no revival is pending, use the same synchronized ending path.

## Planned survivor controls in v0.5.4

When the host is down, the host's camera follows the surviving guest and the host keeps simulating the world. The guest chooses exits and reports encounter triggers. The host validates them, starts waves, runs enemy AI and publishes room changes. The spectator cannot block an exit. After the next boss clear, the downed player revives and the host leads again. See [D1, D2 and D5](docs/PERSISTENT-SESSION.md#notes-per-rule). This requires a connected host throughout.

## One-PC Steam test

Two isolated game processes use the real game AppID. External Spacewar helpers use AppID 480. One helper uses the signed-in Steam client, the other logs in as an anonymous game server. After a challenge round trip they forward packets between Steam and the local test processes. The driver checks source endpoint, session, sender role, channel, length and lobby. This bypasses friends-lobby discovery during the test.

[Testing](TESTING.md) describes reproduction and limitations. [Progress](PROGRESS.md) lists priorities.
