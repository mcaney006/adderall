#!/bin/sh
# Exercise the compiled installer without touching real client settings.
set -eu
: "${ADDERALL_BIN:?Set ADDERALL_BIN to the absolute installer path}"
case $ADDERALL_BIN in /*) ;; *) echo 'Expected an absolute executable path' >&2; exit 1 ;; esac
test -x "$ADDERALL_BIN"
root=$(CDPATH= cd -P "$(dirname "$0")/.." && pwd)
umask 077
tmp=$(mktemp -d "${TMPDIR:-/tmp}/adderall-install.XXXXXXXX")
trap 'rm -rf "$tmp"' EXIT
trap 'exit 1' HUP INT TERM
export HOME="$tmp/user's home" CODEX_HOME="$tmp/custom codex"
mkdir "$HOME" "$CODEX_HOME" "$tmp/project"
cd "$tmp/project"
claude="$HOME/.claude/skills/adderall"
codex="$HOME/.agents/skills/adderall"
settings="$HOME/.claude/settings.json"
hooks="$CODEX_HOME/hooks.json"
guard="$HOME/.adderall/bin/adderall-guard"
source="$root/skills/adderall"

expect() {
  want=$1
  shift
  code=0
  "$ADDERALL_BIN" --root "$root" "$@" >"$tmp/log" 2>&1 || code=$?
  if [ "$code" != "$want" ]; then
    cat "$tmp/log" >&2
    echo "$* returned $code, expected $want" >&2
    exit 1
  fi
}

expect 1 status --guard
expect 0 install --guard --dry-run
expect 2 install --guard --project
expect 2 install --claude --codex
expect 2 install --force
test ! -e "$HOME/.claude"
test ! -e "$HOME/.agents"
test ! -e "$guard"
test ! -e "$hooks"
expect 0 install --project --claude
expect 0 status --project --claude
cmp "$source/SKILL.md" .claude/skills/adderall/SKILL.md
test ! -e .agents
expect 0 uninstall --project --claude

# Neither client should change if one target is unsafe or customized.
ln -s "$tmp/project" "$HOME/.agents"
expect 2 install
test ! -e "$claude"
rm "$HOME/.agents"
expect 0 install --codex
printf 'custom\n' >"$codex/SKILL.md"
expect 1 status --codex
expect 2 install
expect 2 uninstall
test ! -e "$claude"
grep -qx custom "$codex/SKILL.md"
cp "$source/SKILL.md" "$codex/SKILL.md"
expect 0 install
touch "$codex/agents/extra"
expect 2 uninstall
test -f "$codex/agents/extra"
rm "$codex/agents/extra" "$codex/SKILL.md"
ln -s "$claude/SKILL.md" "$codex/SKILL.md"
expect 2 uninstall
cmp "$source/SKILL.md" "$claude/SKILL.md"
rm "$codex/SKILL.md"
cp "$source/SKILL.md" "$codex/SKILL.md"
expect 0 uninstall

# Preserve unrelated settings, even if the second configuration cannot be written.
printf '%s\n' '{"theme":"dark","hooks":{"Stop":[{"hooks":[{"type":"command","command":"existing"}]}]}}' >"$settings"
cp "$settings" "$tmp/before"
ln -s "$settings" "$hooks"
expect 2 install --guard
rm "$hooks"
printf '%s\n' '{"hooks":{"Stop":false}}' >"$hooks"
expect 2 install --guard
rm "$hooks"
(export CODEX_HOME="$tmp/missing/child"; expect 2 install --guard)
cmp "$settings" "$tmp/before"
test ! -e "$guard"
test ! -e "$claude"
test ! -e "$codex"

expect 0 install --guard
expect 0 install --guard
expect 0 status --guard
cmp "$source/SKILL.md" "$claude/SKILL.md"
cmp "$source/SKILL.md" "$codex/SKILL.md"
cmp "$source/agents/openai.yaml" "$codex/agents/openai.yaml"
test ! -e "$claude/agents"
test -x "$guard"
cmp "$guard" "$ADDERALL_BIN"
test "$(awk '{n+=gsub(/adderall-guard/,"")} END{print n}' "$settings")" = 6
test "$(awk '{n+=gsub(/adderall-guard/,"")} END{print n}' "$hooks")" = 5
grep -q PostToolUseFailure "$settings"
expect 0 uninstall --guard --dry-run
expect 0 status --guard

cp "$settings" "$tmp/installed"
cp "$hooks" "$tmp/codex"
sed 's/"timeout":[ ]*3/"timeout":4/g' "$tmp/codex" >"$hooks"
expect 2 uninstall --guard
cmp "$settings" "$tmp/installed"
cp "$tmp/codex" "$hooks"
expect 0 uninstall --guard --claude
grep -q '"dark"' "$settings"
grep -q '"existing"' "$settings"
if grep -q adderall-guard "$settings"; then exit 1; fi
expect 0 status --guard --codex
printf 'changed\n' >"$guard"
expect 2 uninstall --guard --codex
grep -qx changed "$guard"
cp "$ADDERALL_BIN" "$guard"
chmod 700 "$guard"
expect 0 uninstall --guard --codex
expect 0 uninstall --guard
test ! -e "$guard"
test ! -e "$claude"
test ! -e "$codex"
echo 'Installer checks passed'
