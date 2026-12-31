import Foundation
import RobinHood
import SSFModels
import SSFUtils
import XCTest
@testable import fearless

final class ResolverContractProbe: BaseStakingAccountResolver {
    var decoded: Result<DecodedChanges, Error> = .success(.init(controller: nil, ledger: nil))
    private(set) var received: [StorageUpdateData] = []

    override func resolveKeysAndSubscribe() {}

    override func createDecodingWrapper(
        from update: StorageUpdateData,
        subscription _: Subscription
    ) -> CompoundOperationWrapper<DecodedChanges> {
        received.append(update)
        let result = decoded
        return CompoundOperationWrapper(targetOperation: ClosureOperation { try result.get() })
    }
}

@MainActor
final class ResolverContractFixture {
    let remote: RemoteContractFixture
    let controllerKeys = SubscriptionStorageKeys(remote: Data([0x11, 0x12]), local: "resolver.controller")
    let ledgerKeys = SubscriptionStorageKeys(remote: Data([0x21, 0x22]), local: "resolver.ledger")
    var resolver: ResolverContractProbe?

    init(in test: XCTestCase) throws {
        remote = try RemoteContractFixture(in: test)
        resolver = ResolverContractProbe(
            accountId: remote.account,
            chainAsset: remote.asset,
            chainFormat: .substrate(42),
            chainRegistry: remote.registry,
            childSubscriptionFactory: remote.childFactory,
            operationQueue: remote.queue,
            repository: AnyDataProviderRepository(remote.stashRepository),
            logger: remote.logger
        )
        test.addTeardownBlock { await self.close() }
    }

    func close() {
        resolver?.unsubscribe()
        resolver = nil
    }

    func subscribe() throws -> UInt16 {
        let resolver = try XCTUnwrap(resolver)
        resolver.subscribe(with: controllerKeys, ledgerKeys: ledgerKeys)
        return try remote.latestId()
    }

    func ledger(stash: Data) throws -> StakingLedger {
        let value: [String: Any] = [
            "stash": stash.toHex(includePrefix: true), "total": "100", "active": "80",
            "unlocking": [], "claimedRewards": []
        ]
        return try JSONDecoder().decode(StakingLedger.self, from: JSONSerialization.data(withJSONObject: value))
    }

    func run<T>(
        _ operation: BaseOperation<T>,
        dependencies: [Operation] = [],
        in test: XCTestCase
    ) async throws -> T {
        let completed = XCTestExpectation(description: "Resolver operation graph completed")
        operation.completionBlock = { completed.fulfill() }
        remote.queue.addOperations(dependencies + [operation], waitUntilFinished: false)
        await test.fulfillment(of: [completed], timeout: 3)
        return try XCTUnwrap(operation.result, "Completed resolver operation must publish a result").get()
    }

    func process(
        controller: Data?, ledger: StakingLedger?, initial: Data? = nil,
        error: Error? = nil, in test: XCTestCase
    ) async throws -> StashItem? {
        let decode = ClosureOperation<BaseStakingAccountResolver.DecodedChanges> {
            if let error { throw error }
            return .init(controller: controller, ledger: ledger)
        }
        let operation = try XCTUnwrap(resolver).createProcessingOperation(
            dependingOn: decode, initAccountId: initial ?? remote.account, chainFormat: .substrate(42)
        )
        operation.addDependency(decode)
        return try await run(operation, dependencies: [decode], in: test)
    }

    func save(_ value: StashItem?, error: Error? = nil, in test: XCTestCase) async throws {
        let operation = ClosureOperation<StashItem?> {
            if let error { throw error }
            return value
        }
        let wrapper = try XCTUnwrap(resolver).createSaveWrapper(dependingOn: operation)
        wrapper.allOperations.forEach { $0.addDependency(operation) }
        try await run(wrapper.targetOperation, dependencies: [operation] + wrapper.dependencies, in: test)
    }

    func update(_ changes: [[String?]], id: UInt16, in test: XCTestCase) async throws {
        let before = remote.queue.batches.count
        try remote.engine.emit(changes, to: id)
        let batches = Array(remote.queue.batches.dropFirst(before))
        if !batches.isEmpty { await test.fulfillment(of: batches.map { $0.finished }, timeout: 3) }
    }
}
