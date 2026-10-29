import Foundation
import RobinHood
import SSFModels
import SSFRuntimeCodingService
import SSFUtils
import XCTest
@testable import fearless

final class EraStorageObservationRegistry: ChainRegistryProtocolStub, @unchecked Sendable {
    let engine = EraPagingEngine()
    let runtime: EraPagingRuntime

    init(runtime: EraPagingRuntime) {
        self.runtime = runtime
        super.init()
    }

    override func getRuntimeProvider(for _: ChainModel.Id) -> RuntimeProviderProtocol? { runtime }
    override func getConnection(for _: ChainModel.Id) -> JSONRPCEngine? { engine }
}

final class EraStorageObservationFactory: SubstrateDataProviderFactoryProtocol {
    let fixture: StorageObservationStartupFixture
    private(set) var requestedKeys: [String] = []

    init(fixture: StorageObservationStartupFixture) { self.fixture = fixture }

    func createStorageProvider(for key: String) -> StreamableProvider<ChainStorageItem> {
        requestedKeys.append(key)
        XCTAssertEqual(key, fixture.key)
        return fixture.provider
    }

    func createStashItemProvider(for address: String) -> StreamableProvider<StashItem> {
        XCTFail("The era service must not subscribe to a stash")
        return SubstrateDataProviderFactory(facade: fixture.facade, operationManager: OperationManager())
            .createStashItemProvider(for: address)
    }
}

final class EraStorageObservationStartupFixture {
    let chain = PolkaswapContractFixture().chain
    let storage: StorageObservationStartupFixture
    let registry: EraStorageObservationRegistry
    let factory: EraStorageObservationFactory
    let service: EraValidatorService
    let manager = OperationManager()
    let logger = EraPagingLogger()

    init() throws {
        let key = try LocalStorageKeyFactory().createFromStoragePath(.activeEra, chainId: chain.chainId)
        storage = try StorageObservationStartupFixture(key: key)
        factory = EraStorageObservationFactory(fixture: storage)
        let runtime = try EraPagingRuntime(
            paths: ["ActiveEra", "ErasStakersOverview", "ErasStakersPaged", "Validators"]
        )
        let definitions = try JSONSerialization.data(withJSONObject: ["types": [
            "EraAccount": "[u8; 32]",
            "EraOverviewKey": "(u32, EraAccount)",
            "EraPagedKey": "(u32, EraAccount, u32)"
        ]])
        let catalog = try TypeRegistryCatalog.createFromTypeDefinition(
            definitions, runtimeMetadata: runtime.factory.metadata, usedRuntimePaths: [:]
        )
        runtime.snapshot = RuntimeSnapshot(
            typeRegistryCatalog: catalog, specVersion: 1, txVersion: 1, metadata: runtime.factory.metadata
        )
        registry = EraStorageObservationRegistry(runtime: runtime)
        service = EraValidatorService(
            chain: chain, storageFacade: storage.facade, providerFactory: factory,
            operationManager: manager, eventCenter: EventCenterProtocolStub(), chainRegistry: registry,
            logger: logger, requestTimeout: 1
        )
    }

    func setupAndHoldInitialRead() throws {
        service.setup()
        XCTAssertEqual(XCTWaiter.wait(for: [storage.gate.fetched], timeout: 2), .completed)
        service.syncQueue.sync {}
        XCTAssertEqual(factory.requestedKeys, [storage.key])
    }

    func writeEra(_ era: UInt32) throws {
        // Existing EraPagingCoder injects decoded JSON at the SCALE boundary.
        // Real local provider observation, decode operations, paged fetch,
        // snapshot handling, and pending request delivery all remain in use.
        try storage.write(JSONSerialization.data(withJSONObject: ["index": String(era)]))
    }

    func fetchSnapshot() throws -> EraStakersInfo {
        let operation = service.fetchInfoOperation()
        let completed = XCTestExpectation(description: "era service request completes")
        operation.completionBlock = { completed.fulfill() }
        manager.enqueue(operations: [operation], in: .transient)
        guard XCTWaiter.wait(for: [completed], timeout: 3) == .completed else {
            throw NSError(domain: "era startup fixture request did not terminate", code: 1)
        }
        return try XCTUnwrap(operation.result, logger.errors.joined(separator: "\n")).get()
    }

    func close() {
        storage.gate.release()
        service.throttle()
        service.syncQueue.sync {}
        storage.close(observer: service)
    }
}
