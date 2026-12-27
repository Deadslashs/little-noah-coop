---
name: little-noah-coop
description: How to work on the Little Noah co-op mod in this folder - run and read its tests, judge evidence, write mod or test-driver code that does not crash the game, look up the game's own classes, brief a subagent, close a roadmap step and publish it. Use it at the start of any session or subagent task here, whenever the user mentions the mod, a v0.5.x-b step, the roadmap, NoahCoop, the test driver, the sandbox, P1/P2/the server, enemies, aggro, a pasted review or a test run, asks "what's going on" or "keep going", or before any step is called done. It has one-command tools that replace a dozen lookups.
---

# Little Noah co-op

`AGENTS.md` holds the rules and is already loaded; this skill does not repeat it. It holds the way of working that took a few hundred commands and two failed reviews to learn, and tools so that nobody types those commands again.

**Start here.** Two commands from the game folder give the whole picture. Run them together, before anything else:

```bash
T=.claude/skills/little-noah-coop/scripts
pwsh -NoProfile -File $T/status.ps1 -Online     # what runs, GPU, driver errors, copies, builds, git, last runs, roadmap in sync
pwsh -NoProfile -File $T/step.ps1               # the current roadmap step with every S and D rule it names (-Milestone 0.5.1 -Step 12 for another)
```

They are a snapshot, and another session may start a run a minute later. When the answer is about the state of things, run `status.ps1` once more right before writing it and give the time of that look. Never copy what they print into this skill or into memory: it goes stale.

## Tools

| Need | Command (`pwsh -NoProfile -File $T/...`) |
| --- | --- |
| What a run did, also while it runs | `run-report.ps1 [stamp]` (`-All` lists every check) |
| Run a test | `run-test.ps1 -Part Sandbox -Cases d -Seed 796719460`, or `-Script <file> <its arguments>`. `-DryRun` first shows what would happen. Start it in the background |
| A game class, or who has a member | `native-type.ps1 EnemyController -Grep Think`, `native-type.ps1 -Find SetTarget`. Marks methods that must not be patched |
| Roadmap page | `roadmap.ps1`, then `-Check` after an edit and `-Verify` after the push |

They refuse when acting would do harm (a run in progress, copies not restored). A busy GPU is only noted. A refusal is the answer, not something to work around.

## Which page to read

Read one when you get to that kind of work, not before.

| You are about to | Read |
| --- | --- |
| Run a test, read a failure, or hand a game to the user | [references/testing.md](references/testing.md) |
| Write a check, accept an agent's result, answer a pasted review, or call a step done | [references/evidence.md](references/evidence.md) |
| Change `NoahCoop/` or `SpacewarTest/GameDriver/`, or explain what the game does | [references/game-code.md](references/game-code.md) |
| Hand work to a subagent | [references/briefs.md](references/briefs.md) |
| Close a step: docs, commit, roadmap | [references/closing.md](references/closing.md) |

The long documents are for searching, not reading through: `docs/TESTING.md` (2,500 lines) has a section per step, `docs/PERSISTENT-SESSION.md` the design. Grep a heading, read that section.

## How the work goes

1. **Offline first.** Read the game's classes, the records of earlier runs and the step's rules. Most questions are answered there in seconds; a game run takes 3 to 10 minutes and may be lost to the graphics driver.
2. **Say what would prove it wrong** before building the check. If nothing could make it fail, it is not a check.
3. **Run only what is new.** Split a long scenario so that a fix repeats one part. A passed check is repeated only if code it depends on changed. The full suite belongs to the end of a milestone.
4. **Look at the records yourself**, whoever did the work, with [references/evidence.md](references/evidence.md) open.
5. **Close it**: docs, commit, push, roadmap, each checked.

Two failures of the same test tool, not of the game: stop and rethink, or ask. Hours once went into teaching the bot to climb when the user could have shown the answer in three minutes.

## Telling the user

- Plain words and short answers. Say what it means for the game first; hashes, stamps and function names only when asked.
- Short dated updates at real events, with the time taken from the clock.
- Offer a check that needs real play instead of teaching the bot, and never put a window on the screen without a yes.
- Other programs, controller software, GPU settings and restarts are the user's.
- When something accepted earlier turns out wrong, say so plainly, fix it, and add the lesson to `references/evidence.md`.

This repository is public: nothing personal goes into it, this skill included.

## Changing this skill

Edit a copy, run the same jobs with the old and the new version, let someone judge the answers without knowing which is which, and keep the new one only if it wins or ties. The jobs, marking keys and earlier results are in `~/.claude/skill-tests/little-noah-coop`, outside this folder on purpose: a test agent that searched the project once found its own answer key.
