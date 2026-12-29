import importlib.util
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import time
import unittest
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).parents[1] / "scripts"))

spec = importlib.util.spec_from_file_location('updates', Path(__file__).parents[1] / 'scripts/system-updates.py')
m = importlib.util.module_from_spec(spec)
spec.loader.exec_module(m)

class Updates(unittest.TestCase):
    def test_build_failure_never_pushes_or_switches_or_records_success(self):
        calls = []
        def run(args, *rest, **kwargs):
            calls.append(args)
            if args[:2] == ['nix', 'build']:
                raise subprocess.CalledProcessError(1, args)
            return subprocess.CompletedProcess(args, 0, stdout='example-origin\n')
        with tempfile.TemporaryDirectory() as tmp, patch.object(m, 'run', side_effect=run):
            with self.assertRaises(subprocess.CalledProcessError):
                m.update(Path(tmp), 'test-host', Path(tmp) / 'state')
            self.assertFalse((Path(tmp) / 'state/last-success').exists())
        self.assertFalse(any(c[0] == 'sudo' or c[:2] == ['git', 'push'] for c in calls))

    def test_regenerates_and_commits_manuals_with_updated_lock(self):
        calls = []
        manuals = ['MANUAL-macbook-air.md', 'MANUAL-mac-mini.md']

        def run(args, cwd=None, capture=False, **kwargs):
            calls.append(args)
            if args == ['nix', 'flake', 'check']:
                self.assertIn(['just', 'manual'], calls)
            if args[:2] == ['git', 'status']:
                changes = {
                    'flake.lock': ' M flake.lock',
                    manuals[1]: f' M {manuals[1]}',
                }
                return subprocess.CompletedProcess(
                    args, 0, stdout='\n'.join(changes[p] for p in args[4:] if p in changes))
            return subprocess.CompletedProcess(args, 0, stdout='fixture\n')

        with tempfile.TemporaryDirectory() as tmp, patch.object(m, 'run', side_effect=run):
            state = Path(tmp) / 'state'
            m.update(Path(tmp), 'test-host', state)
            self.assertTrue((state / 'last-success').exists())

        expected = [
            ['nix', 'flake', 'update'],
            ['just', 'manual'],
            ['nix', 'flake', 'check'],
            ['git', 'add', 'flake.lock', *manuals],
            ['git', 'push', 'origin', 'HEAD:main'],
        ]
        indices = [calls.index(command) for command in expected]
        self.assertEqual(indices, sorted(indices))

    def test_recent_success_skips_every_command(self):
        with tempfile.TemporaryDirectory() as tmp, patch.object(m, 'run') as run:
            state = Path(tmp)
            (state / 'last-success').write_text('success')
            m.update(state, 'test-host', state)
            run.assert_not_called()

    def test_push_failure_never_switches(self):
        calls = []
        def run(args, *rest, **kwargs):
            calls.append(args)
            if args[:2] == ['git', 'push']:
                raise subprocess.CalledProcessError(1, args)
            return subprocess.CompletedProcess(args, 0, stdout='changed\n')
        with tempfile.TemporaryDirectory() as tmp, patch.object(m, 'run', side_effect=run):
            with self.assertRaises(subprocess.CalledProcessError):
                m.update(Path(tmp), 'test-host', Path(tmp) / 'state')
        self.assertFalse(any(c[0] == 'sudo' for c in calls))


    def test_github_dns_failure_recovers_on_retry(self):
        command = ['git', 'clone', 'https://github.com/example/config.git', 'clone']
        dns_error = subprocess.CalledProcessError(
            128, command, stderr="fatal: could not resolve host: github.com")
        success = subprocess.CompletedProcess(command, 0)
        with patch.object(m, 'run', side_effect=[dns_error, success]) as run, \
                patch.object(m.time, 'sleep') as sleep:
            m.github_command(command)
        self.assertEqual(run.call_count, 2)
        sleep.assert_called_once_with(5)

    def test_github_rate_limit_is_deferred_without_immediate_retry(self):
        command = ['nix', 'flake', 'update']
        rate_error = subprocess.CalledProcessError(
            1, command, stderr="https://api.github.com/repos/example/config/commits/HEAD: "
            'HTTP error 403: API rate limit exceeded')
        with patch.object(m, 'run', side_effect=rate_error) as run, \
                patch.object(m.time, 'sleep') as sleep:
            with self.assertRaises(m.GitHubUnavailable):
                m.github_command(command)
        self.assertEqual(run.call_count, 1)
        sleep.assert_not_called()

    def test_only_the_input_refresh_gets_the_github_token(self):
        calls = []
        def run(args, cwd=None, capture=False, **kwargs):
            calls.append((args, kwargs.get('env')))
            return subprocess.CompletedProcess(
                args, 0, stdout='fixture-token\n' if args[0] == 'gh' else '')
        with tempfile.TemporaryDirectory() as tmp, patch.object(m, 'run', side_effect=run):
            m.update(Path(tmp), 'test-host', Path(tmp) / 'state')
        for args, env in calls:
            self.assertNotIn('fixture-token', ' '.join(args))
            if args == ['nix', 'flake', 'update']:
                self.assertEqual(env['NIX_CONFIG'], 'extra-access-tokens = github.com=fixture-token')
                self.assertEqual(env['PATH'], os.environ['PATH'])
            else:
                self.assertIsNone(env)

    def test_input_refresh_runs_without_a_token_when_gh_has_none(self):
        calls = []
        def run(args, *rest, **kwargs):
            calls.append((args, kwargs.get('env')))
            if args[0] == 'gh':
                raise subprocess.CalledProcessError(1, args)
            return subprocess.CompletedProcess(args, 0, stdout='')
        with tempfile.TemporaryDirectory() as tmp, patch.object(m, 'run', side_effect=run):
            m.update(Path(tmp), 'test-host', Path(tmp) / 'state')
        self.assertIn((['nix', 'flake', 'update'], None), calls)

    def test_github_permission_failure_remains_an_error(self):
        command = ['nix', 'flake', 'update']
        error = subprocess.CalledProcessError(
            1, command, stderr='https://api.github.com/repos/example/config: HTTP error 403')
        with patch.object(m, 'run', side_effect=error) as run:
            with self.assertRaises(subprocess.CalledProcessError):
                m.github_command(command)
        self.assertEqual(run.call_count, 1)

    def test_scheduled_outage_alerts_after_a_day_and_clears_on_recovery(self):
        with tempfile.TemporaryDirectory() as tmp, patch.object(m, 'notify') as notify, \
                patch.object(m, 'update', side_effect=m.GitHubUnavailable('offline')) as update:
            state = Path(tmp)
            self.assertEqual(m.scheduled_update(state, 'test-host', state), 75)
            notify.assert_not_called()
            stale = time.time() - 86401
            os.utime(state / 'github-unavailable-since', (stale, stale))
            self.assertEqual(m.scheduled_update(state, 'test-host', state), 75)
            notify.assert_called_once()
            self.assertEqual(m.scheduled_update(state, 'test-host', state), 75)
            notify.assert_called_once()
            update.side_effect = None
            self.assertEqual(m.scheduled_update(state, 'test-host', state), 0)
            update.side_effect = m.GitHubUnavailable('offline again')
            self.assertEqual(m.scheduled_update(state, 'test-host', state), 75)
            notify.assert_called_once()


if __name__ == '__main__':
    unittest.main()
