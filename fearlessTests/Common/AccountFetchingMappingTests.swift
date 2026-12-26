@testable import fearless
import BigInt
import SSFModels
import XCTest

final class AccountFetchingMappingTests: XCTestCase {
    func testNormalAccountPreservesNonceCountersAndBalances() throws {
        let fixture = try AccountFetchingFixture()
        let asset = try XCTUnwrap(AccountFetchingFixture.assets(types: [.normal]).first)
        try fixture.put(asset, json: fixture.normal)
        let info = try XCTUnwrap(fetch(fixture, asset: asset))
        XCTAssertEqual(info.nonce, 3)
        XCTAssertEqual(info.consumers, 4)
        XCTAssertEqual(info.providers, 5)
        XCTAssertEqual(info.data.free, 1000)
        XCTAssertEqual(info.data.reserved, 200)
        XCTAssertEqual(fixture.repository.singleKeys, [try fixture.key(for: asset)])
    }

    func testEveryOrmlAssetTypeMapsFreeReservedAndFrozenBalances() throws {
        let types: [SubstrateAssetType] = [
            .ormlChain, .ormlAsset, .foreignAsset, .stableAssetPoolToken, .liquidCrowdloan,
            .vToken, .vsToken, .stable, .assetId, .token2, .xcm
        ]
        for type in types {
            let fixture = try AccountFetchingFixture()
            let asset = try XCTUnwrap(AccountFetchingFixture.assets(types: [type]).first)
            try fixture.put(asset, json: fixture.orml)
            let info = try XCTUnwrap(fetch(fixture, asset: asset), type.rawValue)
            XCTAssertEqual(info.data.free, 1000, type.rawValue)
            XCTAssertEqual(info.data.reserved, 200, type.rawValue)
            XCTAssertEqual(info.data.frozen, 40, type.rawValue)
            XCTAssertEqual(info.nonce, 0, type.rawValue)
        }
    }

    func testSoraUtilityUsesSystemAccountMapping() throws {
        let fixture = try AccountFetchingFixture()
        let asset = try XCTUnwrap(AccountFetchingFixture.assets(types: [.soraAsset], sora: true).first)
        try fixture.put(asset, json: fixture.normal)
        XCTAssertEqual(try fetch(fixture, asset: asset)?.nonce, 3)
        XCTAssertEqual(try fetch(fixture, asset: asset)?.data.free, 1000)
    }

    func testSoraNonUtilityUsesTokenAccountMapping() throws {
        let fixture = try AccountFetchingFixture()
        let assets = AccountFetchingFixture.assets(types: [.soraAsset, .soraAsset], sora: true)
        let asset = try XCTUnwrap(assets.last)
        try fixture.put(asset, json: fixture.orml)
        let info = try XCTUnwrap(fetch(fixture, asset: asset))
        XCTAssertEqual(info.nonce, 0)
        XCTAssertEqual(info.data.frozen, 40)
    }

    func testEthereumJSONBalanceDoesNotRequireSubstrateRuntime() throws {
        let fixture = try AccountFetchingFixture()
        fixture.registry.hasRuntime = false
        let asset = try XCTUnwrap(AccountFetchingFixture.assets(types: [nil], ethereum: true).first)
        try fixture.put(asset, json: fixture.normal)
        XCTAssertEqual(try fetch(fixture, asset: asset)?.data.free, 1000)
    }

    func testMissingStoredAccountReturnsUnavailableBalance() throws {
        let fixture = try AccountFetchingFixture()
        let asset = try XCTUnwrap(AccountFetchingFixture.assets(types: [.normal]).first)
        XCTAssertNil(try fetch(fixture, asset: asset))
    }

    func testMissingRuntimeCompletesEachMappingWithUnavailableBalance() throws {
        for type: SubstrateAssetType in [.normal, .ormlAsset, .assets, .equilibrium] {
            let fixture = try AccountFetchingFixture()
            fixture.registry.hasRuntime = false
            let asset = try XCTUnwrap(AccountFetchingFixture.assets(types: [type]).first)
            try fixture.put(asset, json: fixture.normal)
            XCTAssertNil(try fetch(fixture, asset: asset), type.rawValue)
        }
    }

    func testRuntimeFailureCompletesEachMappingWithUnavailableBalance() throws {
        for type: SubstrateAssetType in [.normal, .ormlAsset, .assets, .equilibrium] {
            let fixture = try AccountFetchingFixture()
            fixture.registry.runtime.failure = fixture.error
            let asset = try XCTUnwrap(AccountFetchingFixture.assets(types: [type]).first)
            try fixture.put(asset, json: fixture.normal)
            XCTAssertNil(try fetch(fixture, asset: asset), type.rawValue)
        }
    }

    func testMalformedPayloadCompletesEachMappingWithUnavailableBalance() throws {
        for type: SubstrateAssetType in [.normal, .ormlAsset, .assets, .equilibrium] {
            let fixture = try AccountFetchingFixture()
            let asset = try XCTUnwrap(AccountFetchingFixture.assets(types: [type]).first)
            try fixture.put(asset, json: "malformed")
            XCTAssertNil(try fetch(fixture, asset: asset), type.rawValue)
        }
    }

    func testEthereumMalformedPayloadDoesNotBecomeZero() throws {
        let fixture = try AccountFetchingFixture()
        let asset = try XCTUnwrap(AccountFetchingFixture.assets(types: [nil], ethereum: true).first)
        try fixture.put(asset, json: "malformed")
        XCTAssertNil(try fetch(fixture, asset: asset))
    }

    func testAssetsPalletBalanceMapsWithoutInventingReservedOrFrozenFunds() throws {
        let fixture = try AccountFetchingFixture()
        let asset = try XCTUnwrap(AccountFetchingFixture.assets(types: [.assets]).first)
        try fixture.put(asset, json: fixture.assetAccount)
        let info = try XCTUnwrap(fetch(fixture, asset: asset))
        XCTAssertEqual(info.data.free, 1000)
        XCTAssertEqual(info.data.reserved, 0)
        XCTAssertEqual(info.data.frozen, 0)
    }

    func testNullStoredValuesCompleteAsUnavailableForEveryDecoder() throws {
        for type: SubstrateAssetType in [.normal, .ormlAsset, .assets, .equilibrium] {
            let fixture = try AccountFetchingFixture()
            let asset = try XCTUnwrap(AccountFetchingFixture.assets(types: [type]).first)
            try fixture.put(asset, json: NSNull())
            XCTAssertNil(try fetch(fixture, asset: asset), type.rawValue)
        }
    }

    func testSystemAccountFetchDecodesRealScaleUsingRuntimeMetadata() throws {
        let fixture = try AccountFetchingFixture(realRuntime: true)
        let asset = try XCTUnwrap(AccountFetchingFixture.assets(types: [.normal]).first)
        try fixture.putScaleNormal(asset)
        let info = try XCTUnwrap(fetch(fixture, asset: asset))
        XCTAssertEqual(info.nonce, 3)
        XCTAssertEqual(info.consumers, 4)
        XCTAssertEqual(info.providers, 5)
        XCTAssertEqual(info.data.free, 1000)
        XCTAssertEqual(info.data.reserved, 200)
        XCTAssertEqual(info.data.frozen, 40)
    }

    func testTruncatedScaleAccountCompletesAsUnavailable() throws {
        let fixture = try AccountFetchingFixture(realRuntime: true)
        let asset = try XCTUnwrap(AccountFetchingFixture.assets(types: [.normal]).first)
        try fixture.putScaleNormal(asset, truncated: true)
        XCTAssertNil(try fetch(fixture, asset: asset))
    }

    private func fetch(_ fixture: AccountFetchingFixture, asset: ChainAsset) throws -> AccountInfo? {
        let done = expectation(description: "single account mapping")
        var received: AccountInfo?
        fixture.service.fetch(for: asset, accountId: try fixture.account(for: asset)) { chainAsset, info in
            XCTAssertEqual(chainAsset, asset)
            received = info
            done.fulfill()
        }
        wait(for: [done], timeout: 1)
        return received
    }
}
