import BigInt
@testable import fearless
import SSFModels
import XCTest

final class DemeterBalanceProviderContractTests: XCTestCase {
    private typealias F = DemeterContractFixture

    private func fixture(assets: [AssetModel]? = nil, account: Bool = true) -> (ChainModel, fearless.MetaAccountModel, DemeterContractRemote, DemeterAuthoritativeBalanceProvider) {
        let chain = F.chain(assets ?? [F.asset("catalog-pool", currency: F.token, symbol: "XOR"), F.asset("catalog-fee", currency: F.fee, symbol: "XOR")])
        let wallet = F.wallet(account: account)
        let remote = DemeterContractRemote()
        return (chain, wallet, remote, DemeterAuthoritativeBalanceProvider(wallet: wallet, chain: chain, accountInfoRemoteService: remote))
    }

    func testRuntimeCurrencyIdentityWinsOverCatalogIdsAndDuplicateSymbols() async {
        let (chain, wallet, remote, provider) = fixture()
        for asset in chain.chainAssets {
            remote.values[asset.chainAssetId] = F.info(free: asset.asset.id == "catalog-pool" ? 321 : 17)
        }
        let result = await provider.balances(for: F.identity())
        XCTAssertEqual(result, F.balances(pool: 321, fee: 17))
        XCTAssertEqual(remote.reads.count, 1)
        XCTAssertEqual(remote.reads.first?.0, chain)
        XCTAssertEqual(remote.reads.first?.1, wallet)
    }

    func testMatchingSymbolCannotSubstituteForMissingPoolCurrency() async {
        let (chain, _, remote, provider) = fixture(assets: [F.asset("pretend-pool", currency: F.other, symbol: "SAME"), F.asset("fee", currency: F.fee)])
        for asset in chain.chainAssets {
            remote.values[asset.chainAssetId] = F.info(free: 999)
        }
        let result = await provider.balances(for: F.identity())
        XCTAssertNil(result.poolAssetKey)
        XCTAssertNil(result.poolAssetSpendable)
        XCTAssertEqual(result.feeAssetKey, F.key(F.fee))
        XCTAssertEqual(result.feeSpendable, 999)
        XCTAssertEqual(remote.reads.count, 1)
    }

    func testDuplicateCaseEquivalentPoolCurrenciesDoNotChooseArbitraryBalance() async {
        let (chain, _, remote, provider) = fixture(assets: [F.asset("pool-a", currency: F.token), F.asset("pool-b", currency: F.token.uppercased()), F.asset("fee", currency: F.fee)])
        XCTAssertEqual(chain.assets.count, 3)
        for asset in chain.chainAssets {
            remote.values[asset.chainAssetId] = F.info(free: asset.asset.id == "fee" ? 7 : 500)
        }
        let result = await provider.balances(for: F.identity())
        XCTAssertNil(result.poolAssetKey)
        XCTAssertNil(result.poolAssetSpendable)
        XCTAssertEqual(result.feeSpendable, 7)
        XCTAssertEqual(remote.reads.count, 1)
    }

    func testDuplicateFeeCurrenciesRejectWithoutRequestingRemoteBalances() async {
        let (chain, _, remote, provider) = fixture(assets: [F.asset("pool", currency: F.token), F.asset("fee-a", currency: F.fee), F.asset("fee-b", currency: F.fee.uppercased())])
        XCTAssertEqual(chain.assets.count, 3)
        let result = await provider.balances(for: F.identity())
        XCTAssertEqual(result.poolAssetKey, F.key(F.token))
        XCTAssertNil(result.feeAssetKey)
        XCTAssertNil(result.poolAssetSpendable)
        XCTAssertNil(result.feeSpendable)
        XCTAssertTrue(remote.reads.isEmpty)
    }

    func testMissingWalletAccountRejectsBeforeRemoteService() async {
        let (chain, wallet, remote, provider) = fixture(account: false)
        XCTAssertNil(wallet.fetch(for: chain.accountRequest()))
        let result = await provider.balances(for: F.identity())
        XCTAssertEqual(result.poolAssetKey, F.key(F.token))
        XCTAssertEqual(result.feeAssetKey, F.key(F.fee))
        XCTAssertNil(result.poolAssetSpendable)
        XCTAssertNil(result.feeSpendable)
        XCTAssertTrue(remote.reads.isEmpty)
    }

    func testMissingCanonicalFeeCurrencyDoesNotUseUtilityFlagOrSymbol() async {
        let (_, _, remote, provider) = fixture(assets: [F.asset("pool", currency: F.token), F.asset("xor", currency: F.other, symbol: "XOR", utility: true)])
        let result = await provider.balances(for: F.identity())
        XCTAssertEqual(result.poolAssetKey, F.key(F.token))
        XCTAssertNil(result.feeAssetKey)
        XCTAssertNil(result.poolAssetSpendable)
        XCTAssertNil(result.feeSpendable)
        XCTAssertTrue(remote.reads.isEmpty)
    }

    func testRemoteFailureDoesNotReusePreviouslyReturnedBalancesAndCanRecover() async {
        let (chain, _, remote, provider) = fixture()
        for asset in chain.chainAssets {
            remote.values[asset.chainAssetId] = F.info(free: 100)
        }
        let initial = await provider.balances(for: F.identity())
        XCTAssertEqual(initial.poolAssetSpendable, 100)
        remote.failure = DemeterContractFailure()
        let failed = await provider.balances(for: F.identity())
        XCTAssertEqual(failed.poolAssetKey, F.key(F.token))
        XCTAssertEqual(failed.feeAssetKey, F.key(F.fee))
        XCTAssertNil(failed.poolAssetSpendable)
        XCTAssertNil(failed.feeSpendable)
        remote.failure = nil
        for asset in chain.chainAssets {
            remote.values[asset.chainAssetId] = F.info(free: 23)
        }
        let recovered = await provider.balances(for: F.identity())
        XCTAssertEqual(recovered.poolAssetSpendable, 23)
        XCTAssertEqual(recovered.feeSpendable, 23)
        XCTAssertEqual(remote.reads.count, 3)
    }

    func testMissingExactPoolAccountRowDoesNotConsumeAnotherReturnedAsset() async throws {
        let (chain, _, remote, provider) = fixture()
        let fee = try XCTUnwrap(chain.chainAssets.first { $0.asset.currencyId == F.fee })
        remote.values[fee.chainAssetId] = F.info(free: 12)
        remote.values[ChainAssetId(chainId: "unrelated-chain", assetId: "unrelated-asset")] = F.info(free: 9999)
        let result = await provider.balances(for: F.identity())
        XCTAssertEqual(result.poolAssetKey, F.key(F.token))
        XCTAssertNil(result.poolAssetSpendable)
        XCTAssertEqual(result.feeSpendable, 12)
        XCTAssertEqual(remote.reads.count, 1)
    }

    func testSpendableSubtractsFrozenClampsAtZeroAndNeverAddsReserved() async {
        let (chain, _, remote, provider) = fixture()
        for asset in chain.chainAssets {
            remote.values[asset.chainAssetId] = asset.asset.id == "catalog-pool"
                ? F.info(free: 90, frozen: 100, reserved: 999)
                : F.info(free: 100, frozen: 40, reserved: 999)
        }
        let result = await provider.balances(for: F.identity())
        XCTAssertEqual(result.poolAssetSpendable, 0)
        XCTAssertEqual(result.feeSpendable, 60)
        XCTAssertEqual(remote.reads.count, 1)
    }

    func testSameXorPoolAndFeeUseOneExactAccountRowAndSingleRemoteRead() async throws {
        let (chain, _, remote, provider) = fixture(assets: [F.asset("fee-row", currency: F.fee)])
        let asset = try XCTUnwrap(chain.chainAssets.first)
        remote.values[asset.chainAssetId] = F.info(free: 100, frozen: 3, reserved: 500)
        let result = await provider.balances(for: F.identity(token: F.fee.uppercased()))
        XCTAssertEqual(result.poolAssetKey, F.key(F.fee))
        XCTAssertEqual(result.feeAssetKey, F.key(F.fee))
        XCTAssertEqual(result.poolAssetSpendable, 97)
        XCTAssertEqual(result.feeSpendable, 97)
        XCTAssertEqual(remote.reads.count, 1)
    }
}
