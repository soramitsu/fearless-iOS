import BigInt
import Foundation
import SSFModels
@testable import SSFPolkaswap
import SSFPools
import SSFStorageQueryKit
import SSFUtils
import XCTest
@testable import fearless

final class ReviewedPoolFixture {
    static let targetId = "0x" + String(repeating: "31", count: 32)
    let registry = ReviewedPoolRegistryProbe()
    let keystore = ReviewedPoolKeychainProbe()
    let extrinsic = ReviewedPoolExtrinsicProbe()
    let balances = ReviewedPoolBalanceProbe()
    let upstream = LiquidityReadUpstream()
    let storage = LiquidityReadStorage()
    let chain: ChainModel
    let wallet = AccountGenerator.generateMetaAccount()
    var selected: MetaAccountModel?
    var enabled = true
    var disclaimer = true
    let runtime: BridgeRuntimeProbe

    init(calls: [String] = ["deposit_liquidity", "initialize_pool", "withdraw_liquidity"], register: Bool = true) throws {
        let assets = [Self.asset(id: "xor", currency: PolkamarktConstants.feeAssetId, precision: 2), Self.asset(id: "token", currency: Self.targetId, precision: 3)]
        chain = ChainModel(rank: nil, disabled: false, chainId: PolkamarktConstants.soraChainId, paraId: nil, name: "SORA", assets: Set(assets), xcm: nil, nodes: [], addressPrefix: 69, icon: nil, iosMinAppVersion: nil, identityChain: nil)
        runtime = try BridgeRuntimeProbe(modules: [
            BridgeRuntimeProbe.module("PoolXYK", calls: calls.map { BridgeRuntimeProbe.call($0, arguments: []) }, index: 1),
            BridgeRuntimeProbe.module("TradingPair", calls: register ? [BridgeRuntimeProbe.call("register", arguments: [])] : [], index: 2)
        ])
        selected = wallet
        registry.currentChain = chain; registry.runtime = runtime
        for asset in chain.chainAssets {
            balances.values[asset.chainAssetId] = AccountInfo(ethBalance: 100_000)
        }
        storage.reserveValues = .success([reserves(base: 10000)])
        storage.issuance = .success([Data([1]): 1000])
    }

    func service() throws -> ReviewedPolkaswapPoolsOperationService {
        try XCTUnwrap(ReviewedPolkaswapPoolsOperationService(chain: chain, wallet: wallet, chainRegistry: registry, keystore: keystore, selectedWallet: { [self] in selected }, mutationsEnabled: { [self] in enabled }, disclaimerAccepted: { [self] in disclaimer }, dependencies: ReviewedPoolServiceDependencies(makeExtrinsic: { [self] account, current, provider, engine in
            XCTAssertEqual(account.accountId, wallet.substrateAccountId)
            XCTAssertEqual(current, chain)
            XCTAssertTrue(provider === registry.runtime)
            XCTAssertTrue(engine === registry.engine)
            return extrinsic
        }, makeDataService: { [self] current, _ in
            fearless.PolkaswapLiquidityPoolService(upstream: upstream, poolStorage: storage, chain: current)
        }, makeAccountService: { [self] _ in balances })))
    }

    func supply(base: Decimal = 2, target: Decimal = 3, slippage: Decimal = 1, dex: String = "0", baseId: String = PolkamarktConstants.feeAssetId) -> PoolOperation {
        .substrateSupplyLiquidity(SupplyLiquidityInfo(dexId: dex, baseAsset: PooledAssetInfo(id: baseId, precision: 2), targetAsset: PooledAssetInfo(id: Self.targetId, precision: 3), baseAssetAmount: base, targetAssetAmount: target, slippage: slippage))
    }

    func withdraw(base: Decimal = 3, target: Decimal = 6) -> PoolOperation {
        .substrateRemoveLiquidity(RemoveLiquidityInfo(dexId: "0", baseAsset: PooledAssetInfo(id: PolkamarktConstants.feeAssetId, precision: 2), targetAsset: PooledAssetInfo(id: Self.targetId, precision: 3), baseAssetAmount: base, targetAssetAmount: target, baseAssetReserves: 999, totalIssuances: 999, slippage: 1))
    }

    func pool() -> LiquidityPair {
        LiquidityPair(pairId: pair.poolId, chainId: chain.chainId, baseAssetId: PolkamarktConstants.feeAssetId, targetAssetId: Self.targetId)
    }

    var pair: AssetIdPair {
        AssetIdPair(baseAssetIdCode: PolkamarktConstants.feeAssetId, targetAssetIdCode: Self.targetId)
    }

    func reserves(base: BigUInt) -> PolkaswapPoolReservesInfo {
        PolkaswapPoolReservesInfo(poolId: pair.poolId, reserves: PolkaswapPoolReserves(reserves: base, fee: 20000))
    }

    func addPosition(base: Decimal = 12, target: Decimal = 24, reservesId: String? = "01") {
        upstream.available = .success([pool()])
        upstream.user = .success([AccountPool(poolId: pair.poolId, accountId: wallet.substrateAccountId?.toHex() ?? "", chainId: chain.chainId, baseAssetId: PolkamarktConstants.feeAssetId, targetAssetId: Self.targetId, apy: 0, baseAssetPooled: base, targetAssetPooled: target, accountPoolShare: 1, reservesId: reservesId)])
    }

    func setBalance(_ id: String, amount: BigUInt?) throws {
        let asset = try XCTUnwrap(chain.chainAssets.first { $0.asset.id == id })
        balances.values[asset.chainAssetId] = amount.map { AccountInfo(ethBalance: $0) }
    }

    func assertError(_ expected: ReviewedPolkaswapPoolSubmissionError, operation: PoolOperation? = nil, file: StaticString = #filePath, line: UInt = #line) async throws {
        let service = try service()
        do { _ = try await service.submit(liquidityOperation: operation ?? supply()); XCTFail("Expected review rejection", file: file, line: line) }
        catch { XCTAssertEqual(error as? ReviewedPolkaswapPoolSubmissionError, expected, file: file, line: line) }
        XCTAssertTrue(extrinsic.submissions.isEmpty, file: file, line: line)
    }

    private static func asset(id: String, currency: String, precision: UInt16) -> AssetModel {
        AssetModel(id: id, name: id, symbol: id.uppercased(), precision: precision, icon: nil, currencyId: currency, existentialDeposit: nil, color: nil, isUtility: id == "xor", isNative: id == "xor", staking: nil, purchaseProviders: nil, type: nil, ethereumType: nil, priceProvider: nil, coingeckoPriceId: nil)
    }
}
