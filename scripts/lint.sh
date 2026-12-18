#!/usr/bin/env bash
# Static analysis for every Python and shell file in the repo: ruff check,
# ruff format and shellcheck. Read-only unless called with --fix.
# Needs ruff and shellcheck on PATH (`just check` supplies them).
set -euo pipefail
cd "$(dirname "$0")/.."
with_shebang() { # tracked extensionless files whose first line matches $1
  git ls-files | while IFS= read -r f; do
    case "$f" in *.*) continue ;; esac
    [ -f "$f" ] && [ ! -L "$f" ] && head -n 1 "$f" | grep -Eq "^#!.*$1" && printf '%s\n' "$f"
  done
}
python=()
while IFS= read -r f; do python+=("$f"); done < <(git ls-files '*.py'; with_shebang python)
shell=()
while IFS= read -r f; do shell+=("$f"); done < <(git ls-files '*.sh'; with_shebang '(ba)?sh')
status=0
if [ "${1:-}" = --fix ]; then
  ruff check --fix "${python[@]}" || status=1
  ruff format "${python[@]}"
else
  ruff check "${python[@]}" || status=1
  ruff format --check "${python[@]}" || status=1
fi
# Warnings and errors gate; style and info notes do not.
shellcheck --severity=warning "${shell[@]}" || status=1
echo "lint: ${#python[@]} python, ${#shell[@]} shell files"
exit "$status"
