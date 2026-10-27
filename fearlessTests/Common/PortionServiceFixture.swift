import BigInt
import RobinHood
import SSFModels
import SSFRuntimeCodingService
import XCTest
@testable import fearless

final class RewardDurationFactory: StakingDurationOperationFactoryProtocol {
    var duration: TimeInterval = 86400
    var failure: Error?
    func createDurationOperation(from _: RuntimeCodingServiceProtocol)
        -> CompoundOperationWrapper<StakingDuration> {
        CompoundOperationWrapper(targetOperation: ClosureOperation {
            if let failure = self.failure { throw failure }
            return StakingDuration(
                session: self.duration / 6,
                era: self.duration,
                unlocking: self.duration * 28
            )
        })
    }
}

final class RewardEraService: EraValidatorServiceProtocol {
    var validators = RewardEngineFixture.validators
    var failure: Error?
    private(set) var setups = 0
    private(set) var throttles = 0
    func setup() { setups += 1 }
    func throttle() { throttles += 1 }
    func fetchInfoOperation() -> BaseOperation<EraStakersInfo> {
        ClosureOperation {
            if let failure = self.failure { throw failure }
            return EraStakersInfo(activeEra: 9, validators: self.validators)
        }
    }
}

final class RewardServiceOperationManager: OperationManagerProtocol {
    let queue = OperationQueue()
    private let condition = NSCondition()
    private var batches = 0
    private let underlying: OperationManager
    init() { underlying = OperationManager(operationQueue: queue) }
    var enqueuedBatches: Int { condition.lock(); defer { condition.unlock() }; return batches }
    func enqueue(operations: [Operation], in mode: OperationMode) {
        underlying.enqueue(operations: operations, in: mode)
        condition.lock(); batches += 1; condition.broadcast(); condition.unlock()
    }

    func waitForBatch(_ count: Int) -> Bool {
        condition.lock(); defer { condition.unlock() }
        let deadline = Date(timeIntervalSinceNow: 1)
        while batches < count {
            if !condition.wait(until: deadline) { return false }
        }
        return true
    }
}

final class PortionServiceFixture {
    let asset = RewardEngineFixture.asset
    let facade = SubstrateStorageTestFacade()
    let storage = PoolOperationStorage()
    let era = RewardEraService()
    let duration = RewardDurationFactory()
    let registry: ParachainOperationRegistry
    let manager = RewardServiceOperationManager()
    let service: PortionRewardCalculatorService

    init(
        rewards: [String?] = ["100", "300"], precision: Int16 = 0,
        storageFactory: StorageRequestFactoryProtocol? = nil
    ) throws {
        registry = try ParachainOperationRegistry()
        service = PortionRewardCalculatorService(
            chainAsset: asset, assetPrecision: precision, eraValidatorsService: era,
            operationManager: manager,
            providerFactory: SubstrateDataProviderFactory(facade: facade, operationManager: manager),
            chainRegistry: registry, stakingDurationFactory: duration, storageFacade: facade,
            storageRequestFactory: storageFactory ?? storage
        )
        try setRewards(rewards)
    }

    func setRewards(_ values: [String?]) throws {
        storage.entries[fearless.StorageCodingPath.totalValidatorReward.itemName] = []
        for (index, value) in values.enumerated() {
            try storage.put(.totalValidatorReward, key: Data([UInt8(index)]), value: value)
        }
    }

    func load(file: StaticString = #filePath, line: UInt = #line) {
        let nextBatch = manager.enqueuedBatches + 1
        service.setup()
        XCTAssertTrue(manager.waitForBatch(nextBatch), file: file, line: line)
        manager.queue.waitUntilAllOperationsAreFinished()
    }

    func calculator(start: (() -> Void)? = nil) throws -> RewardCalculatorEngineProtocol {
        let operation = service.fetchCalculatorOperation()
        let completed = XCTestExpectation(description: "reward calculator operation completes")
        operation.completionBlock = { completed.fulfill() }
        manager.enqueue(operations: [operation], in: .transient)
        start?()
        let status = XCTWaiter.wait(for: [completed], timeout: 2)
        XCTAssertEqual(status, .completed)
        return try XCTUnwrap(operation.result).get()
    }

    func averageEarnings(_ engine: RewardCalculatorEngineProtocol) -> Decimal {
        engine.calculateAvgEarnings(amount: 100, isCompound: false, period: .day)
    }
}
