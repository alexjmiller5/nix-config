#!/usr/bin/env bash
# requires: macos
# The wacli wrapper body (home/wacli.sh) without 1Password or WhatsApp: op is a shell
# stub and the binary a stub script. The linked-device session stays on disk only while
# wacli runs, or when a write-back failed and the next run must push it. Overlapping runs
# take turns on the session; commands that only read wacli.db never touch it.
set -euo pipefail
cd "$(dirname "$0")/.."
work="$(mktemp -d)"
# A failed check can leave a held run in the background: release it before removing its files.
trap 'touch "$work/release"; wait; rm -r "$work"' EXIT
bashbin=$(command -v bash)
store="$work/state/wacli"

cat >"$work/wacli" <<'STUB'
#!/bin/sh
echo "$*" >"$WORK/wacli.args"
echo "start $*" >>"$WORK/order.log"
cat "$WACLI_STORE_DIR/session.db" >"$WORK/seen.session" 2>/dev/null
case "${MODE:-same}" in change) printf session-v2 >"$WACLI_STORE_DIR/session.db" ;; esac
if [ -n "${HOLD:-}" ]; then while [ ! -e "$WORK/release" ]; do sleep 0.1; done; fi
exit "${RC:-0}"
STUB
chmod +x "$work/wacli"
mkdir "$work/bin"   # coreutils' sha256sum is a wrapper runtime input, absent from stock macOS
printf '#!/bin/sh\nexec /usr/bin/shasum -a 256 "$@"\n' >"$work/bin/sha256sum"
chmod +x "$work/bin/sha256sum"

probe() { # a fresh run: env assignments for the stubs, then the wrapper's arguments after --
  rm -f "$work"/*.log "$work"/pushed "$work"/seen.* "$work"/wacli.args "$work"/release
  run "$@"
}
run() {
  local envs=()
  while [ "$1" != -- ]; do envs+=("$1"); shift; done
  shift
  env -i PATH="$work/bin:/usr/bin:/bin" WORK="$work" XDG_STATE_HOME="$work/state" HOME="$work" \
    wacli_bin="$work/wacli" op_vault_id=vault-id wacli_item_id=item-id ${envs[@]+"${envs[@]}"} \
    "$bashbin" --norc --noprofile -euo pipefail -c '
    op_has_auth() { [ "${AUTH:-yes}" = yes ]; }
    op() {
      echo "op $*" >>"$WORK/argv.log"
      case "$1 $2" in
        "document get") [ "${GET_FAILS:-no}" = no ] || return 1; if [ -e "$WORK/pushed" ]; then cp "$WORK/pushed" "$7"; else printf "%s" "${DOC-session-v1}" >"$7"; fi ;;
        "document edit") [ "${EDIT_FAILS:-no}" = no ] || return 1; cp "$4" "$WORK/pushed" ;;
        *) return 9 ;;
      esac
    }
    . ./home/wacli.sh
  ' wacli "$@"
}

fail() { echo "FAIL: $*"; exit 1; }
left() { find "$store" -mindepth 1 -maxdepth 1 ! -name wacli.db ! -name .lock -exec basename {} \; | sort | tr '\n' ' '; }

# Unchanged: the stored session reaches wacli, nothing is written, nothing stays on disk.
rc=0; probe RC=4 -- sync --once || rc=$?
[ "$rc" = 4 ] || fail "exit status not preserved: $rc"
[ "$(cat "$work/seen.session")" = session-v1 ] || fail "session not handed to wacli"
[ "$(cat "$work/wacli.args")" = "sync --once" ] || fail "args"
grep -q '^op document get item-id --vault vault-id --out-file ' "$work/argv.log" || fail "session not read by id"
if grep -q 'document edit' "$work/argv.log"; then fail "unchanged session was written back"; fi
[ -z "$(left)" ] || fail "unchanged run left on disk: $(left)"
[ "$(stat -f %Lp "$store")" = 700 ] || fail "store dir not private"

# Changed and written back: 1Password has the new session, the disk has none.
probe MODE=change -- send x || fail "changed run failed"
[ "$(cat "$work/pushed")" = session-v2 ] || fail "changed session not written back"
grep -q "^op document edit item-id $store/session.db --vault vault-id$" "$work/argv.log" || fail "write-back argv"
[ -z "$(left)" ] || fail "written-back run left on disk: $(left)"

# Write-back failure: the only copy of the new session stays, with the retry marker.
probe MODE=change EDIT_FAILS=yes -- send x 2>"$work/err" || fail "failed write-back changed the exit status"
grep -q 'could not be written back' "$work/err" || fail "no warning on failed write-back"
[ "$(cat "$store/session.db")" = session-v2 ] || fail "session lost after a failed write-back"
[ -e "$store/session.db.unsynced" ] || fail "no retry marker after a failed write-back"

# The next run refuses while the retry still fails, and keeps the file.
if probe EDIT_FAILS=yes -- sync --once 2>/dev/null; then fail "ran although the pending session could not be pushed"; fi
[ ! -e "$work/wacli.args" ] || fail "wacli ran before the pending session was pushed"
[ "$(cat "$store/session.db")" = session-v2 ] || fail "pending session lost on a failed retry"

# Then it pushes before pulling, and cleans up.
probe DOC=session-v2 -- sync --once || fail "retry run failed"
[ "$(cat "$work/pushed")" = session-v2 ] || fail "pending session not pushed first"
[ "$(sed -n 1p "$work/argv.log" | cut -d' ' -f2-3)" = "document edit" ] || fail "pulled before pushing"
[ -z "$(left)" ] || fail "retry run left on disk: $(left)"

# Not paired yet (empty document): wacli starts without a session; a new one is stored.
probe DOC= MODE=change -- auth || fail "pairing run failed"
[ ! -s "$work/seen.session" ] || fail "an empty document became a session file"
[ "$(cat "$work/pushed")" = session-v2 ] || fail "new pairing not written back"
[ -z "$(left)" ] || fail "pairing run left on disk: $(left)"

# No auth, or no fetch: refuse to run.
if probe AUTH=no -- sync --once 2>/dev/null; then fail "ran without 1Password auth"; fi
if probe GET_FAILS=yes -- sync --once 2>/dev/null; then fail "ran without the stored session"; fi
[ ! -e "$work/wacli.args" ] || fail "wacli ran without the stored session"
[ -z "$(left)" ] || fail "refused runs left on disk: $(left)"

# Overlapping runs: while a pairing holds the session, a second run waits its turn instead
# of replacing the live session.db with the stored copy and deleting it on exit.
rm -f "$work"/*.log "$work"/pushed "$work"/seen.* "$work"/wacli.args "$work"/release
run DOC= MODE=change HOLD=1 -- auth & first=$!
until grep -q '^start auth$' "$work/order.log" 2>/dev/null; do sleep 0.1; done
run -- auth status & second=$!
sleep 1
if grep -q '^start auth status$' "$work/order.log"; then fail "a second run started while the first held the session"; fi
[ "$(cat "$store/session.db")" = session-v2 ] || fail "an overlapping run replaced the live session"
# A command that only reads wacli.db runs at once, without 1Password and without the session.
gets=$(grep -c 'document get' "$work/argv.log")
run AUTH=no -- --json messages list --chat x || fail "a local read waited or failed during another run"
grep -q '^start --json messages list --chat x$' "$work/order.log" || fail "the local read did not run"
[ "$(grep -c 'document get' "$work/argv.log")" = "$gets" ] || fail "a local read fetched the session"
[ "$(cat "$store/session.db")" = session-v2 ] || fail "a local read touched the live session"
touch "$work/release"
wait "$first" || fail "the holding run failed"
wait "$second" || fail "the waiting run failed"
[ "$(cat "$work/pushed")" = session-v2 ] || fail "the pairing was not written back"
[ "$(cat "$work/seen.session")" = session-v2 ] || fail "the waiting run did not get the new session"
[ -z "$(left)" ] || fail "overlapping runs left on disk: $(left)"

echo 'wacli: all checks passed'
