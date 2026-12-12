#!/bin/sh
# Replay client hook events. The shell commands in the payloads are test data.
set -eu
bin=${ADDERALL_GUARD_BIN:?Set ADDERALL_GUARD_BIN to the absolute guard executable}
case $bin in /*) ;; *) echo 'Expected an absolute executable path' >&2; exit 1 ;; esac
test -x "$bin"
umask 077
root=$(mktemp -d "${TMPDIR:-/tmp}/adderall-replay.XXXXXXXX")
trap 'rm -rf "$root"' EXIT
trap 'exit 1' HUP INT TERM
export HOME="$root" XDG_STATE_HOME="$root" XDG_CACHE_HOME="$root"

fail() { echo "$client/$session: $*" >&2; exit 1; }

emit() {
  reply=$(printf '{"session_id":"%s","cwd":"/project","hook_event_name":"%s"%s,%s}\n' \
    "$session" "$1" "$turn" "$2" | "$bin" "$client")
}

activate() {
  emit UserPromptSubmit "\"prompt\":\"$prefix debug private-prompt\""
}

request() {
  fields="\"tool_name\":\"Bash\",\"tool_use_id\":\"$1\",\"tool_input\":{\"command\":\"$2\"}"
  emit PreToolUse "$fields"
}

# Change transport timing independently of the actual diagnostic.
finish() {
  if [ "$client" = claude ]; then
    emit PostToolUseFailure "$fields,\"error\":\"$1\",\"is_interrupt\":false"
  else
    emit PostToolUse "$fields,\"tool_response\":{\"output\":\"$1\",\"metadata\":{\"exit_code\":1,\"duration_ms\":$2}}"
  fi
}

run() {
  request "$1" "$2"
  [ -z "$reply" ] || fail "unexpected block on $1: $reply"
  finish "${3:-private-failure}" "$1"
}

denied() {
  request "$1" "$2"
  for pair in 'hookEventName:PreToolUse' 'permissionDecision:deny'; do
    printf '%s\n' "$reply" | grep -Eq "\"${pair%:*}\"[[:space:]]*:[[:space:]]*\"${pair#*:}\"" ||
      fail "expected $pair on $1: $reply"
  done
  printf '%s\n' "$reply" | grep -Eq '"permissionDecisionReason"[[:space:]]*:[[:space:]]*"[^"]+' ||
    fail 'missing denial reason'
}

edit() {
  if [ "$client" = claude ]; then
    change='"tool_name":"Write","tool_input":{"file_path":"/project/src","content":"fixed"}'
  else
    change='"tool_name":"apply_patch","tool_input":{"command":"*** Begin Patch\n*** Add File: src\n+fixed\n*** End Patch"}'
  fi
  change="$change,\"tool_use_id\":\"write-1\""
  emit PreToolUse "$change"
  [ -z "$reply" ] || fail 'unexpected edit denial'
  emit PostToolUse "$change,\"tool_response\":{\"success\":true}"
}

independent() (
  session=$1
  activate
  run 1 "$a"
  run 2 "$a"
  denied 3 "$a"
  emit Stop '"stop_hook_active":false'
  for id in 4 5 6; do run "$id" "$a"; done
)

a='test private-case'
b='make check'
for client in claude codex; do
  case $client in
    claude) prefix=/adderall; turn='' ;;
    codex) prefix='$adderall'; turn=',"turn_id":"current"' ;;
  esac
  session=repeat
  activate
  run 1 "$a"
  finish private-failure 1  # Late duplicate completion must not count twice.
  run 2 "$a"
  denied 3 "$a"
  if grep -rE 'private-(case|failure|prompt)' "$root" >/dev/null; then fail 'raw data in state'; fi
  edit
  run 4 "$a"
  emit UserPromptSubmit '"prompt":"Explain the output"'
  for id in 5 6 7; do run "$id" "$a"; done

  session=cycle
  activate
  run 1 "$a" first
  run 2 "$a" second
  run 3 "$a"
  run 4 "$b"
  run 5 "$a"
  run 6 "$b"
  if [ "$client" = codex ]; then
    (turn=',"turn_id":"stale"'; emit Stop '"stop_hook_active":false')
  fi
  denied 7 "$a"
  independent one & left=$!
  independent two & right=$!
  wait "$left"
  wait "$right"
  echo "$client replays passed"
done
