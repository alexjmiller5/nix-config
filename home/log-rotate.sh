#!/bin/sh
# Size-triggered log rotation: log-rotate.sh <path-or-glob> <maxKB> <count> ...
# Copy then truncate in place: launchd holds StandardOutPath open (O_APPEND)
# for the life of a job and never reopens it, so a renamed log would keep
# growing unseen. Lines written between the copy and the truncate are lost.
set -u
IFS='
'
while [ $# -ge 3 ]; do
  for log in $1; do
    [ -f "$log" ] || continue
    [ "$(($(stat -f %z "$log") / 1024))" -ge "$2" ] || continue
    n=$(($3 - 1))
    while [ "$n" -gt 0 ]; do
      [ ! -e "$log.$((n - 1)).gz" ] || mv -f "$log.$((n - 1)).gz" "$log.$n.gz"
      n=$((n - 1))
    done
    # Truncate only once the compressed copy is complete.
    if gzip -c "$log" >"$log.0.gz.tmp" && mv -f "$log.0.gz.tmp" "$log.0.gz"; then
      : >"$log"
      echo "$(date '+%F %T') rotated $log"
    else
      rm -f "$log.0.gz.tmp"
      echo "$(date '+%F %T') could not rotate $log" >&2
    fi
  done
  shift 3
done
