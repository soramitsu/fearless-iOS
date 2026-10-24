import Foundation
import RobinHood
import SSFUtils
import SSFModels
import SSFRuntimeCodingService

private typealias IdentifiableExposure = (Data, ValidatorExposure)

extension EraValidatorService {
    /// Runs on `syncQueue`. Whatever the attempt comes to reaches the requests waiting for it.
    private func handleEraDecodingResult(result: Result<ActiveEraInfo, Error>?, generation: Int) {
        guard generation == loadGeneration else {
            return
        }

        guard let runtimeService = chainRegistry.getRuntimeProvider(for: chainId) else {
            didFailLoad(ChainRegistryError.runtimeMetadaUnavailable, generation: generation)
            return
        }
        let isPagedValidatorsRequest = runtimeService.snapshot?.metadata.getStorageMetadata(for: .erasStakersOverview) != nil

        let completion: (Result<EraStakersInfo, Error>) -> Void = { [weak self] result in
            switch result {
            case let .success(eraStakers):
                self?.didReceiveSnapshot(eraStakers, generation: generation)
            case let .failure(error):
                self?.didFailLoad(error, generation: generation)
            }
        }

        switch result {
        case let .success(era):
            didReceiveActiveEra(era.index)

            if isPagedValidatorsRequest {
                fetchEraStakersPaged(activeEra: era.index, completion: completion)
            } else {
                fetchEraStakers(activeEra: era.index, completion: completion)
            }
        case let .failure(error):
            didFailLoad(error, generation: generation)
        case .none:
            didFailLoad(BaseOperationError.parentOperationCancelled, generation: generation)
        }
    }

    /// Runs on `syncQueue`.
    func didUpdateActiveEraItem(_ eraItem: ChainStorageItem?, generation: Int) {
        // No active era stored yet: nothing to decode, and requests wait for one.
        guard let eraItem = eraItem else {
            return
        }

        guard let runtimeCodingService = chainRegistry.getRuntimeProvider(for: chainId) else {
            didFailLoad(ChainRegistryError.runtimeMetadaUnavailable, generation: generation)
            return
        }

        let codingFactoryOperation = runtimeCodingService.fetchCoderFactoryOperation()
        let decodingOperation = StorageDecodingOperation<ActiveEraInfo>(
            path: .activeEra,
            data: eraItem.data
        )
        decodingOperation.configurationBlock = {
            do {
                decodingOperation.codingFactory = try codingFactoryOperation
                    .extractNoCancellableResultData()
            } catch {
                decodingOperation.result = .failure(error)
            }
        }

        decodingOperation.addDependency(codingFactoryOperation)

        decodingOperation.completionBlock = { [weak self] in
            self?.syncQueue.async {
                self?.handleEraDecodingResult(result: decodingOperation.result, generation: generation)
            }
        }

        operationManager.enqueue(
            operations: [codingFactoryOperation, decodingOperation],
            in: .transient
        )
    }
}
