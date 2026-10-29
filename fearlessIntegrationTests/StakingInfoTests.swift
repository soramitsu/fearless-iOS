import XCTest
@testable import fearless
import SSFModels
import SoraKeystore
import RobinHood
import IrohaCrypto
import SSFUtils

class StakingInfoTests: XCTestCase {
    func testRewardsPolkadot() throws {
        try performCalculatorServiceTest(
            chainName: "Polkadot",
            chainId: Chain.polkadot.genesisHash,
            assetSymbol: "dot",
            address: "13mAjFVjFDpfa42k2dLdSnUyrSzK8vAySsoudnxX2EKVtfaq",
            expectedPrefix: 0
        )
    }

    func testRewardsKusama() throws {
        try performCalculatorServiceTest(
            chainName: "Kusama",
            chainId: Chain.kusama.genesisHash,
            assetSymbol: "ksm",
            address: "DayVh23V32nFhvm2WojKx2bYZF1CirRgW2Jti9TXN9zaiH5",
            expectedPrefix: 2
        )
    }

    func testRewardsWestend() throws {
        try performCalculatorServiceTest(
            chainName: "Westend",
            chainId: Chain.westend.genesisHash,
            assetSymbol: "wnd",
            address: "5CDayXd3cDCWpBkSXVsVfhE5bWKyTZdD3D1XUinR1ezS1sGn",
            expectedPrefix: 42
        )
    }

    // MARK: - Private

    private func performCalculatorServiceTest(
        chainName _: String,
        chainId: ChainModel.Id,
        assetSymbol: String,
        address: String,
        expectedPrefix: UInt16
    ) throws {
        try ChainRegistryFacade.skipUnlessLiveIntegrationEnabled()
        // Keep readiness, calculation and cleanup within the live runner's 60-second test gate.
        let deadline = Date().addingTimeInterval(55)

        let route = try XCTUnwrap(AssetHubStakingRoute.migrating(chainId))
        let stakingChainId = route.stakingChainId
        let logger = Logger.shared
        let storageFacade = SubstrateStorageTestFacade()
        let chainRegistry = ChainRegistryFacade.setupForIntegrationTest(
            with: storageFacade,
            requiredChainId: stakingChainId
        )

        guard !chainRegistry.availableChains.isEmpty else {
            throw ChainRegistryError.chainUnavailable(chainId: stakingChainId)
        }

        guard
            let chain = chainRegistry.getChain(for: stakingChainId),
            let asset = chain.assets.first(where: { $0.id == route.nativeAssetId && $0.staking != nil })
        else {
            throw ChainRegistryError.chainUnavailable(chainId: stakingChainId)
        }

        XCTAssertEqual(chain.parentId, route.relayChainId)
        XCTAssertEqual(asset.symbol.lowercased(), assetSymbol.lowercased())
        XCTAssertNotNil(chainRegistry.getRuntimeProvider(for: route.relayChainId), "Relay clock must remain available")
        let chainAsset = ChainAsset(chain: chain, asset: asset)
        let chainFormat = ChainFormat.substrate(expectedPrefix)
        let assetPrecision = Int16(asset.precision)

        let stakingServiceFactory = StakingServiceFactory(
            chainRegisty: chainRegistry,
            storageFacade: storageFacade,
            eventCenter: EventCenter.shared,
            operationManager: OperationManager(),
            logger: logger
        )

        let validatorService = try stakingServiceFactory.createEraValidatorService(
            for: chainAsset.chain
        )

        let operationManager: OperationManagerProtocol = OperationManager()
        let storageRequestFactory = StorageRequestFactory(
            remoteFactory: StorageKeyFactory(),
            operationManager: operationManager
        )

        guard chainRegistry.getRuntimeProvider(for: chainAsset.chain.chainId) != nil,
              chainRegistry.getConnection(for: chainAsset.chain.chainId) != nil
        else {
            throw ChainRegistryError.connectionUnavailable
        }

        let identityOperationFactory = IdentityOperationFactory(requestFactory: storageRequestFactory)
        let rewardOperationFactory = SubqueryRewardOperationFactory(url: chainAsset.chain.externalApi?.staking?.url)
        let collatorOperationFactory = ParachainCollatorOperationFactory(
            asset: chainAsset.asset,
            chain: chainAsset.chain,
            storageRequestFactory: storageRequestFactory,
            identityOperationFactory: identityOperationFactory,
            subqueryOperationFactory: rewardOperationFactory,
            chainRegistry: chainRegistry
        )

        let rewardCalculatorService = try stakingServiceFactory.createRewardCalculatorService(
            for: chainAsset,
            assetPrecision: assetPrecision,
            validatorService: validatorService, collatorOperationFactory: collatorOperationFactory
        )

        let chainItemRepository = SubstrateRepositoryFactory(
            storageFacade: storageFacade
        ).createChainStorageItemRepository()

        let remoteStakingSubcriptionService = StakingRemoteSubscriptionService(
            chainRegistry: chainRegistry, repository: AnyDataProviderRepository(chainItemRepository),
            operationManager: OperationManager(),
            logger: logger
        )

        let subscriptionId = remoteStakingSubcriptionService.attachToGlobalData(
            for: chainAsset.chain.chainId,
            queue: nil,
            closure: nil,
            stakingType: chainAsset.stakingType
        )

        defer {
            rewardCalculatorService.throttle()
            validatorService.throttle()
            if let subscriptionId = subscriptionId {
                remoteStakingSubcriptionService.detachFromGlobalData(for: subscriptionId, chainId: stakingChainId, queue: nil, closure: nil, stakingType: chainAsset.stakingType)
            }
        }
        XCTAssertNotNil(subscriptionId)
        // when

        validatorService.setup()
        rewardCalculatorService.setup()

        let validatorsOperation = validatorService.fetchInfoOperation()
        let calculatorOperation = rewardCalculatorService.fetchCalculatorOperation()

        let mapOperation: BaseOperation<[(String, Decimal)]> = ClosureOperation {
            let info = try validatorsOperation.extractResultData(throwing: BaseOperationError.parentOperationCancelled)
            let calculator = try calculatorOperation.extractResultData(throwing: BaseOperationError.parentOperationCancelled)

            let rewards: [(String, Decimal)] = try info.validators.map { validator in
                let reward = try calculator
                    .calculateValidatorReturn(
                        validatorAccountId: validator.accountId,
                        isCompound: false,
                        period: .year
                    )

                let address = try validator.accountId.toAddress(using: chainFormat)
                return (address, reward * 100.0)
            }

            return rewards
        }

        mapOperation.addDependency(validatorsOperation)
        mapOperation.addDependency(calculatorOperation)

        // then

        let operationQueue = OperationQueue()
        let completed = expectation(description: "validator rewards calculation completes")
        mapOperation.completionBlock = { completed.fulfill() }
        operationQueue.addOperations(
            [validatorsOperation, calculatorOperation, mapOperation],
            waitUntilFinished: false
        )
        defer { operationQueue.cancelAllOperations() }

        let waitResult = XCTWaiter.wait(for: [completed], timeout: max(0, deadline.timeIntervalSinceNow))
        guard waitResult == .completed else {
            XCTFail("Validator rewards calculation exceeded the bounded live-test budget")
            return
        }

        let result = try mapOperation.extractResultData(throwing: BaseOperationError.parentOperationCancelled)
        logger.info("Reward: \(result)")

        XCTAssertFalse(result.isEmpty, "Expected current Asset Hub validators")
        XCTAssertTrue(result.allSatisfy { !$0.1.isNaN && $0.1 >= 0 })
        XCTAssertTrue(result.contains { $0.1 > 0 }, "Observed prior-era rewards must produce a nonzero estimate")
    }
}
