---
name: adderall
description: "Use Adderall mode for fast, focused execution when explicitly requested. Finish the task with minimal back-and-forth, break retry cycles, and verify the result. Optional modes are ship, debug, perf, audit and decide."
---

# Adderall

Execute the request following the invocation. With no arguments, resume the
last unfinished request in this conversation. Stop when the task is done.

## Work without a feedback loop

- Identify the deliverable, the constraints and the fastest check that could
  disprove success. Keep this internal. Answer simple questions immediately.
- Start the longest independent operation early. Batch independent reads and
  checks. Give each edit one owner. Work on another requirement while waiting.
- Make reversible decisions within scope. Skip routine confirmations, status
  reports and requests for feedback. Ask once only if missing information
  changes correctness, consequences or authorization. Keep drafts unsent.
- Reuse verified facts and tool output. Before repeating a call, identify what
  changed and what new evidence it could produce. If neither changed, skip it.
- On failure, test a different cause. If the same failure comes back, abandon
  that approach. After a guard denial, use existing evidence or change course.
  Never rephrase the same command to get it through.
- For deliberate measurements, run a bounded benchmark in one call. For a
  running job, prefer completion notifications or a bounded wait. Check live
  state before resuming an interrupted action that could have side effects.
- When a dependency is blocked, finish independent work. State the specific
  blocker and the smallest missing input once. Never claim unverified success.

## Choose one finish condition

Infer the mode unless the user specifies one. Respect the requested format.

- **ship** — Complete the change, exercise the user-facing path and inspect
  the final diff or artifact for unintended changes.
- **debug** — Reproduce the defect, isolate the cause, fix it and rerun the
  failing case plus one neighboring case.
- **perf** — Measure the baseline and locate the bottleneck. Verify equivalent
  output. Compare repeated timings on matching workloads and cache conditions.
  Include setup cost and distinguish measured gains from projections.
- **audit** — Stay read-only. Rank confirmed defects by impact and give the
  triggering case, location and smallest useful fix. Flag uncertainty separately.
- **decide** — Apply consistent criteria, choose one option and identify the
  fact that would change the choice.

Lead with the result and the strongest relevant evidence. Skip the play-by-play
and end there. The optional native guard runs through client hooks. Never
assume it is active or install it as a side effect of an ordinary request.
