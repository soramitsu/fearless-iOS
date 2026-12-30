#!/usr/bin/env python3
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

sys.dont_write_bytecode = True
SCRIPT = Path(__file__).resolve().with_name('ci') / 'export-xcode-coverage-reports.py'
FAKE_XCRUN = '''#!/usr/bin/env python3
import os
import sys
from pathlib import Path
arguments = sys.argv[1:]
with open(os.environ['FAKE_XCRUN_LOG'], 'a') as log:
    log.write('\\t'.join(arguments) + '\\n')
binary = Path(arguments[-1])
if arguments[:3] == ['llvm-cov', 'show', '-instr-profile'] and len(arguments) == 5 \\
        and binary.is_file() and binary.read_text().startswith('instrumented'):
    sys.stdout.write(f'{binary}:\\n    1|      1|{binary.read_text()}\\n')
    sys.exit(0)
sys.stderr.write(f"error: failed to load coverage: '{binary}': no coverage data found\\n")
sys.exit(1)
'''


class ExportXcodeCoverageReportsTests(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory(prefix='fearless-coverage-export-')
        self.addCleanup(directory.cleanup)
        self.root = Path(directory.name)
        self.derived_data = self.root / 'DerivedData'
        self.output = self.root / 'reports'
        self.log = self.root / 'xcrun.log'
        tools = self.root / 'bin'
        tools.mkdir()
        (tools / 'xcrun').write_text(FAKE_XCRUN)
        (tools / 'xcrun').chmod(0o755)
        self.environment = os.environ | {'PATH': f'{tools}:{os.environ["PATH"]}', 'FAKE_XCRUN_LOG': str(self.log)}

    def build(self, project='fearless-abc'):
        return self.derived_data / project / 'Build'

    def write(self, path, text):
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(text)

    def profile(self, build):
        profile = build / 'ProfileData/0A1B2C3D/Coverage.profdata'
        self.write(profile, 'profile')
        return profile

    def run_export(self):
        return subprocess.run(
            [sys.executable, str(SCRIPT), '--derived-data', str(self.derived_data),
             '--project', 'fearless', '--output', str(self.output)],
            env=self.environment, text=True, capture_output=True)

    def invocations(self):
        return [line.split('\t') for line in self.log.read_text().splitlines()] if self.log.exists() else []

    def test_reports_match_the_codecov_plugin_selection_and_names(self):
        build = self.build()
        profile = self.profile(build)
        products = build / 'Products/Debug-iphonesimulator'
        # The Debug app is a stub without coverage, as on CI; the hosted test
        # bundle inside it carries the coverage.
        self.write(products / 'fearless.app/fearless', 'stub')
        self.write(products / 'fearless.app/PlugIns/fearlessTests.xctest/fearlessTests', 'instrumented tests')
        (products / 'fearlessTests.xctest').mkdir(parents=True)
        self.write(products / 'Pods_fearlessTests.framework/Pods_fearlessTests', 'stub')
        self.write(products / 'Fearless Widget.app/Fearless Widget', 'instrumented widget')
        self.write(products / 'FearlessMac.app/Contents/MacOS/FearlessMac', 'instrumented mac')
        self.write(products / 'Kingfisher.framework/Kingfisher', 'instrumented dependency')

        result = self.run_export()

        self.assertEqual(0, result.returncode, result.stdout + result.stderr)
        self.assertEqual(
            ['FearlessMac.app.coverage.txt', 'FearlessWidget.app.coverage.txt', 'fearlessTests.xctest.coverage.txt'],
            sorted(path.name for path in self.output.iterdir()))
        self.assertIn('instrumented tests', (self.output / 'fearlessTests.xctest.coverage.txt').read_text())
        invoked = self.invocations()
        for arguments in invoked:
            self.assertEqual(['llvm-cov', 'show', '-instr-profile', str(profile)], arguments[:4])
        binaries = {Path(arguments[4]).relative_to(products).as_posix() for arguments in invoked}
        self.assertEqual({
            'fearless.app/fearless',
            'fearless.app/PlugIns/fearlessTests.xctest/fearlessTests',
            'fearlessTests.xctest/Contents/MacOS/fearlessTests',
            'Pods_fearlessTests.framework/Pods_fearlessTests',
            'Fearless Widget.app/Fearless Widget',
            'FearlessMac.app/Contents/MacOS/FearlessMac',
        }, binaries)

    def test_failing_copy_of_a_bundle_never_replaces_a_written_report(self):
        build = self.build()
        self.profile(build)
        products = build / 'Products/Debug-iphonesimulator'
        self.write(products / 'fearlessTests.xctest/fearlessTests', 'instrumented top-level tests')
        self.write(products / 'fearless.app/PlugIns/fearlessTests.xctest/fearlessTests', 'stub')

        result = self.run_export()

        self.assertEqual(0, result.returncode, result.stdout + result.stderr)
        self.assertIn('instrumented top-level tests', (self.output / 'fearlessTests.xctest.coverage.txt').read_text())
        self.assertEqual([], [path.name for path in self.output.iterdir() if path.name.startswith('.')])

    def test_missing_profile_fails_closed(self):
        self.write(self.build() / 'Products/Debug-iphonesimulator/fearlessTests.xctest/fearlessTests', 'instrumented')

        result = self.run_export()

        self.assertNotEqual(0, result.returncode)
        self.assertIn('no .profdata coverage profile', result.stderr)
        self.assertEqual([], self.invocations())

    def test_no_successful_report_fails_closed(self):
        build = self.build()
        self.profile(build)
        self.write(build / 'Products/Debug-iphonesimulator/fearless.app/fearless', 'stub')

        result = self.run_export()

        self.assertNotEqual(0, result.returncode)
        self.assertIn('produced no coverage report', result.stderr)
        self.assertEqual([], list(self.output.iterdir()))


if __name__ == '__main__':
    unittest.main()
