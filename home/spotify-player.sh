# Body of the spotify_player wrapper (home/spotify-player.nix interpolates it after
# agent-detect.sh and agent-op-env.sh; tests/spotify-player.sh runs it with stubs).
# Expects op, jq and coreutils on PATH, op_has_auth, and these set by the caller:
# spotify_player_bin, op_vault_id, spotify_item_id, spotify_client_item_id.
cache="$(mktemp -d "${TMPDIR:-/tmp}/spotify-player-XXXXXX")"
trap 'rm -rf "$cache"' EXIT
creds="$cache/credentials.json"
cid=""
item=""
if op_has_auth; then
  item="$(op item get "$spotify_item_id" --vault "$op_vault_id" --format json)"
  cid="$(op read "op://$op_vault_id/$spotify_client_item_id/client_id")"
  jq -r '[.fields[] | select(.label == "credential")][0].value // empty' <<<"$item" > "$creds"
  tokens="$(jq -r '[.fields[] | select(.label == "token")][0].value // empty' <<<"$item")"
  if jq -e 'type == "object" and (to_entries | all(.value | type == "string"))' <<<"$tokens" >/dev/null 2>&1; then
    for f in $(jq -r 'keys[]' <<<"$tokens"); do
      case "$f" in *_token.json) jq -r --arg k "$f" '.[$k]' <<<"$tokens" > "$cache/$f" ;; esac
    done
  fi
fi
# Placeholder (CHANGEME) or unreadable → start without that file; the
# binary then errors (CLI) or logs in interactively (TUI/authenticate)
# and we write back whatever it minted.
grep -q auth_data "$creds" 2>/dev/null || rm -f "$creds"
state() {
  (cd "$cache" && for f in credentials.json *_token.json; do
    if [ -f "$f" ]; then printf '%s\n' "$f"; cat "$f"; fi
  done 2>/dev/null) | sha256sum | cut -d' ' -f1
}
before="$(state)"
opts=()
if [ -n "$cid" ]; then opts+=(-o "client_id=$cid"); fi
set +e
"$spotify_player_bin" -C "$cache" "${opts[@]}" "$@"
rc=$?
set -e
if [ "$(state)" != "$before" ]; then
  map='{}'
  for f in "$cache"/*_token.json; do
    if [ -s "$f" ]; then map="$(jq --arg k "$(basename "$f")" --rawfile v "$f" '.[$k] = $v' <<<"$map")"; fi
  done
  credsrc=/dev/null
  if [ -s "$creds" ]; then credsrc="$creds"; fi
  # The item JSON goes back as an edit template on stdin (printf is a builtin
  # and jq reads the files itself), so no credential reaches argv.
  if [ -s "$creds" ] || [ "$map" != '{}' ]; then
    if [ -z "$item" ] || ! { printf '%s\n' "$item" "$map"; } | jq -n --rawfile cred "$credsrc" '
        def put($label; $value):
          if any(.fields[]; .label == $label)
          then (.fields[] | select(.label == $label)).value = $value
          else .fields += [{label: $label, type: "CONCEALED", value: $value}] end;
        input as $item | input as $map | $item
        | if $cred != "" then put("credential"; $cred) else . end
        | if $map != {} then put("token"; ($map | tojson)) else . end' \
      | op item edit "$spotify_item_id" --vault "$op_vault_id" >/dev/null 2>&1; then
      echo "spotify_player wrapper: WARNING - credentials changed but could not be written back to 1Password (op unauthenticated or rate-limited?); the change is lost with this run's cache" >&2
    fi
  fi
fi
exit "$rc"
