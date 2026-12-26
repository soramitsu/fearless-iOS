import Foundation
import RobinHood
import SSFModels
import SSFUtils
import XCTest
@testable import fearless

@MainActor
final class DeprecatedAccountFixture {
    let registry: DeprecatedAccountRegistry
    let chains: DeprecatedAccountRepository<ChainModel>
    let wallets: DeprecatedAccountRepository<MetaAccountModel>
    let stashes: DeprecatedAccountRepository<StashItem>
    let storage = ParachainOperationStorage()
    let queue = OperationQueue()
    let subject: DeprecatedControllerStashAccountCheckService
    let chain: ChainModel
    let wallet: MetaAccountModel

    init(in test: XCTestCase, legacy: Bool = false, chains: [ChainModel]? = nil) throws {
        chain = Self.chain()
        wallet = Self.wallet(1)
        let factory = try legacy ? RuntimeCodingServiceStub.createWestendCodingFactory()
            : AssetHubRuntimeFixture(name: "polkadot").factory
        XCTAssertEqual(try factory.metadata.checkArgument(
            moduleName: "Staking", callName: "set_controller", argumentName: "controller"
        ), legacy, "The real retained metadata must represent the intended runtime generation")
        registry = DeprecatedAccountRegistry(factory: factory)
        self.chains = try DeprecatedAccountRepository(chains ?? [chain])
        wallets = try DeprecatedAccountRepository()
        stashes = try DeprecatedAccountRepository()
        queue.maxConcurrentOperationCount = 1
        subject = DeprecatedControllerStashAccountCheckService(
            chainRegistry: registry, chainRepository: AnyDataProviderRepository(self.chains),
            storageRequestFactory: storage, operationQueue: queue,
            walletRepository: AnyDataProviderRepository(wallets),
            stashItemRepository: AnyDataProviderRepository(stashes)
        )
        test.addTeardownBlock { await self.close() }
    }

    func close() async {
        let ownedQueue = queue
        await withCheckedContinuation { continuation in
            DispatchQueue.global().async {
                ownedQueue.waitUntilAllOperationsAreFinished()
                continuation.resume()
            }
        }
    }

    func controller(_ id: Data?) throws {
        storage.entries[fearless.StorageCodingPath.controller.itemName] = []
        try storage.put(.controller, value: id?.base64EncodedString())
    }

    func ledger(_ stash: Data?) throws {
        storage.entries[fearless.StorageCodingPath.stakingLedger.itemName] = []
        let value: [String: Any]? = stash.map {
            ["stash": $0.base64EncodedString(), "total": "100", "active": "90", "unlocking": []]
        }
        try storage.put(.stakingLedger, value: value)
    }

    func result(wallet: MetaAccountModel? = nil) async throws -> DeprecatedAccountIssue? {
        try await subject.checkAccountDeprecations(wallet: wallet ?? self.wallet)
    }

    func address(_ id: Data) throws -> String { try AddressFactory.address(for: id, chain: chain) }

    static func account(_ marker: UInt8) -> Data { Data(repeating: marker, count: 32) }

    static func wallet(_ marker: UInt8, hasAccount: Bool = true) -> MetaAccountModel {
        let id = hasAccount ? account(marker) : nil
        return MetaAccountModel(
            metaId: "migration-wallet-\(marker)", name: "Synthetic migration wallet",
            substrateAccountId: id, substrateCryptoType: 0, substratePublicKey: id,
            ethereumAddress: nil, ethereumPublicKey: nil, chainAccounts: [], assetKeysOrder: nil,
            canExportEthereumMnemonic: false, unusedChainIds: nil, selectedCurrency: Currency.defaultCurrency(),
            networkManagmentFilter: nil, assetsVisibility: [], hasBackup: false, favouriteChainIds: []
        )
    }

    static func chain(_ id: String = "migration-relay", assets: Int = 1, staking: Bool = true) -> ChainModel {
        let tokens = (0 ..< assets).map { index in
            AssetModel(
                id: "\(index)", name: "Synthetic staking token", symbol: "STAKE", precision: 2,
                isUtility: index == 0, isNative: index == 0, staking: staking ? .relayChain : nil
            )
        }
        return ChainModel(
            rank: nil, disabled: false, chainId: id, paraId: nil, name: id, assets: Set(tokens),
            xcm: nil, nodes: [], addressPrefix: 42, icon: nil, iosMinAppVersion: nil, identityChain: nil
        )
    }
}
