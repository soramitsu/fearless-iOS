import XCTest
import Foundation
import RobinHood
import SSFModels
import SSFUtils
import SSFRuntimeCodingService
import BigInt
@testable import fearless

final class AssetHubStakingTests: XCTestCase {
    func testAllThreeRoutesMatchExactGenesisAndNativeAsset() throws {
        for route in AssetHubStakingRoute.routes {
            XCTAssertEqual(AssetHubStakingRoute.staking(on: route.stakingChainId), route)
            XCTAssertEqual(AssetHubStakingRoute.migrating(route.relayChainId), route)
            let original = try chain(route: route, hub: true)
            let relay = try chain(route: route, hub: false)
            let catalog = AssetHubStakingRoute.applying(to: [original, relay])
            let asset = try AssetHubStakingRoute.selectedAsset(
                ChainAssetId(chainId: relay.chainId, assetId: route.nativeAssetId), in: catalog
            )
            XCTAssertEqual(asset.chain.chainId, route.stakingChainId)
            XCTAssertEqual(asset.asset.id, route.nativeAssetId)
            XCTAssertEqual(asset.asset.staking, .relayChain)
            XCTAssertEqual(asset.chain.parentId, route.relayChainId)
            XCTAssertEqual(asset.chain.nodes, original.nodes)
            XCTAssertNil(catalog.first(where: { $0.chainId == relay.chainId })?.assets.first?.staking)
            XCTAssertNil(original.assets.first?.staking, "Projection must not mutate the downloaded catalogue")
            XCTAssertEqual(AssetHubStakingRoute.applying(to: catalog), catalog)
        }
    }

    func testNamesSymbolsAndWrongParentCannotGrantStaking() throws {
        let route = AssetHubStakingRoute.routes[0]
        let fake = try chain(route: route, hub: true, parent: "unrelated")
        let catalog = AssetHubStakingRoute.applying(to: [fake])
        XCTAssertNil(catalog.first?.assets.first?.staking)
        XCTAssertNil(AssetHubStakingRoute.staking(on: "Polkadot AssetHub"))
        XCTAssertThrowsError(try AssetHubStakingRoute.selectedAsset(
            ChainAssetId(chainId: route.stakingChainId, assetId: route.nativeAssetId), in: catalog
        ))
    }

    func testSavedRelaySelectionDoesNotFallbackWhenHubMissingOrAssetWrong() throws {
        let route = AssetHubStakingRoute.routes[0]
        let relay = try chain(route: route, hub: false)
        for id in [route.nativeAssetId, "unrelated-token"] {
            XCTAssertThrowsError(try AssetHubStakingRoute.selectedAsset(
                ChainAssetId(chainId: relay.chainId, assetId: id), in: AssetHubStakingRoute.applying(to: [relay])
            ))
        }
    }

    func testWestendFallbackUsesVerifiedGenesisParentEndpointAndNativeAsset() throws {
        let route = AssetHubStakingRoute.routes[2]
        let catalog = AssetHubStakingRoute.applying(to: [try chain(route: route, hub: false)])
        let hub = try XCTUnwrap(catalog.first(where: { $0.chainId == route.stakingChainId }))
        XCTAssertEqual(hub.parentId, route.relayChainId)
        XCTAssertEqual(hub.nodes.map { $0.url.absoluteString }.sorted(), [
            "wss://asset-hub-westend-rpc.n.dwellir.com", "wss://westend-asset-hub-rpc.polkadot.io"
        ])
        XCTAssertEqual(hub.assets.first?.id, route.nativeAssetId)
        XCTAssertEqual(hub.assets.first?.staking, .relayChain)
        XCTAssertTrue(hub.isTestnet)
    }

    func testDurationUsesHubSessionsAndBondingButRelayBabeClock() throws {
        let route = AssetHubStakingRoute.routes[0]
        let hub = try AssetHubIdentifiedRuntime(chainId: route.stakingChainId, values: [.eraLength: 6, .lockUpPeriod: 28])
        let relay = try StakingConstantRuntime(values: [.sessionLength: 2400, .babeBlockTime: 6000])
        var queried: [String] = []
        let clock = StakingRuntimeClock(runtime: { queried.append($0); return relay }, connection: { _ in nil })
        let result = try RelayValidatorMergeFixture().execute(
            StakingDurationOperationFactory(clock: clock).createDurationOperation(from: hub)
        )
        XCTAssertEqual(queried, [route.relayChainId])
        XCTAssertEqual(result.session, 14400)
        XCTAssertEqual(result.era, 86400)
        XCTAssertEqual(result.unlocking, 2_419_200)
    }

    func testDurationFailsWithoutAssociatedRelayRuntime() throws {
        let hub = try AssetHubIdentifiedRuntime(chainId: AssetHubStakingRoute.routes[1].stakingChainId)
        let factory = StakingDurationOperationFactory(clock: StakingRuntimeClock(runtime: { _ in nil }))
        XCTAssertThrowsError(try RelayValidatorMergeFixture().execute(factory.createDurationOperation(from: hub)))
    }

    func testLegacyClockKeepsOriginalRuntimeAndConnection() throws {
        let runtime = try StakingConstantRuntime()
        let connection = MockConnection()
        let clock = StakingRuntimeClock(runtime: { _ in XCTFail("Legacy must not resolve another runtime"); return nil })
        XCTAssertTrue(try clock.runtime(for: runtime) as AnyObject === runtime)
        XCTAssertTrue(try clock.connection(for: runtime, stakingConnection: connection) === connection)
    }

    func testAssetHubClockRequiresRelayConnection() throws {
        let hub = try AssetHubIdentifiedRuntime(chainId: AssetHubStakingRoute.routes[0].stakingChainId)
        let connection = MockConnection()
        XCTAssertThrowsError(try StakingRuntimeClock(connection: { _ in nil }).connection(for: hub, stakingConnection: connection))
        XCTAssertTrue(try StakingRuntimeClock(connection: { _ in connection }).connection(for: hub, stakingConnection: MockConnection()) === connection)
    }

    func testBondedEraTupleRejectsMalformedAndExtraValues() throws {
        let value = try JSONDecoder().decode(BondedEra.self, from: Data("[\"10\",\"60\"]".utf8))
        XCTAssertEqual(value.era, 10)
        XCTAssertEqual(value.session, 60)
        for json in ["[]", "[\"10\"]", "[\"10\",\"60\",\"99\"]", "[\"bad\",\"60\"]"] {
            XCTAssertThrowsError(try JSONDecoder().decode(BondedEra.self, from: Data(json.utf8)))
        }
    }

    func testModernLedgerWithoutLegacyRewardsPreservesBalancesAndUnlocks() throws {
        let ledger = try decodeLedger(extra: "")
        XCTAssertEqual(ledger.total, 1000)
        XCTAssertEqual(ledger.active, 800)
        XCTAssertEqual(ledger.unlocking, [UnlockChunk(value: 200, era: 12)])
        XCTAssertTrue(ledger.claimedRewards.isEmpty)
        XCTAssertEqual(ledger.redeemable(inEra: 12), 200)
        XCTAssertEqual(ledger.unbonding(inEra: 11), 200)
    }

    func testPresentMalformedRewardsCannotBeMistakenForAbsentModernField() throws {
        XCTAssertThrowsError(try decodeLedger(extra: ",\"claimedRewards\":\"bad\""))
        XCTAssertThrowsError(try decodeLedger(extra: ",\"legacyClaimedRewards\":null"))
        XCTAssertEqual(try decodeLedger(extra: ",\"claimedRewards\":[\"9\"]").claimedRewards.map(\.value), [9])
        XCTAssertEqual(try decodeLedger(extra: ",\"legacyClaimedRewards\":[\"8\"]").claimedRewards.map(\.value), [8])
    }

    func testObservedRewardsUseActualPointsCommissionAmountAndEraDuration() throws {
        let engine = try rewardEngine()
        let id = Data(repeating: 1, count: 32)
        XCTAssertEqual(try engine.calculateEarnings(amount: 100, validatorAccountId: id, isCompound: false, period: .day), 8)
        XCTAssertEqual(engine.calculateAvgEarnings(amount: 100, isCompound: false, period: .day), 6)
        XCTAssertEqual(engine.calculateMaxEarnings(amount: 100, isCompound: false, period: .day), 8)
        XCTAssertEqual(engine.calculatorReturn(isCompound: false, period: .day, type: .max(id)), Decimal(string: "0.08"))
        XCTAssertEqual(engine.calculatorReturn(isCompound: false, period: .day, type: .max()), Decimal(string: "0.08"))
        XCTAssertEqual(engine.calculatorReturn(isCompound: false, period: .day, type: .avg), Decimal(string: "0.06"))
        XCTAssertEqual(engine.rewardAssetRate, 1)
        XCTAssertFalse(engine.avgEarningTitle(locale: Locale(identifier: "en")).isEmpty)
        XCTAssertFalse(engine.maxEarningsTitle(locale: Locale(identifier: "en")).isEmpty)
    }

    func testRewardCompoundingAndZeroAmountDoNotInventReward() throws {
        let engine = try rewardEngine()
        XCTAssertEqual(NSDecimalNumber(decimal: engine.calculateMaxEarnings(amount: 100, isCompound: true, period: .custom(days: 2))).doubleValue, 16.64, accuracy: 0.00001)
        XCTAssertEqual(engine.calculateAvgEarnings(amount: 0, isCompound: true, period: .year), 0)
        XCTAssertEqual(engine.calculateMaxEarnings(amount: 1, isCompound: false, period: .custom(days: -1)), 0)
        XCTAssertThrowsError(try engine.calculateEarnings(amount: 1, validatorAccountId: Data(), isCompound: false, period: .day))
    }

    func testInvalidRewardEvidenceFailsInsteadOfUsingInflationFallback() throws {
        for duration in [0.0, -.infinity, .nan] { XCTAssertThrowsError(try rewardEngine(duration: duration)) }
        XCTAssertThrowsError(try rewardEngine(totalPoints: 0))
        XCTAssertThrowsError(try rewardEngine(totalPoints: 4))
    }

    func testWestendFallbackConnectsToDwellirBeforeParityWithoutSavedSelection() throws {
        let route = AssetHubStakingRoute.routes[2]
        let relay = try chain(route: route, hub: false)
        let nativeAsset = try XCTUnwrap(relay.assets.first)
        let hub = try XCTUnwrap(AssetHubStakingRoute.applying(to: [relay]).first {
            $0.chainId == route.stakingChainId
        })
        let asset = try XCTUnwrap(hub.assets.first)
        XCTAssertEqual(hub.chainId, "67f9723393ef76214df0118c34bbbd3dbebc8ed46a10973a8c969d48fe7598c9")
        XCTAssertEqual(hub.parentId, "e143f23803ac50e8f6f8e62695d1ce9e4e1d68aa36c1cd2cfd15340213f3423e")
        XCTAssertEqual(hub.paraId, "1000")
        XCTAssertEqual(hub.addressPrefix, 42)
        XCTAssertEqual(hub.identityChain, route.relayChainId)
        XCTAssertTrue(hub.isTestnet)
        XCTAssertEqual(asset.id, "a3868e1b-922e-42d4-b73e-b41712f0843c")
        XCTAssertEqual(asset.name, nativeAsset.name)
        XCTAssertEqual(asset.symbol, nativeAsset.symbol)
        XCTAssertEqual(asset.precision, nativeAsset.precision)
        XCTAssertTrue(asset.isUtility)
        XCTAssertEqual(asset.type, .normal)
        XCTAssertEqual(asset.staking, .relayChain)
        XCTAssertNil(hub.selectedNode)
        XCTAssertNil(hub.customNodes)
        XCTAssertEqual(Set(hub.nodes.map(\.name)), ["Dwellir", "Parity"])
        let factory = AssetHubRouteConnectionFactory()
        let pool = ConnectionPool(connectionFactory: factory)
        _ = try pool.setupConnection(for: hub)
        XCTAssertEqual(factory.urls.map(\.absoluteString), [
            "wss://asset-hub-westend-rpc.n.dwellir.com", "wss://westend-asset-hub-rpc.polkadot.io"
        ])
    }

    func testExistingWestendCatalogueAndCustomSelectionRemainUnchanged() throws {
        let route = AssetHubStakingRoute.routes[2]
        let custom = ChainNodeModel(
            url: try XCTUnwrap(URL(string: "wss://user-westend.example")), name: "Saved custom", apikey: nil
        )
        let selections: [ChainNodeModel?] = [nil, custom]
        for selected in selections {
            let original = try chain(route: route, hub: true)
                .replacingCustomNodes([custom]).replacingSelectedNode(selected)
            let catalog = AssetHubStakingRoute.applying(to: [try chain(route: route, hub: false), original])
            let hub = try XCTUnwrap(catalog.first { $0.chainId == route.stakingChainId })
            XCTAssertEqual(catalog.filter { $0.chainId == route.stakingChainId }.count, 1)
            XCTAssertEqual(hub.nodes, original.nodes)
            XCTAssertEqual(hub.customNodes, Set([custom]))
            XCTAssertEqual(hub.selectedNode, selected)
            XCTAssertEqual(original.selectedNode, selected)
            XCTAssertNil(original.assets.first?.staking)
            let factory = AssetHubRouteConnectionFactory()
            let pool = ConnectionPool(connectionFactory: factory)
            _ = try pool.setupConnection(for: hub)
            XCTAssertEqual(factory.urls, (selected.map { [$0.url] } ?? []) + [try XCTUnwrap(original.nodes.first).url])
        }
    }

    private func chain(route: AssetHubStakingRoute, hub: Bool, parent: String? = nil) throws -> ChainModel {
        let asset: [String: Any] = ["id": route.nativeAssetId, "name": "native", "symbol": "N", "precision": 12,
                                    "isUtility": true, "type": "normal"]
        var json: [String: Any] = ["chainId": hub ? route.stakingChainId : route.relayChainId,
                                   "name": "Polkadot AssetHub", "disabled": false, "assets": [asset],
                                   "nodes": [["url": "wss://example.com", "name": "test"]], "addressPrefix": 42]
        if hub { json["parentId"] = parent ?? route.relayChainId }
        return try JSONDecoder().decode(ChainModel.self, from: JSONSerialization.data(withJSONObject: json))
    }

    private func decodeLedger(extra: String) throws -> StakingLedger {
        try JSONDecoder().decode(StakingLedger.self, from: Data(("{\"stash\":\"" + Data(repeating: 1, count: 32).base64EncodedString() + "\",\"total\":\"1000\",\"active\":\"800\",\"unlocking\":[{\"era\":\"12\",\"value\":\"200\"}]" + extra + "}").utf8))
    }

    private func rewardEngine(duration: Double = 86400, totalPoints: UInt32 = 3) throws -> AssetHubRewardCalculatorEngine {
        let fixture = RelayValidatorMergeFixture()
        let points = try JSONDecoder().decode(EraRewardPoints.self, from: JSONSerialization.data(withJSONObject: [
            "total": String(totalPoints), "individual": [[fixture.first.base64EncodedString(), "2"], [fixture.second.base64EncodedString(), "1"]]
        ]))
        return try AssetHubRewardCalculatorEngine(reward: 45, points: points, validators: [
            fixture.validator(fixture.first), fixture.validator(fixture.second)
        ], eraDuration: duration)
    }
}

final class AssetHubIdentifiedRuntime: RuntimeCodingServiceProtocol, StakingRuntimeIdentifying {
    let chainId: String
    let base: StakingConstantRuntime
    var snapshot: RuntimeSnapshot? { base.snapshot }
    init(chainId: String, values: [fearless.ConstantCodingPath: UInt32] = StakingConstantRuntime.defaults) throws {
        self.chainId = chainId
        base = try StakingConstantRuntime(values: values)
    }

    func fetchCoderFactoryOperation() -> BaseOperation<RuntimeCoderFactoryProtocol> { base.fetchCoderFactoryOperation() }
    func fetchCoderFactory() async throws -> RuntimeCoderFactoryProtocol { try await base.fetchCoderFactory() }
}

private final class AssetHubRouteConnectionFactory: ConnectionFactoryProtocol {
    var urls: [URL] = []

    func createConnection(connectionName _: String?, for urls: [URL], delegate _: WebSocketEngineDelegate) throws -> ChainConnection {
        self.urls = urls
        return MockConnection()
    }
}
