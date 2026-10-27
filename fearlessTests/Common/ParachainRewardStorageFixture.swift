import BigInt
import RobinHood
#if canImport(SSFAssetManagmentStorage)
    import SSFAssetManagmentStorage
#endif
import SSFUtils
import XCTest
@testable import fearless

final class ParachainRewardStorageFixture {
    let operations: ParachainOperationFixture
    let facade = SubstrateStorageTestFacade()
    let queue = OperationQueue()
    let calculatorQueue = OperationQueue()
    let manager: OperationManager
    let provider: RewardStorageProviderSpy
    let service: ParachainRewardCalculatorService
    let key: String
    let failure = NSError(domain: "parachain reward dependency", code: 19)

    init(precision: Int16 = 2, failingRuntime: Bool = false) throws {
        operations = try ParachainOperationFixture(failingRuntime: failingRuntime)
        queue.maxConcurrentOperationCount = 1
        manager = OperationManager(operationQueue: queue)
        provider = RewardStorageProviderSpy(facade: facade, manager: manager)
        key = try LocalStorageKeyFactory().createFromStoragePath(
            .totalIssuance, chainId: operations.asset.chain.chainId
        )
        service = ParachainRewardCalculatorService(
            chainAsset: operations.asset, assetPrecision: precision, operationManager: manager,
            providerFactory: provider, chainRegistry: operations.registry, storageFacade: facade,
            collatorOperationFactory: operations.factory
        )
        try set(.staked, value: "500")
        try set(.collatorCommission, value: "200000000")
    }

    func set(_ path: fearless.StorageCodingPath, value: Any?) throws {
        operations.storage.entries[path.itemName] = []
        try operations.storage.put(path, value: value)
    }

    func electCandidates(aprs: [Double] = [8, 12]) throws {
        let ids = [operations.first, operations.second]
        try set(.candidatePool, value: ids.map { ["owner": $0.base64EncodedString(), "amount": "250"] })
        try set(.selectedCandidates, value: ids.map { $0.base64EncodedString() })
        operations.rewards.items = try zip(ids, aprs).map {
            ParachainOperationRewards.Item(collatorId: try operations.address($0.0), apr: $0.1)
        }
    }

    func storeIssuance(_ issuance: String) throws {
        let factory = operations.registry.runtime.factory
        let entry = try XCTUnwrap(
            factory.metadata
                .getStorageMetadata(in: "Balances", storageName: "TotalIssuance")
        )
        let type = try entry.type.typeName(using: factory.metadata.schemaResolver)
        let json = try JSONDecoder()
            .decode(
                JSON.self,
                from: JSONSerialization.data(withJSONObject: issuance, options: .fragmentsAllowed)
            )
        let encoder = factory.createEncoder()
        try encoder.append(json: json, type: type)
        let item = ChainStorageItem(identifier: key, data: try encoder.encode())
        let repository: CoreDataRepository<ChainStorageItem, SSFAssetManagmentStorage.CDChainStorageItem> =
            facade.createRepository()
        let operation = repository.saveOperation({ [item] }, { [] })
        let queue = OperationQueue()
        queue.addOperations([operation], waitUntilFinished: true)
        _ = try XCTUnwrap(operation.result).get()
    }

    func calculator(start: (() -> Void)? = nil) throws -> RewardCalculatorEngineProtocol {
        let operation = service.fetchCalculatorOperation()
        let completed = XCTestExpectation(description: "parachain calculator completes")
        operation.completionBlock = { completed.fulfill() }
        calculatorQueue.addOperation(operation)
        start?()
        XCTAssertEqual(XCTWaiter.wait(for: [completed], timeout: 2), .completed)
        return try XCTUnwrap(operation.result).get()
    }

    func load() throws {
        try storeIssuance("1000"); service.setup(); _ = try calculator()
    }

    func earnings(_ calculator: RewardCalculatorEngineProtocol) -> Decimal {
        calculator.calculateAvgEarnings(amount: 100, isCompound: false, period: .year)
    }

    func assertFailure(expected: NSError? = nil, file: StaticString = #filePath, line: UInt = #line) {
        let operation = service.fetchCalculatorOperation()
        let completed = XCTestExpectation(description: "failed dependency completes calculator")
        operation.completionBlock = { completed.fulfill() }
        calculatorQueue.addOperation(operation)
        let status = XCTWaiter.wait(for: [completed], timeout: 2)
        XCTAssertEqual(status, .completed, file: file, line: line)
        guard status == .completed else { return }
        guard case let .failure(error)? = operation.result else {
            XCTFail("Failed dependency must not produce a reward estimate", file: file, line: line); return
        }
        if let expected { XCTAssertEqual(error as NSError, expected, file: file, line: line) }
    }
}
