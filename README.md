# Adderall

A Claude Code and Codex skill with a native loop guard written in [Bend](https://bend-lang.com).

```text
/adderall debug The CSV reader drops the last row when there's no trailing newline.
$adderall perf Cut startup time. Keep the output identical and measure cold runs.
```

If the same test fails twice with the same output, Adderall blocks the third
attempt. A successful editor change lets the agent test again.

## Install

```sh
npx --yes github:mcaney006/adderall install --guard
```

Review the entries in `/hooks` and approve the ones you trust. Start a new
prompt with `/adderall` in Claude Code or `$adderall` in Codex. Other prompts
leave the guard off.

The first run needs Clang 14+ and Git. On macOS, install the Xcode Command
Line Tools. On Linux, use a current glibc distribution with OpenSSL 3.
The launcher uses Bend 2.0.41 or downloads the matching compiler from
GitHub and verifies its SHA-256. It caches the native build. Each hook
runs the binary directly.

From a checkout, skip npm entirely.

```sh
bin/adderall install --guard
```

Omit `--guard` for the [skill alone](skills/adderall/SKILL.md). Select one
client with `--claude` or `--codex`. Add `--project` for project-local skill
files. Hooks are user-wide. Use `--dry-run` to preview client changes.

## When the guard intervenes

| Completed calls | Next call | Decision |
| --- | --- | --- |
| A, A with identical results | A | Block |
| A, B, A, B with matching results | A | Block |
| A, B, A, B with matching results | B | Allow |
| Same command, different errors | Same command | Allow |
| Two identical failures, successful edit | Same command | Allow |

[The detector](src/cycle.bend) keeps the last 16 pairs of action and result
fingerprints. For each period from 1 through 8 it compares the last two
blocks and checks whether the proposed action restarts the block. That
takes at most 36 pair comparisons. [Nine laws](LAWS.bend) document cases
checked by the [Bend proofs](PROOF.bend).

The guard matches starts and completions by tool ID and action. It ignores
timing metadata and Bash descriptions. It keeps arguments, working directory,
exit status and output significant. A successful editor event resets the
history. Shell commands that change files do not signal an editor event.

Intentional polling can look like a cycle. Put repeated measurements in one
bounded benchmark. The guard only sees events the client delivers. It cannot
speed up model inference, approve tools or prevent every possible retry.

## Scope and removal

The skill supports `ship`, `debug`, `perf`, `audit` and `decide`. The agent
infers the mode when you omit it.

| Location | Purpose |
| --- | --- |
| `~/.claude/skills/adderall`, `~/.agents/skills/adderall` | Skill files |
| `~/.claude/settings.json`, `$CODEX_HOME/hooks.json` | Opt-in hook registrations. Codex defaults to `~/.codex`. |
| `~/.adderall/bin` | Native guard and install receipt |
| `~/.adderall/state` | Lock files and 128-bit SHA-256 fingerprints of events |
| `$XDG_CACHE_HOME/adderall` | Build cache, defaults to `~/.cache/adderall` |

The installer upgrades recognized, unmodified copies. It refuses to replace
edited files or conflicting registrations. Settings must be valid JSON.
Use the same client and scope options for removal.

```sh
npx --yes github:mcaney006/adderall status --guard
npx --yes github:mcaney006/adderall uninstall --guard
```

The guard stores no raw prompts, commands or results. Stop, session end and
the next prompt clear turn history. State older than two hours expires on
access. Events above 1 MiB, unsupported events, invalid JSON and inaccessible
state leave normal client permissions in effect.

## Development

```sh
test/run.sh
bin/toolchain PROOF.bend --verdict  # independent BendTT check with Lean 4.34.0
```

The [installer](src/main.bend), [hook](src/hook.bend), [JSON codec](src/json.bend)
and [benchmark](bench.bend) use Bend. [Native effects](src/host.c) provide
stdin, SHA-256, file locks and reversible file operations. Shell scripts
bootstrap the compiler and exercise the two client protocols.

Tests use temporary homes. The benchmark times 100 native hook processes
after 20 warmups and checks the final denial. [Evaluation prompts](evals.md)
measure end-to-end task quality separately.
