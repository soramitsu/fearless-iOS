import BigInt
@testable import fearless
import Foundation
import IrohaCrypto
import SSFModels
import SSFUtils
import XCTest

enum DemeterContractFixture {
    static let chainId = "7e4e32d0feafd4f9c9414b0be86373f9a1efa904809b683453a9af6856d38ad5"
    static let base = "0x01" + String(repeating: "00", count: 31)
    static let fee = "0x02" + String(repeating: "00", count: 31)
    static let token = "0x03" + String(repeating: "00", count: 31)
    static let reward = "0x04" + String(repeating: "00", count: 31)
    static let other = "0x05" + String(repeating: "00", count: 31)
    static let huge = "340282366920938463463374607431768211456"

    static func identity(base: String = DemeterContractFixture.base, token: String = DemeterContractFixture.token, reward: String = DemeterContractFixture.reward, farm: Bool = true) -> DemeterPoolIdentity {
        DemeterPoolIdentity(baseAssetId: base, poolAssetId: token, rewardAssetId: reward, isFarm: farm)
    }

    static func pool(_ identity: DemeterPoolIdentity = DemeterContractFixture.identity(), removed: Bool = false, multiplier: String = "3") -> DemeterPool {
        DemeterPool(identity: identity, multiplier: multiplier, depositFee: "2", isCore: true,
                    totalTokensInPool: "500", rewards: "17", rewardsToBeDistributed: "19", isRemoved: removed)
    }

    static func capabilities(pallet: Bool = true, storage: Set<String> = ["Pools", "TokenInfos", "UserInfos"], calls: Set<String> = ["deposit", "withdraw", "getRewards"]) -> DemeterRuntimeCapabilities {
        DemeterRuntimeCapabilities(palletAvailable: pallet, storage: storage, calls: calls)
    }

    static func position(_ identity: DemeterPoolIdentity = DemeterContractFixture.identity(), amount: String = "100", rewards: String = "7") -> DemeterAccountPosition {
        DemeterAccountPosition(identity: identity, pooledTokens: amount, rewards: rewards)
    }

    static func snapshot(pools: [DemeterPool] = [DemeterContractFixture.pool()], positions: [DemeterAccountPosition] = [DemeterContractFixture.position()], capabilities: DemeterRuntimeCapabilities = DemeterContractFixture.capabilities()) -> DemeterSnapshot {
        DemeterSnapshot(pools: pools, rewardTokens: [:], positions: positions, capabilities: capabilities)
    }

    static func key(_ asset: String, chain: String = DemeterContractFixture.chainId) -> AssetKey {
        AssetKey(ecosystem: "substrate", chainId: chain, assetId: asset)
    }

    static func balances(poolKey: AssetKey? = DemeterContractFixture.key(DemeterContractFixture.token), feeKey: AssetKey? = DemeterContractFixture.key(DemeterContractFixture.fee), pool: BigUInt? = 100, fee: BigUInt? = 10) -> DemeterAuthoritativeBalances {
        DemeterAuthoritativeBalances(poolAssetKey: poolKey, feeAssetKey: feeKey, poolAssetSpendable: pool, feeSpendable: fee)
    }

    static func boundPool(_ mutation: DemeterMutation) -> DemeterPool {
        switch mutation {
        case let .deposit(pool, _), let .withdraw(pool, _), let .claim(pool): pool
        }
    }

    static func assertError(_ expected: DemeterSubmissionError, file: StaticString = #filePath, line: UInt = #line, _ body: () throws -> Void) {
        XCTAssertThrowsError(try body(), file: file, line: line) { error in
            XCTAssertEqual(error as? DemeterSubmissionError, expected, file: file, line: line)
        }
    }

    static func asset(_ id: String, currency: String, symbol: String = "SAME", utility: Bool? = nil) -> AssetModel {
        AssetModel(id: id, name: id, symbol: symbol, precision: 18, icon: nil, currencyId: currency,
                   existentialDeposit: nil, color: nil, isUtility: utility ?? (currency == fee), isNative: utility ?? (currency == fee),
                   staking: nil, purchaseProviders: nil, type: nil, ethereumType: nil, priceProvider: nil, coingeckoPriceId: nil)
    }

    static func chain(_ assets: [AssetModel]) -> ChainModel {
        ChainModel(rank: nil, disabled: false, chainId: chainId, paraId: nil, name: "Synthetic SORA", assets: Set(assets),
                   xcm: nil, nodes: [], addressPrefix: 69, icon: nil, iosMinAppVersion: nil, identityChain: nil)
    }

    static func wallet(account: Bool = true) -> fearless.MetaAccountModel {
        let bytes = account ? Data(repeating: 0x31, count: 32) : nil
        return fearless.MetaAccountModel(metaId: "demeter-contract-wallet", name: "Synthetic", substrateAccountId: bytes,
                                         substrateCryptoType: 0, substratePublicKey: bytes, ethereumAddress: nil, ethereumPublicKey: nil,
                                         chainAccounts: [], assetKeysOrder: nil, canExportEthereumMnemonic: false, unusedChainIds: nil,
                                         selectedCurrency: Currency.defaultCurrency(), networkManagmentFilter: nil, assetsVisibility: [],
                                         hasBackup: false, favouriteChainIds: [])
    }

    static func info(free: BigUInt, frozen: BigUInt = 0, reserved: BigUInt = 0) -> AccountInfo {
        AccountInfo(nonce: 0, consumers: 0, providers: 0, data: AccountData(free: free, reserved: reserved, frozen: frozen))
    }
}

final class DemeterContractRemote: AccountInfoRemoteService {
    var values: [ChainAssetId: AccountInfo?] = [:]
    var failure: Error?
    var reads: [(ChainModel, fearless.MetaAccountModel)] = []

    func fetchAccountInfos(for chain: ChainModel, wallet: fearless.MetaAccountModel) async throws -> [ChainAssetId: AccountInfo?] {
        reads.append((chain, wallet))
        if let failure {
            throw failure
        }
        return values
    }

    func fetchAccountInfo(for _: ChainAsset, wallet _: fearless.MetaAccountModel) async throws -> AccountInfo? {
        XCTFail("Demeter authorization must request the authoritative chain balance set")
        throw DemeterContractFailure()
    }
}

final class DemeterContractFailure: Error {}

final class DemeterContractBuilder: ExtrinsicBuilderProtocol {
    var paths: [String] = []
    var deposits: [DemeterDepositCall] = []
    var withdrawals: [DemeterWithdrawCall] = []
    var claims: [DemeterClaimCall] = []
    var encoded: [Data] = []
    var failure: Error?

    func adding(call: some RuntimeCallable) throws -> Self {
        if let failure {
            throw failure
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        try encoded.append(encoder.encode(call))
        paths.append(call.moduleName + "." + call.callName)
        if let args = call.args as? DemeterDepositCall {
            deposits.append(args)
        }
        if let args = call.args as? DemeterWithdrawCall {
            withdrawals.append(args)
        }
        if let args = call.args as? DemeterClaimCall {
            claims.append(args)
        }
        return self
    }

    func with(address _: some Codable) throws -> Self {
        XCTFail("Unexpected address mutation"); return self
    }

    func with(nonce _: UInt32) -> Self {
        XCTFail("Unexpected nonce mutation"); return self
    }

    func with(era _: Era, blockHash _: String) -> Self {
        XCTFail("Unexpected era mutation"); return self
    }

    func with(tip _: BigUInt) -> Self {
        XCTFail("Unexpected tip mutation"); return self
    }

    func with(appId _: BigUInt) -> Self {
        XCTFail("Unexpected retired appId"); return self
    }

    func with(shouldUseAtomicBatch _: Bool) -> Self {
        XCTFail("Unexpected batch mutation"); return self
    }

    func adding(rawCall _: Data) throws -> Self {
        XCTFail("Expected typed runtime call"); throw DemeterContractFailure()
    }

    func signing(by _: (Data) throws -> Data, of _: CryptoType, using _: DynamicScaleEncoding, metadata _: RuntimeMetadata) throws -> Self {
        XCTFail("No signing is permitted"); throw DemeterContractFailure()
    }

    func build(encodingBy _: DynamicScaleEncoding, metadata _: RuntimeMetadata) throws -> Data {
        XCTFail("No extrinsic building is permitted"); throw DemeterContractFailure()
    }

    func buildSignature(encodingBy _: DynamicScaleEncoding, metadata _: RuntimeMetadata) throws -> Data {
        XCTFail("No signatures are permitted"); throw DemeterContractFailure()
    }
}
