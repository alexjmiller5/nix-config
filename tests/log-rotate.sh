#!/usr/bin/env bash
# requires: nix
# Fixture test for home/log-rotate.sh, plus the launchd job both hosts get.
set -euo pipefail
cd "$(dirname "$0")/.."

fail() { echo "FAIL: $1"; exit 1; }
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
mkdir "$tmp/logs" "$tmp/with space"

head -c 3000 /dev/zero | tr '\0' a >"$tmp/logs/big.log"
echo small >"$tmp/logs/small.log"
head -c 3000 /dev/zero | tr '\0' b >"$tmp/with space/named.log"
echo old >"$tmp/logs/big.log.0"; gzip "$tmp/logs/big.log.0"
echo older >"$tmp/logs/big.log.1"; gzip "$tmp/logs/big.log.1"

# A writer holding the file open in append mode, as launchd's StandardOutPath
# does, must keep landing in the live file after rotation.
exec 9>>"$tmp/logs/big.log"
inode=$(stat -f %i "$tmp/logs/big.log")

sh home/log-rotate.sh "$tmp/logs/*.log" 2 2 "$tmp/with space/named.log" 2 1 "$tmp/absent.log" 1 1

[ "$(stat -f %i "$tmp/logs/big.log")" = "$inode" ] || fail "log was replaced, not truncated in place"
[ ! -s "$tmp/logs/big.log" ] || fail "oversized log not truncated"
echo after >&9
[ "$(cat "$tmp/logs/big.log")" = after ] || fail "open append writer did not continue at the start"
[ "$(gzip -dc "$tmp/logs/big.log.0.gz" | wc -c | tr -d ' ')" = 3000 ] || fail "newest generation is not the old content"
[ "$(gzip -dc "$tmp/logs/big.log.1.gz")" = old ] || fail "generations not shifted"
[ ! -e "$tmp/logs/big.log.2.gz" ] || fail "kept more generations than count"
[ "$(cat "$tmp/logs/small.log")" = small ] && [ ! -e "$tmp/logs/small.log.0.gz" ] || fail "small log rotated"
[ -e "$tmp/with space/named.log.0.gz" ] && [ ! -s "$tmp/with space/named.log" ] || fail "path with a space not rotated"
[ ! -e "$tmp/logs/*.log.0.gz" ] || fail "glob taken literally"

for host in mac-mini macbook-air; do
  args=$(nix eval --json ".#darwinConfigurations.$host.config.home-manager.users" --apply \
    'users: (builtins.head (builtins.attrValues users)).launchd.agents.log-rotation.config.ProgramArguments')
  for want in '/Library/Logs/*.log"' '"/opt/homebrew/var/log/*.log"' '"10240","3"'; do
    case $args in *"$want"*) ;; *) fail "$host log-rotation job lacks $want: $args" ;; esac
  done
done

echo "log-rotate: all checks passed"
