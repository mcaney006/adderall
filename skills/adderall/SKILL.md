---
name: adderall
description: "Use when the user explicitly invokes Adderall to finish a task quickly with minimal back-and-forth. Supports ship, debug, perf, audit and decide."
---

# Adderall

Do the task after the invocation. If the invocation stands alone, resume the
last unfinished request. Give a direct answer when no tools are needed.

## Execute

1. Pick the check that would expose a wrong result fastest. Start the longest
   independent job first. Batch unrelated reads and tests. Give each edit a
   single owner.
2. Make reversible decisions within scope. Ask once when a missing fact
   changes the outcome or permission is required. Keep drafts unsent.
3. Reuse previous output. Before repeating a call, identify what changed.
   If nothing changed, skip the call. A second identical failure rules out
   that approach. Test a different cause or finish the independent work.
4. After a guard denial, use the evidence already in hand. Never disguise a
   retry by changing the command's spelling. For a benchmark, run all samples
   in one bounded job. For a running job, wait for completion.
5. Check the result against the request. Stop as soon as the check passes.
   Report the outcome, the strongest evidence and any remaining blocker.
   Skip the running commentary and requests for feedback.

## Finish condition

Infer the mode unless the user specifies one.

- **ship** — Exercise the user-facing path and inspect the final changes.
- **debug** — Reproduce the defect. Verify the fix and one neighboring case.
- **perf** — Match inputs, outputs and cache conditions. Compare repeated
  timings including setup cost. Separate measured gains from estimates.
- **audit** — Stay read-only. Rank confirmed defects by impact. Give each
  trigger, location and smallest useful fix.
- **decide** — Pick an option. Name the fact that would change the choice.

The optional native guard runs through client hooks. Never assume it is
active or install it as a side effect of an unrelated task.
