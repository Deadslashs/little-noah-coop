# Does the evidence hold?

Outside reviews reopened steps 01 and 02 of v0.5.2-b after they had been called complete. Every gap was visible in the code and logs beforehand. Go through this list before accepting a result, your own included. Read the checker's code and the raw record, not the summary.

## Ask of every check

1. **What happens if nothing happened?** An empty log, a fight that stalled, an enemy that never moved, a list with no rows: each must fail. *Freeze was "proven" by server enemies standing still; they never move anyway. An empty enemy list counted as a cleared room while four more enemies were still to come.*
2. **Has it been seen to fail?** For each rule, an altered copy of a real record that breaks only that rule, refused for that reason. Then switch the rule off: the control must notice.
3. **Has the thing been seen to happen?** "It never fires" and "nobody was noticed" mean nothing until the same trace has shown it firing for someone. That is the positive control, in the same run or build.
4. **Is it a failure or a note?** Go through everything the script only reports. A stall, a time limit, a player who did not follow, a player who died: these end the claim, so they must fail the run.
5. **Content or label?** Comparing verdicts, counts or names lets the things behind them differ. *Two samples were "stable" because both said Match, while the enemies in them had changed.*
6. **Does a missing field pass?** Three reports that all lack the room are "equal". Require each field, a valid value, and whose report it is.
7. **Order, gaps, repeats.** Numbered lines without holes; spawn before death, one of each per life; the clear after the last death. Sets hide all of that.
8. **Fresh?** The report was asked for in this run, after the action, and is not the previous one read again. A counter or a refusal reason left by an earlier part still satisfies "is it there": take it before and after, and require the rise.
9. **Did the test cause it?** Forced deaths, a seed that stays set, a target assigned by hand, a player moved next to the enemy. *Assigning a target proves the assignment, not that a player attracts the enemy.*
10. **Does the cause match the comparison?** Solo against co-op only counts with the same seed, room, builds and entry. Otherwise call it descriptive.
11. **What else is in the logs?** A script judges only what it was told to look at. *One run reported VERIFIED with 23,962 exceptions in the server's log, another with every part skipped.* `run-report.ps1` counts exceptions; explain them before citing the run.
12. **Does an allowance hide the answer?** A tolerance must not be wider than the thing it is meant to catch. Name each exception and print it. *A 100 ms allowance passed a wave that started 3 ms before the server's, while the roadmap said that never happens; the notes had it right.*
13. **Is the excuse true at the moment it excuses?** A missing result may be excused only by a state that held then, taken from events, not by a sample or a second of slack around it. *Step 05's checker excused an attack a game never played with the copy's death animation half a second later; the game had refused to start it, and an outside review found the excuse.*
14. **Was it judged at all?** A rule that was not judged has not passed. Read the end of steps.log (a `FAILED:` line, an exception), and look for
    the rule's own `CHECK PASS` line; the absence of a `CHECK FAIL` proves nothing.
15. **Is a refusal's reason true?** A forged or late message refused for the expected reason can also hide a real loss: check what was refused. *Hits refused as "not alive" were hits on a new enemy told under a dead one's record: they were lost.*

## Ask of every claim

- **Is it wider than the run?** Name the room, the seed, the build, one PC or two, and the server path or the older two-game one. "Not found" is not "does not happen".
- **Which build?** The evidence must come from the code being closed. If the code changed since, say why the evidence still counts, or repeat that part.
- **One run or several?** Say so when the proof is put together from more than one.
- **Cause or guess?** "Most likely the bot, not reproduced, not proven" is a good sentence.
- **Real game or stand-in?** A report rebuilt from logs, a simulated cut, a probe, a player warped to the switch whose button press is a direct call: say which.
- **Does the text agree with itself?** The step's section, its table, its "not verified" list and the roadmap card.

## Look at the mod code the same way

For a rule with a limit or a condition, look for ways around it: before the first message, after the limit, a repeated or late request, a second object with the same ID, a player who left and came back, a room that changed in between, the other of the two hosting modes.

## Answering a pasted review

Check each finding against the code and records before agreeing. Then fix the valid ones, say which are not and why, and keep the old results that still stand. Give findings, what changed and what stays unproven; no defence. If a finding shows a kind of mistake that is not on this page, add it here in a line.
