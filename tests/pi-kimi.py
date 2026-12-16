"""Offline tests. Use only ephemeral credentials and loopback servers."""
from contextlib import contextmanager
import base64
import hashlib
import importlib.util
import json
import os
from pathlib import Path
import shutil
import threading
import unittest
import urllib.request
from http.server import BaseHTTPRequestHandler, HTTPServer
from unittest.mock import patch
from urllib.parse import parse_qs, urlparse

spec = importlib.util.spec_from_file_location("kimi", Path(__file__).resolve().parents[1] / "scripts/pi-kimi.py")
k = importlib.util.module_from_spec(spec)
spec.loader.exec_module(k)


class Tests(unittest.TestCase):
    def test_pkce(self):
        verifier, challenge = k.pkce()
        self.assertEqual(challenge, base64.urlsafe_b64encode(hashlib.sha256(verifier.encode()).digest()).decode().rstrip("="))
        self.assertNotEqual(k.pkce()[0], verifier)

    def test_callback(self):
        @contextmanager
        def browser(url):
            q = parse_qs(urlparse(url).query)
            self.assertEqual(q["code_challenge_method"], ["S256"])
            cb = q["callback_url"][0]
            def visit():
                for state in ["wrong", q["state"][0]]:
                    try:
                        urllib.request.urlopen(cb + "?state=" + state + "&code=" + state, timeout=4).close()
                    except urllib.error.HTTPError:
                        continue
            self.state = q["state"][0]
            threading.Thread(target=visit, daemon=True).start()
            from unittest.mock import Mock
            yield Mock(poll=lambda:None)
        with patch.object(k, "open_browser", browser):
            code, verifier = k.authorize(timeout=5)
        self.assertEqual(code, self.state)
        self.assertGreaterEqual(len(verifier), 43)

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
