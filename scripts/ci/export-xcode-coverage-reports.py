#!/usr/bin/env python3
"""Write the llvm-cov reports that Codecov's xcode plugin would upload.

The build job runs dependency code, so it gets no OIDC token. It exports the
reports here with the plugin's own search and command (codecov-cli
codecov_cli/plugins/xcode.py), and a job that runs no dependency code uploads
them to Codecov.
"""
import argparse
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile

sys.dont_write_bytecode = True

PREFIX = "[xcode-coverage-export]"
BUNDLE_TYPES = ("app", "framework", "xctest")


def profiles(derived_data):
    for directory, _, files in os.walk(derived_data):
        for name in files:
            if name.endswith(".profdata"):
                yield Path(directory) / name


def bundles(build_directory, bundle_type, project):
    for directory, subdirectories, _ in os.walk(build_directory):
        for name in subdirectories:
            bundle = Path(directory) / name
            if name.endswith("." + bundle_type) and project.lower() in bundle.stem.lower():
                yield bundle


def run_llvm_cov(profile, binary, report):
    """Replace the report only when llvm-cov succeeds, so a failing duplicate
    bundle never overwrites a report another copy of it produced."""
    with tempfile.NamedTemporaryFile(dir=report.parent, prefix=".coverage-", delete=False) as stream:
        temporary = Path(stream.name)
        try:
            result = subprocess.run(
                ["xcrun", "llvm-cov", "show", "-instr-profile", str(profile), str(binary)],
                stdout=stream,
            )
        except BaseException:
            temporary.unlink(missing_ok=True)
            raise
    if result.returncode != 0:
        temporary.unlink(missing_ok=True)
        return False
    os.replace(temporary, report)
    return True


def export(derived_data, project, output):
    if shutil.which("xcrun") is None:
        raise SystemExit(f"{PREFIX} ERROR: xcrun is unavailable")
    output.mkdir(parents=True, exist_ok=True)
    found_profile = False
    reports = set()
    for profile in profiles(derived_data):
        found_profile = True
        build_directory = Path(re.sub("(Build).*", "Build", str(profile.parent)))
        for bundle_type in BUNDLE_TYPES:
            for bundle in bundles(build_directory, bundle_type, project):
                binary = bundle / bundle.stem
                if not binary.is_file():
                    binary = bundle / "Contents" / "MacOS" / bundle.stem
                report = output / f"{bundle.stem}.{bundle_type}.coverage.txt".replace(" ", "")
                if run_llvm_cov(profile, binary, report):
                    reports.add(report.name)
                    print(f"{PREFIX} Wrote {report.name}")
                else:
                    print(f"{PREFIX} WARNING: llvm-cov produced no report for {binary}", file=sys.stderr)
    if not found_profile:
        raise SystemExit(f"{PREFIX} ERROR: no .profdata coverage profile under {derived_data}")
    if not reports:
        raise SystemExit(f"{PREFIX} ERROR: llvm-cov produced no coverage report for {project}")
    return sorted(reports)


def main():
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument(
        "--derived-data",
        type=Path,
        default=Path("~/Library/Developer/Xcode/DerivedData").expanduser(),
    )
    parser.add_argument("--project", required=True, help="the swift_project name Codecov's plugin filters on")
    parser.add_argument("--output", type=Path, required=True)
    arguments = parser.parse_args()
    if not arguments.project:
        parser.error("--project must not be empty")
    reports = export(arguments.derived_data, arguments.project, arguments.output)
    print(f"{PREFIX} Exported {len(reports)} coverage report(s) to {arguments.output}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
