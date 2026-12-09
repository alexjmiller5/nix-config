#!/usr/bin/env bash
set -euo pipefail
core=${HERDR_CORE_BIN:-herdr-core}
if [[ $# -eq 0 && -t 0 ]]; then
  while true; do
    printf '1) Select an existing session\n2) Start a new session\nq) Cancel\n' >&2
    read -r -p 'Choose [1/2/q]: ' choice || exit 0
    case "$choice" in
      1) exec "$core" attach ;;
      2) set -- new; break ;;
      q|Q) exit 0 ;;
      *) printf 'Choose 1, 2, or q.\n' >&2 ;;
    esac
  done
fi
if [[ ${1:-} == new ]]; then
  shift
  if [[ -n ${HDR_REX_SESSION:-} ]]; then
    unset REX_SERVER REX_BLOCK
    rex=("${HDR_REX_BIN:-rex}" --autostart=false)
    if [[ -n ${HDR_REX_SERVER:-} ]]; then
      rex+=(--server "$HDR_REX_SERVER")
    fi
    if (( $# )); then
      exec "${rex[@]}" run -s "$HDR_REX_SESSION" -- "$@"
    fi
    exec "${rex[@]}" window new -s "$HDR_REX_SESSION" Terminal
  fi
  if [[ -z ${HERDR_SPACE_ID:-} ]]; then
    echo 'hdr new needs a configured native desktop space id.' >&2
    exit 2
  fi
  printf '%s\n' '{"jsonrpc":"2.0","id":1,"method":"doc.get","params":{"name":"herdr-app"}}' |
    "$core" connect | "${HERDR_PYTHON_BIN:-python3}" -c '
import json,sys
reply = json.load(sys.stdin)
spaces = ((reply.get("result") or {}).get("value") or {}).get("spaces", [])
if not any(space.get("id") == sys.argv[1] for space in spaces):
    sys.exit("hdr new: configured native desktop space is unavailable.")
' "$HERDR_SPACE_ID"
  terminal=$("$core" run --bg --json --no-parent --no-notify --keep --cwd "$HOME" \
    --label "herdr.space=$HERDR_SPACE_ID" "$@" |
    "${HERDR_PYTHON_BIN:-python3}" -c 'import json,sys; print(json.load(sys.stdin)["address"])')
  exec "$core" attach "$terminal"
fi
if [[ $# -eq 0 ]]; then
  if [[ -n ${HERDR_APP_BUNDLE:-} && -z ${SSH_CONNECTION:-} && -z ${SSH_TTY:-} ]]; then
    exec open -a "$HERDR_APP_BUNDLE"
  fi
  exec "$core" attach
fi
exec "$core" "$@"
