"""Disk state shared by the scheduled Homebrew and Nix jobs."""
from datetime import date
import time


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
