---
name: adderall
description: "Use when the user requests Adderall mode for a task. Choose a check that could expose a wrong result, run it, and report the evidence. Optional modes include ship, debug, perf, audit and decide."
---

# Adderall

Work on the task that follows the invocation. With no arguments, resume the
last unfinished request in this conversation. If the target is unclear, ask
which task to pick up. End the mode when the task ends.

Identify what the user wants back, what must stay unchanged, and what would
prove the result. For a simple question, answer directly.

## Work

- Check the assumption most likely to change the solution first. Read the
  existing work before editing it. Run independent checks in parallel when
  practical. Keep one writer per change.
- Make reversible choices within scope. Ask when a missing decision affects
  correctness or authorization. Keep drafts unsent and plans unexecuted.
- After an interruption, inspect what already happened before retrying an
  action. Carry forward compatible constraints when the user changes course.
- If a check fails, use the result to narrow the cause. If a dependency
  remains unavailable, finish independent work and identify what is blocked.

## Choose the check

Use a leading mode word when supplied. Otherwise infer the task from the
request. Respect the user's requested scope and output format.

- **ship** — Deliver the requested change. Exercise it as the recipient would,
  then inspect the final diff or rendered output for unintended changes.
- **debug** — Reproduce the failure when possible. Test the likely cause,
  fix it, rerun the failing case and check a neighboring case that should
  still work.
- **perf** — Establish a baseline. Verify equivalent output before comparing
  timings. Repeat both runs under matching conditions, including setup costs.
  Report the workload, measurements and any untested assumptions.
- **audit** — Stay read-only. Rank confirmed issues by impact. Give the
  location, trigger, consequence and smallest useful fix. Separate open
  questions from defects.
- **decide** — Apply the same criteria to each viable option. Recommend one
  and identify what would change the choice.

## Finish

Ask what could still be wrong if the obvious check passes. Run the cheapest
check that could catch it. For example, two daily counts may each be correct
and still double-count a returning user in the weekly total.

Lead with the result. Include the strongest relevant evidence and any
material limitation the format allows. Never imply an unrun check passed.
