# The gog wrapper's token step (op-wrappers.nix runs it by store path; it is not a
# command on PATH): print a Google OAuth access token for gog's client on stdout. The
# selected Gog API Credential holds the refresh token (credential field, `gog auth
# tokens export` JSON) plus a cached access_token/expires_at pair written back after each
# refresh; the OAuth client item holds the client JSON. The caller sets op_vault_id,
# gog_item_personal, gog_item_bu and gog_client_item_id. Fast path (cached token
# still valid for a minute) = ONE op call, no Google round-trip; slow path (~hourly) =
# curl refresh + 1P writeback. Secrets travel via stdin and the environment, never
# argv. Interpolated after agent-detect.sh and agent-op-env.sh (op_has_auth).
profile="${GOG_PROFILE:-personal}"
case "$profile" in
  personal) export_item_id="$gog_item_personal" ;;
  bu) export_item_id="$gog_item_bu" ;;
  *) echo "gog wrapper: unknown GOG_PROFILE (choose personal or bu)" >&2; exit 1 ;;
esac
item=""
if op_has_auth; then
  item="$(op item get "$export_item_id" --vault "$op_vault_id" --format json || true)"
fi
if [ -z "$item" ]; then
  echo "gog wrapper: no 1Password auth to read the gog token item" >&2
  exit 1
fi
at="$(jq -r '[.fields[] | select(.label == "access_token")][0].value // empty' <<<"$item")"
exp="$(jq -r '[.fields[] | select(.label == "expires_at")][0].value // empty' <<<"$item")"
case "$exp" in ("" | *[!0-9]*) exp=0 ;; esac
now="$(date +%s)"
if [ -n "$at" ] && [ "$now" -lt "$((exp - 60))" ]; then
  printf '%s\n' "$at"
  exit 0
fi
rt="$(jq -r '[.fields[] | select(.label == "credential")][0].value // empty' <<<"$item" | jq -r '.refresh_token // empty' 2>/dev/null || true)"
client="$(op read "op://$op_vault_id/$gog_client_item_id/credential" || true)"
cid="$(jq -r '.installed.client_id // .web.client_id // empty' <<<"$client" 2>/dev/null || true)"
csec="$(jq -r '.installed.client_secret // .web.client_secret // empty' <<<"$client" 2>/dev/null || true)"
if [ -z "$rt" ] || [ -z "$cid" ]; then
  echo "gog wrapper: no refresh token or OAuth client in 1Password - the owner runs \`gog-auth-bootstrap --profile $profile\` in their own terminal" >&2
  exit 1
fi
resp="$(printf 'grant_type=refresh_token&client_id=%s&client_secret=%s&refresh_token=%s' "$cid" "$csec" "$rt" \
  | curl -s --max-time 30 --data @- https://oauth2.googleapis.com/token || true)"
at="$(jq -r '.access_token // empty' <<<"$resp" 2>/dev/null || true)"
expin="$(jq -r '.expires_in // 3600' <<<"$resp" 2>/dev/null || echo 3600)"
case "$expin" in ("" | *[!0-9]*) expin=3600 ;; esac
if [ -z "$at" ]; then
  # invalid_grant = refresh token revoked (password change / 6mo idle / consent
  # withdrawn) -> human re-consent is the only fix.
  err="$(jq -r '.error // empty' <<<"$resp" 2>/dev/null || true)"
  echo "gog wrapper: token refresh failed (${err:-no response from Google}) - refresh token likely revoked. Fix: the owner runs \`gog-auth-bootstrap --profile $profile\` in their own terminal (alias; script in the gog skill)." >&2
  exit 1
fi
# Cache the new pair: the item JSON (tags included) goes back as an edit template on
# stdin, so the token never reaches argv; a failed writeback only costs the next call
# a refresh.
AT="$at" EXP="$((now + expin))" jq '
  def put($label; $type; $value):
    if any(.fields[]; .label == $label)
    then (.fields[] | select(.label == $label)).value = $value
    else .fields += [{label: $label, type: $type, value: $value}] end;
  put("access_token"; "CONCEALED"; env.AT) | put("expires_at"; "STRING"; env.EXP)' <<<"$item" \
  | op item edit "$export_item_id" --vault "$op_vault_id" >/dev/null 2>&1 || true
printf '%s\n' "$at"
