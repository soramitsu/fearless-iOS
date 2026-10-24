import Foundation
import RobinHood
import SoraKeystore
import SSFModels
import XCTest
@testable import fearless

/// A staking choice saved for a network that is now disabled is never used, and is never overwritten by
/// setup either: it returns when its network does. Only an explicit save replaces it.
final class StakingAssetSettingsResolutionTests: XCTestCase {
    private static let disabledGenesis = "7834781d38e4798d548e34ec947d19deea29df148a7bf32484b7b24dacf8d4b7"
    private static let enabledGenesis = "91b171bb158e2d3848fa23a9f1c25182fb8e20313b2c1eb49219da7a70ce90c3"
    private static let otherGenesis = "b0a8d493285c2df73290dfb7e61f870f17b41801197a149ca93654499ea3dafe"

    // MARK: - Resolution

    func testSavedAssetOnADisabledNetworkFallsBackWithoutReplacingTheStoredChoice() throws {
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
        XCTAssertNil(resolution.replacement, "The saved choice must survive its network being disabled")
    }

    func testSavedAssetOnAnEnabledNetworkIsKept() throws {
        let first = try Self.chain(id: Self.otherGenesis, name: "Also healthy", disabled: false)
        let saved = try Self.chain(id: Self.enabledGenesis, name: "Healthy", disabled: false)

        let resolution = try XCTUnwrap(
            StakingAssetSettings.resolve(
                saved: try Self.savedId(of: saved),
                chains: [first, saved],
                hasAccount: { _ in true }
            )
        )

        XCTAssertEqual(resolution.chainAsset.chain.chainId, Self.enabledGenesis)
        XCTAssertNil(resolution.replacement)
    }

    func testWithoutASavedChoiceTheFirstEnabledStakingNetworkIsStored() throws {
        let disabled = try Self.chain(id: Self.disabledGenesis, name: "Withdrawn", disabled: true)
        let enabled = try Self.chain(id: Self.enabledGenesis, name: "Healthy", disabled: false)

        let resolution = try XCTUnwrap(
            StakingAssetSettings.resolve(saved: nil, chains: [disabled, enabled], hasAccount: { _ in true })
        )

        XCTAssertEqual(resolution.chainAsset.chain.chainId, Self.enabledGenesis)
        XCTAssertEqual(resolution.replacement, try Self.savedId(of: enabled))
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

    func testSavedAssetWithoutAnAccountOrMissingFromStorageIsReplaced() throws {
        let noAccount = try Self.chain(id: Self.otherGenesis, name: "No account", disabled: false)
        let enabled = try Self.chain(id: Self.enabledGenesis, name: "Healthy", disabled: false)
        let gone = try Self.chain(id: Self.disabledGenesis, name: "Gone", disabled: false)

        for saved in [try Self.savedId(of: noAccount), try Self.savedId(of: gone)] {
            let resolution = try XCTUnwrap(
                StakingAssetSettings.resolve(
                    saved: saved,
                    chains: [noAccount, enabled],
                    hasAccount: { $0.chainId == Self.enabledGenesis }
                )
            )

            XCTAssertEqual(resolution.chainAsset.chain.chainId, Self.enabledGenesis)
            XCTAssertEqual(resolution.replacement, try Self.savedId(of: enabled))
        }
    }

    // MARK: - Setup against storage

    func testSetupStoresTheFallbackWhenNothingIsSaved() throws {
        let enabled = try Self.chain(id: Self.enabledGenesis, name: "Healthy", disabled: false)
        let fixture = try Fixture(chains: [enabled])

        let value = try fixture.setUp(fixture.makeSettings())

        XCTAssertEqual(value?.chain.chainId, Self.enabledGenesis)
        XCTAssertEqual(fixture.preferences.stakingAsset, try Self.savedId(of: enabled))
    }

    func testDisabledSavedNetworkKeepsTheStoredChoiceAndComesBackWhenEnabled() throws {
        let withdrawn = try Self.chain(id: Self.disabledGenesis, name: "Withdrawn", disabled: true)
        let enabled = try Self.chain(id: Self.enabledGenesis, name: "Healthy", disabled: false)
        let fixture = try Fixture(chains: [withdrawn, enabled])
        let savedId = try Self.savedId(of: withdrawn)
        fixture.preferences.stakingAsset = savedId

        let fallback = try fixture.setUp(fixture.makeSettings())

        XCTAssertEqual(fallback?.chain.chainId, Self.enabledGenesis)
        XCTAssertEqual(fixture.preferences.stakingAsset, savedId)

        try fixture.store([withdrawn.replacingDisabled(false)])
        let restored = try fixture.setUp(fixture.makeSettings())

        XCTAssertEqual(restored?.chain.chainId, Self.disabledGenesis)
        XCTAssertEqual(fixture.preferences.stakingAsset, savedId)
    }

    func testExplicitSaveWinsOverASetupStillResolving() throws {
        let first = try Self.chain(id: Self.enabledGenesis, name: "Healthy", disabled: false)
        let chosen = try Self.chain(id: Self.otherGenesis, name: "Chosen", disabled: false)
        let fixture = try Fixture(chains: [first, chosen])
        let settings = fixture.makeSettings()
        let chosenAsset = ChainAsset(chain: chosen, asset: try XCTUnwrap(chosen.assets.first))

        fixture.queue.isSuspended = true
        let resolved = expectation(description: "setup resolved")
        settings.setup(runningCompletionIn: .main) { _ in resolved.fulfill() }
        settings.save(value: chosenAsset)
        fixture.queue.isSuspended = false
        wait(for: [resolved], timeout: 10)

        XCTAssertEqual(settings.value?.chain.chainId, Self.otherGenesis)
        XCTAssertEqual(fixture.preferences.stakingAsset, try Self.savedId(of: chosen))
    }

    func testSetupNeverOverwritesAChoiceAnotherInstanceSavedMeanwhile() throws {
        let first = try Self.chain(id: Self.enabledGenesis, name: "Healthy", disabled: false)
        let chosen = try Self.chain(id: Self.otherGenesis, name: "Chosen", disabled: false)
        let fixture = try Fixture(chains: [first, chosen])
        let resolving = fixture.makeSettings()
        let elsewhere = fixture.makeSettings()

        fixture.queue.isSuspended = true
        let resolved = expectation(description: "setup resolved")
        resolving.setup(runningCompletionIn: .main) { _ in resolved.fulfill() }
        elsewhere.save(value: ChainAsset(chain: chosen, asset: try XCTUnwrap(chosen.assets.first)))
        fixture.queue.isSuspended = false
        wait(for: [resolved], timeout: 10)

        XCTAssertEqual(fixture.preferences.stakingAsset, try Self.savedId(of: chosen))
    }

    // MARK: - Helpers

    private final class Fixture {
        let facade = SubstrateStorageTestFacade()
        let preferences = InMemorySettingsManager()
        let queue = OperationQueue()
        let wallet = AccountGenerator.generateMetaAccount()

        init(chains: [ChainModel]) throws {
            try store(chains)
        }

        func store(_ chains: [ChainModel]) throws {
            let repository: CoreDataRepository<ChainModel, CDChain> = facade.createRepository(
                filter: nil,
                sortDescriptors: [],
                mapper: AnyCoreDataMapper(ChainModelMapper())
            )
            let saveOperation = repository.saveOperation({ chains }, { [] })
            OperationQueue().addOperations([saveOperation], waitUntilFinished: true)
            _ = try saveOperation.extractResultData(throwing: BaseOperationError.parentOperationCancelled)
        }

        func makeSettings() -> StakingAssetSettings {
            StakingAssetSettings(storageFacade: facade, settings: preferences, operationQueue: queue, wallet: wallet)
        }

        func setUp(_ settings: StakingAssetSettings) throws -> ChainAsset? {
            let done = XCTestExpectation(description: "setup")
            var outcome: Result<ChainAsset?, Error>?
            settings.setup(runningCompletionIn: .main) { result in
                outcome = result
                done.fulfill()
            }
            XCTWaiter().wait(for: [done], timeout: 10)
            return try XCTUnwrap(outcome).get()
        }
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
