# shellcheck shell=bash
# Snapshot and sync the agent-config working clones: adopt Claude auto-memory
# into the repo, commit, pull --rebase, push. Runs on every machine, so two
# hosts may push at once: a rejected push rebases and retries. Robot commits
# are unsigned; remote sync uses the enrolled operator auth. A conflict aborts
# the rebase, leaves the local commit in place and exits non-zero.
# Wrapped by home/agent-config-sync.nix (strict mode, shellcheck); tests source
# it with AGENT_CONFIG_SYNC_LIB=1 to call single functions.
#
# Environment:
#   AGENT_CONFIG_SYNC_DISCARD    tracked paths (space separated) whose local
#                                edits are dropped before the snapshot
#   AGENT_CONFIG_SYNC_PULL_ONLY  extra clones (colon separated) that only
#                                fast-forward

log() { echo "$(date '+%F %T') $*"; }

notify() {
  osascript -e "display notification \"$1\" with title \"agent-config sync\"" >/dev/null 2>&1 || true
}

# Fold a real local memory dir ($1) into the repo's copy ($2) without losing a
# byte. A file only on one side stays; identical files collapse; on a same-name
# conflict the REPO version keeps the name (other machines already link to it)
# and the local version lands beside it as conflict-<host>-<name>. MEMORY.md is
# the one-line-per-memory index, so its local-only lines are also appended to
# the repo copy: adopted memories stay indexed.
merge_memory() {
  local host rel src dst keep extra
  host=$(hostname -s)
  (cd "$1" && find . -type f) | while IFS= read -r rel; do
    rel=${rel#./}
    src="$1/$rel"
    dst="$2/$rel"
    mkdir -p "$(dirname "$dst")"
    if [ ! -e "$dst" ]; then
      mv -n "$src" "$dst"
    elif cmp -s "$src" "$dst"; then
      rm "$src"
    else
      keep="$(dirname "$dst")/conflict-$host-$(basename "$dst")"
      if [ -e "$keep" ] && ! cmp -s "$src" "$keep"; then
        log "claude-memory: $keep already holds another version, leaving $src in place"
        continue
      fi
      if [ "$(basename "$rel")" = MEMORY.md ]; then
        extra=$(awk 'NR == FNR { seen[$0]; next } !($0 in seen)' "$dst" "$src")
        if [ -n "$extra" ]; then
          [ -z "$(tail -c 1 "$dst")" ] || echo >>"$dst"
          printf '%s\n' "$extra" >>"$dst"
        fi
      fi
      mv -f "$src" "$keep"
      log "claude-memory: kept both versions of $dst (local one as $(basename "$keep"))"
    fi
  done
  find "$1" -depth -type d -empty -delete
  [ ! -e "$1" ] || log "claude-memory: $1 not fully merged, left as a real directory"
}

# Claude auto-memory, run from the repo root: adopt every real
# ~/.claude/projects/<slug>/memory dir into memory/<slug>, then (re)link every
# repo memory dir back out. Runs before the commit, so new memories ride the
# same snapshot; RunAtLoad means a fresh machine gets its links at first login.
claude_memory() {
  local dir slug src dst
  for dir in "$HOME"/.claude/projects/*/memory; do
    # repo copy deleted (here or by a pull): drop the dangling link, else
    # writes through it fail silently and that project loses its memories
    if [ -L "$dir" ] && [ ! -e "$dir" ]; then rm "$dir"; fi
    [ -d "$dir" ] && [ ! -L "$dir" ] && [ -n "$(ls -A "$dir")" ] || continue
    slug=$(basename "$(dirname "$dir")")
    if [ -e "memory/$slug" ]; then
      merge_memory "$dir" "memory/$slug"
    else
      mkdir -p memory
      mv "$dir" "memory/$slug"
    fi
  done
  for src in memory/*/; do
    [ -d "$src" ] || continue
    dst="$HOME/.claude/projects/$(basename "$src")/memory"
    rmdir "$dst" 2>/dev/null || true # empty local dir: safe to replace
    if [ -e "$dst" ] && [ ! -L "$dst" ]; then continue; fi
    mkdir -p "$(dirname "$dst")"
    ln -sfn "$PWD/${src%/}" "$dst"
  done
}

# Login and wake both fire this before the network is up, and the op-backed
# credential helper then comes back empty, so every git op fails as "auth".
# Wait up to 15min for the remote to answer.
wait_for_remote() {
  for _ in $(seq 60); do
    if git ls-remote origin >/dev/null 2>&1; then return 0; fi
    sleep 15
  done
  return 1
}

# Commit everything in the clone at $1; offline-safe.
snapshot() {
  cd "$1" || return 1
  git add -A || return 1
  git diff --cached --quiet && return 0
  if ! git -c commit.gpgsign=false commit --quiet -m "auto: config snapshot ($(hostname -s))"; then
    log "snapshot commit blocked in $1 (secret scan?)"
    notify "snapshot commit blocked in $(basename "$1") - see ~/Library/Logs/agent-config-sync.log"
    return 1
  fi
}

# pull --rebase then push the clone at $1; another machine winning the push
# race just means one more rebase.
push_repo() {
  local attempt
  cd "$1" || return 1
  # A blocked snapshot leaves staged work behind; rebasing over it would
  # only report a bogus conflict.
  if [ -n "$(git status --porcelain)" ]; then
    log "uncommitted changes in $1, not pulling or pushing"
    return 1
  fi
  for attempt in 1 2 3; do
    if ! git pull --rebase --quiet origin main; then
      git rebase --abort 2>/dev/null || true
      log "pull --rebase failed in $1: resolve by hand"
      notify "sync conflict - resolve manually in $(basename "$1")"
      return 1
    fi
    if git push --quiet origin main; then return 0; fi
    log "push rejected in $1 (attempt $attempt)"
    sleep $((attempt * 5))
  done
  return 1
}

main() {
  local status=0 path repo
  local private="$HOME/.config/agent-config" public="$HOME/.config/agent-config-public"
  log "sync started"
  trap 'log "sync finished with status $?"' EXIT
  cd "$private" || exit 1

  # Both machines append to the same memory index; a line union keeps every
  # line from both sides instead of stopping the rebase on a conflict.
  grep -qs 'merge=union' .git/info/attributes || {
    mkdir -p .git/info
    echo 'memory/** merge=union' >>.git/info/attributes
  }
  for path in ${AGENT_CONFIG_SYNC_DISCARD:-}; do
    git checkout --quiet -- "$path" 2>/dev/null || true
  done
  claude_memory

  # A markdown round-trip occasionally rewrites a SKILL.md's YAML frontmatter
  # fences (--- becomes *** plus a setext underline), which silently stops
  # that skill triggering. Repair before staging. The repair script belongs to
  # the clone, so its absence or failure never stops the sync.
  if [ -f scripts/fix-skill-frontmatter ]; then
    python3 scripts/fix-skill-frontmatter || log "warning: fix-skill-frontmatter failed"
  else
    log "warning: scripts/fix-skill-frontmatter is absent, frontmatter repair skipped"
  fi

  # agent-config-public is the sibling PUBLIC clone (generic skills, reached
  # from agent-config/skills via committed relative symlinks); the repair
  # above already wrote through those symlinks into it.
  snapshot "$private" || status=1
  snapshot "$public" || status=1

  cd "$private" || exit 1
  if ! wait_for_remote; then
    # Non-zero on purpose: an auth failure used to hide behind exit 0.
    log "remote unreachable for 15 minutes (network or auth), nothing pulled or pushed"
    exit 75
  fi
  push_repo "$private" || status=1
  # Link memory dirs the pull just brought in from another machine.
  cd "$private" || exit 1
  claude_memory
  push_repo "$public" || status=1

  local IFS=:
  for repo in ${AGENT_CONFIG_SYNC_PULL_ONLY:-}; do
    if [ ! -d "$repo/.git" ]; then
      log "warning: $repo is not a clone, pull skipped"
    elif ! git -C "$repo" pull --ff-only --quiet origin main; then
      log "pull --ff-only failed in $repo"
      status=1
    fi
  done
  exit "$status"
}

[ -n "${AGENT_CONFIG_SYNC_LIB:-}" ] || main
