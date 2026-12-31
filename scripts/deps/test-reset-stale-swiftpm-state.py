#!/usr/bin/env python3
import importlib.util
import json
from pathlib import Path
import tempfile
import unittest

spec = importlib.util.spec_from_file_location("state_reset", Path(__file__).with_name("reset-stale-swiftpm-state.py"))
module = importlib.util.module_from_spec(spec)
spec.loader.exec_module(module)


class SwiftPMStateTests(unittest.TestCase):
    def test_valid_artifact_preserves_state_and_artifact(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            artifact = root / "Library.xcframework"
            artifact.mkdir()
            state = root / "workspace-state.json"
            state.write_text(json.dumps({"object": {"artifacts": [{"path": str(artifact)}]}}))
            self.assertFalse(module.reset_stale_state(state))
            self.assertTrue(state.exists())
            self.assertTrue(artifact.is_dir())

    def test_missing_moved_artifact_only_removes_generated_state(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            source = root / "Package.swift"
            source.write_text("source must survive")
            state = root / "workspace-state.json"
            state.write_text(json.dumps({"object": {"artifacts": [{"path": str(root / "old-checkout/Library.xcframework")}]}}))
            self.assertTrue(module.reset_stale_state(state))
            self.assertFalse(state.exists())
            self.assertEqual(source.read_text(), "source must survive")

    def test_malformed_state_is_regenerated(self):
        with tempfile.TemporaryDirectory() as directory:
            state = Path(directory) / "workspace-state.json"
            state.write_text("not JSON")
            self.assertTrue(module.reset_stale_state(state))
            self.assertFalse(state.exists())

    def test_absent_state_needs_no_action(self):
        with tempfile.TemporaryDirectory() as directory:
            self.assertFalse(module.reset_stale_state(Path(directory) / "workspace-state.json"))


if __name__ == "__main__":
    unittest.main()
