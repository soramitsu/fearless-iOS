import Foundation
import RobinHood
import XCTest
@testable import fearless

final class RewardStorageProviderSpy: SubstrateDataProviderFactoryProtocol {
    let underlying: SubstrateDataProviderFactory
    private let lock = NSLock()
    private var keys: [String] = []
    private var providers: [StreamableProvider<ChainStorageItem>] = []
    private var waits: [(count: Int, completion: () -> Void)] = []

    func whenSubscriptionsReach(_ count: Int, completion: @escaping () -> Void) {
        lock.lock()
        if keys.count >= count {
            lock.unlock()
            completion()
        } else {
            waits.append((count, completion))
            lock.unlock()
        }
    }

    var storageKeys: [String] { lock.lock(); defer { lock.unlock() }; return keys }
    var storageProviders: [StreamableProvider<ChainStorageItem>] {
        lock.lock(); defer { lock.unlock() }; return providers
    }
    init(facade: StorageFacadeProtocol, manager: OperationManagerProtocol) {
        underlying = SubstrateDataProviderFactory(facade: facade, operationManager: manager)
    }

    func createStashItemProvider(for address: String) -> StreamableProvider<StashItem> {
        underlying.createStashItemProvider(for: address)
    }

    func createStorageProvider(for key: String) -> StreamableProvider<ChainStorageItem> {
        let provider = underlying.createStorageProvider(for: key)
        lock.lock()
        keys.append(key)
        providers.append(provider)
        let completed = waits.filter { $0.count <= keys.count }
        waits.removeAll { $0.count <= keys.count }
        lock.unlock()
        completed.forEach { $0.completion() }
        return provider
    }
}

final class RewardSubscriptionFixture {
    enum Kind { case inflation, parachain }
    let facade = SubstrateStorageTestFacade()
    let manager = OperationManager()
    let provider: RewardStorageProviderSpy
    let service: RewardCalculatorServiceProtocol
    let key: String
    init(_ kind: Kind) throws {
        let operations = try ParachainOperationFixture()
        provider = RewardStorageProviderSpy(facade: facade, manager: manager)
        key = try LocalStorageKeyFactory()
            .createFromStoragePath(.totalIssuance, chainId: operations.asset.chain.chainId)
        switch kind {
        case .inflation:
            service = InflationRewardCalculatorService(
                chainAsset: operations.asset, assetPrecision: 2, eraValidatorsService: RewardEraService(),
                operationManager: manager, providerFactory: provider, chainRegistry: operations.registry,
                stakingDurationFactory: RewardDurationFactory(), storageFacade: facade
            )
        case .parachain:
            service = ParachainRewardCalculatorService(
                chainAsset: operations.asset, assetPrecision: 2, operationManager: manager,
                providerFactory: provider, chainRegistry: operations.registry, storageFacade: facade,
                collatorOperationFactory: operations.factory
            )
        }
    }

    func waitForSubscriptions(_ count: Int, file: StaticString = #filePath, line: UInt = #line) {
        let completed = XCTestExpectation(description: "requested subscription count reached")
        provider.whenSubscriptionsReach(count) { completed.fulfill() }
        XCTAssertEqual(XCTWaiter.wait(for: [completed], timeout: 1), .completed, file: file, line: line)
        XCTAssertEqual(provider.storageKeys.count, count, file: file, line: line)
    }

    func assertNoExtraSubscriptions(_ count: Int, file: StaticString = #filePath, line: UInt = #line) {
        let unexpected = XCTestExpectation(description: "unexpected duplicate subscription")
        unexpected.isInverted = true
        provider.whenSubscriptionsReach(count + 1) { unexpected.fulfill() }
        XCTAssertEqual(XCTWaiter.wait(for: [unexpected], timeout: 0.1), .completed, file: file, line: line)
        XCTAssertEqual(provider.storageKeys.count, count, file: file, line: line)
    }
}
