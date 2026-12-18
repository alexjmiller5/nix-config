"""Upgrade Homebrew packages and restart only services whose binaries changed."""
import argparse
import functools
import json
import os
from pathlib import Path
import subprocess

import update_schedule
from update_schedule import NETWORK_ERRORS, alert_once_today, defer, run_with_ping, touched_today

run = functools.partial(update_schedule.run, capture_errors=True, timeout=3600)
notify = functools.partial(
    update_schedule.notify, 'Package updates',
    'Automatic package update failed. See package-updates.log.')


def services(brew):
    rows = json.loads(subprocess.check_output([brew, 'services', 'list', '--json'], timeout=30))
    return {r['name']: os.path.realpath(Path(brew).parent.parent / 'opt' / r['name'])
            for r in rows if r['status'] == 'started'}


def strip_quarantine(brew, casks):
    """Greedy casks are CLIs that must launch from unattended SSH shells."""
    if not casks:
        return
    root = subprocess.check_output([brew, '--caskroom'], text=True, timeout=30).strip()
    for cask in casks:
        if os.path.isdir(os.path.join(root, cask)):
            run(['/usr/bin/xattr', '-dr', 'com.apple.quarantine', os.path.join(root, cask)])


def update(brew, greedy_casks=()):
    run([brew, 'update'])
    before = services(brew)
    # Separate invocations: Homebrew rejects --cask combined with --formula,
    # and plain `brew upgrade` skips casks that update themselves.
    commands = [[brew, 'upgrade']]
    if greedy_casks:
        commands.append([brew, 'upgrade', '--cask', '--greedy', *greedy_casks])
    failure = None
    try:
        for command in commands:
            try:
                run(command)
            except subprocess.CalledProcessError as exc:
                failure = failure or exc
    finally:
        # Also after a partial upgrade, which may already have linked a new binary.
        try:
            strip_quarantine(brew, greedy_casks)
        finally:
            after = services(brew)
            for name, version in before.items():
                if name in after and after[name] != version:
                    run([brew, 'services', 'restart', name])
    if failure:
        raise failure


def scheduled_update(brew, state, greedy_casks=()):
    state.mkdir(parents=True, exist_ok=True)
    success = state / 'last-success'
    if touched_today(success):
        return 0
    outage = state / 'network-unavailable-since'
    try:
        update(brew, greedy_casks)
    except subprocess.CalledProcessError as exc:
        error = (exc.stderr or '').lower()
        if any(message in error for message in NETWORK_ERRORS):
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
    parser.add_argument('--greedy-cask', action='append', default=[],
                        help='cask to upgrade with --greedy and strip of quarantine (repeatable)')
    parser.add_argument('--ping-url-file', type=Path)
    args = parser.parse_args()
    raise SystemExit(run_with_ping(
        lambda: scheduled_update(args.brew, args.state, args.greedy_cask), args.ping_url_file))
