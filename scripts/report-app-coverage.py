#!/usr/bin/env python3
"""Report Xcode coverage for the complete app, retaining raw/generated totals."""
import argparse
import hashlib
import json
from pathlib import Path


def ratio(covered, total):
    return 100 * covered / total if total else None


def summarize(report, repository, compiler_sources=None):
    repository = Path(repository).resolve()
    app = next(target for target in report["targets"] if target["name"] == "fearless.app")
    production = []
    generated = []
    for source in app["files"]:
        path = Path(source["path"]).resolve()
        entry = {
            "path": str(path.relative_to(repository)),
            "covered_lines": source["coveredLines"],
            "executable_lines": source["executableLines"],
        }
        if path == repository / "R.generated.swift":
            entry["reason"] = "R.swift-generated resource accessors; raw app target totals retain these lines."
            generated.append(entry)
        elif path.is_relative_to(repository / "fearless"):
            production.append(entry)
        else:
            raise ValueError(f"Unreviewed file in app target: {path}")
    covered = sum(source["covered_lines"] for source in production)
    executable = sum(source["executable_lines"] for source in production)
    represented = {source["path"] for source in production}
    inventory = []
    for path in sorted((repository / "fearless").rglob("*")):
        if path.suffix not in {".swift", ".m", ".mm", ".c", ".cc", ".cpp", ".h"} or not path.is_file():
            continue
        relative = str(path.relative_to(repository))
        inventory.append({
            "path": relative,
            "sha256": hashlib.sha256(path.read_bytes()).hexdigest(),
            "has_coverage_mapping": relative in represented,
            "included_in_swift_compilation": None if compiler_sources is None else str(path.resolve()) in compiler_sources,
        })
    return {
        "metric": "Executable line coverage from Xcode; all app-authored modules included.",
        "app_authored": {
            "covered_lines": covered,
            "executable_lines": executable,
            "line_percent": ratio(covered, executable),
            "branch_percent": None,
            "branch_note": "xccov does not expose branch counters; do not infer branch coverage from line coverage.",
            "represented_source_files": len(production),
        },
        "raw_app_target": {
            "covered_lines": app["coveredLines"],
            "executable_lines": app["executableLines"],
            "line_percent": ratio(app["coveredLines"], app["executableLines"]),
        },
        "generated_exclusions": generated,
        "production_files": production,
        "source_inventory": inventory,
        "unrepresented_sources": [item["path"] for item in inventory if not item["has_coverage_mapping"]],
        "inventory_note": "All sources remain listed. Files with no executable mapping include declarations and files absent from the target; compiler membership distinguishes them when supplied.",
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("report", type=Path, help="JSON from xcrun xccov view --report --json RESULT.xcresult")
    parser.add_argument("--repository", type=Path, default=Path(__file__).resolve().parent.parent)
    parser.add_argument("--output", required=True, type=Path)
    parser.add_argument("--minimum", type=float, default=80)
    parser.add_argument("--compiler-source-list", type=Path, help="arm64 fearless.SwiftFileList from this build")
    arguments = parser.parse_args()
    compiler_sources = set(arguments.compiler_source_list.read_text().splitlines()) if arguments.compiler_source_list else None
    result = summarize(json.loads(arguments.report.read_text()), arguments.repository, compiler_sources)
    percent = result["app_authored"]["line_percent"]
    result["gate"] = {"minimum_line_percent": arguments.minimum, "passed": percent is not None and percent >= arguments.minimum}
    arguments.output.parent.mkdir(parents=True, exist_ok=True)
    arguments.output.write_text(json.dumps(result, indent=2) + "\n")
    print(json.dumps({"app_authored": result["app_authored"], "raw_app_target": result["raw_app_target"], "gate": result["gate"]}))
    return 0 if result["gate"]["passed"] else 1


if __name__ == "__main__":
    raise SystemExit(main())
