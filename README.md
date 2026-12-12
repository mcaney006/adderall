# Adderall

A Claude Code and Codex skill for finishing a task with fewer round trips.
It starts independent work in parallel, reuses earlier results and changes
tactics when a fix fails. An optional Rust hook blocks repeated tool calls.

```text
/adderall debug The last CSV record disappears when the file has no trailing newline.
$adderall perf Cut startup time. Preserve the output and measure cold runs.
```

## Install with the Rust guard

On macOS or Linux, use Node 22+, Git and [Rust 1.89+ with Cargo](https://rustup.rs/).
The installer builds the binary locally with locked dependencies.

```sh
npx github:mcaney006/adderall install --guard
```

Open `/hooks` in your client and review the Adderall entries. Codex requires
trust before they run. Start the request with `/adderall` in Claude Code or
`$adderall` in Codex. A new prompt starts a new turn.

To preview the changes add `--dry-run`. Use `--claude` or `--codex` for one
client. Run from a checkout with Bun using `bun bin/adderall.mjs install --guard`.

### Skill only

Omit `--guard` for the [Markdown instructions](skills/adderall/SKILL.md)
without any hooks or Rust build. Add `--project` for a project-local copy.

```sh
npx github:mcaney006/adderall install
```

## What gets blocked

If two completed calls have the same inputs and results, the guard denies a
third identical call before it runs. It also catches repeating sequences.

| Completed calls | Next call | Decision |
| --- | --- | --- |
| Test failed twice with the same output | Same test | Deny |
| Read A, read B, read A, read B with unchanged contents | Read A | Deny |
| Test failed twice with different errors | Same test | Continue |
| Two identical failures, then a successful editor change | Same test | Continue |

The [detector](src/lib.rs) stores the last 16 completed action and result
fingerprints. For each period from 1 through 8 it compares the last two
blocks. If they match and the next action would restart the block, it denies
that action. The worst case is 36 pair comparisons. A denial never counts as
another completed call.

The guard watches shell, read, search and editor events that the client
exposes. A successful editor event clears history. A shell command that
changes files does not count as an editor event. Deliberate polling can look
like a loop. Run repeated measurements in one bounded benchmark.

The hook never grants permissions or rewrites commands. It cannot change
model inference speed, see private reasoning, or prevent retries outside
the watched tools. If the event is unsupported, larger than 8 MiB or state
is unavailable, the client handles the call normally.

## Commands

| Optional mode | What the agent does |
| --- | --- |
| `ship` | Complete the change and exercise the user-facing path. |
| `debug` | Reproduce the failure and test the fix. |
| `perf` | Compare equivalent work under matching conditions. |
| `audit` | Review without editing. Rank defects by impact. |
| `decide` | Choose an option and say what would change the decision. |

Omit the mode to infer it. Invoke the skill alone to resume unfinished work.

## Files and removal

Skills live under `~/.claude/skills/adderall` and `~/.agents/skills/adderall`.
The installer recognizes unmodified v1 copies and preserves local edits.

The guard installs in `~/.adderall/bin`. It merges its entries into
`~/.claude/settings.json` and `$CODEX_HOME/hooks.json` (default
`~/.codex/hooks.json`). Existing settings files must be valid JSON.
The hook reads events locally. State under `~/.adderall/state` contains
truncated SHA-256 fingerprints, never raw prompts, commands or output.
Stop, session end or the next prompt clears prior turn history. The guard
discards stale state after two hours of inactivity on the next access.

```sh
npx github:mcaney006/adderall status --guard
npx github:mcaney006/adderall uninstall --guard
```

Use the same client and scope flags you installed with. Status checks the
files and registrations. Verify trust separately in the client's hook menu.

## Test

```sh
cargo test --locked
cargo build --release --locked
ADDERALL_GUARD_BIN="$PWD/target/release/adderall-guard" npm test
node bench.mjs
```

The benchmark reports per-event overhead, including process startup.
[Evaluation prompts](evals.md) measure task quality separately.
See the [Claude Code](https://code.claude.com/docs/en/hooks) and
[Codex](https://developers.openai.com/codex/hooks/) hook references.
