#!/usr/bin/env python3
import importlib.util
from pathlib import Path
import tempfile
import unittest

spec = importlib.util.spec_from_file_location("coverage_report", Path(__file__).with_name("report-app-coverage.py"))
module = importlib.util.module_from_spec(spec)
spec.loader.exec_module(module)


class CoverageReportTests(unittest.TestCase):
    def test_all_app_modules_including_zero_hit_ui_remain_in_denominator(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary).resolve()
            sources = ["fearless/Modules/Screen.swift", "fearless/Common/Logic.swift", "R.generated.swift"]
            for source in sources + ["fearless/Protocol.swift"]:
                path = root / source
                path.parent.mkdir(parents=True, exist_ok=True)
                path.write_text("// fixture\n")
            report = {"targets": [{"name": "fearless.app", "coveredLines": 105, "executableLines": 120,
                "files": [{"path": str(root / source), "coveredLines": covered, "executableLines": total}
                          for source, covered, total in zip(sources, [0, 5, 100], [10, 10, 100])]}]}
            result = module.summarize(report, root, {str(root / "fearless/Modules/Screen.swift"), str(root / "fearless/Common/Logic.swift")})
            self.assertEqual(result["app_authored"]["covered_lines"], 5)
            self.assertEqual(result["app_authored"]["executable_lines"], 20)
            self.assertEqual(result["app_authored"]["line_percent"], 25)
            self.assertEqual(result["raw_app_target"]["covered_lines"], 105)
            self.assertEqual(result["unrepresented_sources"], ["fearless/Protocol.swift"])
            self.assertIsNone(result["app_authored"]["branch_percent"])
            self.assertEqual(len(result["source_inventory"]), 3)
            self.assertFalse(next(x for x in result["source_inventory"] if x["path"] == "fearless/Protocol.swift")["included_in_swift_compilation"])
            self.assertEqual(len(result["generated_exclusions"]), 1)

    def test_unknown_app_target_source_fails_instead_of_shrinking_denominator(self):
        with tempfile.TemporaryDirectory() as temporary:
            report = {"targets": [{"name": "fearless.app", "coveredLines": 0, "executableLines": 10,
                "files": [{"path": str(Path(temporary) / "Other/Feature.swift"),
                           "coveredLines": 0, "executableLines": 10}]}]}
            with self.assertRaisesRegex(ValueError, "Unreviewed file"):
                module.summarize(report, temporary)

    def test_empty_denominator_does_not_claim_full_coverage(self):
        report = {"targets": [{"name": "fearless.app", "coveredLines": 0, "executableLines": 0, "files": []}]}
        with tempfile.TemporaryDirectory() as temporary:
            self.assertIsNone(module.summarize(report, temporary)["app_authored"]["line_percent"])


if __name__ == "__main__":
    unittest.main()
