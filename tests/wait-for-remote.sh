#!/usr/bin/env bash
# Fixture test for wait_for_remote in scripts/agent-config-sync.sh: it decides
# whether the sync proceeds or bails, and it burns wall-clock doing it. The
# shipped file itself is sourced, never a copy.
set -euo pipefail
cd "$(dirname "$0")/.."
# shellcheck source=/dev/null
AGENT_CONFIG_SYNC_LIB=1 . scripts/agent-config-sync.sh

fail() { echo "FAIL: $1"; exit 1; }

# Runs the wait with git going online after $1 failed probes (999 = never).
# Echoes the number of sleeps it took; exit status is the function's own.
run() (
  online_after=$1 probes=0 slept=0
  git() { probes=$((probes + 1)); [ "$probes" -gt "$online_after" ]; }
  sleep() { slept=$((slept + 1)); }
  status=0
  wait_for_remote || status=$?
  echo "$slept"
  exit "$status"
)

# already online: no waiting at all
[ "$(run 0)" = 0 ] || fail "slept despite being online"

# offline for the first 3 probes: waits, then proceeds
[ "$(run 3)" = 3 ] || fail "wrong sleep count while waiting for the network"

# never online: gives up after 60 probes and says so through its status
if out=$(run 999); then fail "give-up path reported success"; fi
[ "$out" = 60 ] || fail "gave up after $out sleeps, not 60"

echo "wait-for-remote: all checks passed"
