#!/usr/bin/env python3
"""Run the app's EIP-712 sources with real crypto/hex dependencies on macOS.

Uses a temporary Swift package, without modifying app source or requiring an
app signing identity. Dependencies may be supplied as local SwiftPM checkouts.
"""
import argparse
import hashlib
import json
from pathlib import Path
import shutil
import subprocess
import tempfile

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('--shared-features', type=Path, required=True)
parser.add_argument('--crypto-swift', type=Path, required=True)
parser.add_argument('--big-int', type=Path, required=True)
parser.add_argument('--build-path', type=Path, required=True)
args = parser.parse_args()
root = Path(__file__).resolve().parent.parent
build = args.build_path.resolve()
build.mkdir(parents=True, exist_ok=True)
hashes = {}
def copy(source, target):
    target.parent.mkdir(parents=True, exist_ok=True)
    shutil.copyfile(source, target)
    hashes[str(source.resolve())] = hashlib.sha256(source.read_bytes()).hexdigest()

# Compile unmodified app sources, including the real Objective-C hex conversion.
with tempfile.TemporaryDirectory(prefix='eip712-', dir=build) as directory:
    package = Path(directory)
    source = root / 'fearless/ApplicationLayer/Services/WalletConnect/eip_mew'
    for file in source.rglob('*.swift'):
        copy(file, package / 'Sources/EIP712' / file.relative_to(source))
    shared = args.shared_features.resolve() / 'Sources'
    copy(shared / 'SSFModels/SSFModels/Data+Hex.swift', package / 'Sources/SSFModels/Data+Hex.swift')
    copy(shared / 'IrohaCrypto/Classes/Common/NSData+Hex.m', package / 'Sources/IrohaCrypto/NSData+Hex.m')
    copy(shared / 'IrohaCrypto/include/NSData+Hex.h', package / 'Sources/IrohaCrypto/include/NSData+Hex.h')
    for file in (root / 'scripts/eip712-tests').iterdir():
        copy(file, package / 'Tests/EIP712Tests' / file.name)
    package.joinpath('Package.swift').write_text('''// swift-tools-version:5.9
import PackageDescription
let package = Package(name: "EIP712Validation", platforms: [.macOS(.v12)], dependencies: [
    .package(path: CRYPTO), .package(path: BIGINT)
], targets: [
    .target(name: "IrohaCrypto", linkerSettings: [.linkedFramework("Foundation")]),
    .target(name: "SSFModels", dependencies: ["IrohaCrypto"]),
    .target(name: "EIP712", dependencies: ["SSFModels", .product(name: "CryptoSwift", package: "CryptoSwift"), .product(name: "BigInt", package: "BigInt")]),
    .testTarget(name: "EIP712Tests", dependencies: ["EIP712", .product(name: "CryptoSwift", package: "CryptoSwift")], resources: [.copy("vectors.json")])
])
'''.replace('CRYPTO', json.dumps(str(args.crypto_swift.resolve()))).replace('BIGINT', json.dumps(str(args.big_int.resolve()))))
    build.joinpath('source-hashes.json').write_text(json.dumps(hashes, indent=2) + '\n')
    result = subprocess.run(['swift', 'test', '--package-path', str(package), '--scratch-path', str(build / 'swift-build')])
    raise SystemExit(result.returncode)
