# Handing work to a subagent

Use one when the work is long and has a clear end: a step's scenario and its runs. Keep small edits, reviews and all decisions in the main session. One agent per set of files, and one running tests, ever.

A brief that worked, in this order. Leave out what the agent finds with the tools:

1. **First line:** "Load the `little-noah-coop` skill, then run `status.ps1` and `step.ps1`."
2. **Goal**: the step's published text, and which bullets this covers.
3. **Already proven**, with run stamps, so that it is not repeated.
4. **Order of work**: offline first; the point where it must report before going on (always before changing `NoahCoop/`).
5. **What must be able to fail**: the negative and positive controls you expect (`references/evidence.md`).
6. **Limits**: hidden desktop only; no commits, roadmap or saves; how many runs; two failures of a test tool or three lost runs on one item means stop and tell you.
7. **Commentary**: a message to "main" at each real event (a run starts or ends, an answer, a failure and whose it is), at most 5 minutes apart during a run, written so that it can go to the user unchanged: one to three plain sentences, the time from the `date` command.
8. **Report**: what is proven, with stamps and builds; what is not; files changed; what was rerun and why.

Then:

- Pass its updates on briefly. Do not watch the same logs beside it; the user finds that wasteful.
- Correct the course as soon as the plan looks wrong. Two sentences early saved hours.
- Its report is a claim. Read the diff and open the raw records with `references/evidence.md` before telling the user it is done.
- Its context fills up. For a new step a fresh agent with this skill is better than one carrying the last three.
