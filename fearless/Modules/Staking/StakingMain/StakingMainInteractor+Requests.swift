import Foundation
import RobinHood
import SSFModels
import SSFRuntimeCodingService
import SSFUtils

extension StakingMainInteractor {
    func provideMaxNominatorsPerValidator(from runtimeService: RuntimeCodingServiceProtocol) {
        guard selectedChainAsset?.stakingType?.isRelaychain == true else {
            return
        }

        let contextId = chainContextId
        let path: ConstantCodingPath = .maxNominatorRewardedPerValidator

        let codingFactoryOperation = runtimeService.fetchCoderFactoryOperation()
        let constOperation = PrimitiveConstantOperation<UInt32>(path: path)
        constOperation.configurationBlock = {
            do {
                constOperation.codingFactory = try codingFactoryOperation.extractNoCancellableResultData()
            } catch {
                constOperation.result = .failure(error)
            }
        }

        constOperation.addDependency(codingFactoryOperation)

        constOperation.completionBlock = { [weak self] in
            let maxNominators = try? constOperation.extractNoCancellableResultData()
            DispatchQueue.main.async {
                guard let self, self.chainContextId == contextId else { return }
                self.presenter?.didReceiveMaxNominatorsPerValidator(maxNominators)
            }
        }

        operationManager.enqueue(operations: [constOperation, codingFactoryOperation], in: .transient)
    }

    func provideNewChain() {
        guard let chainAsset = selectedChainAsset else {
            return
        }

        presenter?.didReceive(newChainAsset: chainAsset)
        provideRewardChainAsset()
    }

    func provideRewardCalculator(from calculatorService: RewardCalculatorServiceProtocol) {
        let requestId = UUID()
        rewardRequestId = requestId
        let contextId = chainContextId
        let operation = calculatorService.fetchCalculatorOperation()

        operation.completionBlock = { [weak self] in
            DispatchQueue.main.async {
                guard let self, self.rewardRequestId == requestId, self.chainContextId == contextId else { return }
                do {
                    let engine = try operation.extractNoCancellableResultData()
                    self.presenter?.didReceive(calculator: engine)
                } catch {
                    self.presenter?.didReceive(calculatorError: error)
                }
            }
        }

        operationManager.enqueue(operations: [operation], in: .transient)
    }

    func provideEraStakersInfo(from eraValidatorService: EraValidatorServiceProtocol) {
        let requestId = UUID()
        eraRequestId = requestId
        let contextId = chainContextId
        let operation = eraValidatorService.fetchInfoOperation()

        operation.completionBlock = { [weak self] in
            DispatchQueue.main.async {
                guard let self, self.eraRequestId == requestId, self.chainContextId == contextId else { return }
                do {
                    let info = try operation.extractNoCancellableResultData()
                    self.presenter?.didReceive(eraStakersInfo: info)
                    self.fetchEraCompletionTime()
                } catch {
                    self.presenter?.didReceive(eraStakersInfoError: error)
                }
            }
        }

        operationManager.enqueue(operations: [operation], in: .transient)
    }

    func provideNetworkStakingInfo() {
        let requestId = UUID()
        networkRequestId = requestId
        let contextId = chainContextId
        guard let chainId = selectedChainAsset?.chain.chainId,
              let eraInfoOperationFactory = eraInfoOperationFactory else {
            return
        }

        guard let runtimeService = chainRegistry.getRuntimeProvider(for: chainId) else {
            presenter?.didReceive(networkStakingInfoError: ChainRegistryError.runtimeMetadaUnavailable)
            return
        }

        let base = eraInfoOperationFactory.networkStakingOperation(
            for: sharedState.eraValidatorService,
            runtimeService: runtimeService
        )
        let wrapper: CompoundOperationWrapper<NetworkStakingInfo>
        do {
            wrapper = try accountNetworkStakingInfo(base, chainId: chainId, runtime: runtimeService)
        } catch {
            presenter?.didReceive(networkStakingInfoError: error)
            return
        }

        wrapper.targetOperation.completionBlock = { [weak self] in
            DispatchQueue.main.async {
                guard let self, self.networkRequestId == requestId, self.chainContextId == contextId else { return }
                do {
                    let info = try wrapper.targetOperation.extractNoCancellableResultData()
                    self.presenter?.didReceive(networkStakingInfo: info)
                } catch {
                    self.presenter?.didReceive(networkStakingInfoError: error)
                }
            }
        }

        operationManager.enqueue(operations: wrapper.allOperations, in: .transient)
    }

    func fetchEraCompletionTime() {
        let requestId = UUID()
        countdownRequestId = requestId
        let contextId = chainContextId
        guard let chainId = selectedChainAsset?.chain.chainId else {
            return
        }

        guard let runtimeService = chainRegistry.getRuntimeProvider(for: chainId) else {
            presenter?.didReceive(eraCountdownResult: .failure(ChainRegistryError.runtimeMetadaUnavailable))
            return
        }

        guard let connection = chainRegistry.getConnection(for: chainId) else {
            presenter?.didReceive(eraCountdownResult: .failure(ChainRegistryError.connectionUnavailable))
            return
        }

        let operationWrapper = eraCountdownOperationFactory.fetchCountdownOperationWrapper(
            for: connection,
            runtimeService: runtimeService
        )

        operationWrapper.targetOperation.completionBlock = { [weak self] in
            DispatchQueue.main.async {
                guard let self, self.countdownRequestId == requestId, self.chainContextId == contextId else { return }
                do {
                    let result = try operationWrapper.targetOperation.extractNoCancellableResultData()
                    self.presenter?.didReceive(eraCountdownResult: .success(result))
                } catch {
                    self.presenter?.didReceive(eraCountdownResult: .failure(error))
                }
            }
        }
        operationManager.enqueue(operations: operationWrapper.allOperations, in: .transient)
    }

    func provideRewardChainAsset() {
        let requestId = UUID()
        rewardAssetRequestId = requestId
        let contextId = chainContextId
        guard let chainAsset = selectedChainAsset else {
            rewardChainAsset = nil
            return
        }

        guard let assetName = chainAsset.chain.stakingSettings?.rewardAssetName else {
            rewardChainAsset = chainAsset
            return
        }

        chainAssetFetching.fetch(
            shouldUseCache: true,
            filters: [.assetName(assetName), .chainId(chainAsset.chain.chainId)],
            sortDescriptors: []
        ) { [weak self] result in
            DispatchQueue.main.async {
                guard let self, self.rewardAssetRequestId == requestId, self.chainContextId == contextId else { return }
                switch result {
                case let .success(chainAssets):
                    let rewardChainAsset = chainAssets.first ?? chainAsset
                    self.rewardChainAsset = rewardChainAsset
                case let .failure(error):
                    self.logger?.error(error.localizedDescription)
                case .none:
                    break
                }
            }
        }
    }
}
