"""Offline tests. Use only ephemeral credentials and loopback servers."""
import importlib.util
import io
import json
import os
from pathlib import Path
import shutil
import threading
import unittest
import urllib.error
from http.server import BaseHTTPRequestHandler, HTTPServer
from unittest.mock import patch

spec = importlib.util.spec_from_file_location("kimi", Path(__file__).resolve().parents[1] / "scripts/pi-kimi.py")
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
    return urllib.error.HTTPError("https://nano-gpt.com", code, "err", {}, io.BytesIO(json.dumps(obj).encode()))


class Tests(unittest.TestCase):
    def test_device_poll_approved(self):
        key = "sk-nano-" + "x" * 32
        seq = [FakeResp({"status": "authorization_pending"}), FakeResp({"status": "approved", "key": key})]
        with patch.object(k.time, "sleep"), patch.object(k.urllib.request, "urlopen", side_effect=seq):
            self.assertEqual(k.device_poll("dev", 1, 600), key)

    def test_device_poll_expired(self):
        with patch.object(k.time, "sleep"), patch.object(k.urllib.request, "urlopen", side_effect=http_error(410, {"status": "expired"})):
            with self.assertRaises(RuntimeError):
                k.device_poll("dev", 1, 600)

    def test_device_poll_timeout(self):
        with patch.object(k.time, "sleep"), patch.object(k.time, "monotonic", side_effect=[0, 10 ** 6]), \
             patch.object(k.urllib.request, "urlopen", return_value=FakeResp({"status": "authorization_pending"})):
            with self.assertRaises(RuntimeError):
                k.device_poll("dev", 1, 600)

    def test_login_saves_and_verifies(self):
        saved = {}
        info = {"device_code": "dev", "user_code": "ABCD",
                "verification_uri_complete": "https://nano-gpt.com/cli-login/verify?code=ABCD",
                "interval": 1, "expires_in": 600}
        key = "sk-nano-" + "y" * 32

        def fake_keychain(action, value=None):
            if action == "save":
                saved["v"] = value
                return True
            return saved.get("v")

        with patch.object(k, "device_start", return_value=info), \
             patch.object(k, "device_poll", return_value=key), \
             patch.object(k, "keychain", side_effect=fake_keychain):
            k.login()
        self.assertEqual(saved["v"], key)

    def test_decline(self):
        with patch.object(k, "ask", return_value=False), patch.object(k, "invoke") as invoke:
            k.review("Public question")
            invoke.assert_not_called()

    def test_secret(self):
        with self.assertRaises(ValueError):
            k.review("Authorization: Bearer synthetic-secret")

    def test_real_pi_offline(self):
        requests = []
        class Mock(BaseHTTPRequestHandler):
            def log_message(self, *args):
                pass
            def do_POST(self):
                requests.append((self.path, self.headers.get("Authorization"), json.loads(self.rfile.read(int(self.headers["Content-Length"])))))
                self.send_response(200)
                self.send_header("Content-Type", "text/event-stream")
                self.end_headers()
                for delta, reason in [({"role":"assistant","content":"test-result"},None), ({}, "stop")]:
                    event = {"id":"mock","object":"chat.completion.chunk","model":k.MODEL,"created":1,"choices":[{"index":0,"delta":delta,"finish_reason":reason}]}
                    self.wfile.write(("data: " + json.dumps(event) + "\n\n").encode())
                self.wfile.write(b"data: [DONE]\n\n")
        with HTTPServer(("127.0.0.1", 0), Mock) as server:
            threading.Thread(target=server.serve_forever,daemon=True).start()
            with patch.object(k, "BASE", f"http://127.0.0.1:{server.server_port}/api/v1"), patch.dict(os.environ, {"PI_KIMI_BIN":shutil.which("pi"),"CANARY":"private-marker"}):
                result = k.invoke("@private-file", "dummy", "role-marker")
            server.shutdown()
        self.assertEqual(result.strip(), "test-result")
        self.assertEqual(len(requests),1)
        path, auth, body = requests[0]
        self.assertEqual((path,auth),("/api/v1/chat/completions","Bearer dummy"))
        self.assertFalse(body.get("tools"))
        self.assertEqual(body["model"],"moonshotai/kimi-k3.1-pro")
        self.assertIn("role-marker",str(body))
        self.assertIn("@private-file",str(body))
        for forbidden in ("private-marker","Global Instructions","Shared memory index","dummy"):
            self.assertNotIn(forbidden,str(body))
        self.assertLessEqual(body.get("max_tokens",body.get("max_completion_tokens",99999)),4096)

if __name__ == "__main__":
    unittest.main()
