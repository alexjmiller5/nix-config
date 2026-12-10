import subprocess
import sys
import tempfile
import unittest
from pathlib import Path


SCRIPT = Path(__file__).resolve().parents[1] / 'scripts/tor-browser-safest.py'


class TorBrowserSafestTest(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.root = Path(directory.name)
        self.browser = self.root / 'Browser'
        self.profile = self.browser / 'generated.default'
        self.profile.mkdir(parents=True)
        self.ini = self.browser / 'profiles.ini'
        self.ini.write_text('[Profile0]\nDefault=1\nIsRelative=1\nPath=generated.default\n')
        self.preference = self.root / 'managed-user.js'
        self.preference.touch()
        self.link = self.profile / 'user.js'

    def activate(self):
        return subprocess.run(
            [sys.executable, SCRIPT, self.browser, self.preference],
            capture_output=True,
            text=True,
        )

    def test_links_only_the_default_profile_and_can_run_twice(self):
        for _ in range(2):
            result = self.activate()
            self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(self.link.readlink(), self.preference)

    def test_refuses_to_replace_user_configuration(self):
        self.link.write_text('// existing preferences\n')
        self.assertNotEqual(self.activate().returncode, 0)
        self.assertEqual(self.link.read_text(), '// existing preferences\n')

    def test_does_not_write_outside_browser_directory(self):
        self.ini.write_text('[Profile0]\nDefault=1\nIsRelative=1\nPath=..\n')
        self.assertNotEqual(self.activate().returncode, 0)
        self.assertFalse((self.root / 'user.js').exists())

    def test_noop_before_tor_creates_its_profile(self):
        self.ini.unlink()
        result = self.activate()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertFalse(self.link.exists())


if __name__ == '__main__':
    unittest.main()
