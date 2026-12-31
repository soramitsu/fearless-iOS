import Foundation
import RobinHood
import SSFModels
import SSFUtils
import Web3
import XCTest
@testable import fearless

final class EthereumBalanceRegistry: ChainRegistryProtocolStub, @unchecked Sendable {
    private let lock = NSLock()
    private var clients: [String: Web3.Eth] = [:]
    private var requested: [String] = []
    var requests: [String] {
        lock.withLock { requested }
    }

    func set(_ client: Web3.Eth?, chain: String) {
        lock.withLock { clients[chain] = client }
    }

    override func getEthereumConnection(for chainId: String) -> Web3.Eth? {
        lock.withLock {
            requested.append(chainId)
            return clients[chainId]
        }
    }
}

final class EthereumBalanceFixture {
    static let account = Data(repeating: 0x11, count: 20)
    static let replacement = Data(repeating: 0x22, count: 20)
    static let contract = "0x" + String(repeating: "33", count: 20)
    static let systemAccountPrefix = "26aa394eea5630e07c48ae0c9558cef7b99d880ec681799c0cf30e8886371da9"
    let provider = EthereumBalanceProvider()
    let registry = EthereumBalanceRegistry()
    let repository = EthereumBalanceRepository()
    let operations = EthereumBalanceOperations()
    let service: EthereumRemoteBalanceFetching

    init() {
        registry.set(Web3(provider: provider).eth, chain: "1")
        registry.set(Web3(provider: provider).eth, chain: "56")
        service = EthereumRemoteBalanceFetching(
            chainRegistry: registry,
            repositoryWrapper: BalanceRepositoryCacheWrapper(
                logger: EraPagingLogger(),
                repository: AnyDataProviderRepository(repository),
                operationManager: operations
            )
        )
    }

    static func asset(
        _ type: EthereumAssetType? = .normal,
        chainId: String = "1",
        precision: UInt16 = 18,
        ethereum: Bool = true
    ) -> ChainAsset {
        let chain = ChainModel(
            rank: nil, disabled: false, chainId: chainId, paraId: nil, name: "Synthetic balance network",
            xcm: nil, nodes: [], addressPrefix: 42, icon: nil, options: ethereum ? [.ethereum] : [],
            iosMinAppVersion: nil, identityChain: nil
        )
        let asset = AssetModel(
            id: type == .normal ? "native" : contract, name: "Synthetic balance asset", symbol: "TEST",
            precision: precision, isUtility: type == .normal, isNative: type == .normal, ethereumType: type
        )
        return ChainAsset(chain: chain, asset: asset)
    }

    static func wallet(
        account: Data? = account,
        chainAccounts: Set<ChainAccountModel> = []
    ) -> fearless.MetaAccountModel {
        fearless.MetaAccountModel(
            metaId: "synthetic-ethereum-balance-wallet", name: "Synthetic wallet",
            substrateAccountId: nil, substrateCryptoType: 0, substratePublicKey: nil,
            ethereumAddress: account, ethereumPublicKey: account,
            chainAccounts: chainAccounts, assetKeysOrder: nil, canExportEthereumMnemonic: false,
            unusedChainIds: nil, selectedCurrency: Currency.defaultCurrency(), networkManagmentFilter: nil,
            assetsVisibility: [], hasBackup: false, favouriteChainIds: []
        )
    }

    static func dedicated(chain: String = "56", account: Data = replacement) -> ChainAccountModel {
        ChainAccountModel(
            chainId: chain,
            accountId: account,
            publicKey: Data(repeating: 0x44, count: 33),
            cryptoType: 2,
            ethereumBased: true
        )
    }

    static func balanceCall(accountByte: String = "11") -> String {
        "0x70a08231" + String(repeating: "0", count: 24) + String(repeating: accountByte, count: 20)
    }

    static func encodedToken(_ value: BigUInt) -> String {
        let hex = String(value, radix: 16)
        return "0x" + String(repeating: "0", count: 64 - hex.count) + hex
    }

    static func localKey(_ literalIdentity: String) throws -> String {
        // The literal System.Account prefix and explicit fixture identity are an
        // independent input oracle; neither SUT key factory nor uniqueKey is used.
        let prefix = try Data(hexStringSSF: systemAccountPrefix)
        return try StorageHasher.twox256.hash(data: Data(literalIdentity.utf8) + prefix).toHex()
    }

    func decodedRows() throws -> [(String, AccountInfo)] {
        try repository.rows.map { try ($0.identifier, JSONDecoder().decode(AccountInfo.self, from: $0.data)) }
    }

    func close() {
        provider.close()
        operations.close()
    }
}

@MainActor
class EthereumBalanceTestCase: XCTestCase {
    private var fixtures: [EthereumBalanceFixture] = []

    func fixture() -> EthereumBalanceFixture {
        let value = EthereumBalanceFixture()
        fixtures.append(value)
        return value
    }

    override func tearDown() {
        fixtures.forEach { $0.close() }
        fixtures.removeAll()
        super.tearDown()
    }

    func expectRPCFailure(_ action: () async throws -> Void, message: String) async {
        do {
            try await action()
            XCTFail("Expected injected RPC error")
        } catch {
            XCTAssertEqual(error as? EthereumBalanceProbeError, .rpc(message))
        }
    }
}
