#!/usr/bin/env python3
"""The attestation of the tonapi.io key accepts a clean release only, and never shows the key."""
import contextlib
import importlib.util
import io
import json
from pathlib import Path
import subprocess
import tempfile
import unittest
import urllib.error

ROOT = Path(__file__).resolve().parent
spec = importlib.util.spec_from_file_location('attest', ROOT / 'attest-ton-service-key.py')
attest = importlib.util.module_from_spec(spec)
spec.loader.exec_module(attest)
KEY = 'MADEUP' + 'Q7' * 20  # made up for this test


class Answer:
    status = 200

    def __init__(self, url):
        self.url = url

    def geturl(self):
        return self.url

    def __enter__(self):
        return self

    def __exit__(self, *_):
        return False


class AttestationTests(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.root = Path(folder.name)
        self.repository = self.root / 'repository'
        self.git('init', '-q', str(self.repository), at=self.root)
        self.commit('code.swift', 'let answer = 42\n')
        self.configuration = self.root / 'CIKeys.generated.swift'
        self.configure(KEY)
        self.app = self.root / 'fearless.app'
        self.app.mkdir()
        (self.app / 'fearless').write_bytes(b'\0' * 9 + KEY.encode() + b'\0' * 9)
        (self.app / 'Info.plist').write_text('plist')
        self.chains = self.root / 'chains.json'
        self.list_nodes('https://tonapi.io')
        self.logs = self.root / 'logs'
        self.logs.mkdir()
        (self.logs / 'build.log').write_text('BUILD SUCCEEDED')
        self.output = self.root / 'evidence' / 'key.md'

    def git(self, *arguments, at=None):
        subprocess.run(['git', '-c', 'user.name=Test', '-c', 'user.email=test@example.org', *arguments],
                       cwd=at or self.repository, check=True, capture_output=True)

    def commit(self, name, text):
        (self.repository / name).write_text(text)
        self.git('add', name)
        self.git('commit', '-q', '-m', 'Change')

    def configure(self, key):
        self.configuration.write_text(
            'enum TonNodeApiKey {\n    static let tonApiKey: String = %s\n    static let tonApiKeyDebug: String = ""\n}\n' % json.dumps(key))

    def list_nodes(self, *urls):
        self.chains.write_text(json.dumps([{'chainId': '-239', 'nodes': [{'url': url} for url in urls]}, {'chainId': 'x'}]))

    def run_tool(self):
        shown = io.StringIO()
        with contextlib.redirect_stdout(shown), contextlib.redirect_stderr(shown):
            code = attest.main(['--configuration', str(self.configuration), '--app', str(self.app), '--chains', str(self.chains),
                                '--logs', str(self.logs), '--repository', str(self.repository), '--output', str(self.output)])
        self.assertNotIn(KEY, shown.getvalue())
        return code, shown.getvalue()

    def refuses(self, reason):
        code, shown = self.run_tool()
        self.assertEqual(code, 1, shown)
        self.assertIn(reason, shown)
        self.assertFalse(self.output.exists())

    def test_a_clean_release_is_recorded_without_the_key(self):
        code, shown = self.run_tool()
        self.assertEqual(code, 0, shown)
        report = self.output.read_text()
        self.assertNotIn(KEY, report)
        for item in ('release-provisioning', 'registry-origin', 'exposure-review'):
            self.assertIn(item, report)

    def test_a_record_is_never_replaced(self):
        self.assertEqual(self.run_tool()[0], 0)
        self.assertEqual(self.run_tool()[0], 1)

    def test_a_key_the_app_would_refuse(self):
        for key in ('', 'has a space in the middle', 'x' * 4097, 'schlüssel-schlüssel'):
            self.configure(key)
            self.refuses('visible ASCII')
        self.configure('short')
        self.refuses('too short')

    def test_a_binary_without_the_key(self):
        (self.app / 'fearless').write_bytes(b'nothing')
        self.refuses('in 0 file(s)')

    def test_the_key_in_a_second_file_of_the_app(self):
        (self.app / 'settings.json').write_text(KEY)
        self.refuses('in 2 file(s)')

    def test_other_nodes(self):
        for urls in (['https://ton.example.org'], ['https://tonapi.io', 'https://ton.example.org'], ['https://tonapi.io/'], []):
            self.list_nodes(*urls)
            self.refuses('TON mainnet')

    def test_a_key_that_was_committed_and_removed(self):
        self.commit('keys.swift', KEY)
        self.commit('keys.swift', 'gone')
        self.refuses('in Git: blob')

    def test_a_key_in_a_commit_that_was_amended_away(self):
        self.commit('other.swift', KEY)
        (self.repository / 'other.swift').write_text('gone')
        self.git('add', 'other.swift')
        self.git('commit', '-q', '--amend', '-m', 'Change')
        self.refuses('in Git: blob')

    def test_a_key_in_a_log(self):
        (self.logs / 'late.log').write_bytes(b'x' * (attest.CHUNK - 7) + KEY.encode())
        self.refuses('in a log')

    def test_the_service_must_accept_the_key_at_its_own_address(self):
        key = KEY.encode()

        def refuse(request, timeout):
            raise urllib.error.HTTPError(request.full_url, 401, 'illegal', {}, None)
        self.assertEqual(attest.service_status(key, lambda request, timeout: Answer('https://tonapi.io/v2/status')), 200)
        self.assertEqual(attest.service_status(key, lambda request, timeout: Answer('https://elsewhere.example/v2/status')), 0)
        self.assertEqual(attest.service_status(key, refuse), 401)


if __name__ == '__main__':
    unittest.main()
