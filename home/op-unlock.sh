# Body of op-unlock. Interpolated into home/mac-mini.nix after
# `signin_exp=<op-signin-pty.exp>`; run by tests/op-unlock.sh with stubs.
# Expects op, op-broker, launchctl, expect and ssh on PATH.
# The session goes straight to op-broker, which holds it in memory only and
# runs op in its own config directory, so no other op client's daemon can end it.
state="${XDG_STATE_HOME:-$HOME/.local/state}"
broker_config="$state/op-broker/op-config"
# Only the user session counts here: op lets an inherited service-account or
# Connect credential answer every call, which made a dead window look open.
unset OP_SERVICE_ACCOUNT_TOKEN OP_CONNECT_HOST OP_CONNECT_TOKEN

alive() { op-broker status 2>/dev/null | grep -q '^unlocked'; }

prepare() {
  umask 077; mkdir -p "$broker_config"
  [ -e "$broker_config/config" ] || cp "$HOME/.config/op/config" "$broker_config/config"
  export OP_CONFIG_DIR="$broker_config"
  # The file-and-keepalive window this replaced; harmless once gone.
  launchctl remove com.alexmiller.op-unlock >/dev/null 2>&1 || true
  rm -f "$state/op/personal-session"
}

case "${1:-}" in
  lock) op-broker lock ;;
  status) op-broker status ;;
  --stdin) # password on stdin (the laptop's Hammerspoon prompt), hours as $2
    hours="${2:-24}"
    prepare
    IFS= read -r pw || true
    token=$(OP_BIN="$(command -v op)" OP_PW="$pw" expect -f "$signin_exp") || { unset pw; exit 1; }
    unset pw
    printf '%s\n' "$token" | op-broker load "$hours"
    echo "unlocked for ${hours}h"
    ;;
  request) # ask the owner, on the laptop, to open a window
    if alive; then echo "already unlocked"; exit 0; fi
    reason=$(printf '%s' "${2:-an agent needs a vault outside AI Agent}" | tr -c 'A-Za-z0-9 ._:/()-' ' ' | cut -c1-160)
    # A watched file, not `hs -c`: an hs client spawned from an ssh
    # session wedges Hammerspoon's IPC port (opUnlock.lua watches the dir).
    if AGENT_SHELL="${AGENT_SHELL:-claude}" ssh -o BatchMode=yes -o ConnectTimeout=5 macbook-air-tailscale \
        "mkdir -p ~/.local/state/op-unlock && printf '%s' '$reason' > ~/.local/state/op-unlock/request" >/dev/null 2>&1; then
      echo "asked on the laptop; run op-unlock status when the vault is next needed"
    else
      echo "laptop unreachable: ask the owner to run op-unlock from their phone"
    fi
    ;;
  ""|[0-9]*)
    hours="${1:-24}"
    prepare
    # Prompts for the account password on this tty; --raw prints the token.
    token=$(op signin --raw) || exit 1
    printf '%s\n' "$token" | op-broker load "$hours"
    echo "unlocked for ${hours}h - agents can read every vault you can via op-personal; each write or op run waits for your approval (op-approve); op-unlock lock to end early"
    ;;
  *)
    echo "usage: op-unlock [hours=24] | --stdin [hours] | request \"<reason>\" | lock | status" >&2
    exit 1
    ;;
esac
