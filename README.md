# Adderall

A skill for Claude Code and Codex. Give it a task and it picks a check that could prove the result wrong.

```text
/adderall debug The CSV export drops the last row when there's no trailing newline.
```

For this bug, the agent should reproduce the missing row, fix the parser, and test files both with and without a trailing newline.

## Install

Run this once to install for both clients from GitHub.

```sh
npx github:mcaney006/adderall install
```

With Bun, run the installer from a local checkout.

```sh
git clone https://github.com/mcaney006/adderall.git
cd adderall
bun bin/adderall.mjs install
```

The installer copies [the skill](skills/adderall/SKILL.md) to `~/.claude/skills/adderall` and `~/.agents/skills/adderall`. Codex also gets [display settings](skills/adderall/agents/openai.yaml). The clients read those files directly.

Use `--claude` or `--codex` to pick one client, `--project` for the current directory, or `--dry-run` to preview changes. The installer leaves differing files alone.

## Use

Type `/adderall` in Claude Code or `$adderall` in Codex, followed by your request. A mode is optional.

| Mode | Example |
| --- | --- |
| `ship` | Add a JSON export and test it with an empty dataset. |
| `debug` | Find out why this test only fails in CI. |
| `perf` | Speed up startup and compare cold runs with the same config. |
| `audit` | Review this diff for data loss. Leave the files alone. |
| `decide` | Pick a storage backend for these workloads and explain the tradeoff. |

A bare invocation resumes the unfinished task in the current conversation.

## Check or remove

Use the same client and scope flags you installed with. Removal skips missing copies and stops if it finds edits or extra files.

```sh
npx github:mcaney006/adderall status
npx github:mcaney006/adderall uninstall
```

## Development

Edit `skills/adderall/SKILL.md` to change agent behavior. Run `npm test` on Node 22 or newer to test the installer in temporary directories. See [the evaluation prompts](evals.md) to compare agent outputs.
