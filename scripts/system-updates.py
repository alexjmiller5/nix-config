"""Build, record and activate weekly flake updates from an isolated clone."""
import argparse
import functools
from datetime import datetime, timezone
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import time

import update_schedule
from update_schedule import NETWORK_ERRORS, alert_once_today, defer, run, run_with_ping

notify = functools.partial(
    update_schedule.notify, 'System updates',
    'Automatic system update failed. See system-updates.log.')


class GitHubUnavailable(Exception):
    pass


def github_command(args, cwd=None, *, retry=True, env=None):
    for delay in (5, 30, None) if retry else (None,):
        try:
            return run(args, cwd, capture_errors=True, env=env)
        except subprocess.CalledProcessError as exc:
            error = (exc.stderr or '').lower()
            if 'github.com' not in error and 'githubusercontent.com' not in error:
                raise
            if any(message in error for message in (
                'rate limit exceeded', 'secondary rate limit', 'http error 429',
                'returned error: 429',
            )):
                raise GitHubUnavailable('GitHub rate limit reached') from exc
            if not any(message in error for message in NETWORK_ERRORS + (
                'http error 502', 'http error 503', 'http error 504',
                'returned error: 502', 'returned error: 503', 'returned error: 504',
            )):
                raise
            if delay is None:
                raise GitHubUnavailable('GitHub connection failed') from exc
            print(f'GitHub connection failed. Retrying in {delay} seconds.', flush=True)
            time.sleep(delay)


def github_api_env():
    """Sign nix's GitHub API lookups in as gh: signed out, the home IP shares 60 an hour.
    The token stays in one command's environment, never on disk or in arguments."""
    try:
        token = run(['gh', 'auth', 'token'], capture=True).stdout.strip()
    except (OSError, subprocess.CalledProcessError):
        print('No GitHub token from gh. Refreshing inputs signed out.', flush=True)
        return None
    return {**os.environ, 'NIX_CONFIG': f'extra-access-tokens = github.com={token}'}


def update(repo, host, state, force=False):
    state.mkdir(parents=True, exist_ok=True)
    success = state / 'last-success'
    if not force and success.exists() and time.time() - success.stat().st_mtime < 7 * 86400:
        print('Last successful system update was less than a week ago.', flush=True)
        return
    os.environ['AGENT_SHELL'] = 'repo-sync'
    origin = run(['git', 'remote', 'get-url', 'origin'], repo, True).stdout.strip()
    with tempfile.TemporaryDirectory(prefix='system-updates-') as tmp:
        github_command(['git', 'clone', '--depth', '1', '--branch', 'main', origin, tmp])
        github_command(['nix', 'flake', 'update'], tmp, env=github_api_env())
        run(['just', 'manual'], tmp)
        run(['nix', 'flake', 'check'], tmp)
        run(['nix', 'build', f'.#darwinConfigurations.{host}.system', '--no-link', '--max-jobs', '1', '--cores', '2'], tmp)
        update_files = ['flake.lock', 'MANUAL-macbook-air.md', 'MANUAL-mac-mini.md']
        changed = run(['git', 'status', '--porcelain', '--', *update_files], tmp, True).stdout
        if changed:
            run(['git', 'add', *update_files], tmp)
            # Use the configured repository identity; never embed a person's identity.
            for key in ('user.name', 'user.email'):
                value = run(['git', 'config', '--get', key], repo, True).stdout.strip()
                run(['git', 'config', key, value], tmp)
            run(['git', '-c', 'commit.gpgsign=false', 'commit', '-m', 'Update flake inputs'], tmp)
            # A concurrent update refuses the push. Never overwrite or deploy an unrecorded update.
            github_command(['git', 'push', 'origin', 'HEAD:main'], tmp, retry=False)
        run(['sudo', '-n', '/run/current-system/sw/bin/darwin-rebuild', 'switch', '--flake', f'{tmp}#{host}'], tmp)
    success.write_text(datetime.now(timezone.utc).isoformat() + '\n')
    # Advance a clean checkout only; preserve all work in progress.
    if not run(['git', 'status', '--porcelain'], repo, True).stdout:
        run(['git', 'pull', '--ff-only'], repo)


def scheduled_update(repo, host, state, force=False):
    outage = state / 'github-unavailable-since'
    try:
        update(repo, host, state, force)
    except GitHubUnavailable as exc:
        return defer(state, outage, exc, notify)
    except Exception as exc:
        outage.unlink(missing_ok=True)
        print(f'System update FAILED: {exc}', flush=True)
        alert_once_today(state, notify)
        raise
    outage.unlink(missing_ok=True)
    return 0

if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--repo', type=Path, required=True)
    parser.add_argument('--host', required=True)
    parser.add_argument('--state', type=Path, required=True)
    parser.add_argument('--force', action='store_true')
    parser.add_argument('--ping-url-file', type=Path)
    parser.add_argument('--own-session', action='store_true', help=argparse.SUPPRESS)
    args = parser.parse_args()
    if not args.own_session:
        # The switch reloads this job's own agent, and launchd then kills the job's
        # process group. The work runs in a separate session so it can finish.
        raise SystemExit(subprocess.run(
            [sys.executable, *sys.argv, '--own-session'], start_new_session=True).returncode)
    raise SystemExit(run_with_ping(
        lambda: scheduled_update(args.repo, args.host, args.state, args.force), args.ping_url_file))
