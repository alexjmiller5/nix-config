import importlib.util
import pathlib
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch

sys.path.insert(0, str(pathlib.Path(__file__).parents[1] / "scripts"))

path = pathlib.Path(__file__).parents[1] / 'scripts/package-updates.py'

class Updates(unittest.TestCase):
    def test_scheduled_run_recovers_from_dns_failure_in_same_day(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = pathlib.Path(tmp)
            fixture = root / 'brew'
            calls = root / 'calls'
            online = root / 'online'
            fixture.write_text(
                '#!/bin/sh\n'
                f'echo "$*" >> "{calls}"\n'
                'case "$*" in\n'
                '  "services list --json") echo "[]";;\n'
                f'  update) [ -f "{online}" ] || {{ '
                'echo "fatal: Could not resolve host: github.com" >&2; exit 1; };;\n'
                '  upgrade) exit 0;;\n'
                '  *) exit 2;;\n'
                'esac\n'
            )
            fixture.chmod(0o755)
            command = [sys.executable, str(path), str(fixture), '--state', str(root / 'state')]
            self.assertEqual(subprocess.run(command, capture_output=True).returncode, 75)
            online.touch()
            recovered = subprocess.run(command, capture_output=True, text=True)
            self.assertEqual(recovered.returncode, 0, recovered.stderr)
            count = len(calls.read_text().splitlines())
            self.assertEqual(subprocess.run(command, capture_output=True).returncode, 0)
            self.assertEqual(len(calls.read_text().splitlines()), count)


    def test_only_changed_running_services_restart(self):
        spec = importlib.util.spec_from_file_location('updates', path)
        module = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(module)
        with patch.object(module, 'run') as run, patch.object(module, 'services', side_effect=[{'daemon': 'old', 'same': 'v1'}, {'daemon': 'new', 'same': 'v1'}]):
            module.update('brew')
        self.assertEqual(run.call_args_list[-1].args[0], ['brew', 'services', 'restart', 'daemon'])
        self.assertEqual(run.call_args_list[1].args[0], ['brew', 'upgrade'])
        self.assertEqual(run.call_count, 3)

    def test_upgrade_failure_still_restarts_updated_service_and_propagates(self):
        spec = importlib.util.spec_from_file_location('updates', path)
        module = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(module)
        with patch.object(module, 'run', side_effect=[None, subprocess.CalledProcessError(1, 'upgrade'), None]) as run, patch.object(module, 'services', side_effect=[{'daemon': 'old'}, {'daemon': 'new'}]):
            with self.assertRaises(subprocess.CalledProcessError):
                module.update('brew')
        self.assertEqual(run.call_args_list[-1].args[0], ['brew', 'services', 'restart', 'daemon'])

    def test_greedy_casks_upgrade_separately_and_lose_quarantine_after_failure(self):
        spec = importlib.util.spec_from_file_location('updates', path)
        module = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(module)
        with tempfile.TemporaryDirectory() as tmp:
            for cask in ('agent-a', 'agent-b'):
                (pathlib.Path(tmp) / cask).mkdir()
            failure = subprocess.CalledProcessError(7, 'upgrade')
            with patch.object(module, 'run', side_effect=[None, None, failure, None, None]) as run, \
                    patch.object(module, 'services', return_value={}), \
                    patch.object(module.subprocess, 'check_output', return_value=tmp + '\n'):
                with self.assertRaises(subprocess.CalledProcessError) as raised:
                    module.update('brew', ['agent-a', 'agent-b', 'missing'])
        self.assertIs(raised.exception, failure)
        commands = [call.args[0] for call in run.call_args_list]
        self.assertEqual(commands[1:3], [
            ['brew', 'upgrade'],
            ['brew', 'upgrade', '--cask', '--greedy', 'agent-a', 'agent-b', 'missing'],
        ])
        self.assertEqual(commands[3:], [
            ['/usr/bin/xattr', '-dr', 'com.apple.quarantine', f'{tmp}/{cask}']
            for cask in ('agent-a', 'agent-b')
        ])
        # Homebrew rejects --cask with --formula; no command may carry both.
        self.assertFalse(any('--cask' in c and any(a.startswith('--formula') for a in c) for c in commands))

    def test_failed_upgrade_still_attempts_greedy_casks(self):
        spec = importlib.util.spec_from_file_location('updates', path)
        module = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(module)
        failure = subprocess.CalledProcessError(1, 'upgrade')
        with patch.object(module, 'run', side_effect=[None, failure, None]) as run, \
                patch.object(module, 'services', return_value={}), \
                patch.object(module.subprocess, 'check_output', return_value='/nonexistent\n'):
            with self.assertRaises(subprocess.CalledProcessError):
                module.update('brew', ['agent-a'])
        self.assertEqual(run.call_args_list[2].args[0][:4], ['brew', 'upgrade', '--cask', '--greedy'])

    def test_ping_reports_success_and_failure_without_changing_the_outcome(self):
        import update_schedule
        with tempfile.TemporaryDirectory() as tmp:
            url_file = pathlib.Path(tmp) / 'url'
            url_file.write_text('https://ping.example/check-id\nignored\n')
            def boom():
                raise RuntimeError('job failed')
            with patch.object(update_schedule.urllib.request, 'urlopen', side_effect=OSError('offline')) as urlopen:
                self.assertEqual(update_schedule.run_with_ping(lambda: 0, url_file), 0)
                self.assertEqual(update_schedule.run_with_ping(lambda: 75, url_file), 75)
                with self.assertRaises(RuntimeError):
                    update_schedule.run_with_ping(boom, url_file)
                self.assertEqual(update_schedule.run_with_ping(lambda: 0, None), 0)
                self.assertEqual(update_schedule.run_with_ping(lambda: 0, pathlib.Path(tmp) / 'absent'), 0)
            self.assertEqual([(c.args[0], c.kwargs) for c in urlopen.call_args_list], [
                ('https://ping.example/check-id', {'timeout': 10}),
                ('https://ping.example/check-id/fail', {'timeout': 10}),
            ])

if __name__ == '__main__':
    unittest.main()
