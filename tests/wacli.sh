#!/usr/bin/env bash
# requires: macos
# The wacli wrapper body (home/wacli.sh) without 1Password or WhatsApp: op is a shell
# stub and the binary a stub script. The linked-device session stays on disk only while
# wacli runs, or when a write-back failed and the next run must push it.
set -euo pipefail
cd "$(dirname "$0")/.."
work="$(mktemp -d)"
trap 'rm -r "$work"' EXIT
bashbin=$(command -v bash)
store="$work/state/wacli"

cat >"$work/wacli" <<'STUB'
#!/bin/sh
echo "$*" >"$WORK/wacli.args"
cat "$WACLI_STORE_DIR/session.db" >"$WORK/seen.session" 2>/dev/null
case "${MODE:-same}" in change) printf session-v2 >"$WACLI_STORE_DIR/session.db" ;; esac
exit "${RC:-0}"
STUB
chmod +x "$work/wacli"
mkdir "$work/bin"   # coreutils' sha256sum is a wrapper runtime input, absent from stock macOS
printf '#!/bin/sh\nexec /usr/bin/shasum -a 256 "$@"\n' >"$work/bin/sha256sum"
chmod +x "$work/bin/sha256sum"

probe() { # env assignments for the stubs, then the wrapper's arguments after --
  rm -f "$work"/*.log "$work"/pushed "$work"/seen.* "$work"/wacli.args
  local envs=()
  while [ "$1" != -- ]; do envs+=("$1"); shift; done
  shift
  env -i PATH="$work/bin:/usr/bin:/bin" WORK="$work" XDG_STATE_HOME="$work/state" HOME="$work" \
    wacli_bin="$work/wacli" op_vault_id=vault-id wacli_item_id=item-id "${envs[@]}" \
    "$bashbin" --norc --noprofile -euo pipefail -c '
    op_has_auth() { [ "${AUTH:-yes}" = yes ]; }
    op() {
      echo "op $*" >>"$WORK/argv.log"
      case "$1 $2" in
        "document get") [ "${GET_FAILS:-no}" = no ] || return 1; printf "%s" "${DOC-session-v1}" >"$7" ;;
        "document edit") [ "${EDIT_FAILS:-no}" = no ] || return 1; cp "$4" "$WORK/pushed" ;;
        *) return 9 ;;
      esac
    }
    . ./home/wacli.sh
  ' wacli "$@"
}

fail() { echo "FAIL: $*"; exit 1; }
left() { find "$store" -mindepth 1 -maxdepth 1 ! -name wacli.db -exec basename {} \; | sort | tr '\n' ' '; }

# Unchanged: the stored session reaches wacli, nothing is written, nothing stays on disk.
rc=0; probe RC=4 -- chats list || rc=$?
[ "$rc" = 4 ] || fail "exit status not preserved: $rc"
[ "$(cat "$work/seen.session")" = session-v1 ] || fail "session not handed to wacli"
[ "$(cat "$work/wacli.args")" = "chats list" ] || fail "args"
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
if probe EDIT_FAILS=yes -- chats list 2>/dev/null; then fail "ran although the pending session could not be pushed"; fi
[ ! -e "$work/wacli.args" ] || fail "wacli ran before the pending session was pushed"
[ "$(cat "$store/session.db")" = session-v2 ] || fail "pending session lost on a failed retry"

# Then it pushes before pulling, and cleans up.
probe DOC=session-v2 -- chats list || fail "retry run failed"
[ "$(cat "$work/pushed")" = session-v2 ] || fail "pending session not pushed first"
[ "$(sed -n 1p "$work/argv.log" | cut -d' ' -f2-3)" = "document edit" ] || fail "pulled before pushing"
[ -z "$(left)" ] || fail "retry run left on disk: $(left)"

# Not paired yet (empty document): wacli starts without a session; a new one is stored.
probe DOC= MODE=change -- auth || fail "pairing run failed"
[ ! -s "$work/seen.session" ] || fail "an empty document became a session file"
[ "$(cat "$work/pushed")" = session-v2 ] || fail "new pairing not written back"
[ -z "$(left)" ] || fail "pairing run left on disk: $(left)"

# No auth, or no fetch: refuse to run.
if probe AUTH=no -- chats list 2>/dev/null; then fail "ran without 1Password auth"; fi
if probe GET_FAILS=yes -- chats list 2>/dev/null; then fail "ran without the stored session"; fi
[ ! -e "$work/wacli.args" ] || fail "wacli ran without the stored session"
[ -z "$(left)" ] || fail "refused runs left on disk: $(left)"

echo 'wacli: all checks passed'
