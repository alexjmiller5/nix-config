import importlib.util
import json
from pathlib import Path
import subprocess
import tempfile
import unittest
from unittest.mock import patch

SCRIPT = Path(__file__).resolve().parents[1] / "scripts" / "rex-tab-title.py"
spec = importlib.util.spec_from_file_location("rex_tab_title", SCRIPT)
titles = importlib.util.module_from_spec(spec)
spec.loader.exec_module(titles)

BLOCK = "block:00000000-0000-4000-8000-000000000001"
WINDOW = "window:00000000-0000-4000-8000-000000000002"
SESSION = "session:00000000-0000-4000-8000-000000000003"


class RexTitles(unittest.TestCase):
    def test_title_rules(self):
        self.assertEqual(titles.task_title("calendar sync"), "Calendar Sync")
        self.assertEqual(titles.task_title("Payment Retry"), "Payment Retry")
        for title in ("loginname", "Work Independently", "Start Approved", "Calendar Sync Job", "Extremelylongword Longword"):
            with self.assertRaises(ValueError, msg=title):
                titles.task_title(title)
        self.assertEqual(titles.shell_title("git status\n--short", "loginname"), "git status --short")
        self.assertEqual(titles.shell_title("", "loginname"), "loginname")
        fixture = "synthetic-value"
        self.assertEqual(titles.shell_title(f"curl --token={fixture}", "loginname"), "curl")
        self.assertEqual(titles.shell_title("printf \\a\x1b", "loginname"), "printf \\a")

    def test_automatic_labels_and_manual_override(self):
        window = {"label": "Window 00000002", "focused_block_id": BLOCK}
        block = {"session_id": SESSION, "block": {"block_id": BLOCK, "window_id": WINDOW}}
        def rex(*args):
            if args[0] == "block":
                return block
            if args[0] == "window":
                return window.copy()
            self.assertEqual(args[:2], ("api", "call"))
            window["label"] = json.loads(args[-1])["label"]
            return {}

        with tempfile.TemporaryDirectory() as state, patch.object(titles, "rex", side_effect=rex):
            path = Path(state)
            self.assertTrue(titles.rename(BLOCK, "loginname", "shell", path))
            self.assertTrue(titles.rename(BLOCK, "git status", "shell", path))
            self.assertTrue(titles.rename(BLOCK, "New Session", "agent", path))
            self.assertTrue(titles.rename(BLOCK, "Calendar Sync", "task", path))
            self.assertFalse(titles.rename(BLOCK, "New Session", "agent", path))
            self.assertEqual(window["label"], "Calendar Sync")
            first = "00000000-0000-4000-8000-000000000004"
            resumed = "00000000-0000-4000-8000-000000000005"
            titles.rename(BLOCK, "Calendar Sync", "task", path, first)
            self.assertFalse(titles.rename(BLOCK, "Generic Codex Title", "resume", path, first))
            self.assertTrue(titles.rename(BLOCK, "Research sibling Christmas gifts", "resume", path, resumed))
            self.assertTrue(titles.rename(BLOCK, "Gift Research", "task", path, resumed))
            window["label"] = "My custom tab"
            self.assertFalse(titles.rename(BLOCK, "git log", "shell", path))
            window["label"] = "Terminal"
            self.assertFalse(titles.rename(BLOCK, "git log", "shell", path))
            window["label"] = "Window 00000002"
            window["focused_block_id"] = "other"
            self.assertFalse(titles.rename(BLOCK, "loginname", "shell", path))

    def test_resume_uses_exact_native_name(self):
        session_id = "00000000-0000-4000-8000-000000000004"
        other_id = "00000000-0000-4000-8000-000000000005"
        with tempfile.TemporaryDirectory() as directory:
            index = Path(directory) / "session_index.jsonl"
            index.write_text(
                json.dumps({"id": session_id, "thread_name": "Sync shared family calendars"}) + "\n"
                + json.dumps({"id": other_id, "thread_name": "Other Task"}) + "\n"
                + 'incomplete\n'
            )
            saved = Path(directory) / "codex"
            self.assertEqual(titles.codex_resume_title(session_id, index, saved), ("Sync shared family calendars", "resume"))
            self.assertEqual(titles.codex_resume_title("", index, saved), ("cdx", "agent"))
            index.write_text(json.dumps({"id": other_id, "thread_name": "Other Task"}))
            self.assertEqual(titles.codex_resume_title(session_id, index, saved), ("cdx", "agent"))
            saved.mkdir()
            (saved / session_id).write_text("Budget Review")
            self.assertEqual(titles.codex_resume_title(session_id, index, saved), ("Budget Review", "resume"))

    def test_shell_keeps_last_command_and_initializes_agents(self):
        hook = SCRIPT.parents[1] / "home" / "zsh" / "rex-title.zsh"
        command = """
            rex-tab-title() {
                if [[ $1 == shell ]]; then
                    printf '%s|%s\n' "$1" "$(cat)"
                else
                    printf '%s|%s\n' "$1" "$2"
                fi
            }
            source "$1"
            _rex_command_precmd
            _rex_command_preexec 'git status --short'
            _rex_command_precmd
            _rex_command_preexec 'cdx resume fixture'
            _rex_command_preexec 'cdx "Fixture prompt stays out of the shell title"'
            _rex_command_precmd
        """
        result = subprocess.run(["zsh", "-f", "-c", command, "test", str(hook)],
                                env={"REX_BLOCK": BLOCK, "PATH": "/usr/bin:/bin"}, capture_output=True,
                                text=True, check=True)
        self.assertEqual(result.stdout.splitlines(), [
            "shell|", "shell|git status --short", "shell|git status --short",
            "codex|fixture", "codex|", "shell|cdx",
        ])


if __name__ == "__main__":
    unittest.main()
