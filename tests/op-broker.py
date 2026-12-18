#!/usr/bin/env python3
"""op-broker against a fake op: reads run at once, writes and `op run` wait
for an explicit approval, the unlocked session lives only in the broker, and
the window ends (with a logged reason) at its deadline or when the session dies."""

import json
import os
import importlib.util
import subprocess
import sys
import tempfile
import time
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
BROKER = ROOT / "scripts/op-broker.py"

FAKE_OP = r"""#!/usr/bin/env python3
import os, sys
from pathlib import Path
state = Path(os.environ["FAKE_STATE"])
with open(state / "calls", "a") as f:
    f.write(" ".join(sys.argv[1:]) + "\n")
token = next((v for k, v in os.environ.items() if k.startswith("OP_SESSION_")), "")
if sys.argv[1:2] == ["signout"]:
    sys.exit(0)
if (state / "silent").exists():
    sys.exit(1)
if token != (state / "live").read_text().strip():
    print("[ERROR] You are not currently signed in", file=sys.stderr)
    sys.exit(1)
if os.environ.get("OP_SERVICE_ACCOUNT_TOKEN") or os.environ.get("OP_CONNECT_HOST"):
    print("leaked agent credential", file=sys.stderr)
    sys.exit(9)
if sys.argv[1:2] == ["read"]:
    print("secret-for-" + sys.argv[-1].split("/")[-1], end="")
elif sys.argv[1:3] == ["item", "create"]:
    print("created in " + os.getcwd() + " stdin=" + sys.stdin.read())
else:
    print("ok " + " ".join(sys.argv[1:]))
"""


class BrokerTests(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory(dir="/tmp")  # short path: AF_UNIX limit
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        (self.root / "home/.config/op").mkdir(parents=True)
        (self.root / "home/.config/op/config").write_text(
            json.dumps({"accounts": [{"shorthand": "my"}]}))
        self.op = self.root / "op"
        self.op.write_text(FAKE_OP)
        self.op.chmod(0o700)
        (self.root / "live").write_text(f"tok-1 {self.root}/state/op-broker/op-config")
        exp = self.root / "signin.exp"
        exp.write_text('if {$env(OP_PW) ne "right"} { puts stderr "You are not currently signed in"; exit 1 }\n'
                       'puts "tok-1 $env(OP_CONFIG_DIR)"\n')
        self.env = {
            "PATH": "/usr/bin:/bin", "HOME": str(self.root / "home"),
            "XDG_STATE_HOME": str(self.root / "state"), "FAKE_STATE": str(self.root),
            "OP_BROKER_OP": str(self.op), "OP_BROKER_PING": "0.3",
            "OP_BROKER_WAIT": "1", "OP_BROKER_NOTIFY": f"cat > {self.root}/notified",
            "OP_SERVICE_ACCOUNT_TOKEN": "agent-sa", "OP_BROKER_SIGNIN_EXP": str(exp),
        }
        self.server = subprocess.Popen([sys.executable, BROKER, "serve"], env=self.env)
        self.addCleanup(lambda: (self.server.kill(), self.server.wait()))
        sock = self.root / "state/op-broker/broker.sock"
        for _ in range(100):
            if sock.exists():
                break
            time.sleep(0.05)

    def cli(self, *args, stdin="", cwd=None, extra=None):
        return subprocess.run([sys.executable, BROKER, *args], env={**self.env, **(extra or {})},
                              input=stdin, capture_output=True, text=True, cwd=cwd, timeout=20)

    def unlock(self, hours="1"):
        r = self.cli("signin", hours, stdin="right\n")
        self.assertEqual(r.returncode, 0, r.stderr)

    def calls(self):
        p = self.root / "calls"
        return p.read_text() if p.exists() else ""

    def pending_ids(self):
        return [p["id"] for p in json.loads(self.cli("list", "--json").stdout)]

    def test_locked_until_loaded_and_no_session_file_on_disk(self):
        self.assertIn("locked", self.cli("status").stdout)
        r = self.cli("call", "--", "read", "op://v/i/f")
        self.assertNotEqual(r.returncode, 0)
        self.assertIn("op-unlock", r.stderr)
        self.unlock()
        self.assertIn("unlocked", self.cli("status").stdout)
        self.assertNotEqual(self.cli("signin", "1", stdin="wrong\n").returncode, 0)
        self.assertIn("unlocked", self.cli("status").stdout, "a wrong password ended the open window")
        on_disk = subprocess.run(["grep", "-r", "tok-1", str(self.root / "state"), str(self.root / "home")],
                                 capture_output=True)
        self.assertNotEqual(on_disk.returncode, 0, "session token written to disk")

    def test_reads_run_at_once_without_agent_credentials(self):
        self.unlock()
        r = self.cli("call", "--", "read", "op://v/i/pw")
        self.assertEqual((r.returncode, r.stdout), (0, "secret-for-pw"), r.stderr)
        self.assertEqual(self.pending_ids(), [])

    def test_write_waits_then_runs_once_approved_in_callers_cwd(self):
        self.unlock()
        work = self.root / "work"
        work.mkdir()
        r = self.cli("call", "--", "item", "create", "--vault", "v", "password=hunter2",
                     stdin="tmpl", cwd=work)
        self.assertEqual(r.returncode, 75, r.stderr)
        self.assertIn("approval", r.stderr)
        self.assertNotIn("item create", self.calls(), "write ran before approval")
        [rid] = self.pending_ids()
        self.assertIn(rid, r.stderr)
        listing = self.cli("list").stdout
        self.assertIn("password=•••", listing)
        self.assertNotIn("hunter2", listing + (self.root / "notified").read_text())
        self.assertEqual(self.cli("approve", "--yes", rid).returncode, 0)
        done = self.cli("wait", rid)
        self.assertEqual(done.returncode, 0, done.stderr)
        self.assertEqual(done.stdout.strip(), f"created in {work.resolve()} stdin=tmpl")
        self.assertEqual(self.calls().count("item create"), 1)

    def test_interactive_enter_approves_the_whole_listed_batch(self):
        self.unlock()
        self.cli("call", "--", "item", "delete", "a")
        self.cli("call", "--", "vault", "create", "b")
        self.assertEqual(len(self.pending_ids()), 2)
        r = self.cli("approve", stdin="\n")
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertEqual(self.pending_ids(), [])
        self.assertIn("item delete a", self.calls())
        self.assertIn("vault create b", self.calls())

    def test_denied_write_never_runs(self):
        self.unlock()
        self.cli("call", "--", "item", "delete", "x")
        [rid] = self.pending_ids()
        self.cli("approve", stdin="n\n")
        r = self.cli("wait", rid)
        self.assertNotEqual(r.returncode, 0)
        self.assertIn("denied", r.stderr)
        self.assertNotIn("item delete", self.calls())

    def test_op_run_needs_approval_then_injects_secrets_locally(self):
        self.unlock()
        envfile = self.root / ".env.tpl"
        envfile.write_text("# c\nAPI=op://v/i/api\nPLAIN=hello\n")
        cmd = ["run", "--env-file", str(envfile), "--", "/bin/sh", "-c", 'echo "$API $PLAIN $LOCAL"']
        r = self.cli("call", "--", *cmd, extra={"LOCAL": "op://v/i/local"})
        self.assertEqual(r.returncode, 75, r.stderr)
        self.assertNotIn("read", self.calls(), "secrets resolved before approval")
        [rid] = self.pending_ids()
        self.assertIn("/bin/sh", self.cli("list").stdout)
        self.cli("approve", "--yes", rid)
        out = self.cli("wait", rid, extra={"LOCAL": "op://v/i/local"})
        self.assertEqual(out.stdout.strip(), "secret-for-api hello secret-for-local", out.stderr)

    def test_approving_while_locked_is_refused_and_keeps_the_request(self):
        self.unlock()
        self.cli("call", "--", "item", "delete", "x")
        self.cli("lock")
        r = self.cli("approve", "--yes", *self.pending_ids())
        self.assertNotEqual(r.returncode, 0)
        self.assertIn("op-unlock", r.stderr)
        self.assertEqual(len(self.pending_ids()), 1)

    def test_window_ends_and_logs_when_the_session_dies(self):
        self.unlock()
        (self.root / "live").write_text("other")
        log = self.root / "state/op-broker/op-broker.log"
        for _ in range(100):
            if "locked" in self.cli("status").stdout and log.exists() and "not currently signed in" in log.read_text():
                break
            time.sleep(0.1)
        self.assertIn("locked", self.cli("status").stdout)
        self.assertIn("not currently signed in", log.read_text())

    def test_window_ends_at_its_deadline(self):
        self.unlock("0.0002")  # under a second
        time.sleep(1.5)
        self.assertIn("locked", self.cli("status").stdout)
        self.assertIn("deadline", (self.root / "state/op-broker/op-broker.log").read_text())

    def test_messages_name_the_configured_owner_and_service_label(self):
        r = self.cli("call", "--", "read", "op://v/i/f", extra={"OP_BROKER_OWNER": "Sam"})
        self.assertIn("the owner", r.stderr, "the broker itself runs with the default owner")
        self.unlock()
        r = self.cli("call", "--", "item", "delete", "x", extra={"OP_BROKER_OWNER": "Sam"})
        self.assertIn("waiting for Sam's approval", r.stderr)
        self.assertIn("the owner's approval", self.cli("call", "--", "item", "delete", "y").stderr)
        self.server.kill()
        self.server.wait()
        r = self.cli("status", extra={"OP_BROKER_LABEL": "org.example.broker"})
        self.assertIn("gui/$UID/org.example.broker", r.stderr)
        self.assertIn("gui/$UID/org.nix-community.op-broker", self.cli("status").stderr)
        self.assertNotRegex(BROKER.read_text(), "Alex|alexmiller")

    def test_window_ends_when_the_session_check_fails_without_output(self):
        self.unlock()
        (self.root / "silent").write_text("")
        for _ in range(60):
            if self.cli("status").stdout.strip() == "locked":
                break
            time.sleep(0.1)
        self.assertEqual(self.cli("status").stdout.strip(), "locked")
        self.assertIn("session check failed: no output", (self.root / "state/op-broker/op-broker.log").read_text())

    def test_deadline_holds_when_the_keepalive_thread_cannot_read_the_config(self):
        self.unlock("0.0005")  # 1.8 s
        (self.root / "state/op-broker/op-config/config").write_text("not json")
        time.sleep(2.3)
        self.assertEqual(self.cli("status").stdout.strip(), "locked")
        r = self.cli("call", "--", "read", "op://v/i/pw")
        self.assertNotEqual(r.returncode, 0)
        self.assertIn("locked", r.stderr)
        self.assertNotIn("secret-for", r.stdout)


class DeadlineWithoutKeepaliveTests(unittest.TestCase):
    """Every request path ends an expired window itself; no keepalive thread runs here."""

    def setUp(self):
        tmp = tempfile.TemporaryDirectory(dir="/tmp")
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        spec = importlib.util.spec_from_file_location("op_broker", BROKER)
        self.mod = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(self.mod)
        self.mod.STATE = self.root
        self.mod.LOG = self.root / "op-broker.log"
        self.mod.OP_CONFIG = self.root / "op-config"
        self.mod.OP_CONFIG.mkdir()
        (self.mod.OP_CONFIG / "config").write_text(json.dumps({"accounts": [{"shorthand": "my"}]}))
        calls = self.root / "calls"
        op = self.root / "op"
        op.write_text(f'#!/bin/sh\necho "$@" >> {calls}\necho ran\n')
        op.chmod(0o700)
        self.mod.ENV = {**os.environ, "OP_BROKER_OP": str(op)}
        self.calls = lambda: calls.read_text() if calls.exists() else ""
        self.broker = self.mod.Broker()
        self.broker.token, self.broker.deadline = "tok", time.time() - 1

    def test_status_reports_locked_and_ends_the_window(self):
        self.assertEqual(self.broker.handle({"op": "status"}), {"unlocked": False, "until": None})
        self.assertIsNone(self.broker.token)
        self.assertIn("signout", self.calls())
        self.assertIn("deadline", self.mod.LOG.read_text())

    def test_read_is_refused(self):
        reply = self.broker.handle({"op": "call", "args": ["read", "op://v/i/f"], "run": None})
        self.assertIn("locked", reply.get("error", ""))
        self.assertNotIn("read", self.calls())

    def test_write_is_not_queued(self):
        reply = self.broker.handle({"op": "call", "args": ["item", "delete", "x"], "run": None})
        self.assertIn("locked", reply.get("error", ""))
        self.assertEqual(self.broker.requests, {})

    def test_approval_is_refused_and_nothing_runs(self):
        self.broker.requests["r1"] = {"id": "r1", "state": "pending", "created": time.time(), "summary": "s",
                                      "req": {"args": ["item", "delete", "x"], "run": None}, "cwd": None}
        reply = self.broker.handle({"op": "decide", "ids": ["r1"], "approve": True})
        self.assertIn("locked", reply.get("error", ""))
        self.assertEqual(self.broker.requests["r1"]["state"], "pending")
        time.sleep(0.3)
        self.assertNotIn("item delete", self.calls())

    def test_a_window_inside_its_deadline_still_answers(self):
        self.broker.deadline = time.time() + 60
        self.assertTrue(self.broker.handle({"op": "status"})["unlocked"])


if __name__ == "__main__":
    unittest.main()
