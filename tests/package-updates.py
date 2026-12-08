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

if __name__ == '__main__':
    unittest.main()
