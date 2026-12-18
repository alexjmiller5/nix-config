#!/usr/bin/env bash
# Fixture test for the claude-memory adopt+link pass in
# scripts/agent-config-sync.sh. It moves real directories around, so it gets a
# check; the shipped file itself is sourced, never a copy.
set -euo pipefail
cd "$(dirname "$0")/.."
# shellcheck source=/dev/null
AGENT_CONFIG_SYNC_LIB=1 . scripts/agent-config-sync.sh
hostname() { echo fixture; }

fail() { echo "FAIL: $1"; exit 1; }

# --- scenario A: adopt, link, collision, empty dir ---
root=$(mktemp -d)
export HOME="$root/home"
mkdir -p "$HOME"/.claude/projects/{-new,-empty,-collide}/memory "$root"/repo/memory/{-collide,-repo-only}
echo "fresh"  > "$HOME/.claude/projects/-new/memory/a.md"
echo "local"  > "$HOME/.claude/projects/-collide/memory/a.md"
echo "repo"   > "$root/repo/memory/-collide/a.md"
echo "remote" > "$root/repo/memory/-repo-only/b.md"

cd "$root/repo"
claude_memory

# a new local dir is adopted into the repo and linked back, readable through the link
[ -f memory/-new/a.md ]                      || fail "new dir not adopted"
[ -L "$HOME/.claude/projects/-new/memory" ]  || fail "adopted dir not linked back"
[ "$(cat "$HOME/.claude/projects/-new/memory/a.md")" = fresh ] || fail "link not readable"

# a repo-only slug is linked out (the fresh-machine case)
[ "$(cat "$HOME/.claude/projects/-repo-only/memory/b.md")" = remote ] || fail "repo-only slug not linked"

# collision: both versions survive, the repo's under the shared name, and the
# merged dir is linked like any other
[ -L "$HOME/.claude/projects/-collide/memory" ] || fail "merged dir not linked"
[ "$(cat memory/-collide/a.md)" = repo ]     || fail "collision lost repo data"
[ "$(cat memory/-collide/conflict-fixture-a.md)" = local ] || fail "collision lost local data"

# an empty local dir is not adopted (git ignores empty dirs anyway)
[ ! -e memory/-empty ]                       || fail "empty dir adopted"

# idempotent: a second run changes nothing
before=$(find memory "$HOME/.claude/projects" | sort)
claude_memory
[ "$(find memory "$HOME/.claude/projects" | sort)" = "$before" ] || fail "not idempotent"

# --- scenario B: a memory dir deleted from the repo leaves no dangling link ---
# (writes through a dangling link fail silently, losing that project's memories)
root=$(mktemp -d)
export HOME="$root/home"
mkdir -p "$HOME/.claude/projects/-gone" "$root/repo/memory"
ln -s "$root/repo/memory/-gone" "$HOME/.claude/projects/-gone/memory"
cd "$root/repo"
claude_memory
[ ! -L "$HOME/.claude/projects/-gone/memory" ] || fail "dangling link left behind"
mkdir -p "$HOME/.claude/projects/-gone/memory"
echo recovered > "$HOME/.claude/projects/-gone/memory/a.md" || fail "cannot recreate memory dir"
claude_memory
[ -f memory/-gone/a.md ]                     || fail "recreated dir not re-adopted"

# --- scenario C: empty repo memory/ must not create a literal '*' dir ---
root=$(mktemp -d)
export HOME="$root/home"
mkdir -p "$HOME/.claude/projects" "$root/repo/memory"
cd "$root/repo"
claude_memory
[ ! -e 'memory/*' ] && [ ! -e "$HOME/.claude/projects/*" ] || fail "unmatched glob created a literal dir"

# --- scenario D: a real dir that differs from the repo copy loses nothing ---
# (the mini's first run: a long-lived local dir against the laptop's repo copy)
root=$(mktemp -d)
export HOME="$root/home"
loc="$HOME/.claude/projects/-big/memory"
mkdir -p "$loc/sub" "$root/repo/memory/-big/sub"
cd "$root/repo"
echo local-only > "$loc/local-only.md"
echo nested     > "$loc/sub/nested.md"
echo same       > "$loc/same.md";      echo same > memory/-big/same.md
echo mine       > "$loc/differs.md";   echo theirs > memory/-big/differs.md
echo deep-mine  > "$loc/sub/deep.md";  echo deep-theirs > memory/-big/sub/deep.md
echo repo-only  > memory/-big/repo-only.md
printf -- '- [shared](same.md)\n- [mine](local-only.md)\n' > "$loc/MEMORY.md"
printf -- '- [shared](same.md)\n- [theirs](repo-only.md)'   > memory/-big/MEMORY.md
# every content blob that existed on either side before the merge
before=$(find "$loc" memory/-big -type f -exec shasum {} + | cut -d' ' -f1 | sort -u)
claude_memory
[ -L "$loc" ] || fail "differing dir not linked after merge"
after=$(find memory/-big -type f -exec shasum {} + | cut -d' ' -f1 | sort -u)
# MEMORY.md is rewritten as a union, so its two originals are checked by line below
missing=$(comm -23 <(echo "$before") <(echo "$after") | wc -l | tr -d ' ')
[ "$missing" = 1 ] || fail "merge lost $missing content blobs (only the repo index may change)"
[ "$(cat memory/-big/differs.md)" = theirs ]               || fail "repo version did not keep the name"
[ "$(cat memory/-big/conflict-fixture-differs.md)" = mine ] || fail "local version of a conflict lost"
[ "$(cat memory/-big/sub/conflict-fixture-deep.md)" = deep-mine ] || fail "nested conflict lost"
[ "$(cat memory/-big/sub/nested.md)" = nested ]            || fail "nested local-only file lost"
[ "$(cat memory/-big/local-only.md)" = local-only ]        || fail "local-only file lost"
[ "$(cat memory/-big/repo-only.md)" = repo-only ]          || fail "repo-only file lost"
[ "$(cat memory/-big/MEMORY.md)" = "$(printf -- '- [shared](same.md)\n- [theirs](repo-only.md)\n- [mine](local-only.md)')" ] \
  || fail "index is not the line union of both sides"
grep -q 'mine' memory/-big/conflict-fixture-MEMORY.md      || fail "local index copy not kept"
# a later local dir that conflicts again with different content is left alone
rm "$loc"; mkdir -p "$loc"; echo third > "$loc/differs.md"
claude_memory
[ "$(cat "$loc/differs.md")" = third ] && [ ! -L "$loc" ]  || fail "second conflict overwrote or dropped a version"
[ "$(cat memory/-big/conflict-fixture-differs.md)" = mine ] || fail "second conflict clobbered the kept copy"

echo "claude-memory: all checks passed"
