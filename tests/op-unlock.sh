#!/usr/bin/env bash
# Behavioral test for the op-unlock body (home/op-unlock.sh) with op, op-broker,
# launchctl, ssh and expect stubbed: a sign-in hands its token to the broker
# and never to a file, a wrong password leaves the open window alone, request
# stays quiet while a window is open, and the legacy session file goes away.
set -euo pipefail
cd "$(dirname "$0")/.."

fail() { echo "FAIL: $1"; exit 1; }

stub=$(mktemp -d)
trap 'rm -r "$stub"' EXIT
bashbin=$(command -v bash)   # /bin/bash 3.2 chokes on an empty "$@" under set -u
home="$stub/home"

mkstub() { printf '#!/bin/sh\n%s\n' "$2" > "$stub/$1"; chmod +x "$stub/$1"; }
mkstub op 'echo "op $* config=$OP_CONFIG_DIR" >> "$STUB_LOG"; [ "$1" = signin ] && echo token-typed'
mkstub op-broker 'case "$1" in
  load) echo "load $2 $(cat)" >> "$STUB_LOG" ;;
  status) cat "$STUB_STATUS" ;;
  *) echo "broker $1" >> "$STUB_LOG" ;; esac'
mkstub launchctl 'echo "launchctl $1" >> "$STUB_LOG"'
mkstub ssh 'echo ssh >> "$STUB_LOG"'
mkstub expect '[ "$OP_PW" = right ] || { echo "You are not currently signed in" >&2; exit 1; }; echo "token-new config=$OP_CONFIG_DIR"'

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
    "$bashbin" --norc --noprofile -euo pipefail -c 'signin_exp=/stub.exp; . ./home/op-unlock.sh' op-unlock "$@"
}
calls() { grep -c "^$1" "$stub/log" || true; }
cfgdir="$home/.local/state/op-broker/op-config"

reset "unlocked until x"
SA=1 run request "need Personal" >/dev/null
[ "$(calls ssh)" = 0 ] || fail "request: prompted the laptop while a window is open"
reset locked
SA=1 run request "need Personal" >/dev/null
[ "$(calls ssh)" = 1 ] || fail "request: locked mini did not ask the laptop"

reset locked
echo wrong | run --stdin 24 >/dev/null 2>&1 && fail "--stdin: wrong password reported success"
[ "$(calls load)" = 0 ] || fail "--stdin: wrong password replaced the broker session"
echo right | run --stdin 24 >/dev/null
grep -q "^load 24 token-new config=$cfgdir$" "$stub/log" || fail "--stdin: token not signed in under the broker config or not handed over"
[ -e "$cfgdir/config" ] || fail "--stdin: broker config dir has no account config"

reset locked
run 6 >/dev/null
grep -q "^op signin --raw config=$cfgdir$" "$stub/log" || fail "tty unlock: signin not under the broker config"
grep -q "^load 6 token-typed$" "$stub/log" || fail "tty unlock: token not handed to the broker"
[ ! -e "$home/.local/state/op/personal-session" ] || fail "legacy session file survived an unlock"
! grep -rq token- "$home" || fail "a session token reached disk"

echo "op-unlock: all checks passed"
