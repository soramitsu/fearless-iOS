import BigInt
import Foundation
import SSFModels
import XCTest
@testable import fearless

final class StakingPositionReaderTests: LocksContractTestCase {
    private let account = LocksContractFixture.account

    private func reader(
        _ context: LocksContractFixture, assetHub: Bool = false, rewards: Result<BigUInt?, Error> = .success(250)
    ) throws -> StakingPositionReader {
        let route = AssetHubStakingRoute.routes[0]
        let asset = assetHub ? AssetHubTestSupport.makeAsset(
            chainId: route.stakingChainId, parentId: route.relayChainId,
            assetId: route.nativeAssetId, staking: .assetHub, type: .normal
        ) : context.asset
        return StakingPositionReader(storage: context.storage, chainAsset: asset) { _ in try rewards.get() }
    }

    func testAssetHubReleasesFundsByTheActiveEraBecauseItsCurrentEraRunsAhead() async throws {
        let context = fixture()
        try await context.ledger(unlocking: [["era": "10", "value": "300"], ["era": "11", "value": "500"]])
        try await context.storage.set("Staking.ActiveEra", json: ["index": "10"])
        try await context.era("11")
        let hub = try await reader(context, assetHub: true).stakingPosition(for: account)
        assertLocks(hub, staked: 123.45, unstaking: 5, redeemable: 3)
        let classic = try await reader(context).stakingPosition(for: account)
        assertLocks(classic, staked: 123.45, unstaking: 0, redeemable: 8)
    }

    func testNoLedgerIsAnEmptyPosition() async throws {
        let position = try await reader(fixture()).stakingPosition(for: account)
        XCTAssertEqual(position.total, 0)
    }

    func testStakeUnderASeparateControllerIsFound() async throws {
        let context = fixture(); let controller = Data(repeating: 9, count: 32)
        try await context.storage.set("Staking.Bonded", json: controller.base64EncodedString())
        try await context.storage.setLedger(of: controller, json: [
            "stash": account.base64EncodedString(), "total": "700", "active": "700", "unlocking": [], "claimedRewards": []
        ])
        let position = try await reader(context).stakingPosition(for: account)
        assertLocks(position, staked: 7)
    }

    func testUnlockingFundsWithoutAnEraFailInsteadOfGuessing() async throws {
        let context = fixture()
        try await context.ledger(unlocking: [["era": "10", "value": "300"]])
        do {
            _ = try await reader(context).stakingPosition(for: account)
            XCTFail("Funds must not be called withdrawable without an era")
        } catch {
            guard case BalanceLocksFetchingError.noDataFound = error else { return XCTFail("\(error)") }
        }
    }

    func testStorageFailureIsNotAnEmptyPosition() async throws {
        let context = fixture(); await context.storage.fail("Staking.Ledger")
        let reader = try reader(context)
        await expectStorageFailure { _ = try await reader.stakingPosition(for: self.account) }
    }

    func testPoolPositionSurvivesAFailedRewardRead() async throws {
        let context = fixture()
        try await context.member(unlocking: [["era": "10", "value": "100"]])
        try await context.era()
        let complete = try await reader(context).nominationPoolPosition(for: account)
        assertLocks(complete, staked: 123.45, redeemable: 1, claimable: 2.5)
        let partial = try await reader(context, rewards: .failure(LocksProbeError.storage))
            .nominationPoolPosition(for: account)
        assertLocks(partial, staked: 123.45, redeemable: 1)
    }

    func testOnlyChainsThatHoldTheStakeAreRead() {
        let route = AssetHubStakingRoute.routes[1]
        let hub = AssetHubTestSupport.makeAsset(
            chainId: route.stakingChainId, parentId: route.relayChainId,
            assetId: route.nativeAssetId, staking: .assetHub, type: .normal
        )
        let relay = AssetHubTestSupport.makeAsset(chainId: route.relayChainId, staking: nil)
        let other = AssetHubTestSupport.makeAsset(chainId: "other")
        XCTAssertTrue(StakingPositionReader.readsStaking(of: hub.asset, on: hub.chain))
        XCTAssertTrue(StakingPositionReader.readsNominationPools(on: hub.chain))
        for asset in [relay, other] {
            XCTAssertFalse(StakingPositionReader.readsStaking(of: asset.asset, on: asset.chain))
            XCTAssertFalse(StakingPositionReader.readsNominationPools(on: asset.chain))
        }
    }
}

final class DeFiPositionProvidersTests: XCTestCase {
    private let relay = AssetHubTestSupport.makeAsset(chainId: AssetHubStakingRoute.routes[0].relayChainId, staking: nil)
    private let assetHub = AssetHubTestSupport.makeAsset(
        chainId: AssetHubStakingRoute.routes[0].stakingChainId, parentId: AssetHubStakingRoute.routes[0].relayChainId,
        assetId: AssetHubStakingRoute.routes[0].nativeAssetId, staking: .assetHub, type: .normal
    )

    func testStakeIsLookedForOnAssetHubAndSoraServicesOnSora() {
        let chains = [relay.chain, assetHub.chain, CovDFixtures.soraChain(chainId: PolkamarktConstants.soraChainId)]
        let features = DeFiPositionProvidersFactory.providers(for: CovDFixtures.wallet(), on: chains).sources.map(\.feature)

        XCTAssertEqual(features.filter { $0 == .nominationPools }.count, 1)
        XCTAssertTrue(features.contains(.staking))
        for feature in [DeFiFeature.liquidityPools, .farming, .polkamarkt] {
            XCTAssertEqual(features.filter { $0 == feature }.count, 1, "\(feature)")
        }
    }

    func testAMissingNetworkIsNamedInsteadOfReportedAsAFailure() {
        let providers = DeFiPositionProvidersFactory.providers(
            for: CovDFixtures.wallet(), on: [assetHub.chain]
        )

        XCTAssertTrue(providers.explicitlyUnavailableRows.isEmpty)
        XCTAssertEqual(providers.note?.contains(DeFiFeature.liquidityPools.title), true)
        XCTAssertEqual(providers.note?.contains(DeFiFeature.staking.title), false)
    }

    func testAWalletWithoutAnyAccountIsNotToldItHasNoPositions() async {
        let providers = DeFiPositionProvidersFactory.providers(
            for: CovDFixtures.wallet(substrate: false),
            on: [CovDFixtures.soraChain(chainId: PolkamarktConstants.soraChainId)]
        )
        let snapshot = await DeFiPositionsAggregator { providers }.load()

        XCTAssertTrue(providers.sources.isEmpty)
        XCTAssertEqual(snapshot.rows.map(\.kind), [.status])
    }
}

final class PolkamarktRuntimePositionTests: XCTestCase {
    private let account = Data(repeating: 7, count: 32)
    private let storage = DemeterSnapshotStorage()

    private func provider(
        storageItems: [String] = ["Markets", "Conditions", "MarketPositions"]
    ) throws -> PolkamarktRuntimeStorageCatalogProvider {
        let registry = CovDRegistryStub()
        registry.runtime = try CovDDemeterRuntime(module: "Polkamarkt", storage: storageItems)
        registry.connection = MockConnection()
        return try XCTUnwrap(PolkamarktRuntimeStorageCatalogProvider(
            chain: CovDFixtures.soraChain(), chainRegistry: registry, storageFactory: storage
        ))
    }

    private func market(_ id: UInt8, status: String, yes: String?, no: String = "0") async throws {
        try await storage.put("Markets", key: Data(repeating: 0, count: 48) + Data([id, 0, 0, 0]), value: [
            "creator": account.base64EncodedString(), "conditionId": String(id), "closeBlock": "9", "status": [status]
        ])
        try await storage.put("Conditions", key: Data([id]), value: [
            "question": Array("Question \(id)?".utf8).map(String.init)
        ])
        try await storage.put("MarketPositions", key: Data([id]), value: yes.map {
            ["yesShares": $0, "noShares": no, "netCollateralPaid": "5"]
        })
    }

    func testPositionsComeFromTheChainWithTheirQuestionAndOutcome() async throws {
        try await market(1, status: "Open", yes: "3", no: "4")
        try await market(2, status: "Locked", yes: nil)
        try await market(3, status: "Locked", yes: "6")
        let positions = try await provider().positions(accountId: account)
        XCTAssertEqual(positions.map(\.id), ["1-Yes", "1-No", "3-Yes"])
        XCTAssertEqual(positions.map(\.shares), ["3", "4", "6"])
        XCTAssertEqual(positions.last?.question, "Question 3?")
        XCTAssertEqual(positions.last?.status, "Locked")

        let rows = DeFiPositionRowFactory.polkamarkt(positions)
        XCTAssertEqual(rows.last?.title, "Question 3?")
        XCTAssertEqual(rows.last?.subtitle, "YES · <0.0001 shares · Locked")
        XCTAssertEqual(rows.last?.marketId, "3")
    }

    func testLosingSharesOfAResolvedMarketAreNotAPosition() async throws {
        try await market(4, status: "Resolved", yes: "3", no: "4")
        try await storage.put("MarketResolution", key: Data([4]), value: ["No"])
        let positions = try await provider().positions(accountId: account)
        XCTAssertEqual(positions.map(\.id), ["4-No"])
    }

    func testShortStorageAnswerFailsInsteadOfNamingTheWrongMarket() async throws {
        try await market(1, status: "Open", yes: "3")
        try await storage.put("Markets", key: Data(repeating: 0, count: 48) + Data([2, 0, 0, 0]), value: [
            "creator": account.base64EncodedString(), "conditionId": "1", "closeBlock": "9", "status": ["Open"]
        ])
        do {
            _ = try await provider().positions(accountId: account)
            XCTFail("Two markets and one position row cannot be matched")
        } catch {
            guard case PolkamarktServiceError.invalidResponse = error else { return XCTFail("\(error)") }
        }
    }

    func testChainIsReadBeforeTheIndexerWhichAnswersOnlyWhenTheChainCannot() async throws {
        try await market(1, status: "Open", yes: "3")
        for (items, expected) in [(["Markets", "Conditions", "MarketPositions"], ["1-Yes"]), (["Markets"], ["p1"])] {
            let transports = CovDPolkamarktLiveServiceTests.makeTransports()
            let service = try PolkamarktLiveService(
                wallet: CovDFixtures.wallet(),
                chain: CovDFixtures.soraChain(historyURL: "https://indexer.invalid/graphql"),
                runtimeCatalog: provider(storageItems: items),
                rpcTransport: transports.rpc,
                indexerTransport: transports.indexer
            )
            let positions = try await service.loadPositions()
            XCTAssertEqual(positions.map(\.id), expected)
        }
    }
}
