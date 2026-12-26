import Foundation
#if canImport(SSFAssetManagmentStorage)
    import SSFAssetManagmentStorage
#endif
import SSFRuntimeCodingService
import SSFModels
import SSFUtils
import RobinHood

private typealias IdentifiableExposureMetadata = (Data, ValidatorExposureMetadata)

extension EraValidatorService {
    private func updateValidators(
        activeEra: UInt32,
        exposures: [Data: ValidatorExposureMetadata],
        prefs: [Data: ValidatorPrefs],
        others: [Data: ValidatorExposurePage],
        completion: @escaping ((EraStakersInfo) -> Void)
    ) {
        let validators: [EraValidatorInfo] = exposures.compactMap { item in
            guard let pref = prefs[item.0] else {
                return nil
            }

            let nominators = (others[item.0]?.others ?? []).sorted { $0.value > $1.value }

            let exposure = ValidatorExposure(
                total: item.1.total,
                own: item.1.own,
                others: nominators
            )

            return EraValidatorInfo(
                accountId: item.0,
                exposure: exposure,
                prefs: pref
            )
        }

        let snapshot = EraStakersInfo(
            activeEra: activeEra,
            validators: validators
        )

        completion(snapshot)
    }

    private func createPrefsWrapper(
        codingFactory: RuntimeCoderFactoryProtocol
    ) -> BaseOperation<[Data: StorageResponse<ValidatorPrefs>]> {
        guard let connection = chainRegistry.getConnection(for: chainId) else {
            return BaseOperation.createWithError(ChainRegistryError.connectionUnavailable)
        }

        let requestFactory = AsyncStorageRequestDefault()

        return AwaitOperation<[Data: StorageResponse<ValidatorPrefs>]> {
            guard let runtimeService = self.chainRegistry.getRuntimeProvider(for: self.chainId) else {
                throw ChainRegistryError.runtimeMetadaUnavailable
            }

            let pathKey = try StorageKeyFactory().key(from: .validatorPrefs)
            let response: [StorageResponse<ValidatorPrefs>] = try await requestFactory.queryItemsByPrefix(
                engine: connection,
                keys: [pathKey],
                factory: codingFactory,
                storagePath: .validatorPrefs
            )

            let keyExtractor = StorageKeyDataExtractor(runtimeService: runtimeService)

            let metadataByAccountId = try await response.asyncReduce([Data: StorageResponse<ValidatorPrefs>]()) { result, item in
                var map = result
                let key: AccountId = try await keyExtractor.extractKey(storageKey: item.key, storagePath: .validatorPrefs, type: .accountId)
                map[key] = item

                return map
            }

            return metadataByAccountId
        }
    }

    private func createStakersOverviewWrapper(
        activeEra: UInt32,
        codingFactory: RuntimeCoderFactoryProtocol
    ) -> BaseOperation<[Data: StorageResponse<ValidatorExposureMetadata>]> {
        guard let connection = chainRegistry.getConnection(for: chainId) else {
            return BaseOperation.createWithError(ChainRegistryError.connectionUnavailable)
        }

        let requestFactory = AsyncStorageRequestDefault()

        return AwaitOperation<[Data: StorageResponse<ValidatorExposureMetadata>]> {
            guard let runtimeService = self.chainRegistry.getRuntimeProvider(for: self.chainId) else {
                throw ChainRegistryError.runtimeMetadaUnavailable
            }

            let pathKey = try StorageKeyFactory().createStorageKey(moduleName: StorageCodingPath.erasStakersOverview.moduleName, storageName: StorageCodingPath.erasStakersOverview.itemName)
            let era = try NMapKeyParam(value: StringScaleMapper(value: activeEra)).encode(encoder: codingFactory.createEncoder(), type: "u32")
            let eraKey = try StorageHasher.twox64Concat.hash(data: era)
            let key = pathKey + eraKey
            let response: [StorageResponse<ValidatorExposureMetadata>] = try await requestFactory.queryItemsByPrefix(
                engine: connection,
                keys: [key],
                factory: codingFactory,
                storagePath: .erasStakersOverview
            )

            let keyExtractor = StorageKeyDataExtractor(runtimeService: runtimeService)

            let metadataByAccountId = try await response.asyncReduce([Data: StorageResponse<ValidatorExposureMetadata>]()) { result, item in
                var map = result
                let key: ErasStakersOverviewKey = try await keyExtractor.extractKey(storageKey: item.key, storagePath: .erasStakersOverview, type: .erasStakersOverviewKey)
                map[key.accountId] = item

                return map
            }

            return metadataByAccountId
        }
    }

    private func createValidatorOthersWrapper(
        activeEra: UInt32,
        codingFactory: RuntimeCoderFactoryProtocol
    ) -> BaseOperation<[Data: ValidatorExposurePage]> {
        guard let connection = chainRegistry.getConnection(for: chainId) else {
            return BaseOperation.createWithError(ChainRegistryError.connectionUnavailable)
        }

        let requestFactory = AsyncStorageRequestDefault(
            valueQueryPageSize: 64,
            maximumConcurrentValueRequests: 2
        )

        return AwaitOperation<[Data: ValidatorExposurePage]> {
            guard let runtimeService = self.chainRegistry.getRuntimeProvider(for: self.chainId) else {
                throw ChainRegistryError.runtimeMetadaUnavailable
            }

            let pathKey = try StorageKeyFactory().createStorageKey(moduleName: StorageCodingPath.erasStakersPaged.moduleName, storageName: StorageCodingPath.erasStakersPaged.itemName)
            let era = try NMapKeyParam(value: StringScaleMapper(value: activeEra)).encode(encoder: codingFactory.createEncoder(), type: "u32")
            let eraKey = try StorageHasher.twox64Concat.hash(data: era)
            let key = pathKey + eraKey
            let response: [StorageResponse<ValidatorExposurePage>] = try await requestFactory.queryItemsByPrefix(
                engine: connection,
                keys: [key],
                factory: codingFactory,
                storagePath: .erasStakersPaged
            )

            let keyExtractor = StorageKeyDataExtractor(runtimeService: runtimeService)

            let othersByAccountId = try await response.asyncReduce([Data: ValidatorExposurePage]()) { result, item in
                var map = result
                let key: ErasStakersPagedKey = try await keyExtractor.extractKey(storageKey: item.key, storagePath: .erasStakersPaged, type: .erasStakersPagedKey)
                if let existingValidator = result[key.accountId], let value = item.value {
                    map[key.accountId] = value + existingValidator
                } else {
                    map[key.accountId] = item.value
                }

                return map
            }

            return othersByAccountId
        }
    }

    private func createRemoteValidatorsFetch(
        for prefixKey: Data,
        codingFactory: RuntimeCoderFactoryProtocol
    ) -> CompoundOperationWrapper<[String]> {
        guard let connection = chainRegistry.getConnection(for: chainId) else {
            return CompoundOperationWrapper.createWithError(ChainRegistryError.connectionUnavailable)
        }

        guard let chainStakingSettings = chain.stakingSettings else {
            return CompoundOperationWrapper.createWithError(ConvenienceError(error: "No staking settings found for \(chain.name) chain"))
        }

        let operation: BaseOperation<[StorageResponse<ValidatorExposureMetadata>]> =
            chainStakingSettings.queryItems(
                engine: connection,
                keyParams: { [prefixKey] },
                factory: { codingFactory },
                storagePath: .erasStakersOverview,
                using: AsyncStorageRequestDefault()
            )

        let mapOperation = ClosureOperation<[String]> {
            let exposures = try operation.extractNoCancellableResultData()
            return exposures.compactMap { $0.key.toHex() }
        }

        mapOperation.addDependency(operation)

        return CompoundOperationWrapper(targetOperation: mapOperation, dependencies: [operation])
    }

    private func createLocalExposurePrefixKey(
        for chainId: ChainModel.Id,
        activeEra: UInt32?
    ) throws -> String {
        let localKey = try LocalStorageKeyFactory().createFromStoragePath(
            .erasStakersOverview,
            chainId: chainId
        )

        if let activeEra = activeEra {
            let encodedActiveEra = try activeEra.scaleEncoded()
            return localKey + encodedActiveEra.toHex()
        } else {
            return localKey
        }
    }

    private func createValidatorsSave(
        exposures: BaseOperation<[Data: StorageResponse<ValidatorExposureMetadata>]>,
        activeEra: UInt32
    ) -> BaseOperation<Void> {
        do {
            let baseLocalKey = try createLocalExposurePrefixKey(for: chainId, activeEra: nil)
            let activeEraSuffix = try activeEra.scaleEncoded().toHex()

            let filter = NSPredicate.filterByIdPrefix(baseLocalKey)
            let newRepository: CoreDataRepository<ChainStorageItem, SSFAssetManagmentStorage.CDChainStorageItem> =
                storageFacade.createRepository(filter: filter)

            return newRepository.replaceOperation {
                let result = try exposures.extractNoCancellableResultData()
                return result.compactMap { item in
                    if let data = item.value.data {
                        let localId = baseLocalKey + activeEraSuffix + item.key.toHex()
                        return ChainStorageItem(identifier: localId, data: data)
                    } else {
                        return nil
                    }
                }
            }
        } catch {
            return BaseOperation.createWithError(error)
        }
    }

    private func handleRemoteUpdate(
        activeEra: UInt32,
        exposureResponse: [Data: StorageResponse<ValidatorExposureMetadata>],
        prefsResponse: [Data: StorageResponse<ValidatorPrefs>],
        others: [AccountId: ValidatorExposurePage],
        completion: @escaping ((EraStakersInfo) -> Void)
    ) {
        let exposuresByAccountId = exposureResponse.reduce(into: [Data: ValidatorExposureMetadata]()) { partialResult, item in
            partialResult[item.key] = item.value.value
        }

        let prefsByAccountId = prefsResponse.reduce(into: [Data: ValidatorPrefs]()) { partialResult, item in
            partialResult[item.key] = item.value.value
        }
        updateValidators(
            activeEra: activeEra,
            exposures: exposuresByAccountId,
            prefs: prefsByAccountId,
            others: others,
            completion: completion
        )
    }

    private func updateFromRemote(
        activeEra: UInt32,
        codingFactory: RuntimeCoderFactoryProtocol,
        read generation: Int,
        completion: @escaping ((EraStakersInfo) -> Void)
    ) {
        let exposureWrapper = createStakersOverviewWrapper(activeEra: activeEra, codingFactory: codingFactory)
        let othersWrapper = createValidatorOthersWrapper(activeEra: activeEra, codingFactory: codingFactory)

        let prefsWrapper = createPrefsWrapper(
            codingFactory: codingFactory
        )

        let saveOperation = createValidatorsSave(
            exposures: exposureWrapper,
            activeEra: activeEra
        )

        saveOperation.addDependency(othersWrapper)
        saveOperation.addDependency(exposureWrapper)
        saveOperation.addDependency(prefsWrapper)

        let operations: [Operation] = {
            var array = [Operation]()
            array.append(prefsWrapper)
            array.append(exposureWrapper)
            array.append(othersWrapper)
            array.append(saveOperation)
            return array
        }()

        saveOperation.completionBlock = { [weak self] in
            self?.syncQueue.async {
                guard self?.isCurrentRead(generation) == true else { return }
                do {
                    let exposures = try exposureWrapper.extractNoCancellableResultData()
                    let others = try othersWrapper.extractNoCancellableResultData()
                    let prefs = try prefsWrapper.extractNoCancellableResultData()

                    self?.handleRemoteUpdate(
                        activeEra: activeEra,
                        exposureResponse: exposures,
                        prefsResponse: prefs,
                        others: others,
                        completion: completion
                    )
                } catch {
                    self?.logger?.error("Did receive error: \(error)")
                    self?.didFailStakersFetch(error, for: activeEra, read: generation)
                }
            }
        }

        operationManager.enqueue(operations: operations, in: .transient)
    }

    private func decodeLocalValidators(
        _ encodedItems: [ChainStorageItem],
        codingFactory: RuntimeCoderFactoryProtocol
    ) -> CompoundOperationWrapper<[IdentifiableExposureMetadata]> {
        let accountIdLenght = chain.accountIdLenght
        let decodingOperation = StorageDecodingListOperation<ValidatorExposureMetadata>(path: .erasStakersOverview)
        decodingOperation.codingFactory = codingFactory
        decodingOperation.dataList = encodedItems.map(\.data)

        let mapOperation: BaseOperation<[IdentifiableExposureMetadata]> = ClosureOperation {
            let identifiers = try encodedItems.map { item in
                try Data(hexStringSSF: item.identifier).getAccountIdFromKey(accountIdLenght: accountIdLenght)
            }
            let validators = try decodingOperation.extractNoCancellableResultData()

            return Array(zip(identifiers, validators))
        }

        mapOperation.addDependency(decodingOperation)

        return CompoundOperationWrapper(targetOperation: mapOperation, dependencies: [decodingOperation])
    }

    private func updateFromLocal(
        validators: [ChainStorageItem],
        activeEra: UInt32,
        codingFactory: RuntimeCoderFactoryProtocol,
        read generation: Int,
        completion: @escaping ((EraStakersInfo) -> Void)
    ) {
        let localDecoder = decodeLocalValidators(validators, codingFactory: codingFactory)

        let prefs = createPrefsWrapper(
            codingFactory: codingFactory
        )
        let others = createValidatorOthersWrapper(
            activeEra: activeEra,
            codingFactory: codingFactory
        )

        let syncOperation = Operation()
        syncOperation.addDependency(prefs)
        syncOperation.addDependency(others)
        syncOperation.addDependency(localDecoder.targetOperation)

        syncOperation.completionBlock = { [weak self] in
            self?.syncQueue.async {
                guard self?.isCurrentRead(generation) == true else { return }
                do {
                    let exposures = try localDecoder.targetOperation.extractNoCancellableResultData()
                    let prefs = try prefs.extractNoCancellableResultData()
                    let others = try others.extractNoCancellableResultData()

                    let exposuresByAccountId = exposures.reduce(into: [Data: ValidatorExposureMetadata]()) { partialResult, item in
                        partialResult[item.0] = item.1
                    }
                    let prefsByAccountId = prefs.reduce(into: [Data: ValidatorPrefs]()) { partialResult, item in
                        partialResult[item.key] = item.value.value
                    }
                    self?.updateValidators(
                        activeEra: activeEra,
                        exposures: exposuresByAccountId,
                        prefs: prefsByAccountId,
                        others: others,
                        completion: completion
                    )
                } catch {
                    self?.logger?.error("Did receive error: \(error)")
                    self?.didFailStakersFetch(error, for: activeEra, read: generation)
                }
            }
        }

        let operations = localDecoder.allOperations + [prefs] + [others] + [syncOperation]

        operationManager.enqueue(operations: operations, in: .transient)
    }

    /// Only the coding factory is needed here. The legacy `ErasStakers` map is not encoded: async staking on Asset
    /// Hub has no such storage, and the exposures are read through the paged overview.
    private func prepareFactoryAndUpdateIfNeeded(
        activeEra: UInt32,
        read generation: Int,
        completion: @escaping ((EraStakersInfo) -> Void)
    ) {
        guard let runtimeCodingService = chainRegistry.getRuntimeProvider(for: chainId) else {
            logger?.error(ConvenienceError(error: ChainRegistryError.runtimeMetadaUnavailable.localizedDescription).localizedDescription)
            didFailStakersFetch(ChainRegistryError.runtimeMetadaUnavailable, for: activeEra, read: generation)
            return
        }

        let codingFactoryOperation = runtimeCodingService.fetchCoderFactoryOperation()

        codingFactoryOperation.completionBlock = { [weak self] in
            self?.syncQueue.async {
                switch codingFactoryOperation.result {
                case let .success(factory):
                    self?.updateIfNeeded(activeEra: activeEra, codingFactory: factory, read: generation, completion: completion)
                case let .failure(error):
                    self?.logger?.error("Coding factory preparation error: \(error)")
                    self?.didFailStakersFetch(error, for: activeEra, read: generation)
                case .none:
                    self?.logger?.warning("Did cancel coding factory preparation")
                    self?.didFailStakersFetch(BaseOperationError.parentOperationCancelled, for: activeEra, read: generation)
                }
            }
        }

        operationManager.enqueue(operations: [codingFactoryOperation], in: .transient)
    }

    private func updateIfNeeded(
        activeEra: UInt32,
        codingFactory: RuntimeCoderFactoryProtocol,
        read generation: Int,
        completion: @escaping ((EraStakersInfo) -> Void)
    ) {
        guard
            let localPrefixKey = try? createLocalExposurePrefixKey(
                for: chainId,
                activeEra: activeEra
            ) else {
            logger?.error("Can't create local storage key prefix key")
            didFailStakersFetch(EraValidatorServiceError.unexpectedInfo, for: activeEra, read: generation)
            return
        }

        let filter = NSPredicate.filterByIdPrefix(localPrefixKey)

        let repository: CoreDataRepository<ChainStorageItem, SSFAssetManagmentStorage.CDChainStorageItem> =
            storageFacade.createRepository(filter: filter)

        let localValidatorsOperation = repository.fetchAllOperation(with: RepositoryFetchOptions())

        localValidatorsOperation.completionBlock = { [weak self] in
            self?.syncQueue.async {
                guard self?.isCurrentRead(generation) == true else { return }
                do {
                    let validators = try localValidatorsOperation.extractNoCancellableResultData()

                    if validators.isEmpty {
                        self?.updateFromRemote(
                            activeEra: activeEra,
                            codingFactory: codingFactory,
                            read: generation,
                            completion: completion
                        )
                    } else {
                        self?.updateFromLocal(
                            validators: validators,
                            activeEra: activeEra,
                            codingFactory: codingFactory,
                            read: generation,
                            completion: completion
                        )
                    }
                } catch {
                    self?.logger?.error("Local fetch failed: \(error)")
                    self?.didFailStakersFetch(error, for: activeEra, read: generation)
                }
            }
        }

        operationManager.enqueue(operations: [localValidatorsOperation], in: .transient)
    }

    func fetchEraStakersPaged(
        activeEra: UInt32,
        read generation: Int,
        completion: @escaping ((EraStakersInfo) -> Void)
    ) {
        prepareFactoryAndUpdateIfNeeded(activeEra: activeEra, read: generation, completion: completion)
    }
}
