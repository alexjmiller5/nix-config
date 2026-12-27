# Body of the wacli wrapper (home/op-wrappers.nix interpolates it after
# agent-detect.sh and agent-op-env.sh; tests/wacli.sh runs it with stubs).
# Expects op, sqlite3 and coreutils on PATH, op_has_auth, and these set by the
# caller: wacli_bin, op_vault_id, wacli_item_id (the linked-device session
# document). session.db is on disk only while wacli runs; it stays afterwards
# only when the write-back failed, for the next run's retry.
store="${XDG_STATE_HOME:-$HOME/.local/state}/wacli"
mkdir -p "$store"
chmod 700 "$store"
# Commands that only read wacli.db never open session.db: run them with no
# 1Password round trip and no lock, so they work during a long pairing or sync.
words=()
skip=0
for a in "$@"; do
  if [ "$skip" = 1 ]; then skip=0; continue; fi
  case "$a" in
    --account | --lock-wait | --store | --timeout) skip=1 ;;   # global flags that take a value
    -*) ;;
    *) words+=("$a") ;;
  esac
done
case "${words[0]:-} ${words[1]:-}" in
  "messages list" | "messages search" | "messages show" | "messages context" | "messages export" | \
    "chats list" | "chats show" | "history coverage" | "calls list" | "contacts search" | "contacts show" | "groups list")
    WACLI_STORE_DIR="$store" exec "$wacli_bin" "$@"
    ;;
esac
if ! op_has_auth; then
  echo "wacli wrapper: no 1Password auth in this shell - the linked-device session lives in 1Password, refusing to run without it" >&2
  exit 1
fi
# One run at a time from fetch to write-back: an overlapping run would replace
# the live session.db with the stored copy and delete it on exit. flock(2) on
# fd 9, released when this shell exits.
exec 9>"$store/.lock"
if ! /usr/bin/lockf -s -t 0 9; then
  echo "wacli wrapper: another wacli run holds the session - waiting for it to finish" >&2
  /usr/bin/lockf 9
fi
if [ -f "$store/session.db.unsynced" ]; then
  if op document edit "$wacli_item_id" "$store/session.db" --vault "$op_vault_id" >/dev/null; then
    rm -f "$store/session.db.unsynced"
  else
    echo "wacli wrapper: a previous run changed the session but could not write it back to 1Password, and this retry failed too - not running (op rate-limited or unauthenticated?)" >&2
    exit 1
  fi
fi
tmp="$(mktemp "$store/.session.XXXXXX")"
if ! op document get "$wacli_item_id" --vault "$op_vault_id" --out-file "$tmp" --force >/dev/null; then
  rm -f "$tmp"
  echo "wacli wrapper: could not fetch the linked-device session from 1Password - refusing to run against a possibly stale local copy" >&2
  exit 1
fi
rm -f "$store/session.db-wal" "$store/session.db-shm"
if [ -s "$tmp" ]; then
  mv "$tmp" "$store/session.db"
else
  rm -f "$tmp" "$store/session.db"   # empty document = not paired yet
fi
before="$( { [ -f "$store/session.db" ] && sha256sum "$store/session.db"; } | cut -d' ' -f1 || true)"
set +e
WACLI_STORE_DIR="$store" "$wacli_bin" "$@" 9>&-
rc=$?
set -e
if [ -f "$store/session.db" ]; then
  if [ -s "$store/session.db-wal" ]; then
    sqlite3 "$store/session.db" 'PRAGMA wal_checkpoint(TRUNCATE);' >/dev/null 2>&1 || true
  fi
  after="$(sha256sum "$store/session.db" | cut -d' ' -f1)"
  if [ "$after" != "$before" ] && ! op document edit "$wacli_item_id" "$store/session.db" --vault "$op_vault_id" >/dev/null; then
    touch "$store/session.db.unsynced"
    echo "wacli wrapper: WARNING - the session changed but could not be written back to 1Password; it will be pushed on the next run from THIS machine. Do not run wacli elsewhere until then." >&2
  else
    rm -f "$store/session.db" "$store/session.db-wal" "$store/session.db-shm"
  fi
fi
exit "$rc"
