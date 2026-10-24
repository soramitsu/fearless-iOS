import Foundation
import SSFModels
import XCTest
@testable import fearless

/// A staking choice saved for a network the chain catalog later disabled must never be used again.
final class StakingAssetSettingsResolutionTests: XCTestCase {
    private static let disabledGenesis = "7834781d38e4798d548e34ec947d19deea29df148a7bf32484b7b24dacf8d4b7"
    private static let enabledGenesis = "91b171bb158e2d3848fa23a9f1c25182fb8e20313b2c1eb49219da7a70ce90c3"

    func testSavedAssetOnADisabledNetworkFallsBackToAnEnabledStakingNetwork() throws {
        let disabled = try Self.chain(id: Self.disabledGenesis, name: "Withdrawn", disabled: true)
        let enabled = try Self.chain(id: Self.enabledGenesis, name: "Healthy", disabled: false)

        let resolution = try XCTUnwrap(
            StakingAssetSettings.resolve(
                saved: try Self.savedId(of: disabled),
                chains: [disabled, enabled],
                hasAccount: { _ in true }
            )
        )

        XCTAssertEqual(resolution.chainAsset.chain.chainId, Self.enabledGenesis)
        XCTAssertFalse(resolution.isSaved, "The fallback must replace the saved choice")
    }

    func testSavedAssetOnAnEnabledNetworkIsKept() throws {
        let first = try Self.chain(id: Self.disabledGenesis, name: "Also healthy", disabled: false)
        let saved = try Self.chain(id: Self.enabledGenesis, name: "Healthy", disabled: false)

        let resolution = try XCTUnwrap(
            StakingAssetSettings.resolve(
                saved: try Self.savedId(of: saved),
                chains: [first, saved],
                hasAccount: { _ in true }
            )
        )

        XCTAssertEqual(resolution.chainAsset.chain.chainId, Self.enabledGenesis)
        XCTAssertTrue(resolution.isSaved)
    }

    func testDisabledNetworkIsNeverChosenWithoutASavedChoice() throws {
        let disabled = try Self.chain(id: Self.disabledGenesis, name: "Withdrawn", disabled: true)
        let enabled = try Self.chain(id: Self.enabledGenesis, name: "Healthy", disabled: false)

        let resolution = try XCTUnwrap(
            StakingAssetSettings.resolve(saved: nil, chains: [disabled, enabled], hasAccount: { _ in true })
        )

        XCTAssertEqual(resolution.chainAsset.chain.chainId, Self.enabledGenesis)
        XCTAssertFalse(resolution.isSaved)
    }

    func testOnlyDisabledStakingNetworksResolveToNothing() throws {
        let disabled = try Self.chain(id: Self.disabledGenesis, name: "Withdrawn", disabled: true)

        XCTAssertNil(
            StakingAssetSettings.resolve(
                saved: try Self.savedId(of: disabled),
                chains: [disabled],
                hasAccount: { _ in true }
            )
        )
    }

    func testSavedAssetWithoutAnAccountStillFallsBack() throws {
        let saved = try Self.chain(id: Self.disabledGenesis, name: "No account", disabled: false)
        let enabled = try Self.chain(id: Self.enabledGenesis, name: "Healthy", disabled: false)

        let resolution = try XCTUnwrap(
            StakingAssetSettings.resolve(
                saved: try Self.savedId(of: saved),
                chains: [saved, enabled],
                hasAccount: { $0.chainId == Self.enabledGenesis }
            )
        )

        XCTAssertEqual(resolution.chainAsset.chain.chainId, Self.enabledGenesis)
        XCTAssertFalse(resolution.isSaved)
    }

    private static func savedId(of chain: ChainModel) throws -> ChainAssetId {
        ChainAssetId(chainId: chain.chainId, assetId: try XCTUnwrap(chain.assets.first).id)
    }

    /// A catalog entry shaped like the production chain catalog, with one relay-chain staking asset.
    private static func chain(id: String, name: String, disabled: Bool) throws -> ChainModel {
        let json = """
        {
          "disabled": \(disabled),
          "chainId": "\(id)",
          "name": "\(name)",
          "ecosystem": "substrate",
          "assets": [
            {
              "id": "asset-\(id.prefix(8))",
              "name": "\(name) token",
              "symbol": "tok",
              "precision": 12,
              "priceId": "public-test-token",
              "icon": "https://public.invalid/token.svg",
              "color": "C547CB",
              "isUtility": true,
              "type": "normal",
              "staking": "relaychain"
            }
          ],
          "nodes": [ { "url": "wss://public.invalid/\(id.prefix(8))", "name": "Public test node" } ],
          "icon": "https://public.invalid/chain.svg",
          "addressPrefix": 42
        }
        """
        return try JSONDecoder().decode(ChainModel.self, from: Data(json.utf8))
    }
}
