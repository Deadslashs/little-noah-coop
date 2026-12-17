# Persistent session design

Current design · 15 December 2026 · [Published decisions](https://deadslashs.github.io/little-noah-coop-roadmap/#decisions) · [Server design](#third-instance-v05x-b) · [Acceptance criteria](#8-milestones)

> **Current track: v0.5.x-b.** Start with the third-instance design below. The earlier player-hosted design and its test results are retained for context. Earlier statements about unconditional joining, P1 running the world, shared rewards or milestone order cannot override the published decisions.

Goal: co-op that feels like Elden Ring's Seamless Co-op mod. The group joins once and stays together through the hub, runs, rooms, bosses, deaths and result screens. A player who drops can rejoin where the group is. The project's own custom rules override anything here that conflicts with them (see [Rules](#6-rules-decided-2026-12-12)).

## 1. Where v0.4.0 stands

| Area | Today | Code |
| --- | --- | --- |
| Steam lobby | Lives until F5 or game exit. Runs, deaths and room changes don't close it. | `SteamLobby.cs` |
| Room following | Guest follows the host's **dungeon + seed**, stage list/stage, and map. | `GuestEntry.Follow` |
| Room authority | While together, the guest's own MapJump/NextStage/EnterStage/EnterDungeon/EndDungeon transitions are blocked. | `WorldSync.RoomAuthority` |
| Remote Noah | Exists only while both players are in the same room and not in a transition. It's despawned during EnterDungeon, EndDungeon, EnterStage, NextStage, MapJump, ReturnTitle, LoadResult, Movie, Event, Dead, and whenever the rooms differ. | `OnlinePlayers.cs` ~L186-206 |
| Death | No rule. `Dead` only despawns the remote actor. | - |
| Run end / result / hub | Not handled explicitly. What the guest does when the host dies, clears a run, or returns to the hub is unverified. | - |
| Reconnect | None. A dropped player needs a new lobby ID ("Lobby no longer exists"). | `SteamLobby.cs` |
| Join | Host shares a lobby ID by hand; friends-only lobby, max 2. | `SteamLobby.cs:299` |

The connection already persists. The **experience** doesn't: the group isn't modelled at all, so every transition breaks "togetherness", and death, run end and drops have no defined outcome.

## 2. Target behaviour

1. **Join once.** A session starts in the hub or at the title screen and lasts until the host ends it.
2. **The host coordinates every transition.** Both games move together. While the host is down, the surviving guest chooses exits and triggers encounters. The host validates those requests and advances both games.
3. **No teardown on transitions.** The other Noah stays part of the session through loads, cut-ins, cutscenes and events. It's hidden while one side is loading and reappears on arrival, without re-negotiation.
4. **Defined death outcome.** Preserve native self-revival for each player. In v0.5.4, a player who remains down spectates until the next boss clear if a survivor remains. Defeat requires everyone down with no revival pending (§6, D1/D2).
5. **Defined run end.** Both players see the result screen and return to the hub together.
6. **Rejoin.** A crashed or disconnected player gets back into the same session and is moved to the group's current location.

## 3. Session model

The host owns one authoritative `SessionState`, sent on a new reliable channel whenever it changes, and re-sent to anyone who joins.

```
SessionState {
  sessionId     : 64-bit random, fixed for the session's lifetime
  epoch         : u32, +1 on every phase change (stale-message guard)
  phase         : Hub | EnteringRun | InRun | RunEnding | Result | ReturningHub
  run           : { dungeonId, seed, runNumber }      // valid in EnteringRun..Result
  room          : RoomAddress (existing struct)       // valid in InRun
  members[]     : { steamId, role, status, lastRoom }
                  status = Alive | Down | Spectating | Loading | Disconnected
  rules         : version + flags agreed at session start (§6)
}
```

- **Observed phases in v0.5.1.** Main in the hub → `Hub`; EnterDungeon → `EnteringRun`; Main in a dungeon → `InRun`; Dead/EndDungeon → `RunEnding`; LoadResult → `Result`; return to the hub → `ReturningHub`. The tracker groups death and dungeon exit together. A tracked `RunEnding` alone cannot trigger a shared ending.
- **The guest never decides a phase on its own.** Its local game transitions are blocked or redirected to match the host's phase. This extends today's `RoomAuthority` from in-run room changes to every phase.
- **`epoch` lets both sides ignore late packets from the previous phase,** for example a pose from the old room or a chest grant from the last run.

## 4. Transition handling (host coordinates)

| Host does | Guest must | Mechanism |
| --- | --- | --- |
| Starts a run from the hub | Enter the same dungeon with the same seed | Exists: `ReserveDungeon(dungeon, seed)`. Trigger it from the phase change instead of room diffing. |
| Changes room/stage/map while alive | Follow | Existing `Follow` path |
| Spectates the surviving guest | Choose exits and trigger encounters | Planned for v0.5.4. The host validates requests and publishes the shared destination and wave state. |
| Opens a cutscene/event | Hold position; skip or wait | New: show "Host in cutscene"; don't despawn the remote actor |
| Synchronizes a confirmed clear or failure (v0.5.3) | Follow the confirmed outcome through results and town once | Wait for native revival to resolve. Never force results on a raw death signal. The v0.5.4 defeat rule feeds this same path. |
| Leaves the result screen | Return to the hub | New: follow `ReturningHub` |
| Quits to title | Stay in the session; wait | New: the session survives; the guest sees "Host at title" |

**Remote actor lifetime:** today the `!together` branch calls `SecondPlayer.Despawn` on every mismatch. Change it to: hide when `room` differs or either side is `Loading`, and despawn only when the session ends or the phase leaves `InRun`/`Hub`. Re-show and warp on arrival. This removes the spawn churn and makes transitions feel continuous.

**The hub:** decide whether both players are visible to each other there (Q3). If so, the hub becomes a shared room like any other `RoomAddress`.

## 5. Rejoin and reconnect

1. **Stable session key:** the host advertises `sessionId` plus the host's Steam ID in lobby data (`SetLobbyData`, already exported by steam_api64).
2. **Lobby lost (host restarted):** the host's game re-creates a lobby with the same `sessionId` and invites or advertises again. Returning guests match on `sessionId`, not on the lobby ID.
3. **Guest dropped:** on reconnect the guest receives the current `SessionState` and is driven to the current phase/room with the existing reservation calls. Its member status goes `Disconnected → Loading → Alive` (or `Spectating`, depending on the death rule).
4. **Timeouts:** after N seconds without packets the member is marked `Disconnected` (no despawn storm). The host keeps playing, and the guest's slot is held for M minutes.
5. **Joining:** replace hand-copied lobby IDs with a Steam overlay invite (`ActivateGameOverlayInviteDialog`, exported) and/or a short session password stored in lobby data.

## 6. Rules (decided 2026-12-12)

These are the project's custom rules. Each one becomes a flag in `SessionState.rules`, fixed at session start and checked on join.

| # | Decision | Rule | Differs from today's code? |
| --- | --- | --- | --- |
| D1 | **One player down** | The downed player spectates the survivor and **revives after the next boss is cleared**. | Planned for v0.5.4. |
| D2 | **Defeat** | Everyone is down and neither player has a pending native revival. One survivor keeps the run going. | Planned for v0.5.4. |
| D3 | **Player progress** | **Each player keeps their own run rewards in their own save.** On the -b track the server keeps none. | Planned for v0.5.3 with run completion (Q2). Crash recovery and duplicate prevention on rejoin follow in v0.5.5 (Q5). |
| D4 | **Loot** | Ordinary unlocked chests share one set of drops. Each player gets their own boss rewards, quest items and other key items. | **Partially implemented** before the third copy: the host synchronizes ordinary chest contents and awards each pickup to one player. On -b, rebuild this on the server (awards name a player ID), then verify individual rewards. |
| D5 | **Room separation** | **Always together.** The host leads while alive. A surviving guest leads while the host spectates. | The downed-host exception is planned for v0.5.4. |
| D6 | **Difficulty** | **Enemy HP and damage scale with the player count, set by a slider.** | New. Open: where the slider lives (launcher, in-game mod menu or the game's own difficulty setting) and its range. |
| D7 | **Player count** | **2 players for now.** Keep code paths ready for more later where it costs little. | No. |
| D8 | **Mid-run joins and reconnects** | **Hosted sessions only.** Select Host Co-op before the run. Requests can arrive at any time, but players enter only in town or a cleared room under [S41](https://deadslashs.github.io/little-noah-coop-roadmap/#S41). | Planned. The earlier prototype's `Follow` behavior does not verify safe entry. |
| D9 | **Aggro** (decided 2026-12-13) | **Nearest living player, plus threat.** Each enemy targets the closer living Noah; hitting an enemy pulls it to the attacker for a few seconds, so it doesn't flip between equally close players. Downed players are never targets. Targets are chosen only in the host's game; damage to each player is still resolved in that player's own game. | Yes. No aggro code exists; enemies probably target only the host (Q6). |
| D10 | **Passives in shared loot** (decided 2026-12-13) | **Each player's own passives apply to what they get,** even though the host's game counts the gold and fills the chests. See the notes below. | Yes. Today only the host's passives count; the guest's gold and chest bonuses do nothing. |
| D11 | **Story progress** | **Only the host's story moves.** P1 earns story and boss credit only while participating. New mandatory campaign events wait for P1 under S46. Never copy tutorial flags. P2's story moves only when P2 hosts. | Planned. See [Third instance](#third-instance-v05x-b). |

Still to clarify: the D6 slider (location, range, default) and the D9 threat duration (a few seconds; tune in testing).

### Notes per rule

**Native revival and milestone boundaries.** Leave activation, timing and consumption of [extra lives](PASSIVES-AND-SKILLS.md) to each player's game. In v0.5.3 synchronize confirmed run outcomes, results, rewards and return to town. A successful self-revival keeps the current run open. In v0.5.4 decide who stays down after native recovery resolves. Even if both players take lethal damage together, wait for both outcomes before declaring defeat. A native revival never also grants a boss-clear revival for the same fall.

**D1, D2 and D5, surviving guest (v0.5.4 plan).** A downed host watches the guest through the spectator camera. Keep the host's simulation in the run. Only living players count for targeting, gathering at an exit and required pickups. The guest chooses a valid exit and reports encounter triggers. The host checks the current room, survivor and trigger, applies each transition or wave once and keeps both copies together. Under mirrored spawning, synchronize the wave in both games. With host-only spawning, the host starts the wave and sends the guest the enemies to display. Enemy AI stays on the host either way.

After the next boss clear, revive the downed player and return room leadership to the host. If only the guest is down, the host keeps leading. Losing the host connection is a separate recovery case. Verify the game's [built-in extra lives](PASSIVES-AND-SKILLS.md) before treating a death signal as a confirmed down. The timing of that signal still needs a sandbox trace.

**D3, Guest rewards.** In v0.5.3, both cleared and failed runs must finish through each player's own results and save flow. Apply the rewards earned for that outcome and each player's own run-end bonuses exactly once. Verify both saves after reload, including a host-led end while the guest is alive. See the [sandbox checks](TESTING.md#player-rewards-d3). In v0.5.5, recovery must preserve an already recorded payout and avoid replaying it when the guest reconnects.

**D4, Shared loot.** Both games see the same ordinary chest drops. Each placement can be collected once, even when several drops have the same item type. The Next task covers boss rewards, quest items and other key items. Map the item IDs, verify each player receives their own grant once in either collection order, and fix and retest any discrepancies. Mark D4 complete only after all [sandbox loot checks](TESTING.md#shared-loot-d4) pass. Spending a Ruins Key on a locked chest is a separate interaction.

**D6, Difficulty.** Not implemented: enemy HP and damage don't scale with the player count yet.

**D8, Mid-run join: needs a join snapshot.** Today a joiner gets no full state; it relies on ongoing updates and the dead messages sent every 0.5 s. Ongoing updates only describe things that are still changing, so some state never arrives: chests already opened, enemies killed before the join if their dead message is missed, a player already downed (D1), the exact HP of enemies nobody is fighting. The joiner then sees a different room from the host, possibly for the rest of the run. On join, the host should send everything at once: the room, every enemy and its HP, opened chests and downed players. That gives both games the same starting point, the normal updates keep them in step from there, and it's the only way to make D8 dependable. Worth doing with it: a message library (e.g. MessagePack) instead of hand-packed bytes, for the snapshot and for keeping messages compatible between versions.

**D9, Aggro.** No code chooses whom an enemy attacks today. Enemy decisions are made only in the host's game, where the guest's Noah is an `Ally`-type character, and the game's targeting is single-player (`TargetManager`, one `AiActionPlayer` target per enemy). Likely result, not yet measured (Q6): every enemy targets the host and ignores the guest, which breaks D1/D2 (once the host is down, enemies have no target).

| Option | How it plays | Effort |
| --- | --- | --- |
| A. Nearest living player | Each enemy goes after whichever Noah is closer. Downed players are skipped. | Small. The host's game checks distances and calls `SetTarget` on each enemy. That method takes a plain object, so it's safe to hook. |
| B. Nearest, plus threat | Like A, but whoever hit the enemy recently pulls it toward them for a few seconds, so it doesn't flip back and forth when both players are equally close. | Small to medium. The host already receives the guest's hit reports, which can feed the threat. |
| C. Split | Enemies are spread across both players, roughly half each. | Medium. Fair, but it can feel artificial. |
| D. Leave it as is | Enemies focus the host. | None, but it breaks D1/D2 and makes the guest's job too easy. |

**Decided 2026-12-13: B.** It feels natural: the enemy you hit turns on you, and nobody gets ignored. Downed players are never targets. In the host's game the guest's Noah only attracts enemies; damage to the guest stays resolved in the guest's own game, so nothing counts twice. `AiActionPlayer.SetTarget(BattleCharaData)` takes an object, so it's safe to hook or call. First step: measure Q6.

**D10, Passives in shared loot.** Values below are the game's own, read with the driver's `passivedata` report. Values from several sources add up.

- **On the -b track** the server counts every coin and referees the town chicken; its own Noah never collects or keeps gold, and its profile's bonuses never apply. Read "the host's game" below as "the server".
- **Gold bonus (GoldUp):** statues +5 / +10 / +15%, accessories +5% and +10%, an ability +10%, a skin +5%. The host's game counts the coins **without** the host's bonus, splits them 50/50, then **each player's own GoldUp is applied to their own half.** Example: the host picks up 200 coins; the host has no GoldUp and the guest has +10%. The host gets 100, the guest gets 110.
- **No-hit chest bonus (AddItemTresureNoDamge, one accessory):** the game's text: "Grants an extra 100 gold from treasure boxes when clearing a room without getting hit." It's **gold, not an item** (an earlier reading of the name was wrong). **Decided 2026-12-13: each wearer who cleared the room without being hit gets +100 gold, to themselves only, not split.** Judged on that player's own hits, also for the host's chests. If both qualify, each gets their own +100.
- **Low-HP herb (AddItemTresureHalfDamge, one accessory):** "Gain an extra herb after clearing a room with less than 50% of maximum HP remaining." Per player: a player below half HP when the room is cleared gets the herb in their own game.
- **Already per player, no change needed:** shop discounts (DiscountShop statues 5 / 10 / 15%; DiscountShopEvery: "Decreases shop prices by 3% each time a purchase is made"), the full map (OpenMap: "Reveals unexplored sections on the mini map"), potions (AddPotionMax, AddRecoverPotion).
- **Run start and run end (with v0.5.3 and D3):** GetInitItem statues: "Start your adventure with 1 / 2 extra Ruins Keys" (each player gets theirs; open: what a key opens in the shared world, D4). KeepGold: "Retains gold when returning to the airship from exploring" (each player's own gold after the split). ConvertManaUp: "Increases mana gained from converted items" by 5 / 10 / 15%.
- **Still to test:** ManaUp ("Increases amount of mana dropped") and whether mana drops are shared at all.
- **Not obtainable:** the extra-room passives (AddRommTreasure for chests, AddRommAlcSmn, AddRommAlcAcc, AddRommCrystal) exist in the code, but no statue, perk, accessory or skin gives them.

## 7. Open technical questions

- **Q1:** The exact `GameStateType` sequence for hub → run → death → result → hub on the host. Log it with a probe before building phases.
- **Q2:** The game call that ends a run cleanly on the guest (the equivalent of the host's death or clear) without corrupting the guest's save.
- **Q3:** Whether the hub has a `RoomAddress` that the existing follow logic can use.
- **Q4:** Whether the remote actor can stay alive across `EnterStage`/`MapJump` loads, or whether the game destroys every character on load (then hide + respawn on arrival, reusing the same session member).
- **Q5:** What happens to the guest's save if they quit or crash before, during or after the results screen? Verify recovery without a second payout in v0.5.5.
- **Q6:** Whether the host's enemies ever target the guest's Noah (spawned in the host's game as `CharaType.Ally`, `OnlinePlayers.cs`). The game's `TargetManager` is set up with one player (`SetupPlayer`, `mPlayer`). Test: the guest stands alone near enemies while the host stays away.

### Probe results (v0.5.0, 2026-12-12)

One-PC dual test, both copies loading a copy of a progressed save, Floating Ruins: town → run → host downed → guest downed → results → town. Zero exceptions on both sides.

- **Q1 (answered):** Host sequence: town `Main` → `EnterDungeon` (seed set) → `EnterStage` → `MapJump` → `Main`, with `Event` for room intros. Each room change is `Main` → `MapJump` → `Main`. On death: `Main` → `Dead` (the downed flag sets about 2 s later) → about 7 s → `EndDungeon` → `Main` → `Menu` (Results) → `Main` → `MapJump` → town `Main`. Pickups use `Get`.
- **Q2 (partly):** The game's own path, `Reserve(Dead)` then `Reserve(EndDungeon)`, ended the guest's run cleanly into Results and town. Calling `EndDungeon` on the guest *without* a death is not tested yet, and neither is save integrity after it.
- **Q3 (answered):** In town, map = key = `Town0001`, with no dungeon or stage. The follow logic already matches it: both Noahs appear in town.
- **Q4 (answered):** The remote actor object survives every load. The mod drops it on `EnterDungeon`/`MapJump`/`EndDungeon` and gets the **same** instance back on arrival, with no garbage collection seen. Hide and show is enough; no rebuild is needed.
- **Found, matters for D2:** when the host is downed, the host's game ends the run alone. The guest stays in the dungeon ("Host room is unavailable") until it dies itself. `RoomAuthority` blocked nothing: the guest's `Dead` and `EndDungeon` ran with `together=False`.
- **Found:** story events play separately on each PC. The guest stays in a cutscene until its own player advances it.
- **Fixed during the probe:** the remote Noah failed to spawn when the local player wears a non-default skin (`ChrNoa2`), because only `ChrNoa0` was tried. It now falls back to the local player's loaded character id.

### Session state results (v0.5.1, 2026-12-12)

`SessionSync.cs` gives the host a session id and an epoch, derives the phase from the Q1 sequence, and sends both on reliable channel 81 (on change, plus a 1 s heartbeat). The guest derives its own phase and room, logs agreement against the host, and reports back. Logging only. Dual test: town → run → room change → host downed → Results → town. 0 exceptions, about 1,140 session packets each way, no stale packets.

- Host phases, one epoch each: Title(1) → Hub(2) → EnteringRun(3) → InRun(4) → RunEnding(5) → Result(6) → ReturningHub(7) → Hub(8). The guest received every step.
- Agreement: the guest joined the session on its first packet and was aligned in the hub. Entering the run, it re-aligned 11.5 s after the host (both walked separately). On the room change it re-aligned in 0.7 s, through the existing follow.
- After the host went down, the guest stayed `InRun` while the host went RunEnding → Result → Hub. The guest was still alive in the dungeon 5 min later. v0.5.3 addresses a stranded guest after a confirmed ending. v0.5.4 prevents a lone down from causing defeat.

### Hide/show results (v0.5.2, 2026-12-12)

While the partner is connected and the local phase is Hub, EnteringRun or InRun, a room mismatch or load **hides** the remote Noah (`SecondPlayer.Hide`, parked so other systems see no P2) instead of despawning it. On arrival `Show` re-enables the same instance if the game still lists it as active; otherwise it falls back to a normal spawn. Despawn happens only when the partner goes stale, the run ends, or the player returns to the title screen.

- **Correction to Q4:** the object survives, but whether the game keeps it *registered* through a load depends on how it was activated. Noahs created through the slow fallback (CreateChara / ActivateBattleChara) were released on every load. One activated with `ActivateChara` for the right id stays registered.
- Fix: `SecondPlayer` remembers the character id that last worked (the local skin) and uses it first, so respawns go straight through `ActivateChara`.
- Dual test result: a room change inside the run showed the **same instance with no respawn** on both sides. The partner was visible 0.12 s (guest) and 1.3 s (host) after arrival. Town → dungeon still needs one respawn (full scene change). 0 exceptions.
- Coverage: only one in-run room change was confirmed before the host was downed by enemies. A full-stage pass is still owed (the "done when" criterion).

### Starting Lilliputs and skin changes (2026-12-12)

- **Where the starting set comes from:** each run's first room has a summon gate (`SmnGateEventObject`). Walking into it plays the Get scene and grants the save's starting Lilliputs. The game table `TownInitAllyData` picks the set: by default `al_ent_01..03` (always Ratty, Huey, Thump); while wearing the Anima `skinz`, `al_zip_01..03` (one random Lilliput from each of three large pools). The world map and `SupplyStatus` are not involved (supply stayed `off` on both sides).
- **Bug:** follow could carry the guest out of the first room before it touched its gate, so it started with empty slots.
- **Fix (`GuestEntry`):** as soon as the guest is in the first room with the host (and before any map transfer), if this run's gate exists and has not played, the guest is warped into the gate (up to 4 tries) and follow waits for the Get scene to end. Shared-world rule: the starting sets are handed out together, not when the guest happens to walk in.
- **Dual test:** the host (normal skin) got Ratty/Huey/Thump (D 195); the guest (Anima `skinz`, unlocked only in its test copy) got `sm_ChrCle0 sm_ChrLio0 sm_ChrRon0` (D 253). The guest stood still; the gate fix worked on the first try. 0 exceptions.
- **Skin (Anima) change:** `SecondPlayer` now removes the remote Noah when a ChangeSkin is requested and blocks respawn until the game is back in Main with the new player character bound. The stuck-in-town case seen during testing came from a QA command that changed skin without loading the model first (the menu runs `StartLoadSkin` → `RegistSkin` → `ReserveChangeSkin`); the driver now does the same.
- **Open:** after a local skin change the remote Noah is rebuilt from the local skin id (route 4 / `lastGoodId`), so the partner may appear in your Anima.

### Shared gold (2026-12-12)

Decided rule: the world is shared, so gold is one pot. Every gold pickup is split between both players by `[Gold] ShareToPartnerPercent` (default 50). Gold itself is per run (`BtlDataStatus.Gold`) and spent at in-run shops.

- **Measured:** every coin pickup, chicken included, goes through `BattleUtil.AddGold(amount, pop=true)`. Each copy of the town has its own chicken (`TownGoldGetData`, 500 as a burst of coins; `bEnableGoldGetTown` until claimed). Enemy kills drop coins in both copies. The game has one coin collector (`PlayerCharaData` as the coin manager's `IGatherer`), at the local player's position.
- **Chicken (`GoldShare`):** one chicken for the group. Whoever reaches it first claims it; the host referees (the guest's town pickups are held and sent as a claim, kind 4; the host accepts the first claim and sends the guest its share, kind 3). The other copy's chicken pays nothing. Tested both orders: 250/250, and the late claim was rejected or ignored.
- **Run gold (`GoldShare`):** the host's copy is the only coin counter. Every coin the host's copy collects is split; coins the guest picks up in its own copy are visual only. So the guest can collect in the host's copy, the collector's reported position (`IGatherer.GetPosition`, out-params only, safe to patch) alternates frame by frame between both Noahs when they are more than two pickup radii apart.
- **Dual test (QA `spawngold`):** coins at the guest's Noah in the host's copy, 13.4 units from the host and off its screen: +100 each from 200. Coins at the guest in its own copy: no change. Coins at the host: split. 0 exceptions.
- **Open:** whether alternating the collector makes coins in flight wobble on the host's screen when players are far apart; gold spent at shops stays per player (each wallet is separate after the split).
- **Real fight (dual):** 5 kills in `ma_0101_A_01_01` paid 50 gold; both players ended at 275. The guest's own pickups added nothing.

### Host leads, but never drags P2 (2026-12-13)

- **Only the host picks the run:** a guest jumping off the airship's edge in town asks for `EnterDungeon`. `WorldSync.RoomAuthority` refuses it whenever online, and the game returns the guest to the town start. The guest's run starts when the mod follows the host (`GuestEntry.OwnTransfer` lets that one through).
- **Gather to move on:** during a run, the host's `MapJump`/`NextStage` is refused unless P2 is in the same room and within 4 units (`WorldSync.HostMustWait`). If P2 has not been in the host's room for 10 s (loading, disconnecting), the host may go. Exits sit past the camera's edge, so a refused host is stepped 2.5 units back into the room to stay visible; walking out again once P2 is close goes through. Do not hold the exit request and replay it later: the exit fires only on entering it.
- **Messages in the game's style:** rule messages use the game's own information banner (`InformationCutinView`, `LogBase_c`, the one that says "FOES DEFEATED!") via `GameNotice.Show`, which restores the banner's own text afterwards and never interrupts the game's announcement. Other status lines are drawn in the HUD font (`FOT-HummingStd-E`), white with a dark outline. In this game `new GUIStyle()`, `GUI.Label` and `GUIStyleState.textColor` fail with "Method unstripping failed"; use `GUI.skin.label` with `GUI.Box` and `GUI.contentColor`.
- **Dual test:** guest cliff jump refused with the banner, guest stayed in town; host refused 3 times while the guest stood 7+ units away, host visible after each step back; after the guest walked over, both left together; 0 exceptions. In the multi-room bot run the host waited on a ledge the follow bot cannot climb, which is the rule working; the bot needs to jump to its partner.
- **QA driver:** `ui` (lists the game's TMP texts and popups), `fonts`, `cutin <text>`, `msgwin <text>`.
- **QA bots climb instead of warping:** `follow` and `clear` jump, then double-jump near the top of the arc, steering in the air. After two failed climbs they back off for a run-up. `clear` skips an enemy it cannot reach in 10 s for 20 s. Dual run: 10 room changes, guest followed every one, host refused 6 times then left together, 0 warps, gold equal, 0 exceptions.

### Enemy deaths and room entry (2026-12-13)

- **Zombie enemies (fixed):** a kill made in one player's game reached the other game as HP 0 plus the dead flag (`WorldSync.Apply`: `SetHp(0)`, `OnDead`, `bDeath`). That copy kept walking and attacking but could no longer be hit, so it looked invincible. It happened both ways: host kills on the guest's copy, and guest kills on the host's copy. Measured with QA `enemies`: guest copies at `hp=0 death=True anim=walk` for 45 s+ while the host's copy was gone.
- **Native death:** enemies here have no `DeathAction`, and `OnReaction` with `ReactionParam.bDead` did nothing on an already-dead copy. `BattleCharaData.DeadEffect()` plays the death burst (icon and coins) and removes the enemy. `Apply` now calls it for every remote kill. Do not Harmony-patch `CharacterBehaviour.OnReaction(ref ReactionParam)`: a logging prefix on it crashed both games at the first hit.
- **Guest behind a locked door (fixed):** right after a room change the host's reported position was still its exit spot in the old room, so `GuestEntry` sent the guest to the far entrance (x 8.5 while the host entered at about -8.4). The guest now follows only after the host has been reported in the new room for 0.5 s. `OnlinePlayers` also checks once, 1 s after placing the guest, and places it again if it is more than 5 units from the host.
- **Dual test (QA `clear`/`follow` bots, 10 room changes through 6 rooms):** guest followed every change; 0 zombie enemies in either game at every check; host-guest gap 1.0-4.2 after each move; gold equal (290/335/395); the re-check fired twice; 0 exceptions.
- **QA driver:** `follow <s>` (steer toward the partner), `clear <s> [stay]` (attack the nearest living enemy, explore when clear; warps beside an enemy it cannot reach for 3 s), `enemies`, `deathtest`.

### Falling out of a room (2026-12-12)

- **Seen:** in the real-fight dual test the guest's Noah dropped below the floating-island room `ma_0101_A_01_01` and fell for 61 s (trace: `fall` from 16:56:18 to 16:57:19 UTC) until the host's room change pulled it out. The host stayed on the ground. No room change was requested during the fall, so the room guard was not involved. These rooms have open sky below; a QA drop of 20 units kept falling (-54 after 1.5 s).
- **Game:** has no fall-out rescue (no kill plane, return point or respawn in the decompiled code); in solo play the level cannot be left except through exits.
- **Cause:** not found. A filmed rerun of the same fight (18 frames) and a guest walk into the left exit did not reproduce it.
- **Safety net (`FallRescue`):** online in a run, if your own Noah has been off the ground (`CharacterBehaviour.IsGround()`) for 4 s and is 8 units below the last ground it stood on in this room, it is put back there. Each rescue logs `[fall]` with both positions and the animation, to find the cause. Dual test with QA `drop`: guest and host each back on the ground within 7 s; 4 normal fight rounds, 0 rescues; 0 exceptions.

Patch rule from the v0.1 crash still applies: never Harmony-patch IL2CPP methods that take a struct larger than 8 bytes by value.

## One shared world: what each game shows (2026-12-13)

The host's game is the authority for the room both players are in; the guest's game follows.

- **Leaving together.** When the host takes an exit, the host sends the exit to the guest, and the guest takes the same exit in the same frame. Both fade out and in together, instead of the guest following a moment later.
- **"Gather together to move on!"** The banner shows in both games, not just the host's.
- **Item drops.** Only the host's drops are real. The guest's game removes its own drops and places the host's, under the host's ids and positions.
- **Objects in the room.** Chests, doors and other placement objects stand where they stand in the host's game. Each game used to pick some positions itself, so a chest could be on the left for one player and on the right for the other.
- **Room rules** (`RoomRules`): twice a second the host sends the room's challenge id, whether the challenge ended and passed, and whether the room is cleared. The guest's game adopts the host's challenge (it used to roll its own: "without getting hit" for one player, "within the time limit" for the other), copies the result, and runs the game's own room clear when the host's room is cleared. Any enemies only the guest's game still has are removed first, so doors unlock and the clear chest appears in both games.
- **Breakable objects** (`BreakSync`): breaking one in either game breaks it in the other. Not yet confirmed in a test: the QA rooms visited had no objects in `DestructibleObjectManager`.
- **Effects** (`RemoteEffects`): effects attached to my Noah or to my Lilliputs (their slashes, swings and wind), and unowned effects made right beside my Noah (the summon stone's glow and light beam, the summon flash, footsteps), are recreated on my copy in the partner's game. Copies never carry a hit box, and left-facing ones are flipped. Enemy effects are never sent.
- **The summon stone** (`GameShow`): when a player takes it, the partner's game also plays the stone's animation and its effects.
- **Facing.** The partner's pose is played through the game's own animation graph, so its left-facing mirror applies. Sampling the clip onto the bones after the graph ran dropped the mirror, and a left-facing partner looked turned away.

### Enemies: same waves, same ids

- **Waves** (`EnemySpawns`): a room's enemies come in wave groups. Some start with the room, some when an earlier wave dies, and some when a player walks into a trigger spot. The partner's Noah is only a puppet, so it never touches those spots, and a wave one player set off used to appear in that player's game only. Now whenever a wave starts in either game, the other game starts it too (`EnemyGenerator.GenerateWaveGroup`, kind 9 on the session channel). A wave whose enemies are all dead is not sent.
- **Matching** (`WorldSync`): each enemy is matched by its generator id (`ge_0101_C_45`). The game's own dictionary lookup by chara handle never matched through the interop layer, so every enemy fell back to prefab and spawn order. Handles are now compared by index and version. Ids are keyed by handle, not by object: the game reuses a dead enemy's object for a later one, which kept the dead one's id and was killed by the host's repeated "dead" messages.
- **Guest hits:** the host accepts a guest's hit when the enemy is within 20 units of the guest's Noah. It used to also require the host's copy to be within 5 units of the guest's copy. That refused hits when the guest's copy lagged, and left the enemy alive in the host's game after it died in the guest's.
- **Enemies that leave without dying:** an enemy that falls out of the room is removed, not killed. The host now also ends, in the guest's game, any enemy that is gone from its own room (seen alive and now missing, or its spawn is `End`).
- **Chests the host does not have** (`ChestSync`): each game can make a chest itself, such as the challenge reward when that game passed the challenge. The guest's game removes a chest that the host's game has not named for 6 seconds. Adding a chest only the host has was tried and dropped: one created from outside the room stayed behind after a room change.

Result (spawn test, 200 s, bots clearing rooms): enemy counts equal on 33 of 33 same-room checks, chests matching in every picture taken, no exceptions.

### Leaving a room (rules added 2026-12-13)

- **Standing together:** the host may take an exit only while the guest stands on top of the host's Noah: within 1.5 units sideways and 1.5 up or down (was 5 and 5). A refused host steps 2.5 back into the room, and both games show "Gather together to move on!".
- **The summon stone:** in a room with the summon stone, nobody leaves until every player has taken their Lilliputs from it. Each game marks its player done once the Lilliput pick (state `Get`) is over and the player is back in normal play, and tells the other game every second (`GameShow.GateDone`). Finished stone rooms are remembered for the run, so walking back into one does not block. Until both are done the host's exit is refused with "Everyone must take the summon stone first!", shown in both games.

### Hangs

`Watchdog` writes `BepInEx\NoahCoop-hang.log` when a game stops ticking for 5 seconds, and names the part of the mod that was running, or "game". The guest froze for good when the mod warped it into the summon stone during its first frames in the run's first room, while its intro event was starting. The guest now waits until it has been in normal play, free to move with nothing queued, for 2.5 seconds. No hang in 5 launches since.

### Testing

How tests are run, the test commands and the fresh save: [TESTING.md](TESTING.md).

Every test films both windows (PrintWindow, side by side, 4–6 frames a second) through each event, and the frames are read in order. Each capture first checks that both games are responding and stops the test if one is not.

Both test games start from a new file kept in `SpacewarTest\FreshSave` (not in git): level 1, no passives, no Lilliputs, no gold, no town upgrades. It was made by starting a new game and ending the tutorial with the driver's `town` command (`EndDungeonTarget(EndDungeonType.Tutorial)`, the game's own tutorial end). On a new file the airship is not repaired: a run starts from the stone platform to the right of the town start, which opens the world map (A, then right to Floating Ruins). Two findings for v0.5.3: when the host left the tutorial for town, the guest's game stayed in the tutorial room; and while the host is on the world map, the guest's game shows "Host room is unavailable in this game build." until the host arrives in the run.

### Networking and enemy-sync review (2026-12-13)

A design review, discussion only (no code changed).

**Networking: keep Steam.** Elden Ring's Seamless Co-op reuses that game's own netcode; Little Noah has none, so there is nothing comparable to reuse. The "server" part is already Steam: friends lobbies plus the old P2P messaging (`SendP2PPacket` on the game's `steam_api64.dll`), relayed by Steam, free, no port forwarding. Ruled out:

| Option | Why not |
| --- | --- |
| Unity netcode (Mirror, Netcode for GameObjects, Photon, FishNet) | Must be built into the game's Unity project; can't be added to a compiled IL2CPP game. |
| Newer Steam networking (`SteamNetworkingSockets`) | Not in the game's `steam_api64.dll` version; would mean replacing a game file. |
| LiteNetLib, ENet | Need port forwarding or a punch-through server; Steam already avoids that. |
| Own relay or lobby server | Costs money and duplicates what Steam does. |
| Dedicated server running the game logic | Originally rejected: a third, headless copy of the game, with no gain for 2 players. **Revisited 2026-12-14 as the v0.5.x-b prototype** (see [Third instance](#third-instance-v05x-b)): P2 can keep playing when P1's game closes, and the world can be checkpointed and resumed. **Adopted 2026-12-14 as the only track**; the player-hosted design is no longer developed or kept as a backup. |

A message library for the join snapshot: see D8 in [Notes per rule](#notes-per-rule).

**Design: keep it.** Each player owns their own Noah locally (no input lag), the host owns the world, the guest shows it and reports hits. Rejected: host moves both Noahs from the guest's inputs (input lag for the guest), lockstep (the game isn't deterministic), dedicated server.

**Enemy sync: current code vs the review's suggestions.**

| # | Suggested | Now | Status | Why the suggestion is better |
| --- | --- | --- | --- | --- |
| Overall design | Each player controls their own Noah locally, the host owns the world, Steam carries the messages | Exactly this | ✅ Same | Nothing to add; they're the same. This split gives both players instant controls and one source of truth for the world. |
| 1a. Guest enemy AI | Host-only in v0.5.3 under either spawning model | `WorldSync.Think` blocks the connected guest's decision loop even before the first snapshot and during gaps. | Implemented, sandbox check pending | A missing update cannot grant AI control to the guest. Test targeting and attacks separately from visual movement. |
| 1b. Guest enemy spawning | Only the host initiates spawns. The guest creates local copies on request. | Both games currently spawn from the same room data, matched by generator ID, with mirrored waves (`EnemySpawns`). | Preferred if the sandbox test passes | Test before v0.5.3. A single spawn decision can prevent independent enemy sets, but the guest must still reproduce every enemy and summon correctly. |
| 2. Smooth enemy movement | Show enemies a little in the past and blend between positions | `SetPosition` snap, about 30 times a second | ❌ Not done | Updates never arrive perfectly evenly over the internet: some come late, some in bunches. Blending between known positions turns that into smooth movement; snapping shows every irregularity as a jitter or teleport, very noticeable on fast enemies and bosses. Showing enemies slightly in the past means the guest always has two real positions to blend between instead of guessing. |
| 3. Lenient hit checks | Accept guest hits with tolerance; fine for friends | Accepted within 20 units of the guest's Noah | ✅ Same | Nothing to add; already done. It fixed the "enemy dead for the guest, alive for the host" bug. |
| 4. Join snapshot (D8) | On join, send everything at once: room, every enemy and its HP, opened chests, downed players | None; a joiner relies on ongoing updates and dead messages every 0.5 s | ❌ Not done | See D8 in [Notes per rule](#notes-per-rule). |
| 5. Transport | Keep old Steam P2P unless it causes problems | Kept | ✅ Same | Nothing to add. It works, it's free, and it already uses the game's own Steam login. |

**Spawning decision (1b).** *Superseded 2026-12-14: on the third copy the server is the only spawner; see [Third instance](#third-instance-v05x-b) and the [server-only spawning checks](TESTING.md#server-only-spawning-v052-b). Kept for history:* Run the sandbox feasibility test before v0.5.3. If all cases pass, implement host-only spawning alongside run synchronization and repeat the checks on the integrated build. If the prototype fails or the results are inconclusive, retain mirrored spawning and continue run synchronization. Record the failing case before revisiting the decision.

Spawn ownership determines which enemies exist. AI authority (1a) determines their actions, including targeting (D9). Movement smoothing (2) blends position updates on the guest under either spawning model. A joining guest still needs a snapshot of enemies already present (4, D8).

Also noted: a guest's hit briefly flickers the enemy's HP (it drops locally, an older host snapshot restores it, then the confirmation arrives). Enemy attacks on the guest are resolved in the guest's own game. D6 scaling: see [Notes per rule](#notes-per-rule).

**Aggro:** moved to D9 in [Notes per rule](#notes-per-rule) (decided 2026-12-13: B).

## Third instance (v0.5.x-b)

The only development track since 2026-12-14. P1's PC runs two copies of Little Noah: one playable, one without graphics that runs the world. P2 runs one playable copy. There is no player-hosted backup. Earlier sections of this doc describe the player-hosted v0.5.x design, where P1's own game ran the world; its findings still apply, but each feature must be retested on the third copy.

### How the rules fit together

The [decision register](https://deadslashs.github.io/little-noah-coop-roadmap/#decisions) records 53 topics. S26 is provisional, S27 is open and S42 is deferred. These rules describe intended behavior. The prototype evidence below describes what has actually been observed.

### Implementation boundaries

The milestone labels in the published register govern the checks below. The complete behavior spans versions. Use only the current slice of each shared rule. A test harness may supply inputs without implementing the future player feature.

| First scope | Decisions | What to verify |
| --- | --- | --- |
| v0.5.0-b · 21 server decisions | S01, S03, S05–08, S10, S17, S20–25, S28–31, S36–37, S44 | One isolated game, native behavior, launcher and server lifecycle, controlled stage, checkpoint integrity and host approval. Guest interactions wait for integration. |
| v0.5.0-b · 10 shared decisions | S02, S04, S09, S11, S18–19, S26–27, S32, S48 | Manual start command, isolated world, readiness, controlled inactivity, tutorial save detection, native suspension, server Steam recovery and native boss-to-scene timing only. |
| v0.5.1-b · two clients | S12–13, S15–16, S33–35, S38–39, S43, S51 | Apply S02, S09, S11, S18–19 and S32 to actual clients. Verify host control, readiness, access, reservations, leadership, voting, pending requests and link loss. S34 adds no kick control. |
| v0.5.2-b · combat | S45, S52 | Remove disconnected characters from play and distribute rewards by participation. Check combat and loot restrictions for S26–27. |
| v0.5.3-b · stopped sessions | S40, S46, S49–50 | Restore both players after a stop. Test S04, S13 and S45 credit, S26–27 suspension, S43 transition cancellation and S48 story holds. Use controlled scene inputs until live entry exists. |
| v0.5.4-b · downed players | S12, S52, S53 alongside D1, D2 and D5 | Verify survivor leadership and preserved downed state. Being downed alone cannot reset combat. |
| v0.5.5-b · live entry | S14, S41, S47, S53 | Apply D8 to new and returning players. Test encounter resets, S11 timing, S45 eligibility, S46 and S48–50 scenes, S51 link recovery and S52 character restoration together. |
| v0.5.6-b · release | S33 interface | Verify the Steam invitation flow and repeat recovery on two PCs. |
| Deferred | S42 | Keep one session per save slot. |

### Gameplay rules across milestones

| Situation | Which rule applies |
| --- | --- |
| Authorized but waiting | The Steam identity reserves the slot. A working connection alone grants no control, leadership or reward eligibility (S16, S41, S45, S51). |
| Temporary leadership | P1 leads while present and able. P2 may lead gameplay while P1 is absent or down. Only P1 may start another run, approve major rollback or stop hosting (S02, S12–15, S44). |
| Player-requested pause | Both eligible participants agree. A lone participant may pause or resume alone. Recalculate consent after a disconnect. A waiting connection cannot block play. Use the cancellable three-second countdown and resolve safety pauses first (S38–40, S43). |
| One client returns to a live encounter | Keep the world running and preserve that player's state. Wait for safe entry (S41, S52). |
| Last active participant disconnects mid-fight | Reset the encounter under S47 and S53. Start the S11 timeout only when no players remain connected. A stage rollback still requires S44 approval. |
| New mandatory story content | S46 limits S12. S48 covers a boss victory, S49 an interrupted scene with P1 absent, S50 an absent guest. Distinguish a world victory, an individual's earned credit and scene playback. |

### Hosting and entry

- **World ownership (S04).** P1 owns the lobby and chooses settings. The server validates both players' actions and owns the session ID, phase sequence, seed, dungeon, room, triggers, enemies, challenges, drops and reward records. Each player controls their own Noah, camera, actions, Lilliputs, inventory and personal save.
- **Startup (S02, S05, S09, S18–19, S23, S37).** Start one server and watchdog on Host Co-op. Launch P1's playable game so the introduction can finish even while hosting waits. After P1 completes it, initialize the isolated world automatically from validated world data, or restore the matching checkpoint. Keep the server's Noah out of play. Report ready only after Steam, networking, world loading, isolation and blocking-screen checks pass. Explain failures and offer retry without overwriting a recovery profile. Wait in town for P1's manual start. P2's ready indicator is advisory.
- **Access (S16, S32–35).** A lobby ID locates the server. Require Steam authentication, friendship and P1's invitation for a new guest, both tutorials completed, compatible game and protocol versions, readiness and a free slot. Preserve the original reservations across restarts and rebind changed Steam IDs. No guest replacement mid-run or dedicated kick function. A Steam service outage alone need not interrupt working gameplay connections.
- **Hosting required (S37, S41).** Single Player starts no server. A single-player run cannot accept guests or convert to co-op mid-run, even in a cleared room. To allow a guest, P1 must select Host Co-op before starting the dungeon run. P1 may then leave the airship alone.
- **Multiple suspended runs for different friends (S42, deferred).** Keep S30's one co-op session per native save slot. The current use case is one regular guest. Managing separate runs per friend is outside v0.5.0-b and does not block completion.

### Participation and disconnects

- **Pending actions when P1 disconnects (S43).** Cancel unconfirmed shared pause requests, pending Save & Quit requests (including after combat) and room transitions the server has not committed. Finish an already committed transition exactly once. Give an active P2 temporary gameplay leadership without transferring administrative authority. Keep safety pauses and mandatory events in effect until their normal conditions are satisfied.
- **Major rollback while P1 is absent (S44).** If both rotating checkpoints fail and recovery requires the stage backup, preserve all recovery data and wait for P1's explicit approval before restoring it. Tell P2 why recovery is waiting and let them wait or leave. Temporary leadership, P2 leaving, a timeout or an automatic restart never authorizes the rollback. P1 can approve through the launcher before re-entering play.
- **Safe entry (S41, D8).** During a hosted run, an eligible invited friend can accept at any time if the guest slot was never occupied. A returning P1 or P2 can reconnect to their reserved slot without a new invitation. Authenticate immediately, but wait for town or a cleared room before entering play. During ordinary combat or a boss fight, the active player continues alone until the encounter ends safely. P1 resumes leadership only on safe return when able. Use the current world state at entry. Never replace another player's reservation.
- **Connection loss (S51, Option A).** When the server detects a lost gameplay connection, warn the players and retain the connection state for up to 10 seconds for automatic recovery. A Steam service interruption with working gameplay connections does not trigger this rule (S32). Confirmed crashes and intentional departures skip the window. On expiry, close the lost connection but keep the player's slot reserved under S16.
  - Immediately suspend participation and new rewards (S45). Transfer leadership to the remaining player when applicable, cancel pending actions under S43 and apply S46–S50 story protections. Never delay these actions or apply them twice on expiry.
  - If both connections are lost, freeze immediately and start the existing S11 timeout at that moment. Use S47 for combat recovery, even if connectivity returns within 10 seconds.
  - Restoring connectivity never bypasses S41. A returning player waits for safe entry before regaining control, leadership or reward eligibility. Preserve earned credit without backfilling the gap.
- **Disconnected character (S52, Option A).** At detected connection loss, immediately hide that player's Noah and remove them from enemy targeting, collisions, damage, attacks and interactions. Keep their reserved identity, HP, equipment and character state, including whether they were downed. Keep them inactive throughout S51 recovery and any wait for S41 safe entry. Restore their state on safe return. Reconnecting never grants a revival. If both players drop during combat, S47 governs encounter recovery.
- **Both players disconnect during combat (S47, Option B).** Freeze immediately under S11 and retain the configurable empty-session timeout (15 minutes by default). On recovery, restore the verified entrance checkpoint for the unfinished room and reset its encounter, including a boss fight. Keep combat stopped while reserved players reconnect at the entrance. Use S39 readiness and the cancellable three-second countdown. One returning player may resume alone. Once combat starts, S41 applies to any later return. Preserve earlier room clears and prevent duplicate rewards or story credit. If no valid entrance checkpoint exists, follow normal recovery safeguards including P1 approval for a stage rollback (S44). A single disconnect while the other player continues does not reset combat.
- **Last active player disconnects (S53, Option A).** Apply S47 whenever a disconnect leaves zero active participants in an unfinished fight, even if the other player is connected and waiting for safe entry. Freeze immediately, reset the encounter once from the current room's verified entrance checkpoint and admit the waiting player there. Follow S39 readiness and countdown, then S41 for later arrivals. Start the S11 empty-session timer only when both players are disconnected. A player being downed or spectating alone does not trigger a reset or grant a revival.
- **Empty session (S11–13).** If the last connected player leaves an active session, freeze and wait 15 minutes by default, configurable up to unlimited. On timeout, retain recovery data and stop cleanly. Initial waiting is exempt. P2 may finish alone subject to S46, then prepare in town while waiting for P1.

### Saving and recovery

- **Session identity (S04, S08, S25, S29–31).** A new hosting session seeds a fresh isolated world. Keep that world across runs in the same session. Restore an interrupted or intentionally suspended run from its own checkpoint. Keep one session per save slot. Verify the playthrough identity before restoring. Archive data from replaced playthroughs separately. Validate game, mod and format versions. Preserve originals and migrate only through verified paths.
- **Playthrough identity (S31, decided 17 December 2026).** The native ID counts saves since launch. P1's slot held ID 4 and an isolated reload wrote ID 1 next ([native trace](../SpacewarTest/Evidence/v0.5.0-b-savequit/20261217-021856/steps.log)). P1's mod keeps an ID per save directory and slot outside the save. It waits for successful native completion and checks the file before creating or retiring an ID. An in-game deletion retires the ID and the next save creates a new one. Hosting requires the same ID and non-decreasing play time and run count. A mismatch, including an older backup with lower progress, archives the old session and starts fresh. An explicit [archive restore](TESTING.md#step-05-slot-sessions-and-versions) requires the original identity, sufficient progress and compatible versions. The server records a replacement in a journal and commits the new slot record after world validation. If interrupted before that commit, the next start recovers the original profile and retains partial files.
- **Server Noah pinned mid-room (S09, decided 17 December 2026).** Doorways send the player character to the next room when it enters their function-point zone, even with its colliders off, and on the server that character is its hidden Noah. Room entry points sit beside doorways, so once play is free in a room the server moves its Noah through the game's own warp to the middle of the room, at least 1 unit outside every doorway zone, and puts it back there if anything moves it. It takes no item or summon get (the dungeon start room grants the run's starting supply by position) and gathers no coins or mana, so all of these stay for the players. Scenes and room entry still place it natively. See the [step 06 evidence](TESTING.md#step-06-server-startup-readiness-and-the-hidden-noah).
- **Durable checkpoints (S06–07, S15, S20, S36, S44).** Save at room transitions, boss victories and stage completion. Verify the game save and its corresponding metadata together before replacing a valid generation. Keep two rotating checkpoints and an independent stage-start backup. Retry three times on failure, then pause. P2 may retry or leave. P1 may retry or safely end at the last valid save. Prefer the newest valid rotating checkpoint. Ask P1 before a stage rollback. If no backup works, preserve all evidence and offer Retry, confirmed fresh start or Cancel.
- **Shutdown and restart (S08, S21–25).** Closing the launcher minimizes it to the tray. Explicit Stop Hosting confirms a connected guest and offers Save & Quit, confirmed Give Up or Cancel during a run. Retire temporary data only once earned progress is safe. Suspension, abandonment, a clean stop and timeout are intentional exits. None triggers a watchdog restart. Known waiting, loading, tutorial, confirmation and safety states must remain distinguishable from a stall. Recover unexpected failures automatically during active hosting, verifying termination before restart. After three consecutive failed restarts require intervention. On manual relaunch show location, difficulty, checkpoint time and participants. Offer Resume, confirmed fresh start or Cancel.
- **Native suspension evidence (S25–27, Step 02).** The [isolated comparison](TESTING.md#native-save--quit-s2527-step-02) found that the menu updates save parameters before saving. In a cleared room it restored a deliberately changed position, facing and accessory. An earlier room-entry checkpoint predates those changes. The saved dungeon seed and numeric stage seeds matched across the two files, but without the room record the live dungeon seed read zero on both reloads. Step 09 must verify the matching world and room record together. A successful save call alone does not prove recovery.
- **Open suspension policy (S26–27).** The native menu disabled Save & Quit in the tested uncleared fights. S26 remains provisional and S27 remains open. Prefer safe-location suspension, optionally queued during combat. Check outstanding loot and interactions before settling timing. A live reconnect preserves personal state. Room recovery restores a consistent encounter and run record. A controlled HP and potion reload does not settle rollback after a room reset, downed state or player pickup delivery. Never duplicate a committed award or use reconnect as a revival.

### Prototype evidence and later integration

The following dated observations include automatic entry, tutorial marking and permissive lobby tests. These are prototype behaviors superseded by the hosting rules above.
- **No audio on the server (decided 2026-12-14).** The server plays no music or effects and uses no sound device. Unity's no-graphics mode leaves audio running, and Unity 2020.3 cannot turn it off while running, so the server runs from its own game copy with "Disable Unity Audio" set in `globalgamemanagers` (`SpacewarTest/New-ServerCopy.ps1`, hard links for every other game file). Server mode checks this at start and quits if audio is on.
- **Server mode as built (v0.5.0-b, 2026-12-14).** `LittleNoah.exe -batchmode -nographics -noah-server <profile> [-noah-seed <P1 save>]`, in `NoahCoop/ServerMode.cs`. Saves go only to the profile folder (checked at start; it quits otherwise) and it never reports achievements. With nobody at the controls it presses through title and load, and closes prompts that wait for a player (tutorial pages, notices, dialogs). On the first start of a new profile, once in town, it copies only P1's world data from a read-only copy of P1's save: story phase, difficulty, world flags. P1's stats, items, unlocks, currency and achievements stay out. The prototype deliberately starts an eligible dungeon unattended. Preserve this route selection and automatic entry for developer tests (S10). Normal hosting must wait in town for an explicit start on every run (S02). The separation still needs verification. In the direct-save tests the stage reloaded at its entrance with seed 0. This does not establish native Save & Quit behavior. In the prototype, after each room change the server saves its slot and writes a room checkpoint (dungeon, seed, stage, room, map, position), and after a restart puts the seed back and returns to that room. Hooking `GameStatus.Deserialize` crashed the game, and the game's status objects are structs (change a copy, then write it back).
- **World initialization (S04–05, S18).** Step 03 reproduced a failed import that still authorized entry and wrote a success marker. Step 04 replaces that behavior in [ServerInitialization.cs](../NoahCoop/ServerInitialization.cs). A new world requires a known isolated template and a separate readable host slot. The server reads the native save, checks the phase table, difficulty and flag layout, then copies campaign events and counters into the template. The native global-bit table has 20 rows while the tested slots contain 234 entries. Use the full template schema and IL2CPP array access. The generated managed array indexer misread a matching ID at index 5. Keep the Step 01 native phase loader and trigger refresh.
- **Initialization commit.** The server serializes a detached copy in town with the game's own writer. Restoring the permitted fields on a second readback must reproduce the entire template serialization. A staged file and rollback copy allow verification before publishing `NoahServer.txt`. This avoids a gameplay save or a dungeon transition to test initialization. The marker binds the profile path, slot and native flag layout. On restart, validate the native slot and marker before using the load menu. Preserve legacy, unmarked or inconsistent worlds for review. Never infer player eligibility from the isolated template or popup suppression. [Step 04 checks](TESTING.md#step-04-world-initialization) cover this boundary.
- **Room persistence (S06–07, S36).** The room record uses a temporary file, but the in-memory room advances before `SaveGame` returns and the metadata replacement ignores its result. Verify native completion and the matching save and metadata before advancing either record. Step 03 reproduced the refused save and separately observed slot 2 after damaging the isolated save. Step 09 owns checkpoint recovery. The initialization marker cannot certify a checkpoint.
- **Server mode additions (v0.5.0-b, 2026-12-14).** *Steam* (`NoahCoop/ServerSteam.cs`): the game will not run without its own Steam player login (with it blocked, the title never appeared and the game threw "SteamManager not initialized" endlessly), so the desktop Steam client is still needed on P1's PC and that login stays, unused by server mode. Next to it, the server logs into Steam as an anonymous game server under the game's App ID (`-noah-port`, default 27035/27036) and gets its own Steam ID (account type 4), which a lobby can name without the server taking a player slot. The game's Steamworks.NET uses manual callback dispatch, so the server pumps its own game-server pipe with manual dispatch, which also shows it players' connection requests. *Dungeon and routes*: the story is one dungeon, `d0001`, a list of 16 stages with a choice of stages at each step (`StageManager.mDungeonList`); those choices are the routes. The stage table also holds a developer test dungeon (`d_test`), boss mode and the tutorial, so the server starts only a dungeon whose first stage is on the world map and open under the game's own conditions (`ValidCondition.CheckCondition`), by default the first such, or `-noah-dungeon`. It logs the next route choices at each room checkpoint and after a restart. *Its own Noah* (`NoahCoop/ServerNoah.cs`): the game moves characters with its own physics and tests hits, searches, doors and pickups against 2D colliders, so the server switches off every collider on its Noah (2 of 2) and keeps them off. Hits to it are dropped, it collects no gold and opens or picks up nothing, and enemies make no decisions while no player is in the server's world (none exist before v0.5.1-b), so nothing can target it. *Tutorials*: every tutorial window is gated by a world flag named after it (`m_tutorial0240` for the stage-goal tutorial in `ma_0101_A_gol`, and so on), found in the game's trigger tables (`MapTriggerData`, `CommonTriggerData`, `PhaseTriggerData`): it shows while the flag is off, and showing it turns the flag on. The server copies those flags from P1 with the other world flags, so it showed every tutorial P1 had not seen. Before each dungeon start the server now turns on every flag a tutorial window checks (34 with P1's current save), in its own world only; players' games keep their own flags in their own saves, so their tutorials are unaffected. Two other triggers read these flags (`ct0002_4`, `ct0003_4`); per the tables they only schedule the town tutorial. *Prompts* that still appear: without graphics a tutorial page never finishes loading, and closing the tutorial menu outright left the game waiting in its menu state with nothing open; so the server waits 3 s, then turns pages and sets the menu's exit flag. The game reuses one tutorial menu object. When play is not free in a dungeon for 8 s the server logs the game state and every menu not closed.
- **The lobby points to the server (v0.5.0-b, 2026-12-14).** Once logged on, the server writes its Steam ID to `NoahServer-steam.txt` in its profile, where P1's game on the same PC reads it. P1's game makes the friends-only lobby with 2 slots, P1 and P2, and names that ID as the lobby's game server (`SetLobbyGameServer`). A player who knows only the lobby ID reads the server from the lobby (`GetLobbyGameServer`) and connects to it directly through Steam; the server accepts the connection request and answers on its own channel (90) with its current map. The lobby stays at 1 of 2 members: a game server cannot join a lobby, so it never takes P2's slot. Found: the anonymous server gets a new Steam ID at every logon, so after a server restart P1's game must point the lobby at the new ID and players must read it again before reconnecting; a crash leaves the old ID file behind, so the launcher clears it before restarting the server. Connecting took about 4 s each time on one PC. In the test, P1's game and P2 were stand-ins (`SpacewarTest/SteamServerTest`) under P1's own account, while the server's game was also signed in as P1; the server's answers still reached the stand-in that asked. The prototype accepted any player. S33 admission tests begin in v0.5.1-b. Not yet tried: P2 on a second Steam account and PC, and P1's real game hosting the lobby (both v0.5.1-b). Evidence: `Test-LobbyServer.ps1`, 2 of 2 runs.

### Combat, rewards and campaign rules

- **Enemy spawning (decided 2026-12-14).** Only the server decides which enemies exist; players' games never spawn their own and only show what the server sends. This is host-only spawning with the server as the host, and replaces mirrored waves. The server has no real player in its world, so both players report the trigger spots they walk into, and the server's own Noah never triggers a wave. If spawning fails, fix it on the server; there is no mirrored fallback.
- **Who owns what on recovery (decided 2026-12-14).** Each player's own save wins for everything kept between runs: gold, items, unlocks and stats. The server never writes to it. The server checkpoint wins only for the current run (each player's run items and run gold) and for which payouts are already done, so a resume puts each player back where they were and nothing is paid twice.
- **Gold and loot move to the server (decided 2026-12-14).** Today's code splits everything between a host that is also a player and a guest: `GoldShare.cs` (the host's copy counts coins and keeps its half, the collector alternates between the host's Noah and P2's, chicken claims are Host or Guest) and `ChestSync.cs` (each award goes to the host or to the guest). These must be rebuilt, not just retested. The server counts every coin and referees the town chicken, allocates gold by participation (S45) and awards chest pickups by player ID. Its own Noah never collects coins, opens chests or receives a drop, and its profile's bonuses never apply. Each player's own passives then apply to their share (D10). Open: whether in-run shop stock is shared and who checks each player's gold.
- **Rewards during a disconnect (S45).** Split shared gold 50/50 while both participate. When either player disconnects, the remaining player receives 100% of new shared gold and their own eligible loot and boss rewards. Preserve rewards earned before disconnection, including undelivered awards. Reserve no new share or retroactive credit for the absent player. Resume the split for new pickups only after safe re-entry (S41). A network connection alone does not restore eligibility. Test distribution in v0.5.2-b, delivery in v0.5.3-b and live return in v0.5.5-b.
- **Saves, stage ends and story scenes (v0.5.0-b, 2026-12-14).** *What a world opens* (`NoahCoop/ServerWorld.cs`): once per fresh start, after the tutorials are marked seen, the server logs a world report by the game's own tables and conditions: its story phase and where that sits in the phase table, which dungeons are open on the world map, which stages each of the 16 steps of `d0001` offers or locks and what a locked one needs, and which of the 333 story, room and boss triggers its world allows. `Test-ServerSaves.ps1` compares a seeded server with a server that loaded the same save whole. For an early save (`SpacewarTest\FreshSave`, story phase 10030, step 3 of 20 in the phase table) and P1's current save (10100, step 10 of 20) every line matched: the seed carries all the world progress those decisions read. The locked routes are boss variants, unlocked by world values that count boss clears: on the early save step 3 needs `Clear_Kng0` at least 1, step 5 `Clear_Bos1_5`, step 10 `Clear_Bos2_5`; P1's save has the first two, so only step 10 is still locked. Only three triggers read a player's own data (a town tutorial on perk progress, the accessory re-roll menu and a perk menu); none decides a route or the story. Before the tutorials are marked seen the two differ in tutorial triggers only: P1's seen tutorials are not in the save slot the seed reads (the whole-save run also loaded P1's system save). *Stage ends*: the route chosen at a stage's goal goes to the game's own next-stage call (`GameUtility.ReserveNextStage` with the option's index); in the test the driver's `nextstage` stands in for the players' choice. The server crossed all 15 stage ends of `d0001`, through every boss stage to the final stage, and settled in each; stopped as in a crash at the final stage, it came back there. Found and fixed: room keys are numbered within a stage, so the first room of a stage could carry the same key as the last room saved in the stage before, and the server skipped its checkpoint (it now keys a room by stage and room). *Story scenes*: entering some stages plays a scene whose dialogue box waits for `next page` on every page. The server presses `next page` whenever a page is shown and waiting, as a player tapping through, and, because without graphics a page's text never finishes appearing, it finishes the running text animations itself (`TMP_Animator.OnComplete`); a 17-page scene passes in 4.5 s and every step of the scene runs. Unlike tutorials, scenes are not marked seen in advance: they move the story. Before the step 01 fix, the stage-2 scene incorrectly moved the story phase from 10100 to 10110 on the isolated profile seeded from P1 (10030 to 10040 on the early profile) and a boss scene moved the early profile again (10040 to 10050); another boss scene changed nothing. How that progress reaches the players' saves was decided the same day (*Story progress after co-op*, below). S40 and S46–50 govern mandatory scenes. Not tried: beating the final boss and the dungeon's end, and a save later than P1's (none exists; P1's is at step 10 of 20).

- **Tutorials and menus (S17–19, S40).** Each player plays the introduction independently. Hosting may wait for P1 and P2 may join only once both finish. Never synthesize tutorial completion or copy server tutorial flags into personal saves. Keep the prototype’s suppression of tutorial windows inside the isolated server world. The two other known triggers reading those flags schedule the town tutorial. Never use these display flags to decide whether a player finished the introduction or to bypass mandatory events. In-run prompts use each player's own flags. A mandatory tutorial or scene freezes shared combat and prevents damage until required participants finish. Optional dialogue and personal menus leave combat running. Handle only recognized harmless prompts automatically. Pause, log and ask P1 about unknown blockers. Never automatically make purchases, destructive decisions or story choices.
- **Mandatory campaign events (S46, exception to S12).** While P1 is absent, P2 can continue ordinary combat, explore and repeat completed content through victory or defeat. If the next action would trigger a mandatory campaign event P1 has yet to complete, wait at the last safe point before it. Allow P1 to re-enter safely under S41 before starting the event. Apply S40 during the event. A network reconnect alone does not release the wait. See S48 for a boss defeat followed immediately by a scene.
- **P1 disconnects during a story boss fight (S48, Option A).** Keep the server and fight running. P2 may defeat the boss. Preserve the shared victory and P2's eligible rewards without awarding absent P1 retroactive boss credit or loot. Hold only a new mandatory story sequence until P1 safely re-enters the cleared room, then play it once together. Previously completed scenes impose no wait. This design depends on verifying that the native defeat and story events can be separated safely. If they cannot, document the evidence and revisit the decision before adopting a fallback. *Native timing (traced 2026-12-15, `Test-BossDefeat.ps1`, 2 of 2):* after the area 2 miniboss (King) is defeated, the boss is removed at once, the game waits 3 s, then the mandatory scene `sev0130` plays; only when it ends does the story phase move (10110 to 10120), and within 10 ms the room counts as cleared and `Clear_Kng0` rises. A first-ever clear (area 1 miniboss on an early save, scene `sev0060`, `Clear_Kng0` 0 to 1, 2 of 2) follows the same order and times. After area 2's last boss, which has no scene, clearance and its counter come 3.8 s after the defeat. So holding only the new scene would natively also hold the room clearance and the boss credit; separating them needs the mod's own handling. Before v0.5.3-b, review where to hold the scene and how to preserve victory, room clearance and eligible credit. Neither delaying clearance nor letting the server advance the story without P1 has been approved. See the [step 01 evidence and test limits](TESTING.md#story-phase-investigation-v050-b).
- **P1 disconnects during a mandatory cutscene (S49, Option A).** If the scene has started but is unfinished, keep shared gameplay paused under S40 and wait for P1 to rejoin safely. Restart the interrupted scene from its beginning. Preserve any confirmed boss victory and earned rewards. Apply each story change, boss credit and reward only once across all attempts. A completed scene stays complete. Verify native replay safety in v0.5.3-b before relying on this behavior.
- **P2 disconnects during a mandatory cutscene (S50, Option A).** While P1 remains connected, let P1 finish the scene and advance the campaign normally. Keep shared combat paused under S40 until the scene ends. P2 may reconnect and return to play at the next safe opportunity under S41. Do not restart the scene or wait for P2. Preserve P2's previously earned rewards under S45. If P1 also drops before completion, apply S11 and S49.
- **Story progress after co-op (D11, S45–46).** Only P1's game applies eligible story changes and boss-clear counters to P1's save. Protect credit already earned but never backfill missed events, boss clears or tutorial flags. P2 keeps eligible personal rewards and progresses their campaign only as host. The server never writes either personal save. A new session starts from P1's world progress. Recovery and intentional suspension restore the existing session. Test permanent delivery and duplicate prevention in v0.5.3-b.
- **Story-phase mismatch reproduced during step 01 (2026-12-15).** The [advanced full load](../SpacewarTest/Evidence/v0.5.0-b-story/20261215-173114/p1-whole.log#L3) entered town with phase 10100, pending 0, row ph0010, flag sev0120 and area 2 triggers. The [original seed path](../SpacewarTest/Evidence/v0.5.0-b-story/20261215-173114/p1-seeded.log#L4) entered the same town with 10100, pending 10100, row ph0003 (10030) and the template's pt0070 and pt0080 triggers pointing to sev0040. That flag turned on in stg_0102_n and [the server moved to 10110 too early](../SpacewarTest/Evidence/v0.5.0-b-story/20261215-173114/p1-seeded-server.log#L8). The [full load](../SpacewarTest/Evidence/v0.5.0-b-story/20261215-173114/p1-whole-server.log#L11) waited until the area 2 miniboss. The first comparison used different dungeon seeds, but the stale row was visible before either dungeon was generated. Earlier matching route reports checked database conditions rather than live trigger registration.
- **Native phase initialization.** Use the game's PhaseStatus.Deserialize on the source slot, then rebuild the active phase trigger list with GameTrigger.UpdatePhaseTrigger. Keep the rest of the isolated profile and its personal data separate. See the [paired regression procedure](TESTING.md#story-phase-investigation-v050-b). The [15 December sandbox comparison](../SpacewarTest/Evidence/v0.5.0-b-story/20261215-173917/steps.log) matched 28 advanced and 30 early samples across town, eight stages and their events. This verifies new seeds on those profiles. It does not repair previously advanced checkpoints. Step 01 includes a separate native death-handler trace. Step 14 still requires a boss defeated by damage during a continuous stage.
- **Hit reactions (planned 2026-12-14, v0.5.2-b).** The server decides whether an enemy hit by either player flinches, is knocked back or keeps attacking, and both games show the same reaction; a player's hurt animation shows on the partner's screen. Today a guest's hit only lowers the enemy's HP in the host's game (`WorldSync.Apply` calls `SetHp`), and the guest's game replays only Basic and Skill actions, not hit reactions, so a local flinch is overwritten by the host's next update. Do not hook `CharacterBehaviour.OnReaction` (see [Enemy deaths](#enemy-deaths-and-room-entry-2026-12-13)).
- **Animation, facing and visibility (planned 2026-12-14, v0.5.2-b).** Pretty much every animation must show the same on both screens, sent through the server: each Noah's movement, attacks and combos, skills, hurt, falls (downed and revival poses follow in v0.5.4-b); Lilliputs; and every enemy and boss action, including hit reactions and deaths (today only Basic and Skill actions are copied). Retest the left-facing fix ([Facing](#one-shared-world-what-each-game-shows-2026-12-13)) and hide/show on room changes on the third copy. The server's own Noah never appears on either screen.
- **Go/no-go after v0.5.1-b.** Continue to v0.5.2-b only if these passed with evidence: the server runs with nobody at the controls; its own Noah is never targeted, never collides, never picks up loot and never triggers anything; both players can trigger encounters, including outside the server's camera; two players connect to one server that never counts as a player; P2 keeps playing when P1's game closes, and the reverse. If one cannot be made to work, stop and choose another approach.
- **Before release.** All v0.5.3-b checks (two players, combat, room changes, rewards, recovery) must pass together, then repeat on two PCs over Steam. A crash, failed restore, missing evidence, duplicate reward or stranded player blocks the release. Never run two world simulations for one session.

## 8. Milestones

**Historical player-hosted milestones.** These rows retain the old version names for interpreting evidence.

| Version | Scope | Done when |
| --- | --- | --- |
| v0.5.0 | Probe: log host and guest phase sequences (Q1-Q4) | A full hub → run → death → hub loop is logged on both sides |
| v0.5.1 | Session tracking via `SessionState`, reliable channel and `epoch` | Both games exchange session updates, record every host transition and log phase or room mismatches over a full loop without stale updates or communication errors. Tracking is complete. Gameplay synchronization belongs to v0.5.3. |
| v0.5.2 | Remote actor hide/show instead of despawn | No despawn or respawn during room changes in a full stage |
| v0.5.3 | Synchronize confirmed run outcomes, preserve native self-revival, save guest rewards (D3) and run enemy AI on the host. Host-only spawning depends on the preceding test. | Both games agree on phase and room after each transition from run start through results and hub return for 3 consecutive runs, with no stranded guest. Run the [revival checks](TESTING.md#native-revival-and-run-endings-v053-b) and verify payouts on both saves. Run the [AI checks](TESTING.md#enemy-ai-v052-b) regardless of spawning. If host-only spawning is adopted, repeat the spawning checks on the integrated build. |
| v0.5.4 | Downed players and survivor-led rooms (D1/D2/D5) | [Sandbox checks](TESTING.md#downed-players-v054-b) cover extra lives, both survivor roles, wave triggers, room changes, boss revival and all down. |
| v0.5.5 | Rejoin after a guest crash, network drop or host restart | The guest rejoins the group in each case. Recovery preserves earned rewards without duplicating a payout. |
| v0.5.6 | Steam invite / password join | Join without copying a lobby ID |

**Current [third-instance milestones](#third-instance-v05x-b).** Use the [published plan](https://deadslashs.github.io/little-noah-coop-roadmap/#plan) for order. S01–03 and S10 use isolated controls and server probes in v0.5.0-b. From v0.5.1-b, use two playable clients and one server for integration.

**Step 03 evidence, 16 December 2026.** The [shared test infrastructure](TESTING.md#step-03-shared-testing-infrastructure) now records eight distinct failure scenarios. Only the stall watchdog met its full expectation. The disabled driver ignored commands, while the server still entered a dungeon on its own. Keep the requirement for explicit hosting controls. The refused-save test reproduced a newer room record paired with an older save. The interrupted-write probe separately tested a deliberately damaged copy. All seven defects were open at that baseline. Step 04 owns SeedFailure, Step 06 owns UnreadyProbe and UnknownPrompt, Step 08 owns DriverDisabled, Step 09 owns RefusedSave and InterruptedWrite, and Step 12 owns SteamDrop. [Step 15](TESTING.md#step-15-failure-and-regression-tests) must verify all seven fixes and repeat the passing StallWatchdog control on the completed build. These findings leave the recovery design and acceptance criteria in force.

**Step 04 evidence, 17 December 2026.** [SeedFailure passed on the isolated server](TESTING.md#step-04-world-initialization). Both tested slots have 234 global bits and 16 counters. The new import selects 136 event and progress bits and all 16 world counters. It leaves 82 tutorial bits and 16 other bits at their template values. Popup suppression occurs later on the isolated server. Six other Step 03 defects remain open. Repeat all eight cases on the completed build at Step 15.

| Version | Scope | Done when |
| --- | --- | --- |
| v0.5.0-b | Independent server | Pass the [server checks](TESTING.md#server-acceptance-v050-b), including isolation, controlled startup, one complete stage, a boss and the following transition, restart and recovery. |
| v0.5.1-b | Two clients | Verify movement, input, visibility, admission and distant encounter triggers from both clients. Check either client leaving. |
| v0.5.2-b | Combat and rooms | Verify server-owned enemies, targeting, damage, disconnected-character exclusion, loot and participant-based gold shares. |
| v0.5.3-b | Full stage and recovery | Verify story playback, eligible personal progress, exactly-once awards, and both players restored after a stopped session. Complete a multiplayer stage, boss, results and return to town. |
| v0.5.4-b | Downed players | Verify native extra lives, shared defeat, spectator behavior, survivor leadership, downed-state preservation and revival. |
| v0.5.5-b | Mid-run joins | Verify safe entry for new guests and returning players, including encounter recovery. Restore current room and spectator state from a snapshot. Test client and server restarts separately. |
| v0.5.6-b | Steam invitations and release | Verify the invitation interface and restored lobby routing. Require full-run verification and a two-PC stage and recovery pass before release. |

## 9. Testing

Passing the relevant milestone criteria in the one-PC sandbox completes development for that milestone. Follow the [verification policy](TESTING.md#before-each-milestone-is-done) for evidence and separate two-PC playtests before major public releases. Record human playtest issues in the [roadmap Bugs section](https://deadslashs.github.io/little-noah-coop-roadmap/#bugs).

Use the applicable scenarios as each feature becomes available:

- full run loop (hub → run → result → hub) ×3
- host death mid-room, guest death mid-room, both down
- kill the guest process mid-room and restart it
- kill the host process in the hub and restart it
- packet loss / delay (if the bridge supports it)

For an end-to-end run, check that the guest is never stranded, neither game has a duplicate or missing remote Noah, both saves remain intact and both logs show the same `sessionId`/`epoch` sequence. Apply the milestone-specific checks in §8 when testing individual features.
