import importlib.util
import os
from pathlib import Path
import plistlib
import tempfile
import unittest
from unittest.mock import patch

SCRIPT = Path(__file__).resolve().parents[1] / "scripts" / "hogs.py"
spec = importlib.util.spec_from_file_location("hogs", SCRIPT)
hogs = importlib.util.module_from_spec(spec)
spec.loader.exec_module(hogs)

RULES = hogs.compile_rules("/Users/u", "/private/var/folders/a/b")


def rows(sizes, root, minimum=100):
    children = {}
    for path in sizes:
        children.setdefault(str(Path(path).parent), []).append(path)
    return {r["path"]: (r["verdict"], r["bytes"])
            for r in hogs.attribute(root, sizes, children, RULES, minimum)}


class Hogs(unittest.TestCase):
    def test_star_stays_within_one_component(self):
        self.assertEqual(hogs.classify("/Users/u/.cache/x", RULES)[0], "ASK")
        self.assertIsNone(hogs.classify("/Users/u/.cache/x/y", RULES))
        self.assertIsNone(hogs.classify("/elsewhere/Users/u/.cache/x", RULES))

    def test_specific_rule_wins(self):
        self.assertEqual(hogs.classify("/Users/u/.cache/uv", RULES)[0], "SAFE")
        self.assertEqual(hogs.classify("/Users/u/.local/state/session-recovery", RULES)[0], "KEEP")

    def test_nested_rule_is_subtracted_from_its_parent(self):
        state = "/Users/u/.local/state/session-recovery"
        self.assertEqual(rows({state: 1000, state + "/restic-cache": 300, state + "/snapshot": 700}, state),
                         {state: ("KEEP", 700), state + "/restic-cache": ("SAFE", 300)})

    def test_unknown_reports_deepest_large_folder_once(self):
        self.assertEqual(rows({"/Users/u/w": 1000, "/Users/u/w/a": 950, "/Users/u/w/a/b": 940}, "/Users/u/w"),
                         {"/Users/u/w/a/b": ("LOOK", 940)})

    def test_safe_items_list_at_a_fifth_of_the_minimum(self):
        self.assertEqual(rows({"/Users/u/.npm": 25}, "/Users/u/.npm"), {"/Users/u/.npm": ("SAFE", 25)})
        self.assertEqual(rows({"/Users/u/Downloads": 25}, "/Users/u/Downloads"), {})

    def test_du_paths_with_spaces(self):
        self.assertEqual(hogs.parse_du("8\t/a b/c\ngarbage\n"), {"/a b/c": 8192})

    def test_busy_matches_executables_not_substrings(self):
        self.assertEqual(hogs.busy("/nix/store/x/bin/nix-store --gc\n/bin/nix store gc\nvim restic-notes\n"
                                   "npm exec server\nbun run watch\n/x/uv sync\n"),
                         ["nix", "nix-store", "uv"])

    def test_every_command_and_idle_rule_exists(self):
        known = {pattern for _, pattern, _ in hogs.RULES}
        self.assertLessEqual(set(hogs.COMMANDS) | set(hogs.NEEDS_IDLE), known)


class Clean(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.home = os.path.realpath(tmp.name)
        self.rules = hogs.compile_rules(self.home, self.home + "/user")

    def put(self, name):
        path = Path(self.home, name)
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text("x")
        return path

    def item(self, name, verdict="ASK"):
        path = f"{self.home}/{name}"
        return {"path": path, "bytes": 10**9, "verdict": verdict, "note": "", "rule": hogs.classify(path, self.rules)[2]}

    def clean(self, items, verdict="ASK", pick=False, yes=False, answer="", ps="", opened=("/x",), jobs=()):
        # Every path handed to clean() must be in the fixture, never in the real home.
        for item in items:
            self.assertTrue(item["path"].startswith(self.home + "/"))
        with patch.object(hogs, "compile_rules", return_value=self.rules), \
                patch.object(hogs, "processes", return_value=ps), \
                patch.object(hogs, "open_paths", return_value=set(opened)), \
                patch.object(hogs, "job_paths", return_value=set(jobs)), \
                patch.object(hogs.sys.stdin, "isatty", return_value=True, create=True), \
                patch("builtins.input", return_value=answer), patch("builtins.print"):
            return hogs.clean({"items": items}, verdict, pick, yes)

    def test_ask_deletes_all_ask_items_and_nothing_else(self):
        a, b, safe = self.put(".cache/a/f"), self.put(".local/state/b/f"), self.put(".cargo/registry/f")
        items = [self.item(".cache/a"), self.item(".local/state/b"), self.item(".cargo/registry", "SAFE")]
        self.assertEqual(self.clean(items, answer="y"), 0)
        self.assertFalse(a.parent.exists() or b.parent.exists())
        self.assertTrue(safe.exists())

    def test_anything_but_yes_deletes_nothing(self):
        a = self.put(".cache/a/f")
        for answer in ("", "n", "1"):
            self.clean([self.item(".cache/a")], answer=answer)
            self.assertTrue(a.exists())

    def test_nested_keep_and_job_paths_survive(self):
        keep = self.put(".local/state/people-sync/comm/comm.sqlite")
        old = self.put(".local/state/people-sync/review/f")
        job = self.put(".local/state/people-sync/job/log")
        self.clean([self.item(".local/state/people-sync")], yes=True, jobs=[str(job.parent)])
        self.assertTrue(keep.exists() and job.exists())
        self.assertFalse(old.parent.exists())

    def test_pick_leaves_unchosen_children_of_a_chosen_folder(self):
        big, small = self.put(".local/state/agent-scratch/big/f"), self.put(".local/state/agent-scratch/small/f")
        items = [self.item(".local/state/agent-scratch/big"), self.item(".local/state/agent-scratch")]
        self.clean(items, pick=True, answer="2")
        self.assertTrue(big.exists())
        self.assertFalse(small.exists())
        self.clean(items, pick=True, answer="1 9")
        self.assertTrue(big.exists())

    def test_in_use_items_are_skipped(self):
        sid = "01a27360-30cc-7803-8b50-da82dd9e0b5a"
        opened, live = self.put(".cache/a/f"), self.put(f".local/state/agent-scratch/{sid}/f")
        self.clean([self.item(".cache/a"), self.item(f".local/state/agent-scratch/{sid}")],
                   yes=True, opened=[str(opened)], ps=f"codex resume {sid}")
        self.assertTrue(opened.exists() and live.exists())

    def test_shared_folder_loses_only_idle_children(self):
        sid = "01a27360-30cc-7803-8b50-da82dd9e0b5a"
        opened, live, idle = (self.put(f".local/state/agent-scratch/{n}/f") for n in ("open", sid, "idle"))
        self.clean([self.item(".local/state/agent-scratch")], yes=True, opened=[str(opened)], ps=f"codex resume {sid}")
        self.assertTrue(opened.exists() and live.exists())
        self.assertFalse(idle.exists())

    def test_broad_job_path_does_not_block_and_exact_one_does(self):
        a = self.put(".cache/a/f")
        self.clean([self.item(".cache/a")], yes=True, jobs=[self.item(".cache/a")["path"]])
        self.assertTrue(a.exists())
        self.clean([self.item(".cache/a")], yes=True, jobs=[self.home + "/.cache"])
        self.assertFalse(a.exists())

    def test_backup_cache_waits_for_the_backup(self):
        cache = self.put(".local/state/session-recovery/restic-cache/f")
        item = self.item(".local/state/session-recovery/restic-cache", "SAFE")
        self.clean([item], "SAFE", yes=True, ps="/nix/store/x/bin/restic backup")
        self.assertTrue(cache.exists())
        self.clean([item], "SAFE", yes=True)
        self.assertFalse(cache.exists())
        self.assertTrue(cache.parent.exists())

    def test_symlinks_are_removed_not_followed(self):
        outside = self.put("precious/f")
        self.put(".cache/a/f")
        os.symlink(outside.parent, f"{self.home}/.cache/a/link")
        # A protected neighbor forces the item-by-item path, which must not follow links either.
        self.clean([self.item(".cache/a")], yes=True, jobs=[f"{self.home}/.cache/a/f", f"{outside.parent}x"])
        self.assertTrue(outside.exists())
        self.assertFalse(os.path.lexists(f"{self.home}/.cache/a/link"))
        os.symlink(outside.parent, f"{self.home}/.cache/a/link")
        self.clean([self.item(".cache/a")], yes=True)
        self.assertTrue(outside.exists())

    def test_job_paths_include_shell_commands(self):
        with open(f"{self.home}/j.plist", "wb") as handle:
            plistlib.dump({"ProgramArguments": ["/bin/sh", "-c", "cd /a/b && run"], "StandardOutPath": "/c d/log"}, handle)
        self.assertLessEqual({"/a/b", "/c d/log"}, hogs.job_paths(self.home))


if __name__ == "__main__":
    unittest.main()
