"""Upgrade Homebrew packages and restart only services whose binaries changed."""
import argparse
import json
import os
from pathlib import Path
import subprocess
import sys

from update_schedule import alert_once_today, defer, touched_today


def run(args):
    result = subprocess.run(args, text=True, stderr=subprocess.PIPE, timeout=3600)
    if result.stderr:
        print(result.stderr, end='', file=sys.stderr, flush=True)
    result.check_returncode()


def services(brew):
    rows = json.loads(subprocess.check_output([brew, 'services', 'list', '--json'], timeout=30))
    return {r['name']: os.path.realpath(Path(brew).parent.parent / 'opt' / r['name'])
            for r in rows if r['status'] == 'started'}


def update(brew):
    run([brew, 'update'])
    before = services(brew)
    try:
        run([brew, 'upgrade'])
    finally:
        after = services(brew)
        for name, version in before.items():
            if name in after and after[name] != version:
                run([brew, 'services', 'restart', name])


def notify():
    subprocess.run([
        '/usr/bin/osascript', '-e',
        'display notification "Automatic package update failed. See package-updates.log." with title "Package updates"',
    ], check=False)


def scheduled_update(brew, state):
    state.mkdir(parents=True, exist_ok=True)
    success = state / 'last-success'
    if touched_today(success):
        return 0
    outage = state / 'network-unavailable-since'
    try:
        update(brew)
    except subprocess.CalledProcessError as exc:
        error = (exc.stderr or '').lower()
        if any(message in error for message in (
            'could not resolve host', 'could not resolve hostname', 'could not connect to server',
            'connection timed out', 'operation timed out', 'connection reset',
        )):
            return defer(state, outage, 'Homebrew could not reach an update server', notify)
        outage.unlink(missing_ok=True)
        alert_once_today(state, notify)
        raise
    except Exception:
        outage.unlink(missing_ok=True)
        alert_once_today(state, notify)
        raise
    outage.unlink(missing_ok=True)
    success.touch()
    return 0


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('brew')
    parser.add_argument('--state', type=Path, required=True)
    args = parser.parse_args()
    raise SystemExit(scheduled_update(args.brew, args.state))
