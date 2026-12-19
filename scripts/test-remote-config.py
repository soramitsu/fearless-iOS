#!/usr/bin/env python3
"""Test the wallet registries and their configuration validator."""
import hashlib
import importlib.util
import json
from pathlib import Path
import tempfile
import unittest

spec = importlib.util.spec_from_file_location("config_check", Path(__file__).with_name("verify-remote-config.py"))
check = importlib.util.module_from_spec(spec)
spec.loader.exec_module(check)


class ConfigTests(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.root = Path(temporary.name)
        self.config = self.root / "remote-config"
        self.config.mkdir()

    def document(self, value):
        (self.config / "data.json").write_text(json.dumps(value))

    def test_encoded_asset_path_resolves(self):
        (self.config / "asset name.svg").write_text("<svg/>")
        self.document({"nested": [{"icon": check.BASE + "asset%20name.svg"}]})
        self.assertEqual(check.validate(self.root)["ownedReferences"], 1)

    def test_missing_nested_asset_fails(self):
        self.document({"nested": [{"icon": check.BASE + "absent.svg"}]})
        with self.assertRaisesRegex(ValueError, "missing owned asset"):
            check.validate(self.root)

    def test_external_shared_host_fails(self):
        self.document({"url": "https://raw.githubusercontent.com/soramitsu/shared-features-utils/master/a.json"})
        with self.assertRaisesRegex(ValueError, "retired config URL"):
            check.validate(self.root)

    def test_retired_wallet_hosts_fail_even_in_disabled_chains(self):
        for url in (
            "https://squid-astar-api.squid.tachi.soramitsu.co.jp/graphql",
            "https://fearless-ton-bridge.TACHI.soramitsu.co.jp.:443/bridge",
            "https://fearless-ton-bridge.odachi.soramitsu.co.jp/bridge",
        ):
            with self.subTest(url=url):
                self.chain_list([{"disabled": True, "externalApi": {"history": {"url": url}}}])
                with self.assertRaisesRegex(ValueError, "retired wallet endpoint"):
                    check.validate(self.root)

    def test_active_odachi_services_are_not_blocked(self):
        self.document({"url": "https://backend.soratopia.odachi.soramitsu.co.jp/"})
        self.assertEqual(check.validate(self.root)["documents"], 1)

    def test_bundled_fallback_rejects_retired_host(self):
        self.document({})
        bundled = self.root / check.BUNDLED_CONFIG
        bundled.mkdir(parents=True)
        (bundled / "chains.json").write_text(json.dumps({
            "icon": "https://raw.githubusercontent.com/soramitsu/fearless-utils/master/icon.svg"
        }))
        with self.assertRaisesRegex(ValueError, "chains.json: retired config URL"):
            check.validate(self.root)

    def test_bundled_fallback_checks_owned_asset_exists(self):
        self.document({})
        bundled = self.root / check.BUNDLED_CONFIG
        bundled.mkdir(parents=True)
        (bundled / "assets.json").write_text(json.dumps({"icon": check.BASE + "missing.svg"}))
        with self.assertRaisesRegex(ValueError, "assets.json: missing owned asset"):
            check.validate(self.root)

    def test_escape_from_owned_directory_fails(self):
        (self.root / "outside.svg").write_text("<svg/>")
        self.document({"url": check.BASE + "../outside.svg"})
        with self.assertRaisesRegex(ValueError, "missing owned asset"):
            check.validate(self.root)

    def test_wrong_asset_case_fails_on_every_filesystem(self):
        (self.config / "Token.svg").write_text("<svg/>")
        self.document({"url": check.BASE + "token.svg"})
        with self.assertRaisesRegex(ValueError, "missing owned asset"):
            check.validate(self.root)

    def chain_list(self, chains):
        directory = self.config / "production" / "chains" / "v13"
        directory.mkdir(parents=True, exist_ok=True)
        (directory / "chains.json").write_text(json.dumps(chains))

    def hub(self, staking="assetHub", asset_id=None, options=None):
        chain_id = "68d56f15f85d3136970ec16946040bc1752654e906147f7e43e9d539d7c3de2f"
        asset = {"id": asset_id or check.ASSET_HUB_NATIVE[chain_id], "staking": staking}
        return {"chainId": chain_id, "assets": [asset], "options": options or ["utilityFeePayment"]}

    def test_asset_hub_native_staking_passes(self):
        self.chain_list([self.hub(), {"chainId": "other", "assets": [{"id": "x", "staking": "relaychain"}]}])
        self.assertEqual(check.validate(self.root)["documents"], 1)

    def test_relay_staking_on_a_hub_fails(self):
        self.chain_list([self.hub(staking="relaychain")])
        with self.assertRaisesRegex(ValueError, "stakes only its native token as assetHub"):
            check.validate(self.root)

    def test_hub_staking_on_another_asset_fails(self):
        self.chain_list([self.hub(asset_id="usdt")])
        with self.assertRaisesRegex(ValueError, "stakes only its native token as assetHub"):
            check.validate(self.root)

    def test_staking_on_a_migrated_relay_fails(self):
        relay = "91b171bb158e2d3848fa23a9f1c25182fb8e20313b2c1eb49219da7a70ce90c3"
        self.chain_list([{"chainId": relay, "assets": [{"id": "dot", "staking": "relaychain"}]}])
        with self.assertRaisesRegex(ValueError, "moved to its Asset Hub"):
            check.validate(self.root)

    def test_pool_staking_on_a_hub_fails(self):
        self.chain_list([self.hub(options=["poolStaking"])])
        with self.assertRaisesRegex(ValueError, "no pool staking or crowdloans"):
            check.validate(self.root)

    def test_asset_hub_value_outside_the_routes_fails(self):
        self.chain_list([{"chainId": "other", "assets": [{"id": "x", "staking": "assetHub"}]}])
        with self.assertRaisesRegex(ValueError, "not an Asset Hub route"):
            check.validate(self.root)

    def test_invalid_json_fails(self):
        (self.config / "data.json").write_text('{"invalid":')
        with self.assertRaises(ValueError):
            check.validate(self.root)


class WalletEndpointTests(unittest.TestCase):
    def test_history_routes_and_bridge_match_the_owned_catalogs(self):
        root = Path(__file__).resolve().parents[1]
        sources = json.loads((root / "config/remote-config-imports.json").read_text())["sources"]
        pins = {item["path"]: item["ownedSha256"] for item in sources}
        # Match by genesis because the display names differ between v9 and v13.
        history = {
            "48239ef607d7928874027a43a67689209727dfb3d3dc5e5b03a39bdc2eda771a": "kusama-ah",
            "9eb76c5184c4ab8679d2d5d819fdf90b9c001403e9e17da2e14b6d8aec4029c6": "astar",
            "afdc188f45c71dacbaa0b62e16a91f726c7b8699a9748cdf715459de6b7f366d": "hydra",
            "262e1b2ad728475fd6fe88e62d34c200abe6fd693931ddad144059b1eb884e5b": "bifrost-polkadot",
        }
        for catalog in (
            "production/chains/v13/chains.json",
            "development/chains/v13/chains_dev.json",
            "production/chains/v9/chains.json",
            "development/chains/v9/chains_dev.json",
        ):
            with self.subTest(catalog=catalog):
                data = (root / "remote-config" / catalog).read_bytes()
                self.assertEqual(hashlib.sha256(data).hexdigest(), pins[catalog])
                chains = {chain["chainId"]: chain for chain in json.loads(data)}
                for chain_id, slug in history.items():
                    self.assertEqual(chains[chain_id]["externalApi"]["history"], {
                        "type": "subquery",
                        "url": f"https://subquery-history-{slug}-prod.novasama-tech.org",
                    })
                if "/v13/" in catalog:
                    for network in ("-239", "-3"):
                        self.assertEqual(chains[network]["tonBridgeUrl"], "https://connect.ton.org/bridge")


class EthereumXorCatalogTests(unittest.TestCase):
    def test_wallet_lists_the_hashi_xor_contract_on_ethereum(self):
        root = Path(__file__).resolve().parents[1]
        catalogs = [
            "remote-config/production/chains/v13/chains.json",
            "remote-config/development/chains/v13/chains_dev.json",
            "remote-config/production/chains/v9/chains.json",
            "remote-config/development/chains/v9/chains_dev.json",
            check.BUNDLED_CONFIG / "chains.json",
        ]
        for catalog in catalogs:
            with self.subTest(catalog=catalog):
                chains = json.loads((root / catalog).read_text())
                ethereum, = [chain for chain in chains if chain["chainId"] == "1"]
                xor = [asset for asset in ethereum["assets"] if asset["symbol"].upper() == "XOR"]
                self.assertEqual(
                    [(asset["id"], asset["ethereumType"], asset["precision"]) for asset in xor],
                    [("0x1D03EbBd6bE00B805702dDe42313dcF44aC1a6Eb", "erc20", 18)],
                )


if __name__ == "__main__":
    unittest.main()
