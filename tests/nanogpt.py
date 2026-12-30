"""Offline tests. Use only ephemeral credentials; no real network or key."""

import importlib.util
import io
import json
from pathlib import Path
import unittest
import urllib.error
from unittest.mock import patch

spec = importlib.util.spec_from_file_location(
    "nanogpt", Path(__file__).resolve().parents[1] / "scripts/nanogpt.py"
)
k = importlib.util.module_from_spec(spec)
spec.loader.exec_module(k)


class FakeResp:
    def __init__(self, obj):
        self._b = json.dumps(obj).encode()

    def read(self, *args):
        return self._b

    def __enter__(self):
        return self

    def __exit__(self, *args):
        return False


def http_error(code, obj):
    return urllib.error.HTTPError(
        "https://nano-gpt.com", code, "err", {}, io.BytesIO(json.dumps(obj).encode())
    )


class Tests(unittest.TestCase):
    def test_device_poll_approved(self):
        key = "sk-nano-" + "x" * 32
        seq = [
            FakeResp({"status": "authorization_pending"}),
            FakeResp({"status": "approved", "key": key}),
        ]
        with (
            patch.object(k.time, "sleep"),
            patch.object(k.urllib.request, "urlopen", side_effect=seq),
        ):
            self.assertEqual(k.device_poll("dev", 1, 600), key)

    def test_device_poll_expired(self):
        with (
            patch.object(k.time, "sleep"),
            patch.object(
                k.urllib.request, "urlopen", side_effect=http_error(410, {"status": "expired"})
            ),
        ):
            with self.assertRaises(RuntimeError):
                k.device_poll("dev", 1, 600)

    def test_device_poll_timeout(self):
        with (
            patch.object(k.time, "sleep"),
            patch.object(k.time, "monotonic", side_effect=[0, 10**6]),
            patch.object(
                k.urllib.request,
                "urlopen",
                return_value=FakeResp({"status": "authorization_pending"}),
            ),
        ):
            with self.assertRaises(RuntimeError):
                k.device_poll("dev", 1, 600)

    def test_login_saves_and_verifies(self):
        saved = {}
        info = {
            "device_code": "dev",
            "user_code": "ABCD",
            "verification_uri_complete": "https://nano-gpt.com/cli-login/verify?code=ABCD",
            "interval": 1,
            "expires_in": 600,
        }
        key = "sk-nano-" + "y" * 32

        def fake_keychain(action, value=None):
            if action == "save":
                saved["v"] = value
                return True
            return saved.get("v")

        with (
            patch.object(k, "device_start", return_value=info),
            patch.object(k, "device_poll", return_value=key),
            patch.object(k, "keychain", side_effect=fake_keychain),
        ):
            k.login()
        self.assertEqual(saved["v"], key)

    def test_keychain_uses_security_and_keeps_key_out_of_argv(self):
        key = "sk-nano-" + "s" * 32
        calls = []

        def fake_run(argv, **kw):
            calls.append((argv, kw.get("input")))
            return k.subprocess.CompletedProcess(argv, 0, stdout=key + "\n", stderr="")

        with (
            patch.object(k, "unlocked", return_value=True),
            patch.object(k.subprocess, "run", side_effect=fake_run),
        ):
            k.keychain("save", key)
            self.assertEqual(k.keychain("read"), key)
        self.assertTrue(all(argv[0] == "/usr/bin/security" for argv, _ in calls))
        self.assertFalse(any(key in part for argv, _ in calls for part in argv))
        self.assertTrue(any(key in (stdin or "") for _, stdin in calls))

    def test_locked_keychain_never_starts_security(self):
        with (
            patch.object(k, "unlocked", return_value=False),
            patch.object(k.subprocess, "run") as run,
        ):
            with self.assertRaises(RuntimeError):
                k.keychain("read")
        run.assert_not_called()

    def test_login_rejects_key_with_shell_or_quote_characters(self):
        info = {"device_code": "dev", "verification_uri": "https://nano-gpt.com/x"}
        with (
            patch.object(k, "device_start", return_value=info),
            patch.object(k, "device_poll", return_value="sk-nano-aaaaaaaaaaaa\n-A"),
            patch.object(k, "keychain") as store,
        ):
            with self.assertRaises(RuntimeError):
                k.login()
        store.assert_not_called()

    def test_print_key_missing_exits(self):
        with (
            patch.object(k, "keychain", return_value=None),
            patch.object(k.sys, "argv", ["nanogpt", "print-key"]),
        ):
            with self.assertRaises(SystemExit) as cm:
                k.main()
        self.assertIn("nanogpt login", str(cm.exception))

    def test_print_key_present(self):
        key = "sk-nano-" + "p" * 32
        out = io.StringIO()
        with (
            patch.object(k, "keychain", return_value=key),
            patch.object(k.sys, "argv", ["nanogpt", "print-key"]),
            patch("sys.stdout", out),
        ):
            k.main()
        self.assertEqual(out.getvalue().strip(), key)

    def test_exec_missing_key_exits(self):
        with patch.object(k, "keychain", return_value=None):
            with self.assertRaises(SystemExit) as cm:
                k.run_exec(["pi", "--provider", "nano"])
        self.assertIn("nanogpt login", str(cm.exception))

    def test_exec_injects_key_and_execs(self):
        captured = {}

        def fake_execvpe(file, argv, env):
            captured["file"] = file
            captured["argv"] = argv
            captured["key"] = env.get("NANOGPT_API_KEY")

        with (
            patch.object(k, "keychain", return_value="sk-nano-" + "z" * 32),
            patch.object(k.os, "execvpe", side_effect=fake_execvpe),
        ):
            k.run_exec(["pi", "--provider", "nano", "--model", "moonshotai/kimi-k3.1-pro"])
        self.assertEqual(captured["file"], "pi")
        self.assertEqual(captured["argv"][0], "pi")
        self.assertTrue(captured["key"].startswith("sk-nano-"))


if __name__ == "__main__":
    unittest.main()
