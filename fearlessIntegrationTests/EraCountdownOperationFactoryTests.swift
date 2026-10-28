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
        let chainRegistry = ChainRegistryFacade.setupForIntegrationTest(
            with: SubstrateStorageTestFacade(),
            requiredChainId: chainId
        )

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

        let factory = EraCountdownOperationFactory(storageRequestFactory: storageRequestFactory, clock: StakingRuntimeClock(runtime: { chainRegistry.getRuntimeProvider(for: $0) }, connection: { chainRegistry.getConnection(for: $0) }))

        let timeExpectation = XCTestExpectation()
        let operationWrapper = factory.fetchCountdownOperationWrapper(
            for: connection,
            runtimeService: runtimeService
        )
        operationWrapper.targetOperation.completionBlock = {
            do {
                let eraCountdown = try operationWrapper.targetOperation.extractResultData(throwing: BaseOperationError.parentOperationCancelled)
                Logger.shared.info(
                    "Estimating era completion time (in seconds): \(eraCountdown.timeIntervalTillNextActiveEraStart())"
                )
                XCTAssertGreaterThan(eraCountdown.timeIntervalTillNextActiveEraStart(), 0)
                timeExpectation.fulfill()
            } catch {
                XCTFail(error.localizedDescription)
                timeExpectation.fulfill()
            }
        }

        operationManager.enqueue(operations: operationWrapper.allOperations, in: .transient)

        wait(for: [timeExpectation], timeout: 20)
    }
}
