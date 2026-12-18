#!/usr/bin/env bash
# End-to-end fixture for scripts/agent-config-sync.sh: two machines (homes A
# and B) share bare origins; real git, stubbed osascript and sleep.
set -euo pipefail
cd "$(dirname "$0")/.."
script=$PWD/scripts/agent-config-sync.sh
real_git=$(command -v git)

fail() { echo "FAIL: $1"; exit 1; }
root=$(mktemp -d)
trap 'rm -rf "$root"' EXIT
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
export GIT_AUTHOR_NAME=fixture GIT_AUTHOR_EMAIL=fixture@example.invalid
export GIT_COMMITTER_NAME=fixture GIT_COMMITTER_EMAIL=fixture@example.invalid

mkdir "$root/bin"
printf '#!/bin/sh\necho "$*" >>"%s/notifications"\n' "$root" >"$root/bin/osascript"
printf '#!/bin/sh\n' >"$root/bin/sleep"
# git stub: just before the first push while $RACE exists, another machine
# lands a commit, so that push is rejected and must be retried.
cat >"$root/bin/git" <<EOF
#!/bin/sh
case " \$* " in *" push "*)
  if [ -e "$root/race" ]; then rm "$root/race"; sh "$root/race-cmd" >/dev/null 2>&1; fi ;;
esac
exec "$real_git" "\$@"
EOF
chmod +x "$root/bin/"*
export PATH="$root/bin:$PATH"

for repo in agent-config agent-config-public secrets; do
  git init -q --bare -b main "$root/origin/$repo"
  git clone -q "$root/origin/$repo" "$root/seed/$repo" 2>/dev/null
  (cd "$root/seed/$repo" && mkdir -p claude && echo base >claude/settings.json && echo base >shared.txt \
    && git add -A && git commit -qm seed && git push -q origin main)
  for home in A B; do
    mkdir -p "$root/$home/.config"
    git clone -q "$root/origin/$repo" "$root/$home/.config/$repo"
  done
done

# sync <home> [env assignments...]: runs the shipped script strictly, like the
# nix wrapper does. Output lands in $root/log; echoes the exit status.
sync() {
  local home=$1 status=0
  shift
  env HOME="$root/$home" "$@" bash -euo pipefail "$script" >"$root/log" 2>&1 || status=$?
  echo "$status"
}
origin_file() { git -C "$root/origin/agent-config" show "main:$1"; }

# 1. A adopts a real memory dir, links it, pushes; missing repair script is a
#    logged warning, not a failure; every line the script logs is timestamped.
mem=.claude/projects/-proj/memory
mkdir -p "$root/A/$mem"
echo "- a1" >"$root/A/$mem/MEMORY.md"
[ "$(sync A)" = 0 ] || { cat "$root/log"; fail "first sync failed"; }
[ "$(origin_file memory/-proj/MEMORY.md)" = "- a1" ] || fail "adopted memory not pushed"
[ -L "$root/A/$mem" ] || fail "adopted memory not linked back"
grep -q 'fix-skill-frontmatter is absent' "$root/log" || fail "missing repair script not logged"
grep -Eq '^[0-9]{4}-[0-9]{2}-[0-9]{2} [0-9:]{8} sync finished with status 0$' "$root/log" || fail "no timestamped finish line"

# 2. B links the same dir; both append to the index; A loses a push race.
[ "$(sync B)" = 0 ] || { cat "$root/log"; fail "B sync failed"; }
[ -L "$root/B/$mem" ] || fail "repo memory not linked on the second machine"
echo "- b2" >>"$root/B/$mem/MEMORY.md"
echo "- a2" >>"$root/A/$mem/MEMORY.md"
echo "sh -c 'cd \"$root/seed/agent-config\" && \"$real_git\" pull -q origin main && echo racer >racer.txt && \"$real_git\" add -A && \"$real_git\" commit -qm racer && \"$real_git\" push -q origin main'" >"$root/race-cmd"
[ "$(sync B)" = 0 ] || { cat "$root/log"; fail "B second sync failed"; }
touch "$root/race"
[ "$(sync A)" = 0 ] || { cat "$root/log"; fail "A did not recover from a rejected push"; }
[ ! -e "$root/race" ] && grep -q 'push rejected' "$root/log" || fail "the push race never happened"
[ "$(origin_file memory/-proj/MEMORY.md | sort | tr '\n' ' ')" = "- a1 - a2 - b2 " ] \
  || fail "concurrent index edits lost a line: $(origin_file memory/-proj/MEMORY.md | tr '\n' ' ')"
[ "$(origin_file racer.txt)" = racer ] || fail "racing commit lost"

# 3. Discarded paths never leave the machine; pull-only clones fast-forward;
#    an absent pull-only clone is a warning.
echo churn >"$root/B/.config/agent-config/claude/settings.json"
(cd "$root/seed/secrets" && echo new >hosts && git add -A && git commit -qm hosts && git push -q origin main)
[ "$(sync B AGENT_CONFIG_SYNC_DISCARD=claude/settings.json \
  AGENT_CONFIG_SYNC_PULL_ONLY="$root/B/.config/secrets:$root/B/.config/absent")" = 0 ] || { cat "$root/log"; fail "B third sync failed"; }
[ "$(origin_file claude/settings.json)" = base ] || fail "discarded path was pushed"
[ "$(cat "$root/B/.config/secrets/hosts")" = new ] || fail "pull-only clone not advanced"
grep -q 'absent is not a clone' "$root/log" || fail "absent pull-only clone not logged"

# 4. A real conflict stops with a non-zero status, a notification, the local
#    commit intact and no rebase in progress.
echo from-b >"$root/B/.config/agent-config/shared.txt"
[ "$(sync B)" = 0 ] || fail "B fourth sync failed"
echo from-a >"$root/A/.config/agent-config/shared.txt"
[ "$(sync A)" != 0 ] || fail "conflict exited 0"
grep -q 'sync conflict' "$root/notifications" || fail "conflict not notified"
a="$root/A/.config/agent-config"
[ "$(cat "$a/shared.txt")" = from-a ] && [ -z "$(git -C "$a" status --porcelain)" ] || fail "conflict lost the local commit"
[ ! -d "$a/.git/rebase-merge" ] && [ ! -d "$a/.git/rebase-apply" ] || fail "rebase left in progress"

# 5. Unreachable remote (network or auth): local snapshot is committed, the
#    run ends 75 instead of hiding behind 0.
b="$root/B/.config/agent-config"
git -C "$b" remote set-url origin "$root/origin/nowhere"
echo offline >"$b/offline.txt"
[ "$(sync B)" = 75 ] || fail "unreachable remote did not exit 75"
[ -z "$(git -C "$b" status --porcelain)" ] && git -C "$b" log -1 --format=%s | grep -q 'auto: config snapshot' \
  || fail "offline run did not commit the snapshot"

echo "agent-config-sync: all checks passed"
