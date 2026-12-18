# ruff and shellcheck at this flake's nixpkgs pin, for check and fmt.
lint_tools := "nix shell --inputs-from . nixpkgs#ruff nixpkgs#shellcheck -c"

# Deploy a host's config to it from the OTHER machine (the switch-* aliases
# pick this or a local switch by where they run). Copies this flake + its inputs
# into the target's nix store (via ssh://, so it uses ~/.ssh/config), then runs
# the target's OWN darwin-rebuild (passwordless via the NOPASSWD rule in
# darwin-base.nix). Deploys the working tree, not GitHub: commit + push too.
deploy host="mac-mini-tailscale" attr="mac-mini":
    #!/usr/bin/env bash
    set -euo pipefail
    just manual
    echo "→ copying flake + inputs to {{host}} …"
    flake="$(nix flake archive --to "ssh://{{host}}" --json \
      | /usr/bin/python3 -c 'import json,sys;print(json.load(sys.stdin)["path"])')"
    echo "→ activating on {{host}} …"
    ssh -t "{{host}}" "sudo /run/current-system/sw/bin/darwin-rebuild switch --flake '$flake#{{attr}}'"

# Apply the mini's config ON the mini (the switch-mini alias there).
switch:
    just manual
    sudo darwin-rebuild switch --flake .#mac-mini

# Apply the laptop's config ON the laptop. Works before nix-darwin is installed:
# builds the system first, then uses the build's own darwin-rebuild to activate.
[positional-arguments]
switch-laptop *nix_flags:
    #!/usr/bin/env bash
    set -euo pipefail
    just manual
    nix build .#darwinConfigurations.macbook-air.system "$@"
    # /run/current-system path matches the NOPASSWD sudoers rule (darwin-base.nix);
    # the ./result fallback is bootstrap-only (first activation, password prompt).
    dr=/run/current-system/sw/bin/darwin-rebuild
    [ -x "$dr" ] || dr=./result/sw/bin/darwin-rebuild
    sudo "$dr" switch --flake .#macbook-air "$@"

# Run every test under tests/ (picked by extension, so a new file is never
# missed). A test names its needs on a "# requires: nix macos store" line
# (scripts/run-tests.sh explains each); TEST_SKIP="nix macos" skips those.
# Pass paths to run a subset.
test *tests:
    scripts/run-tests.sh {{tests}}

# Read-only static analysis: flake evaluation, ruff, shellcheck, manual freshness
check:
    nix flake check --no-build
    {{lint_tools}} scripts/lint.sh
    just manual-fresh

# Fail when a committed MANUAL-<host>.md body differs from its render (the
# header line names the source commit, so it is skipped). Evaluation only.
manual-fresh:
    #!/usr/bin/env bash
    set -euo pipefail
    for h in macbook-air mac-mini; do
      nix eval --raw ".#darwinConfigurations.$h.config.system.build.manual.text" \
        | tail -n +2 | cmp -s - <(tail -n +2 "MANUAL-$h.md") \
        || { echo "MANUAL-$h.md is stale: run just manual" >&2; exit 1; }
    done
    echo "manuals fresh"

# Render MANUAL-<host>.md from the declared manual.steps; rewrites only when the body changed
manual:
    #!/usr/bin/env bash
    set -euo pipefail
    for h in macbook-air mac-mini; do
      fresh="$(nix build --no-link --print-out-paths ".#manual-$h")"
      if [ -f "MANUAL-$h.md" ] && cmp -s <(tail -n +2 "$fresh") <(tail -n +2 "MANUAL-$h.md"); then
        echo "MANUAL-$h.md unchanged"
      else
        cp "$fresh" "MANUAL-$h.md" && chmod 644 "MANUAL-$h.md" && echo "MANUAL-$h.md rendered"
      fi
    done

# Re-capture a snapshot (tcc | chrome-ui) into snapshots/<host>/; remote hosts run over ssh
snapshot name host="macbook-air":
    #!/usr/bin/env bash
    set -euo pipefail
    mkdir -p "snapshots/{{host}}"
    case "${AGENT_MACHINE:-}:{{host}}" in
      mini:mac-mini|macbook:macbook-air) fresh="$(capture-snapshot "{{name}}")" ;;
      *) fresh="$(ssh "{{host}}-tailscale" capture-snapshot "{{name}}")" ;;
    esac
    printf '%s\n' "$fresh" > "snapshots/{{host}}/{{name}}.txt"
    git diff --stat -- "snapshots/{{host}}/{{name}}.txt"

# Bump all inputs
update:
    nix flake update

# Auto-fix: nix files (RFC 166 style via the flake's formatter), ruff fixes and formatting
fmt:
    nix fmt .
    {{lint_tools}} scripts/lint.sh --fix
