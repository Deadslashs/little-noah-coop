# Roadmap authority

The [published Little Noah co-op roadmap](https://deadslashs.github.io/little-noah-coop-roadmap/) is the single source of truth for planned work, priorities, milestone order and reported status. It is served by GitHub Pages from `index.html` in the separate repo [Deadslashs/little-noah-coop-roadmap](https://github.com/Deadslashs/little-noah-coop-roadmap). The older ChatGPT page (little-noah-coop-roadmap.brinysardine32.chatgpt.site) is retired and no longer updated.

- Read the live page before planning roadmap work. If it is unavailable, identify any local information as unverified.
- Make approved changes in the roadmap repo's `index.html` and push. Treat `docs/Little-Noah-Coop-Roadmap.html` as a local copy. A newer local commit does not supersede the published roadmap. Preserve unpublished changes for review.
- Use `docs/PERSISTENT-SESSION.md` for design details and `docs/TESTING.md` for test requirements. Check code and test evidence when describing actual behavior. Flag discrepancies for review before changing the plan or claiming verification.
- For approved roadmap updates, compare the live page, roadmap repo HEAD and local copy before editing. Reconcile differences and preserve unpublished work. Edit the separate repo's self-contained `index.html`, keeping its fonts, art and scripts embedded. Commit and push there. Verify the published bytes at the same URL against the committed file, then refresh the ignored `docs/Little-Noah-Coop-Roadmap.html` from those bytes and compare hashes. Never commit the standalone page or game assets in this game repository.
- The roadmap's [server decisions](https://deadslashs.github.io/little-noah-coop-roadmap/#decisions) use S numbers. D1–D11 are separate gameplay rules. Follow the published order and distinguish decisions, open questions and demonstrated behavior. Use the [third-instance design](docs/PERSISTENT-SESSION.md#third-instance-v05x-b) and [milestone checks](docs/TESTING.md#before-each-milestone-is-done) for the current track. Preserve older evidence as history.

## Reconciling decisions

- Before proposing a change, check the affected S and D rules, their exceptions and milestone dependencies. Name any earlier rule that would change. Apply explicit refinements only to the cases they cover. Keep settled decisions closed unless evidence reveals an unresolved gameplay tradeoff. Investigate technical uncertainties in the appropriate milestone.
- Distinguish connected clients, active participants and reserved identities. S51 protects participation immediately. S41 controls safe entry. S47 and S53 govern encounter recovery after the last active player disconnects. Only an empty session starts the S11 timer.
- P2 can continue independently under S12. Apply S46 and S48–50 to mandatory campaign events. Keep world state, eligible personal credit and playback separate. Never infer approval to skip an event, grant missing credit or reset a boss when a native test fails.
- Preserve the outcomes of S01–S53. Follow the milestone labels in the published decision register and the [implementation boundaries](docs/PERSISTENT-SESSION.md#implementation-boundaries). S26 is provisional, S27 is open and S42 is deferred. The other 50 are design decisions, not evidence of implementation. Recovery of HP and consumables after a room reset remains a native test question, not an approved S54.

## Project-wide development rules

- **Native functionality first.** Investigate the installed game's systems, menu flows, UI, fonts, animation, sound and mechanics before building replacements. Verify the complete native path in isolation, then reuse it and extend only what multiplayer needs. Preserve native behavior unless an explicit co-op decision changes it. Record the evidence and reason for any custom replacement. Reuse installed assets without adding them to the mod repository.
- **Independent milestones.** Each version must be implementable, testable and closable with its own tools and earlier completed work. Put prerequisites before the checks that use them. Assign later integration tests to the version that supplies the functionality. Preserve previously verified behavior and track regressions explicitly.
- **Save integrity.** Use isolated profiles for the server and tests. Never let the server write to personal saves, invent tutorial completion, silently substitute a save, discard valid recovery data or award unearned progress. Only the relevant playable client commits eligible personal progress. P1 earns story and boss credit only while participating. Preserve earned but undelivered credit.
- **Evidence before claims.** Check existing implementations and test records first. Record build, setup, actions, expected and observed results, save integrity and failures. Distinguish planned, implemented, sandbox verified and two-PC verified. Keep native timing and measure resource use before optimizing.

## Regression testing

- Each `-b` version is a milestone. After each numbered step, run its acceptance checks and targeted regression tests for the changed behavior, affected dependencies and earlier features that could regress. Record what ran and why.
- After a fix, rerun the affected checks and reuse passing evidence that remains valid. If only an evidence checker changed, re-evaluate the recorded evidence offline when it contains everything needed to verify the result.
- Run the full regression suite only during final verification before closing each `-b` version. For v0.5.0-b, Step 15 is the scheduled full regression pass. Retest any areas affected by later changes before closing the version.

## Current milestone boundary

- v0.5.0-b covers one independent headless game on P1's PC, launcher controls and server test tools. Follow the 17 published steps. Inspect native menu save-parameter updates before relying on direct saves. Investigate S26–27 and native S48 timing only. Normal hosting waits for an explicit command for every run (S02). Preserve unattended entry for developer tests only (S10). Keep isolated server tutorial window suppression separate from personal eligibility (S18–19). Record the two save risks as unverified failure paths until reproduced.
- Use developer controls, automation and server probes. Test startup, isolation, inactivity, Steam service recovery, failure handling and a complete stage including confirmed boss defeat and the next transition with original saves unchanged. Skipping stages cannot establish victory. Never require simulated multiplayer scenarios just because test tools can simulate them.
- Plan and ask for decisions only within the active milestone. Start playable admission, link loss, leadership and votes in v0.5.1-b. Combat and loot follow in v0.5.2-b, stopped-session restoration, story and payouts in v0.5.3-b, downed players in v0.5.4-b and live entry and encounter resets in v0.5.5-b. Keep invitation UI, full-run verification and two-PC stage and recovery checks for release in v0.5.6-b. Later integration checks cannot block earlier versions.

## Game design and testing reference

Consult the [Game Dev Cheat Sheet](docs/references/game-dev-cheat-sheet.pdf) when evaluating design options or planning tests. Use the relevant pages for the question at hand.

- Difficulty scaling and loot fairness — pp. 9–12
- Player guidance, co-op mechanics and simulated latency — pp. 15–16
- Prototyping and bot or human playtesting — pp. 17–18
- Breaking milestones into tasks and reviewing team decisions — pp. 19–20

Treat the examples and numbers as suggestions. The user's decisions, published roadmap and project test requirements take precedence. The PDF does not authorize changes or establish how the mod works.
