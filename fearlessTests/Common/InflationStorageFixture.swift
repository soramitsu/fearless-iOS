import BigInt
import RobinHood
#if canImport(SSFAssetManagmentStorage)
    import SSFAssetManagmentStorage
#endif
import SSFUtils
import XCTest
@testable import fearless

final class InflationStorageFixture {
    let asset = RewardEngineFixture.asset
    let facade = SubstrateStorageTestFacade()
    let manager = OperationManager()
    let era = RewardEraService()
    let duration = RewardDurationFactory()
    let registry: ParachainOperationRegistry
    let provider: RewardStorageProviderSpy
    let service: InflationRewardCalculatorService
    let key: String

    init(precision: Int16 = 0) throws {
        registry = try ParachainOperationRegistry()
        provider = RewardStorageProviderSpy(facade: facade, manager: manager)
        key = try LocalStorageKeyFactory().createFromStoragePath(.totalIssuance, chainId: asset.chain.chainId)
        service = InflationRewardCalculatorService(
            chainAsset: asset, assetPrecision: precision, eraValidatorsService: era,
            operationManager: manager, providerFactory: provider, chainRegistry: registry,
            stakingDurationFactory: duration, storageFacade: facade
        )
    }

    func storeIssuance(_ issuance: String) throws {
        let factory = registry.runtime.factory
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
        let completed = XCTestExpectation(description: "issuance calculator completes")
        operation.completionBlock = { completed.fulfill() }
        manager.enqueue(operations: [operation], in: .transient)
        start?()
        XCTAssertEqual(XCTWaiter.wait(for: [completed], timeout: 2), .completed)
        return try XCTUnwrap(operation.result).get()
    }

    func earnings(_ calculator: RewardCalculatorEngineProtocol) -> Decimal {
        calculator.calculateAvgEarnings(amount: 100, isCompound: false, period: .year)
    }
}
