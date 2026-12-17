import importlib.util
from pathlib import Path
import unittest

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


if __name__ == "__main__":
    unittest.main()
