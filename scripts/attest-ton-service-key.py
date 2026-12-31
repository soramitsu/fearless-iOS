#!/usr/bin/env python3
"""Attest the tonapi.io key of one release build, without printing it.

The key is read from the build's generated configuration and stays in this process: it is never an argument of
another program, never written, and appears in the report only as a length and a SHA-256 digest.

  python3 scripts/attest-ton-service-key.py \\
    --configuration <build copy>/fearless/CIKeys.generated.swift \\
    --app <archive>/Products/Applications/fearless.app \\
    --chains <chain list the release downloads>.json \\
    --logs <folder of the build's logs> --check-service \\
    --output docs/evidence/ton-service-key-<version>.md
"""
import argparse
import datetime
import hashlib
import json
from pathlib import Path
import re
import subprocess
import sys
import urllib.error
import urllib.request

ORIGIN = 'https://tonapi.io'
FIELD = re.compile(r'enum TonNodeApiKey \{(.*?)\n\}', re.DOTALL)
VALUE = re.compile(r'static (?:let|var) tonApiKey: String = ("(?:[^"\\]|\\.)*")')
CHUNK = 1 << 20


class Refused(Exception):
    """Holds only text that says nothing about the key."""


def read_key(configuration):
    block = FIELD.search(configuration.read_text(encoding='utf-8'))
    value = VALUE.search(block[1]) if block else None
    if value is None:
        raise Refused('the configuration has no TonNodeApiKey.tonApiKey')
    key = json.loads(value[1])
    if not 1 <= len(key) <= 4096 or not all(0x21 <= ord(character) <= 0x7E for character in key):
        raise Refused('the key is not nonempty visible ASCII of at most 4096 bytes')
    if len(key) < 16:
        raise Refused('the key is too short to be told apart from ordinary text')
    return key.encode('ascii')


def holds(stream, key):
    tail = b''
    while chunk := stream.read(CHUNK):
        if key in tail + chunk:
            return True
        tail = (tail + chunk)[-len(key):]
    return False


def files_with(root, key):
    found, read = [], 0
    for path in sorted(root.rglob('*') if root.is_dir() else [root]):
        if path.is_file() and not path.is_symlink():
            read += 1
            with path.open('rb') as stream:
                if holds(stream, key):
                    found.append(path)
    return found, read


def objects_with(repository, key):
    """Every object Git still holds, reachable or not, so a commit that was amended away counts too."""
    reader = subprocess.Popen(
        ['git', '-C', str(repository), 'cat-file', '--batch-all-objects', '--batch', '--unordered'], stdout=subprocess.PIPE)
    found, read = [], 0
    while header := reader.stdout.readline():
        name, kind, size = header.split()
        data = reader.stdout.read(int(size))
        reader.stdout.read(1)
        read += 1
        if key in data:
            found.append(f'{kind.decode()} {name.decode()}')
    if reader.wait() != 0 or read == 0:
        raise Refused('the Git objects could not be read')
    return found, read


def ton_nodes(chains):
    listed = json.loads(chains.read_text(encoding='utf-8'))
    nodes = [node['url'] for chain in listed if str(chain.get('chainId')) == '-239' for node in chain.get('nodes', [])]
    if not nodes:
        raise Refused('the chain list has no TON mainnet node')
    return nodes


def service_status(key, opener=urllib.request.urlopen):
    request = urllib.request.Request(ORIGIN + '/v2/status', headers={'Authorization': 'Bearer ' + key.decode()})
    try:
        with opener(request, timeout=20) as answer:
            return answer.status if answer.geturl().startswith(ORIGIN + '/') else 0
    except urllib.error.HTTPError as error:
        return error.code


def sha256(path):
    digest = hashlib.sha256()
    with path.open('rb') as stream:
        while chunk := stream.read(CHUNK):
            digest.update(chunk)
    return digest.hexdigest()


def attest(options, opener=urllib.request.urlopen):
    key = read_key(options.configuration)
    shipped, _ = files_with(options.app, key)
    binary = options.app / options.app.stem
    if shipped != [binary]:
        raise Refused(f'the key must be in {binary.name} and in no other file of the app; it is in {len(shipped)} file(s)')
    if options.check_service and (status := service_status(key, opener)) != 200:
        raise Refused(f'tonapi.io answered {status} to the key')
    nodes = ton_nodes(options.chains)
    if nodes != [ORIGIN]:
        raise Refused('the chain list must name exactly ' + ORIGIN + ' for TON mainnet')
    leaked, objects = objects_with(options.repository, key)
    if leaked:
        raise Refused('the key is in Git: ' + ', '.join(leaked[:5]))
    logs = 0
    for folder in options.logs:
        leaked, read = files_with(folder, key)
        logs += read
        if leaked:
            raise Refused('the key is in a log: ' + ', '.join(str(path) for path in leaked[:5]))
    head = subprocess.check_output(['git', '-C', str(options.repository), 'rev-parse', 'HEAD'], text=True).strip()
    checked = 'accepted by tonapi.io (`/v2/status`, HTTP 200)' if options.check_service else 'not tried at tonapi.io'
    return f'''# tonapi.io key of one iOS release

Recorded {options.date} by `scripts/attest-ton-service-key.py`. The key itself is nowhere in this file.

- Source commit: `{head}`
- Release binary: `{binary.name}`, SHA-256 `{sha256(binary)}`
- **release-provisioning**: the binary holds a key of {len(key)} visible ASCII bytes, SHA-256 `{hashlib.sha256(key).hexdigest()}`; {checked}
- **registry-origin**: the chain list (SHA-256 `{sha256(options.chains)}`) names `{ORIGIN}` and no other node for TON mainnet
- **exposure-review**: the key is in none of {objects} Git objects and {logs} log files, and in no other file of the app
'''


def main(arguments=None):
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    for name in ('configuration', 'app', 'chains', 'output'):
        parser.add_argument('--' + name, type=Path, required=True)
    parser.add_argument('--logs', type=Path, action='append', required=True)
    parser.add_argument('--repository', type=Path, default=Path(__file__).resolve().parent.parent)
    parser.add_argument('--check-service', action='store_true')
    parser.add_argument('--date', default=datetime.date.today().isoformat())
    options = parser.parse_args(arguments)
    try:
        for path in [options.configuration, options.app, options.chains, *options.logs]:
            if not path.exists():
                raise Refused(f'{path} does not exist')
        report = attest(options)
        options.output.parent.mkdir(parents=True, exist_ok=True)
        with options.output.open('x', encoding='utf-8') as file:
            file.write(report)
    except (Refused, OSError, ValueError) as error:
        # A parser's message can quote what it read: only this script's own words are printed.
        print('[ton-service-key] refused:', error if isinstance(error, Refused) else type(error).__name__, file=sys.stderr)
        return 1
    print(f'[ton-service-key] recorded {options.output}')
    return 0


if __name__ == '__main__':
    sys.exit(main())
