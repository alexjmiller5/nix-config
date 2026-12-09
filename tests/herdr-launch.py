"""Check native hdr routing without touching a real terminal or desktop."""
import os
from pathlib import Path
import subprocess
import tempfile
import unittest

SCRIPT = Path(__file__).resolve().parents[1] / "scripts/herdr-launch.sh"


class LaunchTests(unittest.TestCase):
    def test_routes(self):
        with tempfile.TemporaryDirectory() as scratch:
            root = Path(scratch)
            for name in ("core", "open"):
                path = root / name
                path.write_text('#!/bin/sh\nprintf "%s\\n" "' + name + '" "$@"\n')
                path.chmod(0o755)
            base = {k: v for k, v in os.environ.items() if k not in ("SSH_CONNECTION", "SSH_TTY", "HERDR_APP_BUNDLE")}
            base.update(PATH=str(root) + ":/usr/bin:/bin", HERDR_CORE_BIN=str(root / "core"))
            cases = [
                ({}, [], ["core", "attach"]),
                ({}, ["attach", "t9"], ["core", "attach", "t9"]),
                ({"HERDR_APP_BUNDLE": "/Applications/Test.app"}, [], ["open", "-a", "/Applications/Test.app"]),
                ({"HERDR_APP_BUNDLE": "/Applications/Test.app", "SSH_CONNECTION": "remote"}, [], ["core", "attach"]),
                ({"HERDR_APP_BUNDLE": "/Applications/Test.app", "SSH_TTY": "/dev/test"}, [], ["core", "attach"]),
                ({"HERDR_APP_BUNDLE": "/Applications/Test.app"}, ["ls"], ["core", "ls"]),
            ]
            for extra, args, expected in cases:
                with self.subTest(extra=extra, args=args):
                    result = subprocess.run(["/bin/bash", str(SCRIPT), *args], env=base | extra, capture_output=True, text=True)
                    self.assertEqual(result.returncode, 0, result.stderr)
                    self.assertEqual(result.stdout.splitlines(), expected)

    def test_ssh_uses_core_even_with_stale_tui_environment(self):
        import pty
        import select
        import time
        with tempfile.TemporaryDirectory() as scratch:
            core = Path(scratch) / "core"
            core.write_text('#!/bin/sh\nprintf "CORE %s\\n" "$*"\n')
            core.chmod(0o755)
            legacy = Path(scratch) / "legacy"
            legacy.write_text('#!/bin/sh\necho LEGACY-TUI\n')
            legacy.chmod(0o755)
            master, slave = pty.openpty()
            env = dict(os.environ, HERDR_CORE_BIN=str(core), HERDR_TUI_BIN=str(legacy), SSH_TTY="/dev/test")
            proc = subprocess.Popen(["/bin/bash", str(SCRIPT)], env=env, stdin=slave, stdout=slave, stderr=slave)
            os.close(slave)
            output = b""
            choice_sent = False
            try:
                deadline = time.monotonic() + 10
                while time.monotonic() < deadline:
                    if select.select([master], [], [], .1)[0]:
                        try:
                            output += os.read(master, 65536)
                        except OSError:
                            break
                        if not choice_sent and b"Choose [1/2/q]:" in output:
                            os.write(master, b"1\n")
                            choice_sent = True
                self.assertEqual(proc.wait(timeout=1), 0, output.decode())
                self.assertIn(b"Select an existing session", output)
                self.assertIn(b"Start a new session", output)
                self.assertIn(b"CORE attach", output)
            finally:
                if proc.poll() is None: proc.kill()
                proc.wait()
                os.close(master)


    def test_interactive_new_session_and_cancel(self):
        import json
        import pty
        import select
        import time
        for choice, expected in ((b"2\n", ["connect", "run", "attach"]), (b"q\n", []), (b"invalid\nq\n", [])):
            with self.subTest(choice=choice), tempfile.TemporaryDirectory() as scratch:
                root = Path(scratch)
                log = root / "calls"
                core = root / "core"
                core.write_text("#!/usr/bin/python3\nimport json,os,sys\nwith open(os.environ['CALLS'], 'a') as f: f.write(json.dumps(sys.argv[1:]) + '\\n')\nif sys.argv[1] == 'connect': print(json.dumps({'result':{'value':{'spaces':[{'id':'space-id'}]}}}))\nif sys.argv[1] == 'run': print(json.dumps({'address':'t9'}))\n")
                core.chmod(0o755)
                master, slave = pty.openpty()
                env = dict(os.environ, HERDR_CORE_BIN=str(core), HERDR_SPACE_ID="space-id", CALLS=str(log))
                proc = subprocess.Popen(["/bin/bash", str(SCRIPT)], env=env, stdin=slave, stdout=slave, stderr=slave)
                os.close(slave)
                output = b""
                choice_sent = False
                try:
                    deadline = time.monotonic() + 10
                    while time.monotonic() < deadline:
                        if select.select([master], [], [], .1)[0]:
                            try:
                                output += os.read(master, 65536)
                            except OSError:
                                break
                            if not choice_sent and b"Choose [1/2/q]:" in output:
                                os.write(master, choice)
                                choice_sent = True
                    self.assertEqual(proc.wait(timeout=1), 0, output.decode())
                    calls = [json.loads(line) for line in log.read_text().splitlines()] if log.exists() else []
                    self.assertEqual([call[0] for call in calls], expected)
                    if expected:
                        self.assertIn("--no-parent", calls[1])
                        self.assertIn(env["HOME"], calls[1])
                        self.assertEqual(calls[2], ["attach", "t9"])
                finally:
                    if proc.poll() is None: proc.kill()
                    proc.wait()
                    os.close(master)

    def test_new_routes_to_rex_when_enabled(self):
        with tempfile.TemporaryDirectory() as scratch:
            rex = Path(scratch) / "rex"
            rex.write_text('#!/bin/sh\nprintf "%s\\n" "$@"\n')
            rex.chmod(0o755)
            env = dict(os.environ, HDR_REX_SESSION="Default", HDR_REX_BIN=str(rex),
                       HDR_REX_SERVER="Mac mini")
            result = subprocess.run(
                ["/bin/bash", str(SCRIPT), "new", "codex", "--no-daemon"],
                env=env, capture_output=True, text=True
            )
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertEqual(result.stdout.splitlines(), [
                "--autostart=false", "--server", "Mac mini", "run", "-s", "Default",
                "--", "codex", "--no-daemon",
            ])

    def test_new_requires_explicit_space(self):
        result = subprocess.run(["/bin/bash", str(SCRIPT), "new"], env={"PATH": "/usr/bin:/bin"}, capture_output=True, text=True)
        self.assertEqual(result.returncode, 2)
        self.assertIn("space", result.stderr)

    def test_new_labels_terminal_then_attaches(self):
        import json
        with tempfile.TemporaryDirectory() as scratch:
            root = Path(scratch)
            log = root / "calls"
            core = root / "core"
            core.write_text("#!/usr/bin/python3\nimport json,os,sys\nwith open(os.environ['CALLS'], 'a') as f: f.write(json.dumps(sys.argv[1:]) + '\\n')\nif sys.argv[1] == 'connect': print(json.dumps({'result':{'value':{'spaces':[{'id':'space-id'}]}}}))\nif sys.argv[1] == 'run': print(json.dumps({'address':'t9'}))\n")
            core.chmod(0o755)
            env = dict(os.environ, HERDR_CORE_BIN=str(core), HERDR_SPACE_ID="space-id", CALLS=str(log))
            result = subprocess.run(["/bin/bash", str(SCRIPT), "new", "codex", "--no-daemon"], env=env, capture_output=True, text=True)
            self.assertEqual(result.returncode, 0, result.stderr)
            calls = [json.loads(line) for line in log.read_text().splitlines()]
            run, attach = calls[-2:]
            self.assertEqual(run, ["run", "--bg", "--json", "--no-parent", "--no-notify", "--keep", "--cwd", env["HOME"], "--label", "herdr.space=space-id", "codex", "--no-daemon"])
            self.assertEqual(attach, ["attach", "t9"])

    def test_new_refuses_stale_space(self):
        with tempfile.TemporaryDirectory() as scratch:
            core = Path(scratch) / "core"
            core.write_text("#!/bin/sh\nif [ \"$1\" = connect ]; then echo '{\"result\":{\"value\":{\"spaces\":[]}}}'; else echo 'unexpected terminal creation' >&2; exit 99; fi\n")
            core.chmod(0o755)
            result = subprocess.run(["/bin/bash", str(SCRIPT), "new"], env=dict(os.environ, HERDR_CORE_BIN=str(core), HERDR_SPACE_ID="stale"), capture_output=True, text=True)
            self.assertNotEqual(result.returncode, 0)
            self.assertIn("space", result.stderr)
            self.assertNotIn("unexpected terminal creation", result.stderr)



if __name__ == "__main__":
    unittest.main()
