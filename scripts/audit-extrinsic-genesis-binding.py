#!/usr/bin/env python3
"""Every extrinsic service of the wallet signs against the catalog id of the chain it is built for.

`ExtrinsicService` and `ExtrinsicOperationFactory` require `expectedGenesisHash:`, so the compiler
rejects a site that forgets it. This audit checks what the compiler cannot: that the hash names the
same chain as `chainFormat:`, i.e. `chainFormat: X.chainFormat` goes with
`expectedGenesisHash: X.chainId`, and that a site whose format comes from an account response
(`accountItem.chainFormat()`) names its chain explicitly. Only files that are part of the app's
Sources build phase are looked at.

usage: audit-extrinsic-genesis-binding.py [repository root]
"""
import re
import sys
from pathlib import Path

CONSTRUCTORS = re.compile(r"(?<![A-Za-z0-9_])(?:SSFExtrinsicKit\.)?(ExtrinsicService|ExtrinsicOperationFactory)\(")
DEFINITIONS = {
    "fearless/Common/Services/ExtrinsicService/ExtrinsicService.swift",
    "fearless/Common/Services/ExtrinsicService/ExtrinsicOperationFactory.swift",
}


def call_arguments(source, start):
    """The text between the parentheses of the call whose `(` is at start - 1."""
    depth = 1
    index = start
    while index < len(source):
        if source[index] == "(":
            depth += 1
        elif source[index] == ")":
            depth -= 1
            if depth == 0:
                return source[start:index]
        index += 1
    raise ValueError("unbalanced parentheses")


def argument(arguments, label):
    match = re.search(r"(?m)^\s*" + label + r":\s*([^\n]*?),?\s*$", arguments)
    return match.group(1).strip() if match else None


def chain_of_format(expression):
    """`chainAsset.chain` for `chainAsset.chain.chainFormat.asSfCrypto()`; None for account formats."""
    match = re.fullmatch(r"(.+?)\.chainFormat(?:\.asSfCrypto\(\))?", expression)
    return match.group(1).removeprefix("self.") if match else None


def construction_sites(source):
    for match in CONSTRUCTORS.finditer(source):
        arguments = call_arguments(source, match.end())
        if "chainFormat:" in arguments and "engine:" in arguments:
            yield source.count("\n", 0, match.start()) + 1, arguments


def audit_source(name, source):
    problems = []
    for line, arguments in construction_sites(source):
        expected = argument(arguments, "expectedGenesisHash")
        if expected is None:
            problems.append(f"{name}:{line}: no expectedGenesisHash")
            continue
        chain_format = argument(arguments, "chainFormat")
        chain = chain_of_format(chain_format)
        hash_chain = re.fullmatch(r"(.+)\.chainId", expected)
        if hash_chain is None:
            problems.append(f"{name}:{line}: expectedGenesisHash must be a catalog chain id, not {expected}")
        elif chain is not None and hash_chain.group(1).removeprefix("self.") != chain:
            problems.append(f"{name}:{line}: chainFormat is {chain_format} but expectedGenesisHash is {expected}")
        elif chain is None and not hash_chain.group(1).removeprefix("self.").endswith("chain"):
            problems.append(f"{name}:{line}: chainFormat is {chain_format}; expectedGenesisHash {expected} must name a chain")
    return problems


def compiled_sources(root):
    project = (root / "fearless.xcodeproj/project.pbxproj").read_text()
    for path in sorted((root / "fearless").rglob("*.swift")):
        relative = str(path.relative_to(root))
        if relative in DEFINITIONS:
            continue
        if f"{path.name} in Sources" not in project:
            continue
        yield relative, path


def main(root):
    root = Path(root)
    problems, sites = [], 0
    for relative, path in compiled_sources(root):
        source = path.read_text()
        if not CONSTRUCTORS.search(source):
            continue
        sites += sum(1 for _ in construction_sites(source))
        problems.extend(audit_source(relative, source))
    for problem in problems:
        print(problem, file=sys.stderr)
    if problems:
        print(f"[extrinsic-genesis-binding] {len(problems)} problem(s)", file=sys.stderr)
        return 1
    print(f"[extrinsic-genesis-binding] OK ({sites} construction sites)")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1] if len(sys.argv) > 1 else Path(__file__).resolve().parents[1]))
