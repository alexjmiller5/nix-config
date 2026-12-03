"""Space moves preserve running terminals and reject stale/cross-host targets."""
import importlib.util
import unittest
from pathlib import Path
from unittest.mock import patch
import copy

spec = importlib.util.spec_from_file_location("native", Path(__file__).resolve().parents[1] / "scripts/herdr-native.py")
n = importlib.util.module_from_spec(spec)
spec.loader.exec_module(n)


class SpaceTests(unittest.TestCase):
    def test_duplicate_names_preserve_space_ids_tabs_and_existing_suffixes(self):
        home = str(Path.home())
        spaces = [
            {"id": "first", "name": "", "folder": home, "tabs": [{"id": "t1"}]},
            {"id": "second", "name": " home ", "tabs": [{"id": "t2"}]},
            {"id": "third", "name": "Home (2)", "tabs": []},
            {"id": "fourth", "name": "~", "tabs": []},
        ]
        document = {"version": 12, "value": {"spaces": spaces}}
        with patch.object(n, "rpc", return_value=document) as rpc, patch.object(n, "live_records", return_value=[]), patch.object(n, "load", return_value=[]), patch.object(n, "save"):
            n.core_titles(Path("unused"))
            self.assertEqual(rpc.call_args.kwargs["version"], 12)
            self.assertEqual(rpc.call_args.kwargs["value"]["spaces"], [
                {"id": "first", "name": "", "folder": home, "tabs": [{"id": "t1"}]},
                {"id": "second", "name": "Home (3)", "tabs": [{"id": "t2"}]},
                {"id": "third", "name": "Home (2)", "tabs": []},
                {"id": "fourth", "name": "Home (4)", "tabs": []},
            ])
            rpc.reset_mock()
            n.core_titles(Path("unused"))
            self.assertEqual([call.args[0] for call in rpc.call_args_list], ["doc.get"])

    def test_move_preserves_entire_split_and_uses_document_version(self):
        tab = {"id": "tab", "root": {"children": [{"content": {"terminal": "t1"}}, {"content": {"terminal": "t2"}}]}}
        document = {"version": 8, "value": {"spaces": [{"id": "a", "tabs": [tab]}, {"id": "b", "tabs": []}]}}
        world = {"spaces": [{"id": "mini/a", "machine": "mini", "tabs": [{"id": "mini/tab"}]}, {"id": "mini/b", "machine": "mini", "tabs": []}]}
        with patch.object(n, "app", return_value=world), patch.object(n, "rpc", return_value=copy.deepcopy(document)) as rpc:
            n.move_tab("mini/tab", "mini/b")
        args = rpc.call_args.kwargs
        self.assertEqual(args["version"], 8)
        self.assertEqual(args["on"], "mini")
        self.assertEqual(args["value"]["spaces"][0]["tabs"], [])
        self.assertEqual(args["value"]["spaces"][1]["tabs"], [tab])

    def test_group_drop_preserves_order_at_target_position(self):
        tabs = [{"id": id} for id in ("a1", "a2", "a3")]
        target_tabs = [{"id": "b1"}, {"id": "b2"}]
        world = {"spaces": [{"id": "a", "tabs": tabs}, {"id": "b", "tabs": target_tabs}]}
        with patch.object(n, "app", return_value=world), patch.object(
            n, "rpc", return_value={"version": 3, "value": copy.deepcopy(world)}
        ) as rpc:
            n.move_tabs(["a3", "a1"], "b", before="b2")
        spaces = rpc.call_args.kwargs["value"]["spaces"]
        self.assertEqual([t["id"] for t in spaces[0]["tabs"]], ["a2"])
        self.assertEqual([t["id"] for t in spaces[1]["tabs"]], ["b1", "a1", "a3", "b2"])

    def test_same_space_drop_updates_once_and_keeps_the_group_in_order(self):
        tabs = [{"id": id} for id in ("a", "b", "c", "d")]
        world = {"spaces": [{"id": "space", "tabs": tabs}]}
        with patch.object(n, "app", return_value=world), patch.object(
            n, "rpc", return_value={"version": 3, "value": copy.deepcopy(world)}
        ) as rpc:
            n.move_tabs(["c", "a"], "space", before="d", source_space="space")
        self.assertEqual(rpc.call_count, 2)
        self.assertEqual(rpc.call_args.kwargs["version"], 3)
        ordered = rpc.call_args.kwargs["value"]["spaces"][0]["tabs"]
        self.assertEqual([tab["id"] for tab in ordered], ["b", "a", "c", "d"])

    def test_same_space_drops_reject_stale_positions_and_skip_no_ops(self):
        world = {"spaces": [{"id": "space", "tabs": [{"id": "a"}, {"id": "b"}]}]}
        with patch.object(n, "app", return_value=world), patch.object(
            n, "rpc", return_value={"version": 3, "value": copy.deepcopy(world)}
        ) as rpc:
            n.move_tabs(["b"], "space")
            with self.assertRaisesRegex(ValueError, "drop position changed"):
                n.move_tabs(["b"], "space", before="gone")
        self.assertEqual([call.args[0] for call in rpc.call_args_list], ["doc.get", "doc.get"])

    def test_cross_machine_move_is_rejected_before_writing(self):
        world = {"spaces": [{"id": "a", "machine": None, "tabs": [{"id": "tab"}]}, {"id": "mini/b", "machine": "mini", "tabs": []}]}
        with patch.object(n, "app", return_value=world), patch.object(n, "rpc") as rpc:
            with self.assertRaisesRegex(ValueError, "same machine"):
                n.move_tab("tab", "mini/b")
            rpc.assert_not_called()

    def test_missing_target_does_not_write(self):
        with patch.object(n, "app", return_value={"spaces": []}), patch.object(n, "rpc") as rpc:
            with self.assertRaises(ValueError):
                n.move_tab("gone", "gone")
            rpc.assert_not_called()

    def test_new_space_uses_selected_machine_and_prompts_for_name(self):
        with patch.object(n, "app", side_effect=[{"spaces": [{"active": True, "machine": "mini"}]}, {"space": "mini/new"}, {}]) as app:
            n.new_space()
        self.assertEqual(app.call_args_list[1].args, ("space.new",))
        self.assertEqual(app.call_args_list[1].kwargs, {"machine": "mini", "folder": "", "name": "New Space"})
        self.assertEqual(app.call_args_list[2].kwargs, {"id": "mini/new"})


if __name__ == "__main__":
    unittest.main()
