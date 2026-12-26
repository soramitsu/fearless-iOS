import XCTest
import RobinHood
import SSFUtils
import SSFModels
@testable import fearless

class EraCountdownOperationFactoryTests: XCTestCase {
    func testService() throws {
        try ChainRegistryFacade.skipUnlessLiveIntegrationEnabled()

        let operationManager: OperationManagerProtocol = OperationManager()

        let route = try XCTUnwrap(AssetHubStakingRoute.migrating(Chain.kusama.genesisHash))
        let chainId = route.stakingChainId
        let chainRegistry = ChainRegistryFacade.setupForIntegrationTest(with: SubstrateStorageTestFacade())

        guard !chainRegistry.availableChains.isEmpty else {
            throw ChainRegistryError.chainUnavailable(chainId: chainId)
        }

        guard
            let connection = chainRegistry.getConnection(for: chainId),
            let runtimeService = chainRegistry.getRuntimeProvider(for: chainId)
        else {
            throw ChainRegistryError.connectionUnavailable
        }

        let keyFactory = StorageKeyFactory()
        let storageRequestFactory = StorageRequestFactory(
            remoteFactory: keyFactory,
            operationManager: operationManager
        )

        let factory = EraCountdownOperationFactory(
            storageRequestFactory: storageRequestFactory,
            clock: StakingRuntimeClock(
                runtime: { chainRegistry.getRuntimeProvider(for: $0) },
                connection: { chainRegistry.getConnection(for: $0) }
            )
        )

        weak var diagnosticHub = runtimeService as? RuntimeProvider
        weak var diagnosticRelay = chainRegistry.getRuntimeProvider(for: route.relayChainId) as? RuntimeProvider
        let selectedHosts = [connection.url?.host, chainRegistry.getConnection(for: route.relayChainId)?.url?.host]
        print("COUNTDOWN_START chain=\(chainId) relay=\(route.relayChainId) hosts=\(selectedHosts) hubSpec=\(String(describing: diagnosticHub?.mutationAuthorizationSpecVersion)) relaySpec=\(String(describing: diagnosticRelay?.mutationAuthorizationSpecVersion))")

        let timeExpectation = expectation(description: "era countdown completes")
        let operationWrapper = factory.fetchCountdownOperationWrapper(
            for: connection,
            runtimeService: runtimeService
        )
        operationWrapper.targetOperation.completionBlock = { timeExpectation.fulfill() }
        defer { operationWrapper.cancel() }

        operationManager.enqueue(operations: operationWrapper.allOperations, in: .transient)

        let waitResult = XCTWaiter.wait(for: [timeExpectation], timeout: 20)
        print("COUNTDOWN_END hubAlive=\(diagnosticHub != nil) relayAlive=\(diagnosticRelay != nil) hubSpec=\(String(describing: diagnosticHub?.mutationAuthorizationSpecVersion)) relaySpec=\(String(describing: diagnosticRelay?.mutationAuthorizationSpecVersion))")
        for (index, operation) in operationWrapper.allOperations.enumerated() {
            print("COUNTDOWN_OPERATION index=\(index) type=\(String(reflecting: type(of: operation))) executing=\(operation.isExecuting) finished=\(operation.isFinished) cancelled=\(operation.isCancelled)")
        }

        guard waitResult == .completed else {
            XCTFail("Era countdown did not complete within 20 seconds")
            return
        }
        let eraCountdown = try operationWrapper.targetOperation.extractResultData(throwing: BaseOperationError.parentOperationCancelled)
        Logger.shared.info(
            "Estimating era completion time (in seconds): \(eraCountdown.timeIntervalTillNextActiveEraStart())"
        )
        XCTAssertGreaterThan(eraCountdown.timeIntervalTillNextActiveEraStart(), 0)
    }
}
