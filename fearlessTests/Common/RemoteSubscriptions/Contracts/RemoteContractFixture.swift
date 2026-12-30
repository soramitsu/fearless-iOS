import Foundation
import RobinHood
import SSFModels
import SSFUtils
import XCTest
@testable import fearless

final class RemoteContractChildFactory: ChildSubscriptionFactoryProtocol {
    let repository: RemoteContractRepository<ChainStorageItem>
    let manager: OperationManagerProtocol
    let logger: LoggerProtocol
    private let lock = NSLock()
    private var recorded: [SubscriptionStorageKeys] = []
    var keys: [SubscriptionStorageKeys] { lock.lock(); defer { lock.unlock() }; return recorded }
    init(
        repository: RemoteContractRepository<ChainStorageItem>,
        manager: OperationManagerProtocol,
        logger: LoggerProtocol
    ) {
        self.repository = repository; self.manager = manager; self.logger = logger
    }

    func createEmptyHandlingSubscription(keys: SubscriptionStorageKeys) -> StorageChildSubscribing {
        lock.lock(); recorded.append(keys); lock.unlock()
        return EmptyHandlingStorageSubscription<ChainStorageItem>(
            remoteStorageKey: keys.remote, localStorageKey: keys.local,
            storage: AnyDataProviderRepository(repository), operationManager: manager, logger: logger
        )
    }
}

final class RemoteContractBatchSelection {
    private let lock = NSLock()
    private var selected: RemoteContractBatch?
    let ready = XCTestExpectation(description: "Subscription submitted its real operation graph")
    var value: RemoteContractBatch? { lock.lock(); defer { lock.unlock() }; return selected }
    func receive(_ batch: RemoteContractBatch) {
        lock.lock()
        guard selected == nil, batch.count > 1 else { lock.unlock(); return }
        selected = batch
        lock.unlock()
        ready.fulfill()
    }
}

@MainActor
final class RemoteContractFixture {
    enum Version { case base, current }
    let account = Data(repeating: 1, count: 32)
    let asset: ChainAsset
    let queue = RemoteContractQueue()
    let localQueue = DispatchQueue(label: "remote-contract.stash")
    let repository = RemoteContractRepository<ChainStorageItem>()
    let stashRepository = RemoteContractRepository<StashItem>()
    let observable = RemoteContractStashObservable()
    let logger = RemoteContractLogger()
    let runtime: RemoteContractRuntime
    let registry: RemoteContractRegistry
    let manager: OperationManager
    let provider: StreamableProvider<StashItem>
    let childFactory: RemoteContractChildFactory
    var accountSubscription: BaseStakingAccountSubscription?
    var poolSubscription: PoolStakingAccountSubscription?
    var service: RemoteSubscriptionService<ChainStorageItem>?
    private var extraEngines: [RemoteContractEngine] = []
    private var usesLocalStash = false
    private var acknowledgedStashObserver = false

    init(in test: XCTestCase, omit: fearless.StorageCodingPath? = nil) throws {
        let model = AssetModel(
            id: "0",
            name: "Synthetic",
            symbol: "SYN",
            precision: 2,
            isUtility: true,
            isNative: true,
            type: .normal
        )
        let chain = ChainModel(
            rank: nil,
            disabled: false,
            chainId: "remote-contract",
            paraId: nil,
            name: "Synthetic subscription",
            assets: [model],
            xcm: nil,
            nodes: [],
            addressPrefix: 42,
            icon: nil,
            iosMinAppVersion: nil,
            identityChain: nil
        )
        asset = ChainAsset(chain: chain, asset: model)
        runtime = try RemoteContractRuntime(omit: omit)
        registry = RemoteContractRegistry(runtime: runtime)
        queue.maxConcurrentOperationCount = 4
        manager = OperationManager(operationQueue: queue)
        childFactory = RemoteContractChildFactory(repository: repository, manager: manager, logger: logger)
        provider = StreamableProvider(
            source: AnyStreamableSource(fearless.EmptyStreamableSource<StashItem>()),
            repository: AnyDataProviderRepository(stashRepository),
            observable: AnyDataProviderRepositoryObservable(observable),
            operationManager: manager, serialQueue: localQueue
        )
        test.addTeardownBlock { await self.close() }
    }

    var engine: RemoteContractEngine { registry.engine }

    func makeAccount(_ version: Version = .current, staking: StakingType = .relaychain) {
        usesLocalStash = staking.isRelaychain
        switch version {
        case .base:
            accountSubscription = BaseStakingAccountSubscription(
                accountId: account, chainAsset: asset, chainFormat: .substrate(42), chainRegistry: registry,
                provider: provider, childSubscriptionFactory: childFactory, operationQueue: queue,
                logger: logger
            )
        case .current:
            accountSubscription = StakingAccountSubscriptionV14(
                accountId: account, chainAsset: asset, chainFormat: .substrate(42), chainRegistry: registry,
                provider: provider, childSubscriptionFactory: childFactory, operationQueue: queue,
                logger: logger
            )
        }
    }

    func startAccount(in test: XCTestCase) async throws {
        let batch = try await enqueueAccount(in: test)
        await test.fulfillment(of: [batch.finished], timeout: 3)
    }

    func enqueueAccount(in test: XCTestCase) async throws -> RemoteContractBatch {
        let batch = try await enqueueBatch(in: test) {
            if acknowledgedStashObserver {
                let snapshot = stashRepository.values.map { DataProviderChange.insert(newItem: $0) }
                observable.emit(snapshot)
            } else {
                accountSubscription?.resolveKeysAndSubscribe()
            }
        }
        if usesLocalStash, !acknowledgedStashObserver {
            await test.fulfillment(of: [observable.registered], timeout: 3)
            acknowledgedStashObserver = true
        }
        return batch
    }

    func startPool(in test: XCTestCase) async throws {
        try await performBatch(in: test) {
            poolSubscription = PoolStakingAccountSubscription(
                accountId: account, chainAsset: asset, chainFormat: .substrate(42), chainRegistry: registry,
                childSubscriptionFactory: childFactory, operationQueue: queue, logger: logger
            )
        }
    }

    func performBatch(in test: XCTestCase, _ action: () throws -> Void) async throws {
        let batch = try await enqueueBatch(in: test, action)
        await test.fulfillment(of: [batch.finished], timeout: 3)
    }

    private func enqueueBatch(in test: XCTestCase, _ action: () throws -> Void) async throws -> RemoteContractBatch {
        let selected = RemoteContractBatchSelection()
        queue.observeNextBatch { selected.receive($0) }
        try action()
        await test.fulfillment(of: [selected.ready], timeout: 3)
        queue.observeNextBatch { _ in }
        return try XCTUnwrap(selected.value)
    }

    func stash(_ stash: Data, controller: Data) throws -> StashItem {
        try StashItem(
            stash: stash.toAddress(using: .substrate(42)),
            controller: controller.toAddress(using: .substrate(42)),
            chainId: asset.chain.chainId
        )
    }

    func local(_ path: fearless.StorageCodingPath, account: Data? = nil) throws -> String {
        let assetKey = asset.uniqueKey(accountId: account ?? self.account)
        return try LocalStorageKeyFactory().createFromStoragePath(path, chainAssetKey: assetKey)
    }

    func latestId() throws -> UInt16 {
        try XCTUnwrap(engine.requests.last?.identifier, "Subscription setup errors: \(logger.errors)")
    }

    func update(
        _ path: fearless.StorageCodingPath,
        value: String?,
        in test: XCTestCase,
        id: UInt16? = nil,
        account: Data? = nil
    ) async throws {
        let key = try RemoteContractMetadata.remote(path, account: account ?? self.account).toHex(includePrefix: true)
        let identifier = try id ?? latestId()
        let previous = queue.batches.count
        try engine.emit([[key, value]], to: identifier)
        let writes = queue.batches.dropFirst(previous)
        if !writes.isEmpty { await test.fulfillment(of: writes.map { $0.finished }, timeout: 3) }
    }

    func replaceConnection() -> RemoteContractEngine {
        let old = registry.engine
        extraEngines.append(old)
        registry.engine = RemoteContractEngine()
        return old
    }

    func makeService() {
        service = RemoteSubscriptionService(
            chainRegistry: registry,
            repository: AnyDataProviderRepository(repository),
            operationManager: manager,
            logger: logger
        )
    }

    func request(_ path: fearless.StorageCodingPath = .totalIssuance, local: String = "global")
        -> UnkeyedSubscriptionRequest { UnkeyedSubscriptionRequest(storagePath: path, localKey: local) }

    func close() async {
        if let subscription = accountSubscription { provider.removeObserver(subscription) }
        localQueue.sync {}
        runtime.releaseGates()
        queue.cancelAllOperations()
        await queue.close()
        accountSubscription = nil
        poolSubscription = nil
        service = nil
        engine.close()
        extraEngines.forEach { $0.close() }
    }
}
