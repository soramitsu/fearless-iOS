import BigInt
import RobinHood
import SSFModels
import XCTest
@testable import fearless

final class WalletLocalRuntimeContractTests: XCTestCase {
    func testNormalAccountPreservesCountersAndBalanceComponents() throws {
        let fixture = try WalletLocalSubscriptionFixture()
        try fixture.subscribe(self)
        try fixture.emit(self, [.insert(newItem: fixture.data(fixture.normal))])
        let info = try XCTUnwrap(fixture.subscriber.events.last?.result.get())
        XCTAssertEqual(info.nonce, 3)
        XCTAssertEqual(info.consumers, 4)
        XCTAssertEqual(info.providers, 5)
        XCTAssertEqual(info.data.free, 1000)
        XCTAssertEqual(info.data.reserved, 200)
        XCTAssertEqual(info.data.frozen, 40)
        XCTAssertEqual(fixture.factory.runtimeRequests, [fixture.asset.chain.chainId])
    }

    func testOrmlAccountPreservesFreeReservedAndFrozen() throws {
        let fixture = try WalletLocalSubscriptionFixture(type: .ormlAsset)
        try fixture.subscribe(self)
        try fixture.emit(self, [.insert(newItem: fixture.data(fixture.orml))])
        let info = try XCTUnwrap(fixture.subscriber.events.last?.result.get())
        XCTAssertEqual(info.nonce, 0)
        XCTAssertEqual(info.data.free, 1000)
        XCTAssertEqual(info.data.reserved, 200)
        XCTAssertEqual(info.data.frozen, 40)
    }

    func testAssetsAccountMapsBalanceToFreeWithNoInventedLocks() throws {
        let fixture = try WalletLocalSubscriptionFixture(type: .assets)
        try fixture.subscribe(self)
        try fixture.emit(self, [.insert(newItem: fixture.data(fixture.assetsAccount))])
        let info = try XCTUnwrap(fixture.subscriber.events.last?.result.get())
        XCTAssertEqual(info.data.free, 1000)
        XCTAssertEqual(info.data.reserved, 0)
        XCTAssertEqual(info.data.frozen, 0)
    }

    func testEquilibriumBalanceUsesAssetCurrencyIdentity() throws {
        let fixture = try WalletLocalSubscriptionFixture(type: .equilibrium)
        try fixture.subscribe(self)
        try fixture.emit(self, [.insert(newItem: fixture.data(fixture.equilibrium))])
        XCTAssertEqual(try fixture.subscriber.events.last?.result.get()?.data.free, 1000)
        XCTAssertEqual(fixture.subscriber.events.last?.asset.asset.currencyId, "1")
    }

    func testSoraUtilityUsesSystemAccountFormat() throws {
        let fixture = try WalletLocalSubscriptionFixture(type: .soraAsset, sora: true)
        try fixture.subscribe(self)
        try fixture.emit(self, [.insert(newItem: fixture.data(fixture.normal))])
        XCTAssertEqual(try fixture.subscriber.events.last?.result.get()?.nonce, 3)
    }

    func testEveryOrmlCompatibleTypeUsesTokenBalanceFormat() throws {
        let types: [SubstrateAssetType] = [
            .ormlChain, .ormlAsset, .foreignAsset, .stableAssetPoolToken, .liquidCrowdloan,
            .vToken, .vsToken, .stable, .assetId, .token2, .xcm
        ]
        for type in types {
            let fixture = try WalletLocalSubscriptionFixture(type: type)
            try fixture.subscribe(self)
            try fixture.emit(self, [.insert(newItem: fixture.data(fixture.orml))])
            XCTAssertEqual(try fixture.subscriber.events.last?.result.get()?.data.free, 1000, "\(type)")
            XCTAssertEqual(try fixture.subscriber.events.last?.result.get()?.data.frozen, 40, "\(type)")
        }
    }

    func testOptionalRuntimePayloadsPublishAbsenceForEachStorageFamily() throws {
        for type: SubstrateAssetType in [.normal, .ormlAsset, .assets, .equilibrium] {
            let fixture = try WalletLocalSubscriptionFixture(type: type)
            try fixture.subscribe(self)
            try fixture.emit(self, [.update(newItem: fixture.data(NSNull()))])
            XCTAssertNil(try fixture.subscriber.events.last?.result.get(), "\(type)")
            XCTAssertEqual(fixture.subscriber.events.count, 2)
        }
    }

    func testRuntimeFactoryFailurePreservesErrorForEachStorageFamily() throws {
        for type: SubstrateAssetType in [.normal, .ormlAsset, .assets, .equilibrium] {
            let fixture = try WalletLocalSubscriptionFixture(type: type)
            let failure = NSError(domain: "wallet-local-runtime", code: 41)
            fixture.factory.runtime.failure = failure
            try fixture.subscribe(self)
            try fixture.emit(self, [.update(newItem: fixture.data(NSNull()))])
            guard case let .failure(error) = fixture.subscriber.events.last?.result else {
                XCTFail("Expected original runtime failure for \(type)"); continue
            }
            XCTAssertEqual(error as NSError, failure)
        }
    }

    func testMissingRuntimeReportsUnavailableInsteadOfLeavingBalancePending() throws {
        for type: SubstrateAssetType in [.normal, .ormlAsset, .assets, .equilibrium] {
            let fixture = try WalletLocalSubscriptionFixture(type: type)
            fixture.factory.hasRuntime = false
            try fixture.subscribe(self)
            try fixture.emit(self, [.update(newItem: fixture.data(NSNull()))])
            guard case let .failure(error) = fixture.subscriber.events.last?.result,
                  let registryError = error as? ChainRegistryError,
                  case .runtimeMetadaUnavailable = registryError else {
                XCTFail("Expected runtime-unavailable failure for \(type)"); continue
            }
        }
    }

    func testMalformedRuntimePayloadReportsErrorForEachStorageFamily() throws {
        for type: SubstrateAssetType in [.normal, .ormlAsset, .assets, .equilibrium] {
            let fixture = try WalletLocalSubscriptionFixture(type: type)
            try fixture.subscribe(self)
            fixture.emit(self, [.update(newItem: AccountInfoStorageWrapper(identifier: "row", data: Data([0xFF])))])
            guard case .failure = fixture.subscriber.events.last?.result else {
                XCTFail("Expected decoding failure for \(type)"); continue
            }
        }
    }

    func testRealScaleAccountBytesDecodeThroughReviewedRuntimeMetadata() throws {
        let fixture = try WalletLocalSubscriptionFixture(realRuntime: true)
        let encoderFixture = try AccountFetchingFixture(realRuntime: true)
        try encoderFixture.putScaleNormal(fixture.asset)
        let encoded = try XCTUnwrap(encoderFixture.repository.items.first)
        try fixture.subscribe(self)
        fixture.emit(self, [.insert(newItem: encoded)])
        let info = try XCTUnwrap(fixture.subscriber.events.last?.result.get())
        XCTAssertEqual(info.nonce, 3)
        XCTAssertEqual(info.data.free, 1000)
        XCTAssertEqual(info.data.reserved, 200)
        XCTAssertEqual(info.data.frozen, 40)
    }

    func testTruncatedRealScaleBytesAreReportedAsDecodingFailure() throws {
        let fixture = try WalletLocalSubscriptionFixture(realRuntime: true)
        let encoderFixture = try AccountFetchingFixture(realRuntime: true)
        try encoderFixture.putScaleNormal(fixture.asset, truncated: true)
        let encoded = try XCTUnwrap(encoderFixture.repository.items.first)
        try fixture.subscribe(self)
        fixture.emit(self, [.insert(newItem: encoded)])
        guard case .failure = fixture.subscriber.events.last?.result else {
            return XCTFail("Expected malformed SCALE failure")
        }
    }

    func testSoraNonUtilityUsesTokenAccountFormat() throws {
        let assets = AccountFetchingFixture.assets(types: [.soraAsset, .soraAsset], sora: true)
        let fixture = try WalletLocalSubscriptionFixture(requestedAsset: assets[1])
        try fixture.subscribe(self)
        try fixture.emit(self, [.insert(newItem: fixture.data(fixture.orml))])
        let info = try XCTUnwrap(fixture.subscriber.events.last?.result.get())
        XCTAssertEqual(info.nonce, 0)
        XCTAssertEqual(info.data.free, 1000)
        XCTAssertEqual(info.data.frozen, 40)
        XCTAssertEqual(fixture.subscriber.events.last?.asset.asset.id, "1")
    }

    func testEquilibriumPublishesSeparateCurrencyBalancesForEachAsset() throws {
        let assets = AccountFetchingFixture.assets(types: [.equilibrium, .equilibrium])
        let fixture = try WalletLocalSubscriptionFixture(requestedAsset: assets[0])
        try fixture.subscribe(self)
        let json: [String: Any] = [
            "nonce": "0", "consumers": "0", "providers": "1", "sufficients": "0",
            "data": ["V0", ["balance": [["1", ["Positive", "1000"]], ["2", ["Positive", "2000"]]]]]
        ]
        try fixture.emit(self, [.insert(newItem: fixture.data(json))], expectedDeliveries: 2)
        let updates = Array(fixture.subscriber.events.dropFirst())
        XCTAssertEqual(updates.count, 2)
        let balances = try Dictionary(uniqueKeysWithValues: updates.map {
            let info = try XCTUnwrap($0.result.get())
            return ($0.asset.asset.id, info.data.free)
        })
        XCTAssertEqual(balances["0"], 1000)
        XCTAssertEqual(balances["1"], 2000)
        XCTAssertTrue(updates.allSatisfy { $0.accountId == WalletLocalSubscriptionFixture.account })
    }
}
