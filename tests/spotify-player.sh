#!/usr/bin/env bash
# The spotify_player wrapper body (home/spotify-player.sh) without 1Password or Spotify:
# op is a shell stub that logs its argv and stdin and the binary is a stub script, so the
# test proves changed credentials go back through a stdin template, never argv.
set -euo pipefail
cd "$(dirname "$0")/.."
work="$(mktemp -d)"
bashbin=$(command -v bash)   # /bin/bash 3.2 chokes on an empty array under set -u
trap 'rm -r "$work"' EXIT

item='{"id":"item-id","title":"Player Credentials","tags":["AI Agent"],"fields":[
  {"id":"c1","type":"CONCEALED","label":"credential","value":"{\"auth_data\":\"old-cred-secret\"}"},
  {"id":"t1","type":"CONCEALED","label":"token","value":"{\"abc_token.json\":\"old-token-secret\"}"},
  {"id":"n1","type":"STRING","label":"notesPlain","value":"keep me"}]}'

# The stub binary: records what the wrapper handed it, then acts per $MODE.
cat >"$work/player" <<'STUB'
#!/bin/sh
[ "$1" = -C ] || exit 90
dir=$2; shift 2
echo "$*" >"$WORK/player.args"
echo "$dir" >"$WORK/cache.dir"
cat "$dir/credentials.json" >"$WORK/seen.cred" 2>/dev/null
cat "$dir/abc_token.json" >"$WORK/seen.token" 2>/dev/null
case "${MODE:-same}" in
  refresh) printf new-token-secret >"$dir/abc_token.json"; printf second-secret >"$dir/def_token.json" ;;
  login) printf '{"auth_data":"new-cred-secret"}' >"$dir/credentials.json" ;;
esac
exit "${RC:-0}"
STUB
chmod +x "$work/player"
mkdir "$work/bin"   # coreutils' sha256sum is a wrapper runtime input, absent from stock macOS
printf '#!/bin/sh\nexec /usr/bin/shasum -a 256 "$@"\n' >"$work/bin/sha256sum"
chmod +x "$work/bin/sha256sum"

probe() { # env assignments for the stubs, then the wrapper's arguments after --
  rm -f "$work"/*.log "$work"/edit.json "$work"/seen.* "$work"/player.args
  local envs=()
  while [ "$1" != -- ]; do envs+=("$1"); shift; done
  shift
  env -i PATH="$work/bin:/usr/bin:/bin" WORK="$work" ITEM="$item" spotify_player_bin="$work/player" \
    op_vault_id=vault-id spotify_item_id=item-id spotify_client_item_id=client-id "${envs[@]}" \
    "$bashbin" --norc --noprofile -euo pipefail -c '
    op_has_auth() { [ "${AUTH:-yes}" = yes ]; }
    op() {
      echo "op $*" >>"$WORK/argv.log"
      case "$1 $2" in
        "item get") printf "%s" "$ITEM" ;;
        "read op://"*) printf client-123 ;;
        "item edit") cat >"$WORK/edit.json"; [ "${EDIT_FAILS:-no}" = no ] ;;
        *) return 9 ;;
      esac
    }
    . ./home/spotify-player.sh
  ' spotify_player "$@"
}

fail() { echo "FAIL: $*"; exit 1; }

# Unchanged run: the stored files reach the binary, nothing is written back, the temp
# cache is gone afterwards.
probe -- get key playback || fail "unchanged run failed"
[ "$(cat "$work/seen.cred")" = '{"auth_data":"old-cred-secret"}' ] || fail "credentials.json not handed over"
[ "$(cat "$work/seen.token")" = old-token-secret ] || fail "token file not handed over"
[ "$(cat "$work/player.args")" = "-o client_id=client-123 get key playback" ] || fail "args: $(cat "$work/player.args")"
grep -q '^op item get item-id --vault vault-id --format json$' "$work/argv.log" || fail "item not read by id"
grep -q '^op read op://vault-id/client-id/client_id$' "$work/argv.log" || fail "client id not read by id"
if grep -q 'item edit' "$work/argv.log"; then fail "unchanged run wrote the item"; fi
[ ! -e "$(cat "$work/cache.dir")" ] || fail "temp cache survived the run"

# A token refresh goes back as a stdin template: no secret on argv, other fields kept.
probe MODE=refresh -- get key playback || fail "refresh run failed"
grep -q '^op item edit item-id --vault vault-id$' "$work/argv.log" || fail "writeback argv: $(cat "$work/argv.log")"
if grep -q secret "$work/argv.log"; then fail "a secret reached argv"; fi
jq -e '
  ([.fields[] | select(.label == "token")][0].value | fromjson
    == {"abc_token.json": "new-token-secret", "def_token.json": "second-secret"})
  and ([.fields[] | select(.label == "credential")][0].value | fromjson | .auth_data == "old-cred-secret")
  and ([.fields[] | select(.label == "notesPlain")][0].value == "keep me")
  and (.tags == ["AI Agent"])' "$work/edit.json" >/dev/null || fail "template wrong: $(cat "$work/edit.json")"

# A login rewrites credentials.json; an item still on placeholders gets both fields.
ITEM_EMPTY='{"id":"item-id","fields":[{"id":"c1","type":"CONCEALED","label":"credential","value":"CHANGEME"}]}'
probe MODE=login ITEM="$ITEM_EMPTY" -- authenticate || fail "login run failed"
[ ! -s "$work/seen.cred" ] || fail "placeholder credentials handed to the binary"
jq -e '[.fields[] | select(.label == "credential")][0].value | fromjson | .auth_data == "new-cred-secret"' \
  "$work/edit.json" >/dev/null || fail "login not written back"
if grep -q secret "$work/argv.log"; then fail "a secret reached argv"; fi

# A failed write-back warns and keeps the binary's exit status.
rc=0; probe MODE=refresh EDIT_FAILS=yes RC=3 -- x 2>"$work/err" || rc=$?
[ "$rc" = 3 ] || fail "exit status not preserved: $rc"
grep -q 'could not be written back' "$work/err" || fail "no warning on failed write-back"

# No 1Password auth: op is never called (it would prompt on /dev/tty).
probe AUTH=no -- get key playback || fail "no-auth run failed"
[ ! -e "$work/argv.log" ] || fail "op called without auth"
[ "$(cat "$work/player.args")" = "get key playback" ] || fail "no-auth args"

echo 'spotify-player: all checks passed'
