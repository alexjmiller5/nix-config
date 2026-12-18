#!/usr/bin/env bash
# Behavioral test for the op-unlock body (home/op-unlock.sh) with op-broker,
# launchctl and ssh stubbed: both unlock paths hand the password to the
# broker's sign-in (never a file), a failed sign-in fails the unlock, request
# stays quiet while a window is open, and the legacy session file goes away.
set -euo pipefail
cd "$(dirname "$0")/.."

fail() { echo "FAIL: $1"; exit 1; }

stub=$(mktemp -d)
trap 'rm -r "$stub"' EXIT
bashbin=$(command -v bash)   # /bin/bash 3.2 chokes on an empty "$@" under set -u
home="$stub/home"

mkstub() { printf '#!/bin/sh\n%s\n' "$2" > "$stub/$1"; chmod +x "$stub/$1"; }
mkstub op-broker 'case "$1" in
  signin) pw=$(cat); echo "signin $2" >> "$STUB_LOG"; [ "$pw" = right ] ;;
  status) cat "$STUB_STATUS" ;;
  *) echo "broker $1" >> "$STUB_LOG" ;; esac'
mkstub launchctl 'echo "launchctl $1" >> "$STUB_LOG"'
mkstub ssh 'echo ssh >> "$STUB_LOG"'

reset() { # reset <broker status line>
  rm -r "$home" 2>/dev/null || true
  mkdir -p "$home/.config/op" "$home/.local/state/op"
  echo '{"accounts":[]}' > "$home/.config/op/config"
  echo legacy > "$home/.local/state/op/personal-session"
  echo "$1" > "$stub/status"; : > "$stub/log"
}
run() {
  env -i PATH="$stub:/usr/bin:/bin" HOME="$home" STUB_LOG="$stub/log" STUB_STATUS="$stub/status" \
    ${SA:+OP_SERVICE_ACCOUNT_TOKEN=sa-token} \
    "$bashbin" --norc --noprofile -euo pipefail -c '. ./home/op-unlock.sh' op-unlock "$@"
}
calls() { grep -c "^$1" "$stub/log" || true; }

reset "unlocked until x"
SA=1 run request "need Personal" >/dev/null
[ "$(calls ssh)" = 0 ] || fail "request: prompted the laptop while a window is open"
reset locked
SA=1 run request "need Personal" >/dev/null
[ "$(calls ssh)" = 1 ] || fail "request: locked mini did not ask the laptop"

reset locked
echo wrong | run --stdin 24 >/dev/null 2>&1 && fail "--stdin: wrong password reported success"
echo right | run --stdin 24 >/dev/null || fail "--stdin: right password failed"
grep -q "^signin 24$" "$stub/log" || fail "--stdin: password not handed to the broker sign-in"

reset locked
echo right | run 6 >/dev/null 2>&1 || fail "tty unlock failed"
grep -q "^signin 6$" "$stub/log" || fail "tty unlock: password not handed to the broker sign-in"
[ ! -e "$home/.local/state/op/personal-session" ] || fail "legacy session file survived an unlock"
! grep -rq right "$home" || fail "the password reached disk"

echo "op-unlock: all checks passed"
