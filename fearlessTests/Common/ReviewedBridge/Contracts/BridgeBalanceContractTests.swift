import SSFModels
import XCTest
@testable import fearless

final class BridgeBalanceContractTests: XCTestCase {
    func testBalancesUseSpendableAmountsAndCanonicalAssetKeys() async throws {
        let fixture = try BridgeBalanceFixture()
        fixture.put(fixture.origin, free: 100, frozen: 40, reserved: 70)
        fixture.put(fixture.fee, free: 30, frozen: 10, reserved: 90)
        let result = await fixture.provider().balances()
        XCTAssertEqual(result.originSpendable, 60)
        XCTAssertEqual(result.feeSpendable, 20)
        guard case let .soraAsset(currency) = fixture.definition.execution.asset else {
            return XCTFail("Fixture must use a canonical SORA token")
        }
        XCTAssertEqual(result.originAssetKey, AssetKey(
            ecosystem: "substrate", chainId: fixture.definition.originChainId, assetId: currency
        ))
        XCTAssertEqual(result.feeAssetKey, ChainAsset(chain: fixture.chain(), asset: fixture.fee).assetKey)
        XCTAssertEqual(fixture.remote.chainIds, [fixture.definition.originChainId])
        XCTAssertEqual(fixture.remote.walletIds, [BridgeContractModels.wallet().metaId])
    }

    func testSameOriginAndFeeAssetUsesOneAuthoritativeRecord() async throws {
        let fixture = try BridgeBalanceFixture()
        let token = BridgeContractModels.token(fixture.definition, utility: true)
        fixture.put(token, free: 80, frozen: 30)
        let result = await fixture.provider(assets: [token]).balances()
        XCTAssertEqual(result.originSpendable, 50)
        XCTAssertEqual(result.feeSpendable, 50)
        XCTAssertEqual(result.originAssetKey, result.feeAssetKey)
        XCTAssertEqual(fixture.remote.chainIds.count, 1)
    }

    func testMissingOriginCatalogEntryDoesNotFetchUnrelatedBalances() async throws {
        let fixture = try BridgeBalanceFixture()
        let result = await fixture.provider(assets: [fixture.fee]).balances()
        XCTAssertNil(result.originAssetKey)
        XCTAssertNotNil(result.feeAssetKey)
        XCTAssertNil(result.originSpendable)
        XCTAssertNil(result.feeSpendable)
        XCTAssertTrue(fixture.remote.chainIds.isEmpty)
    }

    func testMissingUtilityAssetDoesNotTreatTheOriginTokenAsAFeeAsset() async throws {
        let fixture = try BridgeBalanceFixture()
        let result = await fixture.provider(assets: [fixture.origin]).balances()
        XCTAssertNotNil(result.originAssetKey)
        XCTAssertNil(result.feeAssetKey)
        XCTAssertNil(result.originSpendable)
        XCTAssertTrue(fixture.remote.chainIds.isEmpty)
    }

    func testAmbiguousUtilityAssetsRejectTheBalanceSnapshot() async throws {
        let fixture = try BridgeBalanceFixture()
        let assets = [fixture.origin, fixture.fee, BridgeContractModels.fee("other-fee")]
        let result = await fixture.provider(assets: assets).balances()
        XCTAssertNil(result.feeAssetKey)
        XCTAssertNil(result.originSpendable)
        XCTAssertNil(result.feeSpendable)
        XCTAssertTrue(fixture.remote.chainIds.isEmpty)
    }

    func testWalletWithoutOriginAccountDoesNotFetchOrInventZeroBalances() async throws {
        let fixture = try BridgeBalanceFixture()
        let result = await fixture.provider(wallet: BridgeContractModels.wallet(hasAccount: false)).balances()
        XCTAssertNotNil(result.originAssetKey)
        XCTAssertNotNil(result.feeAssetKey)
        XCTAssertNil(result.originSpendable)
        XCTAssertNil(result.feeSpendable)
        XCTAssertTrue(fixture.remote.chainIds.isEmpty)
    }

    func testRemoteFailurePreservesAssetIdentityButLeavesBothBalancesUnknown() async throws {
        let fixture = try BridgeBalanceFixture()
        fixture.put(fixture.origin, free: 100)
        fixture.put(fixture.fee, free: 100)
        fixture.remote.failure = BridgeContractFailure.balance
        let result = await fixture.provider().balances()
        XCTAssertNotNil(result.originAssetKey)
        XCTAssertNotNil(result.feeAssetKey)
        XCTAssertNil(result.originSpendable)
        XCTAssertNil(result.feeSpendable)
        XCTAssertEqual(fixture.remote.chainIds.count, 1)
    }

    func testMissingOriginResponseDoesNotBorrowTheUtilityBalance() async throws {
        let fixture = try BridgeBalanceFixture()
        fixture.put(fixture.fee, free: 50)
        let result = await fixture.provider().balances()
        XCTAssertNil(result.originSpendable)
        XCTAssertEqual(result.feeSpendable, 50)
    }

    func testMissingFeeResponseDoesNotBorrowTheOriginBalance() async throws {
        let fixture = try BridgeBalanceFixture()
        fixture.put(fixture.origin, free: 70)
        let result = await fixture.provider().balances()
        XCTAssertEqual(result.originSpendable, 70)
        XCTAssertNil(result.feeSpendable)
    }

    func testAuthoritativeZeroIsDistinctFromAnUnknownBalance() async throws {
        let fixture = try BridgeBalanceFixture()
        fixture.put(fixture.origin, free: 0)
        fixture.put(fixture.fee, free: 0)
        let result = await fixture.provider().balances()
        XCTAssertEqual(result.originSpendable, 0)
        XCTAssertEqual(result.feeSpendable, 0)
    }

    func testFrozenAmountAboveFreeBalanceClampsSpendableToZero() async throws {
        let fixture = try BridgeBalanceFixture()
        fixture.put(fixture.origin, free: 20, frozen: 30)
        fixture.put(fixture.fee, free: 10, frozen: 15)
        let result = await fixture.provider().balances()
        XCTAssertEqual(result.originSpendable, 0)
        XCTAssertEqual(result.feeSpendable, 0)
    }

    func testEachBalanceRequestFetchesFreshAuthoritativeValues() async throws {
        let fixture = try BridgeBalanceFixture()
        let provider = fixture.provider()
        fixture.put(fixture.origin, free: 100)
        fixture.put(fixture.fee, free: 10)
        let before = await provider.balances()
        fixture.put(fixture.origin, free: 30)
        fixture.put(fixture.fee, free: 1)
        let after = await provider.balances()
        XCTAssertEqual(before.originSpendable, 100)
        XCTAssertEqual(after.originSpendable, 30)
        XCTAssertEqual(after.feeSpendable, 1)
        XCTAssertEqual(fixture.remote.chainIds.count, 2)
    }
}
