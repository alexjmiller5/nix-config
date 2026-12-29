"""Command, alert and disk-state helpers shared by the scheduled Homebrew and Nix jobs."""
from datetime import date
import subprocess
import sys
import time
import urllib.request

NETWORK_ERRORS = (
    'could not resolve host', 'could not resolve hostname',
    'failed to connect', 'could not connect to server',
    'connection timed out', 'operation timed out', 'connection reset',
)


def run(args, cwd=None, capture=False, *, capture_errors=False, timeout=7200, env=None):
    result = subprocess.run(
        args, cwd=cwd, text=True, timeout=timeout, env=env,
        stdout=subprocess.PIPE if capture else None,
        stderr=subprocess.PIPE if capture_errors else None,
    )
    if result.stderr:
        print(result.stderr, end='', file=sys.stderr, flush=True)
    result.check_returncode()
    return result


def notify(title, message):
    subprocess.run([
        '/usr/bin/osascript', '-e',
        f'display notification "{message}" with title "{title}"',
    ], check=False)


def ping(url_file, suffix=''):
    """Best-effort heartbeat: the first line of url_file is a Healthchecks-style ping URL."""
    if url_file is None:
        return
    try:
        url = url_file.read_text().splitlines()[0].strip()
        urllib.request.urlopen(url + suffix, timeout=10).close()
    except Exception as exc:
        # Never print the URL: it is a capability.
        print(f'Heartbeat ping failed: {type(exc).__name__}', flush=True)


def run_with_ping(job, url_file):
    """Ping on exit 0 and <url>/fail on an exception; a deferred run (75) stays silent
    so a long outage shows up as a missed ping. The ping never changes the outcome."""
    try:
        code = job()
    except BaseException:
        ping(url_file, '/fail')
        raise
    if code == 0:
        ping(url_file)
    return code


def touched_today(path):
    return path.exists() and date.fromtimestamp(path.stat().st_mtime) == date.today()


def alert_once_today(state, notify):
    last_alert = state / 'last-alert'
    if not touched_today(last_alert):
        notify()
        last_alert.touch()


def defer(state, outage, reason, notify):
    print(f'Update deferred until the next scheduled run: {reason}', flush=True)
    if not outage.exists():
        outage.touch()
    elif time.time() - outage.stat().st_mtime >= 86400:
        alert_once_today(state, notify)
    return 75
