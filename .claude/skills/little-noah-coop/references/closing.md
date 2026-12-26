# Closing a step

The user has approved this once and for all: a finished step whose checks passed is committed, pushed and put on the roadmap without asking. Ask before a change of plan or of an S or D rule, a release, a force-push, or anything whose checks have not passed.

1. **Evidence** holds against [evidence.md](evidence.md), and the targeted regressions for the changed files have run.
2. **`docs/TESTING.md`**: a section `### v0.5.x-b step NN: ...` with the result and date, builds, commands, a table of what was seen with links to the runs, failed and lost runs with their cause, and **Not verified**. A changed fact goes into `docs/PERSISTENT-SESSION.md` too. Correct older text that the step makes wrong.
3. **Commit** only this step's files, by path. Keep an unrelated change in its own commit. Before it: no saves, DLLs, pictures or game code (`git diff --cached --stat`), and no Steam IDs, names or user folders in new logs. `.gitignore` is an allow-list: `git status` after adding shows what it left out.
4. **Roadmap** (its own repo, never this one):
   - `roadmap.ps1` compares live, repo and local copy and fetches the repo to `SpacewarTest/runs/roadmap-repo`.
   - In its `index.html` a step is one line: `"l"` holds the to-do bullets, `"c":[percent,[done bullets]]`. Move finished bullets, in plain words, and say what is unverified. 100 % only if every bullet is met; name anything the evidence did not reach.
   - `roadmap.ps1 -Check`, read the diff, commit and push there, then `roadmap.ps1 -Verify`. Until that says "live equals commit", it is not published.
5. **Leave it clean**: `status.ps1` shows nothing running, copies restored, nothing forgotten in git.
6. **Tell the user** what now works or is known, what is still open, and what comes next. If a rule has to be built in a later step, name the step after checking it with `step.ps1`.
