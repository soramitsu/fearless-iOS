#!/usr/bin/env python3
"""Tests for audit-extrinsic-genesis-binding.py: the checks it makes, and the repository itself."""
import importlib.util
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SPEC = importlib.util.spec_from_file_location("audit", ROOT / "scripts/audit-extrinsic-genesis-binding.py")
AUDIT = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(AUDIT)


def site(chain_format, expected, constructor="ExtrinsicService"):
    lines = [
        f"        let service = {constructor}(",
        "            accountId: account.accountId,",
        f"            chainFormat: {chain_format},",
        "            cryptoType: account.cryptoType,",
        "            runtimeRegistry: runtime,",
        "            engine: connection,",
    ]
    if expected is not None:
        lines.append(f"            expectedGenesisHash: {expected},")
    lines.append("            operationManager: manager")
    lines.append("        )")
    return "\n".join(lines) + "\n"


class AuditTests(unittest.TestCase):
    def audit(self, source):
        return AUDIT.audit_source("Fixture.swift", source)

    def test_matching_chain_passes(self):
        self.assertEqual(self.audit(site("chainAsset.chain.chainFormat", "chainAsset.chain.chainId")), [])
        self.assertEqual(self.audit(site("chain.chainFormat", "chain.chainId")), [])
        self.assertEqual(self.audit(site("self.chainAsset.chain.chainFormat", "self.chainAsset.chain.chainId")), [])
        self.assertEqual(self.audit(site("chainAsset.chain.chainFormat.asSfCrypto()", "chainAsset.chain.chainId", "SSFExtrinsicKit.ExtrinsicService")), [])

    def test_operation_factory_is_audited_too(self):
        self.assertEqual(self.audit(site("chain.chainFormat", "chain.chainId", "ExtrinsicOperationFactory")), [])
        self.assertEqual(len(self.audit(site("chain.chainFormat", "other.chainId", "ExtrinsicOperationFactory"))), 1)

    def test_missing_hash_fails(self):
        problems = self.audit(site("chain.chainFormat", None))
        self.assertEqual(len(problems), 1)
        self.assertIn("no expectedGenesisHash", problems[0])

    def test_another_chain_fails(self):
        problems = self.audit(site("chainAsset.chain.chainFormat", "xorChainAsset.chain.chainId"))
        self.assertEqual(len(problems), 1)
        self.assertIn("expectedGenesisHash is xorChainAsset.chain.chainId", problems[0])

    def test_something_that_is_not_a_chain_id_fails(self):
        for expected in ['"0x91b171bb"', "chain.parentId", "chain.name", "genesisHash", "chain.chainId.lowercased()"]:
            with self.subTest(expected=expected):
                self.assertEqual(len(self.audit(site("chain.chainFormat", expected))), 1)

    def test_account_format_must_name_a_chain(self):
        self.assertEqual(self.audit(site("accountItem.chainFormat()", "chainAsset.chain.chainId")), [])
        self.assertEqual(len(self.audit(site("accountItem.chainFormat()", "wallet.chainId"))), 1)

    def test_functions_with_a_similar_name_are_not_sites(self):
        self.assertEqual(self.audit("func setupExtrinsicService(_ account: ChainAccountResponse) {\n}\n"), [])
        self.assertEqual(self.audit("let service = createExtrinsicService(for: account, chainAsset: chainAsset)\n"), [])

    def test_repository_is_clean_and_has_sites(self):
        site_count = sum(
            1 for _, path in AUDIT.compiled_sources(ROOT)
            for _ in AUDIT.construction_sites(path.read_text())
        )
        self.assertGreaterEqual(site_count, 40)
        self.assertEqual(AUDIT.main(ROOT), 0)


if __name__ == "__main__":
    unittest.main()
