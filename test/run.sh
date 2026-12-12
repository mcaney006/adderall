#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
tmp=$(mktemp -d "${TMPDIR:-/tmp}/adderall-test.XXXXXXXX")
trap 'rm -rf "$tmp"' EXIT
bin/toolchain PROOF.bend --check-only
bin/toolchain src/config.bend --check-only
export ADDERALL_BIN="$tmp/adderall" ADDERALL_GUARD_BIN="$tmp/adderall"
bin/toolchain src/main.bend -o "$ADDERALL_BIN"
test/install.sh
test/replay.sh
bin/toolchain bench.bend -o "$tmp/bench"
HOME="$tmp" "$tmp/bench" "$ADDERALL_BIN"
