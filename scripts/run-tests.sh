#!/usr/bin/env bash
# Runs every test under tests/, picked by extension, so a new test file is
# never missed. A test names what it needs on a "# requires: nix macos" line
# in its first ten lines; TEST_SKIP="nix macos" skips tests needing either.
#   nix    evaluates the flake
#   macos  uses macOS tools (defaults, osascript, BSD stat)
#   store  runs programs out of the built system's store paths, so only a
#          Mac that has built this config can run it
# Usage: scripts/run-tests.sh [test-file ...]   (default: all of tests/)
set -u
cd "$(dirname "$0")/.." || exit 1
[ $# -gt 0 ] || set -- tests/*
passed=0 failed=() skipped=()
for t in "$@"; do
  [ -f "$t" ] || continue
  case "$t" in
    *.py) run=(python3 "$t") ;;
    *.sh) run=(bash "$t") ;;
    *.rb) run=(ruby "$t") ;;
    *.js) run=(node "$t") ;;
    *) echo "FAIL  $t (no runner for this extension)"; failed+=("$t"); continue ;;
  esac
  needs=$(sed -n '1,10s/^[#/]* *requires: *//p' "$t")
  skip=""
  for n in $needs; do
    case " ${TEST_SKIP:-} " in *" $n "*) skip=$n ;; esac
  done
  if [ -n "$skip" ]; then
    echo "SKIP  $t (requires $skip)"; skipped+=("$t"); continue
  fi
  if out=$("${run[@]}" 2>&1); then
    echo "PASS  $t"; passed=$((passed + 1))
  else
    echo "FAIL  $t"; printf '%s\n' "$out" | sed 's/^/      /'; failed+=("$t")
  fi
done
echo
echo "tests: $passed passed, ${#failed[@]} failed, ${#skipped[@]} skipped"
[ ${#failed[@]} -eq 0 ] || { printf 'failed: %s\n' "${failed[@]}"; exit 1; }
