#!/usr/bin/env python3
"""Inject Google identity into the built product only; never edit app sources."""
import argparse
import importlib.util
import os
from pathlib import Path
import plistlib
import re
import stat
import sys
import tempfile

sys.dont_write_bytecode = True

spec = importlib.util.spec_from_file_location('service_audit', Path(__file__).with_name('audit-ios-release-service-configuration.py'))
audit = importlib.util.module_from_spec(spec)
spec.loader.exec_module(audit)

# In priority order: explicit names first, then the legacy keys-file names.
CLIENT_KEYS = ('GOOGLE_CLIENT_ID', 'FEARLESS_GOOGLE_TOKEN', 'google_client_id')
SCHEME_KEYS = ('GOOGLE_URL_SCHEME', 'FEARLESS_GOOGLE_URL_SCHEME', 'google_url_scheme')
KEYS_FILE_LIMIT = 64 * 1024
ASSIGNMENT = re.compile(r'(?:export[ \t]+)?([A-Za-z_][A-Za-z0-9_]*)=(.*)')
# A '#' after whitespace starts a shell comment; one inside quotes is cut too,
# which leaves an unterminated literal that is rejected rather than misread.
TRAILING_COMMENT = re.compile(r'[ \t]+#.*$')
UNQUOTED_LITERAL = re.compile(r'[A-Za-z0-9_.:/@+,=%-]*')


def keys_file_literal(value):
    if len(value) >= 2 and value[0] == value[-1] == "'" and "'" not in value[1:-1]:
        return value[1:-1]
    if len(value) >= 2 and value[0] == value[-1] == '"' and not any(char in value[1:-1] for char in '"\\$`'):
        return value[1:-1]
    if UNQUOTED_LITERAL.fullmatch(value):
        return value
    raise audit.AuditFailure('Google keys file values must be plain literals')


def read_keys_file(path):
    """Read the FearlessKeys pod's google-keys.txt as data instead of sourcing it.

    The file holds shell-style KEY=VALUE lines, optionally exported or quoted.
    Only the Google settings inject() reads are kept; a line that is not an
    assignment, or a kept value the shell would expand, fails closed.
    """
    if path is None or (not path.exists() and not path.is_symlink()):
        return {}
    data = audit.read_file(path, 'Google keys file')
    if len(data) > KEYS_FILE_LIMIT:
        raise audit.AuditFailure('Google keys file is too large')
    values = {}
    for line in data.decode('utf-8').splitlines():
        line = line.strip()
        if not line or line.startswith('#'):
            continue
        assignment = ASSIGNMENT.fullmatch(line)
        if assignment is None:
            raise audit.AuditFailure('Google keys file may contain only KEY=VALUE lines')
        name, value = assignment.groups()
        if name not in CLIENT_KEYS + SCHEME_KEYS:
            continue
        if name in values:
            raise audit.AuditFailure('Google keys file repeats a Google setting')
        values[name] = keys_file_literal(TRAILING_COMMENT.sub('', value))
    return values


def inject(environment, keys_file=None):
    # Settings in the environment, including the ones env-vars.sh exports, win
    # over the same names in the pod's keys file.
    settings = read_keys_file(keys_file)
    settings.update({key: environment[key] for key in CLIENT_KEYS + SCHEME_KEYS if environment.get(key)})
    client = next((settings[key] for key in CLIENT_KEYS if settings.get(key)), '')
    scheme = next((settings[key] for key in SCHEME_KEYS if settings.get(key)), '')
    is_release_archive = environment.get('CONFIGURATION') == 'Release' and environment.get('ACTION') == 'install'
    if not client and not scheme and not is_release_archive:
        return False
    audit.validate_google_identity(client, scheme)
    # Archives install the app under TARGET_BUILD_DIR. BUILT_PRODUCTS_DIR can
    # contain only an app symlink pointing outside that directory.
    built = Path(environment.get('TARGET_BUILD_DIR') or environment['BUILT_PRODUCTS_DIR']).resolve(strict=True)
    relative = Path(environment['INFOPLIST_PATH'])
    if relative.is_absolute() or '..' in relative.parts:
        raise audit.AuditFailure('built Info.plist path must be inside the built products directory')
    path = built / relative
    if not path.resolve(strict=True).is_relative_to(built):
        raise audit.AuditFailure('built Info.plist resolves outside the built products directory')
    data = audit.read_file(path, 'built Info.plist')
    info = plistlib.loads(data)
    entries = info.get('CFBundleURLTypes', [])
    for entry in entries:
        entry['CFBundleURLSchemes'] = [item for item in entry.get('CFBundleURLSchemes', [])
                                      if not item.startswith('com.googleusercontent.apps.')]
    entries = [entry for entry in entries if entry.get('CFBundleURLSchemes')]
    entries.append({'CFBundleTypeRole': 'Editor', 'CFBundleURLName': 'Google Sign-In', 'CFBundleURLSchemes': [scheme]})
    info['CFBundleURLTypes'] = entries
    info['GIDClientID'] = client
    updated = plistlib.dumps(info, fmt=plistlib.FMT_BINARY if data.startswith(b'bplist') else plistlib.FMT_XML)
    audit.validate_built_plist(updated, scheme)
    temp_path = None
    try:
        with tempfile.NamedTemporaryFile(dir=path.parent, delete=False) as stream:
            temp_path = Path(stream.name)
            os.chmod(temp_path, stat.S_IMODE(path.stat().st_mode))
            stream.write(updated)
        os.replace(temp_path, path)
        temp_path = None
    finally:
        if temp_path is not None:
            temp_path.unlink(missing_ok=True)
    return True


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--keys-file', type=Path, help="the FearlessKeys pod's google-keys.txt, read as data")
    arguments = parser.parse_args()
    try:
        changed = inject(os.environ, arguments.keys_file)
        print('[ios-google-configuration] ' + ('Injected validated Google identity into the built app' if changed else 'No Google settings supplied for this non-Release build'))
        return 0
    except (audit.AuditFailure, OSError, ValueError, TypeError, KeyError, AttributeError, plistlib.InvalidFileException):
        print('[ios-google-configuration] FAIL: missing or invalid Google configuration/built plist; no setting values logged', file=sys.stderr)
        return 1


if __name__ == '__main__':
    sys.exit(main())
