import Foundation
import RobinHood
import SSFModels
import XCTest
@testable import fearless

final class AlchemyNftAttempt<Value> {
    let finished = XCTestExpectation(description: "NFT service returned")
    private let lock = NSLock()
    private var outcome: Result<Value, Error>?
    private var task: Task<Void, Never>?
    private let completion = DispatchGroup()

    init(_ action: @escaping () async throws -> Value) {
        completion.enter()
        task = Task { [self] in
            defer { completion.leave() }
            do {
                let value = try await action()
                lock.withLock { outcome = .success(value) }
            } catch {
                lock.withLock { outcome = .failure(error) }
            }
            finished.fulfill()
        }
    }

    func cancel() {
        task?.cancel()
    }

    func drain() -> Bool {
        completion.wait(timeout: .now() + 5) == .success
    }

    func value() throws -> Value {
        try lock.withLock {
            guard let outcome else { throw AlchemyNftProbeError.timeout }
            return try outcome.get()
        }
    }
}

final class AlchemyNftFixture {
    static let owner = "0x" + String(repeating: "11", count: 20)
    static let otherOwner = "0x" + String(repeating: "22", count: 20)
    static let contract = "0x" + String(repeating: "33", count: 20)
    static let otherContract = "0x" + String(repeating: "44", count: 20)
    let queue = AlchemyNftQueue()
    let logger = AlchemyNftLogger()
    let repository: AlchemyNftRepository
    let service: AlchemyNftFetchingService
    private var cancellations: [() -> Void] = []
    private var drains: [() -> Bool] = []

    init(chains: [ChainModel]) {
        repository = AlchemyNftRepository(chains: chains)
        service = AlchemyNftFetchingService(
            operationFactory: AlchemyNFTOperationFactory(), chainRepository: AnyDataProviderRepository(repository),
            operationQueue: queue, logger: logger
        )
    }

    static func chain(_ id: String = "1", supported: Bool = true) -> ChainModel {
        ChainModel(
            rank: nil, disabled: false, chainId: id, paraId: nil, name: "Synthetic NFT chain " + id,
            xcm: nil, nodes: [], addressPrefix: 42, icon: nil, options: supported ? [.ethereum, .nft] : [.ethereum],
            iosMinAppVersion: nil, identityChain: nil
        )
    }

    static func wallet(account: Data? = Data(repeating: 0x11, count: 20), dedicated: Bool = false) -> fearless
        .MetaAccountModel {
        let chainAccounts: Set<ChainAccountModel> = dedicated ? [ChainAccountModel(
            chainId: "137", accountId: Data(repeating: 0x22, count: 20),
            publicKey: Data(repeating: 0x55, count: 33), cryptoType: 2, ethereumBased: true
        )] : []
        return fearless.MetaAccountModel(
            metaId: "synthetic-alchemy-wallet", name: "Synthetic NFT wallet",
            substrateAccountId: nil, substrateCryptoType: 0, substratePublicKey: nil,
            ethereumAddress: account, ethereumPublicKey: account, chainAccounts: chainAccounts,
            assetKeysOrder: nil, canExportEthereumMnemonic: false, unusedChainIds: nil,
            selectedCurrency: Currency.defaultCurrency(), networkManagmentFilter: nil,
            assetsVisibility: [], hasBackup: false, favouriteChainIds: []
        )
    }

    func start<Value>(_ action: @escaping () async throws -> Value) -> AlchemyNftAttempt<Value> {
        let attempt = AlchemyNftAttempt(action)
        cancellations.append { attempt.cancel() }
        drains.append { attempt.drain() }
        return attempt
    }

    func nfts(
        wallet: fearless.MetaAccountModel = AlchemyNftFixture.wallet(),
        chains: [ChainModel]? = nil,
        filters: [NftCollectionFilter] = []
    ) -> AlchemyNftAttempt<[NFT]> {
        start { try await self.service.fetchNfts(for: wallet, excludeFilters: filters, chains: chains) }
    }

    func collections(
        wallet: fearless.MetaAccountModel = AlchemyNftFixture.wallet(),
        chains: [ChainModel]? = nil,
        filters: [NftCollectionFilter] = []
    ) -> AlchemyNftAttempt<[NFTCollection]> {
        start { try await self.service.fetchCollections(for: wallet, excludeFilters: filters, chains: chains) }
    }

    func page(cursor: String? = nil, chain: ChainModel = AlchemyNftFixture.chain()) -> AlchemyNftAttempt<NFTBatch> {
        start { try await self.service.fetchCollectionNfts(
            collectionAddress: Self.contract,
            chain: chain,
            nextId: cursor
        ) }
    }

    func owners(token: String = "42", contract: String = AlchemyNftFixture.contract) -> AlchemyNftAttempt<[String]> {
        start { try await self.service.fetchOwners(for: contract, tokenId: token, chain: Self.chain()) }
    }

    func close() -> Bool {
        cancellations.forEach { $0() }
        let operationsDrained = queue.close()
        let attemptsDrained = drains.map { $0() }.allSatisfy { $0 }
        let finalOperationsDrained = queue.close()
        return operationsDrained && attemptsDrained && finalOperationsDrained
    }
}

@MainActor
class AlchemyNftTestCase: XCTestCase {
    private var fixtures: [AlchemyNftFixture] = []
    func fixture(chains: [ChainModel] = [AlchemyNftFixture.chain()]) -> AlchemyNftFixture {
        let fixture = AlchemyNftFixture(chains: chains)
        fixtures.append(fixture)
        return fixture
    }

    func result<Value>(_ attempt: AlchemyNftAttempt<Value>) async throws -> Value {
        await fulfillment(of: [attempt.finished], timeout: 5)
        return try attempt.value()
    }

    override func tearDown() {
        for fixture in fixtures {
            XCTAssertTrue(fixture.close(), "Offline operation completions must drain before teardown")
            XCTAssertEqual(fixture.queue.unexpectedCount, 0, "Every request must have a controlled response")
        }
        fixtures.removeAll()
        super.tearDown()
    }
}
