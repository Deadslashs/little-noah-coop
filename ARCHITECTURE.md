# Native co-op architecture

Both PCs run Little Noah. Each player controls a local Noah with the game's own camera, controls, audio, equipment and HUD. The host determines the room, chest contents, pickup ownership and synchronized enemy state. The guest renders that state locally. No screen images, audio or save files cross the connection.

## Roles

| Responsibility | P1 host | P2 joiner |
| --- | --- | --- |
| Steam | Creates a two-person friends lobby and shares the ID | Joins with that ID |
| Room | Publishes dungeon, seed, stage and map identifiers | Follows the host and starts near P1 |
| Movement | Controls P1 and displays P2 from snapshots | Controls P2 and displays P1 from snapshots |
| Lilliputs | Equips P1's own drops | Equips P2's own drops |
| Chests | Checks requests and publishes the contents | Requests an opening and reconstructs the host's drops |
| Generated enemies | Publishes enemy position, facing, actions, HP and death | Applies snapshots and reports damage from local combat |

The [v0.3.9 release](https://github.com/Deadslashs/little-noah-coop/releases/tag/v0.3.9) distinguished human co-op from its optional AI companion. Human players had separate parties. The companion used the host run and followed a pickup-turn rule. Human co-op retains the separate parties without that rule.

## Steam and room membership

SteamLobby uses the game's existing Steamworks library and Little Noah AppID 1883260. Protocol 4 checks the connected peer before gameplay. The mod uses separate channels for handshake, poses, effects, health, party, damage text, chest messages and enemy state. Both players need matching builds.

OnlinePlayers sends the local pose up to 30 times per second. Each client draws the other Noah as a remote actor. GuestEntry follows the host's room address. The launcher guest flow can create a guest profile in an empty slot. Campaign saves remain local. Room following and a shared encounter do not merge two profiles.

## Host decisions

ChestSync checks the room, placement, distance and item ID before granting a guest request. The host publishes ordinary unlocked chest contents and awards by placement ID. Repeated item types can represent distinct drops. Consuming one Ratty does not remove another Ratty from the same chest. Mission objects, shops and keyed chests are outside the free-chest protocol.

PartySync exchanges equipped summon IDs for displaying the other party. CompanionBag uses separate temporary battle data for that representation and restores the local player's managers after updating it. The local inventory and HUD stay with the local player.

WorldSync matches enemy generator IDs inside a room. The host sends snapshots. A guest reports observed hit damage. The host checks peer, room, sequence, target and distance before applying a change. This is a cooperative trust model. The host does not recompute every damage roll. Local predictions, scripted actors, events and independent profile progress can still diverge.

## One-PC Steam test

Two isolated game processes use the real game AppID. External Spacewar helpers use AppID 480. One helper uses the signed-in Steam client, the other logs in as an anonymous game server. After a challenge round trip they forward packets between Steam and the local test processes. The driver checks source endpoint, session, sender role, channel, length and lobby. This bypasses friends-lobby discovery during the test.

[Testing](TESTING.md) describes reproduction and limitations. [Progress](PROGRESS.md) lists priorities.
