import XCTest
@testable import fearless
import IrohaCrypto
import SSFModels
import RobinHood

class MortalEraFactoryTests: XCTestCase {
    func testMortalEraPolkadot() throws {
        try performMortalEraCalculation(chainId: Chain.polkadot.genesisHash)
    }

    func testMortalEraKusama() throws {
        try performMortalEraCalculation(chainId: Chain.kusama.genesisHash)
    }

    func testMortalEraWestend() throws {
        try performMortalEraCalculation(chainId: Chain.westend.genesisHash)
    }

    func performMortalEraCalculation(chainId: ChainModel.Id) throws {
        try ChainRegistryFacade.skipUnlessLiveIntegrationEnabled()

        // given
        let logger = Logger.shared

        let chainRegistry = ChainRegistryFacade.setupForIntegrationTest(
            with: SubstrateStorageTestFacade(),
            requiredChainId: chainId
        )

        guard
            let connection = chainRegistry.getConnection(for: chainId),
            let runtimeService = chainRegistry.getRuntimeProvider(for: chainId)
        else {
            throw ChainRegistryError.connectionUnavailable
        }

        let operationFactory = MortalEraOperationFactory()
        let wrapper = operationFactory.createOperation(from: connection, runtimeService: runtimeService)

        let operationQueue = OperationQueue()
        let completed = expectation(description: "mortality runtime and block queries complete")
        wrapper.targetOperation.completionBlock = { completed.fulfill() }
        operationQueue.addOperations(wrapper.allOperations, waitUntilFinished: false)
        defer { operationQueue.cancelAllOperations() }
        wait(for: [completed], timeout: 45)

        let era = try wrapper.targetOperation.extractResultData(throwing: BaseOperationError.parentOperationCancelled)

        logger.info("Did receive era: \(era)")
    }
}
