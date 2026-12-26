import Foundation
import SoraKeystore
import SSFModels
import XCTest
@testable import fearless

final class MainNftLifetimeLogger: LoggerProtocol {
    let released: XCTestExpectation
    let cleanupReleased: XCTestExpectation
    private let errors: MainNftOutputProbe

    init(released: XCTestExpectation, cleanupReleased: XCTestExpectation, errors: MainNftOutputProbe) {
        self.released = released
        self.cleanupReleased = cleanupReleased
        self.errors = errors
    }

    deinit {
        released.fulfill()
        cleanupReleased.fulfill()
    }

    func error(message _: String, file _: String, function _: String, line _: Int) { errors.recordError() }
    func customError(error _: Error, file _: String, function _: String, line _: Int) { errors.recordError() }
    func verbose(message _: String, file _: String, function _: String, line _: Int) {}
    func debug(message _: String, file _: String, function _: String, line _: Int) {}
    func info(message _: String, file _: String, function _: String, line _: Int) {}
    func warning(message _: String, file _: String, function _: String, line _: Int) {}
}

final class MainNftOutputProbe: MainNftContainerInteractorOutput {
    private let lock = NSLock()
    private var received: [[NFTCollection]] = []
    private var threads: [Bool] = []
    private var errors = 0
    private var notifications: [Int: XCTestExpectation] = [:]
    var deliveries: [[NFTCollection]] { lock.withLock { received } }
    var mainThreadFlags: [Bool] { lock.withLock { threads } }
    var errorCount: Int { lock.withLock { errors } }

    func delivery(_ index: Int) -> XCTestExpectation {
        lock.withLock {
            let expectation = XCTestExpectation(description: "NFT output \(index) received")
            if received.indices.contains(index) {
                expectation.fulfill()
            } else {
                notifications[index] = expectation
            }
            return expectation
        }
    }

    func didReceive(collections: [NFTCollection]) {
        lock.withLock {
            let index = received.count
            received.append(collections)
            threads.append(Thread.isMainThread)
            notifications.removeValue(forKey: index)?.fulfill()
        }
    }

    func didReceive(alert _: String) {}
    func recordError() { lock.withLock { errors += 1 } }
}

final class MainNftEvents: EventCenterProtocol {
    private(set) var registrations = 0
    func add(observer _: EventVisitorProtocol, dispatchIn _: DispatchQueue?) { registrations += 1 }
    func remove(observer _: EventVisitorProtocol) {}
    func notify(with _: EventProtocol) {}
}

final class MainNftMemorySettings: SettingsManagerProtocol {
    private var values: [String: Any] = [:]
    func set(value: Bool, for key: String) { values[key] = value }
    func set(value: Int, for key: String) { values[key] = value }
    func set(value: Double, for key: String) { values[key] = value }
    func set(value: String, for key: String) { values[key] = value }
    func set(value: Data, for key: String) { values[key] = value }
    func set(anyValue: Any, for key: String) { values[key] = anyValue }
    func bool(for key: String) -> Bool? { values[key] as? Bool }
    func integer(for key: String) -> Int? { values[key] as? Int }
    func double(for key: String) -> Double? { values[key] as? Double }
    func string(for key: String) -> String? { values[key] as? String }
    func data(for key: String) -> Data? { values[key] as? Data }
    func anyValue(for key: String) -> Any? { values[key] }
    func removeValue(for key: String) { values.removeValue(forKey: key) }
    func removeAll() { values.removeAll() }
}

enum MainNftContractModels {
    static let contract = "0x" + String(repeating: "ab", count: 20)
    static func chain(_ id: String = "1", ethereum: Bool = true) -> ChainModel {
        ChainModel(
            rank: nil, disabled: false, chainId: id, paraId: nil, name: "Synthetic NFT chain " + id,
            xcm: nil, nodes: [], addressPrefix: 42, icon: nil, options: ethereum ? [.ethereum, .nft] : [.nft],
            iosMinAppVersion: nil, identityChain: nil
        )
    }

    static func wallet(_ id: String = "first") -> fearless.MetaAccountModel {
        let account = Data(repeating: id == "first" ? 0x11 : 0x22, count: 20)
        return fearless.MetaAccountModel(
            metaId: "synthetic-nft-" + id, name: "Synthetic NFT " + id,
            substrateAccountId: nil, substrateCryptoType: 0, substratePublicKey: nil,
            ethereumAddress: account, ethereumPublicKey: account, chainAccounts: [],
            assetKeysOrder: nil, canExportEthereumMnemonic: false, unusedChainIds: nil,
            selectedCurrency: Currency.defaultCurrency(), networkManagmentFilter: nil,
            assetsVisibility: [], hasBackup: false, favouriteChainIds: []
        )
    }

    static func nft(
        _ id: String, contract: String? = MainNftContractModels.contract,
        chain: ChainModel = MainNftContractModels.chain()
    ) -> NFT {
        NFT(
            chain: chain,
            tokenId: id,
            title: "Token " + id,
            description: nil,
            smartContract: contract,
            metadata: nil,
            mediaThumbnail: nil,
            media: nil,
            tokenType: .erc721,
            collectionName: nil,
            collection: nil
        )
    }

    static func collection(
        _ name: String = "Collection", contract: String? = MainNftContractModels.contract,
        chain: ChainModel = MainNftContractModels.chain()
    ) -> NFTCollection {
        NFTCollection(
            address: contract,
            numberOfTokens: nil,
            isSpam: false,
            title: name,
            name: name,
            creator: nil,
            price: nil,
            media: nil,
            tokenType: .erc721,
            desc: nil,
            opensea: nil,
            chain: chain,
            totalSupply: nil,
            nfts: nil,
            availableNfts: nil
        )
    }

    static func filters(spam: Bool, airdrop: Bool) -> [FilterSet] {
        [FilterSet(title: "Synthetic filters", items: [
            NftCollectionFilter(type: .spam, selected: spam), NftCollectionFilter(type: .airdrop, selected: airdrop)
        ])]
    }
}

@MainActor
final class MainNftInteractorFixture {
    let service = MainNftControlledService()
    let output = MainNftOutputProbe()
    let events = MainNftEvents()
    let settings = MainNftMemorySettings()
    let state: MainNftContainerStateHolder
    let released = XCTestExpectation(description: "Interactor and all captured fetch tasks released")
    let cleanupReleased = XCTestExpectation(description: "Timed-out fetch tasks drained after service closure")
    private weak var lifetime: MainNftLifetimeLogger?
    private(set) var interactor: MainNftContainerInteractor?
    private(set) var drained = false
    private var work: [MainNftTaskCompletion] = []

    init(filters: [FilterSet] = [], chains: [ChainModel]? = nil) {
        state = MainNftContainerStateHolder(filters: filters)
        state.selectedChains = chains
        let logger = MainNftLifetimeLogger(released: released, cleanupReleased: cleanupReleased, errors: output)
        lifetime = logger
        interactor = MainNftContainerInteractor(
            nftFetchingService: service,
            logger: logger,
            wallet: MainNftContractModels.wallet(), eventCenter: events,
            stateHolder: state, userDefaultsStorage: settings
        )
        interactor?.setup(with: output)
    }

    func perform(_ action: () -> Void) {
        let completion = MainNftTaskCompletion()
        work.append(completion)
        MainNftTaskContext.$lifetime.withValue(MainNftTaskLifetime(completion), operation: action)
    }

    func drain(in test: XCTestCase) async {
        guard !drained else { return }
        if !work.isEmpty {
            await test.fulfillment(of: work.map(\.finished), timeout: 5)
            if work.contains(where: { !$0.isFinished }) {
                service.close()
                await test.fulfillment(of: work.map(\.cleanupFinished), timeout: 5)
            }
        }
        XCTAssertTrue(work.allSatisfy(\.isFinished), "Every tracked task must finish before releasing its owner")
        XCTAssertEqual(service.untrackedCount, 0, "Task-local inheritance is required for this completion barrier")
        interactor = nil
        await test.fulfillment(of: [released], timeout: 5)
        if lifetime != nil {
            service.close()
            await test.fulfillment(of: [cleanupReleased], timeout: 5)
        }
        XCTAssertNil(lifetime, "All internal fetch tasks must release their captured interactor")
        drained = true
        service.close()
        XCTAssertEqual(service.unexpectedCount, 0)
    }

    func close() {
        service.close()
        interactor = nil
    }
}

@MainActor
class MainNftInteractorTestCase: XCTestCase {
    private var fixtures: [MainNftInteractorFixture] = []

    func fixture(filters: [FilterSet] = [], chains: [ChainModel]? = nil) -> MainNftInteractorFixture {
        let fixture = MainNftInteractorFixture(filters: filters, chains: chains)
        fixtures.append(fixture)
        return fixture
    }

    func nftRequest(_ fixture: MainNftInteractorFixture, _ index: Int = 0) async throws -> MainNftRequest<[NFT]> {
        await fulfillment(of: [fixture.service.nftStarted(index)], timeout: 5)
        return try XCTUnwrap(fixture.service.nfts.indices.contains(index) ? fixture.service.nfts[index] : nil)
    }

    func collectionRequest(
        _ fixture: MainNftInteractorFixture, _ index: Int = 0
    ) async throws -> MainNftRequest<[NFTCollection]> {
        await fulfillment(of: [fixture.service.collectionStarted(index)], timeout: 5)
        let calls = fixture.service.collections
        return try XCTUnwrap(calls.indices.contains(index) ? calls[index] : nil)
    }

    func fetch(_ fixture: MainNftInteractorFixture, nfts: [NFT], collections: [NFTCollection]) async throws {
        fixture.perform { fixture.interactor?.initialSetup() }
        let nft = try await nftRequest(fixture)
        XCTAssertTrue(nft.resolve(.success(nfts)))
        let collection = try await collectionRequest(fixture)
        XCTAssertTrue(collection.resolve(.success(collections)))
        await fulfillment(of: [fixture.output.delivery(0)], timeout: 5)
        await fixture.drain(in: self)
    }

    override func tearDown() async throws {
        fixtures.forEach { $0.close() }
        for fixture in fixtures where !fixture.drained { await fixture.drain(in: self) }
        fixtures.removeAll()
        try await super.tearDown()
    }
}
