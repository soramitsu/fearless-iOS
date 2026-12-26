import Foundation
import RobinHood
import SSFModels
import SSFRuntimeCodingService

protocol YourValidatorListPoolStrategyOutput {
    func didReceive(stakeInfo: StakingPoolMember?)
    func didReceive(stakingPool: StakingPool?)
    func didReceive(error: Error)
    func didReceive(palletIdResult: Result<Data, Error>)
    func didReceiveValidators(result: Result<YourValidatorsModel, Error>)
    func didReceive(nomination: Nomination?)
}

final class YourValidatorListPoolStrategy: RuntimeConstantFetching, AnyProviderAutoCleaning {
    private var output: YourValidatorListPoolStrategyOutput?
    private var stakingPoolOperationFactory: StakingPoolOperationFactoryProtocol
    private var chainAsset: ChainAsset
    private var wallet: MetaAccountModel
    private var eraValidatorService: EraValidatorServiceProtocol
    private let operationManager: OperationManagerProtocol
    private let chainRegistry: ChainRegistryProtocol
    private var eraCountdownOperationFactory: EraCountdownOperationFactoryProtocol
    private(set) var stakingLocalSubscriptionFactory: RelaychainStakingLocalSubscriptionFactoryProtocol
    private let runtimeService: RuntimeCodingServiceProtocol
    private let validatorOperationFactory: ValidatorOperationFactoryProtocol

    private var poolMemberProvider: AnyDataProvider<DecodedPoolMember>?
    private var nominationProvider: AnyDataProvider<DecodedNomination>?
    private var activeEraProvider: AnyDataProvider<DecodedActiveEra>?

    private var activeEraInfo: ActiveEraInfo?
    private var stakingPool: StakingPool?
    private var palletId: Data?
    private var nomination: Nomination?
    private var membershipRequestId = UUID()
    private var nominationRequestId: UUID?
    private var validatorsRequestId: UUID?
    private var constantsRequestId: UUID?

    init(
        stakingPoolOperationFactory: StakingPoolOperationFactoryProtocol,
        chainAsset: ChainAsset,
        wallet: MetaAccountModel,
        eraValidatorService: EraValidatorServiceProtocol,
        operationManager: OperationManagerProtocol,
        chainRegistry: ChainRegistryProtocol,
        eraCountdownOperationFactory: EraCountdownOperationFactoryProtocol,
        stakingLocalSubscriptionFactory: RelaychainStakingLocalSubscriptionFactoryProtocol,
        runtimeService: RuntimeCodingServiceProtocol,
        validatorOperationFactory: ValidatorOperationFactoryProtocol,
        output: YourValidatorListPoolStrategyOutput
    ) {
        self.stakingPoolOperationFactory = stakingPoolOperationFactory
        self.chainAsset = chainAsset
        self.wallet = wallet
        self.eraValidatorService = eraValidatorService
        self.operationManager = operationManager
        self.chainRegistry = chainRegistry
        self.eraCountdownOperationFactory = eraCountdownOperationFactory
        self.stakingLocalSubscriptionFactory = stakingLocalSubscriptionFactory
        self.runtimeService = runtimeService
        self.validatorOperationFactory = validatorOperationFactory
        self.output = output
    }

    private func fetchPoolAccount(for type: PoolAccount) -> AccountId? {
        guard
            let modPrefix = "modl".data(using: .utf8),
            let palletIdData = palletId,
            let poolId = stakingPool?.id,
            let poolIdUintValue = UInt(poolId)
        else {
            return nil
        }

        var index: UInt8 = type.rawValue
        var poolIdValue = poolIdUintValue
        let indexData = Data(
            bytes: &index,
            count: MemoryLayout.size(ofValue: index)
        )

        let poolIdSize = MemoryLayout.size(ofValue: poolIdValue)
        let poolIdData = Data(
            bytes: &poolIdValue,
            count: poolIdSize
        )

        let emptyH256 = [UInt8](repeating: 0, count: 32)
        let poolAccountId = modPrefix + palletIdData + indexData + poolIdData + emptyH256

        return poolAccountId[0 ... 31]
    }

    private func provideNomination() {
        guard let accountId = fetchPoolAccount(for: .stash) else {
            return
        }

        fetchPoolNomination(poolStashAccountId: accountId)
    }

    private func fetchPoolNomination(poolStashAccountId: AccountId) {
        let membershipId = membershipRequestId
        let requestId = UUID()
        nominationRequestId = requestId
        let operation = validatorOperationFactory.nomination(accountId: poolStashAccountId)
        operation.targetOperation.completionBlock = { [weak self] in
            DispatchQueue.main.async {
                guard let self, self.membershipRequestId == membershipId,
                      self.nominationRequestId == requestId else { return }
                do {
                    let nomination = try operation.targetOperation.extractNoCancellableResultData()
                    self.nomination = nomination
                    self.output?.didReceive(nomination: nomination)
                    guard self.membershipRequestId == membershipId,
                          self.nominationRequestId == requestId else { return }
                    if nomination != nil {
                        self.fetchValidators()
                    } else {
                        self.validatorsRequestId = nil
                        self.output?.didReceiveValidators(result: .success(.empty()))
                    }
                } catch {
                    self.nomination = nil
                    self.validatorsRequestId = nil
                    self.output?.didReceive(error: error)
                }
            }
        }
        operationManager.enqueue(operations: operation.allOperations, in: .transient)
    }

    private func fetchPoolInfo(poolId: String) {
        let requestId = membershipRequestId
        let operation = stakingPoolOperationFactory.fetchBondedPoolOperation(poolId: poolId)
        operation.targetOperation.completionBlock = { [weak self] in
            DispatchQueue.main.async {
                guard let self, self.membershipRequestId == requestId else { return }
                do {
                    let stakingPool = try operation.targetOperation.extractNoCancellableResultData()
                    self.stakingPool = stakingPool
                    self.provideNomination()
                    self.fetchValidators()
                    self.output?.didReceive(stakingPool: stakingPool)
                } catch {
                    self.stakingPool = nil
                    self.nomination = nil
                    self.nominationRequestId = nil
                    self.validatorsRequestId = nil
                    self.output?.didReceive(error: error)
                }
            }
        }
        operationManager.enqueue(operations: operation.allOperations, in: .transient)
    }

    private func createValidatorsWrapper(
        for nomination: Nomination,
        stashAddress: AccountAddress,
        activeEra: EraIndex
    ) -> CompoundOperationWrapper<YourValidatorsModel> {
        if nomination.submittedIn >= activeEra {
            return createActiveValidatorsWrapper(
                for: nomination,
                stashAddress: stashAddress,
                activeEra: activeEra
            )
        } else {
            return createSelectedValidatorsWrapper(
                for: nomination,
                stashAddress: stashAddress,
                activeEra: activeEra
            )
        }
    }

    private func createActiveValidatorsWrapper(
        for nomination: Nomination,
        stashAddress: AccountAddress,
        activeEra _: EraIndex
    ) -> CompoundOperationWrapper<YourValidatorsModel> {
        let activeValidatorsWrapper = validatorOperationFactory.activeValidatorsOperation(
            for: stashAddress
        )

        let selectedValidatorsWrapper = validatorOperationFactory.pendingValidatorsOperation(
            for: nomination.targets
        )

        let mergeOperation = ClosureOperation<YourValidatorsModel> {
            let activeValidators = try activeValidatorsWrapper.targetOperation
                .extractNoCancellableResultData()
            let selectedValidators = try selectedValidatorsWrapper.targetOperation
                .extractNoCancellableResultData()

            return YourValidatorsModel(
                currentValidators: activeValidators,
                pendingValidators: selectedValidators
            )
        }

        mergeOperation.addDependency(selectedValidatorsWrapper.targetOperation)
        mergeOperation.addDependency(activeValidatorsWrapper.targetOperation)

        let dependencies = selectedValidatorsWrapper.allOperations + activeValidatorsWrapper.allOperations

        return CompoundOperationWrapper(targetOperation: mergeOperation, dependencies: dependencies)
    }

    private func createSelectedValidatorsWrapper(
        for nomination: Nomination,
        stashAddress: AccountAddress,
        activeEra _: EraIndex
    ) -> CompoundOperationWrapper<YourValidatorsModel> {
        let selectedValidatorsWrapper = validatorOperationFactory.allSelectedOperation(
            by: nomination,
            nominatorAddress: stashAddress
        )

        let mapOperation = ClosureOperation<YourValidatorsModel> {
            let curentValidators = try selectedValidatorsWrapper.targetOperation
                .extractNoCancellableResultData()

            return YourValidatorsModel(
                currentValidators: curentValidators,
                pendingValidators: []
            )
        }

        mapOperation.addDependency(selectedValidatorsWrapper.targetOperation)

        return CompoundOperationWrapper(
            targetOperation: mapOperation,
            dependencies: selectedValidatorsWrapper.allOperations
        )
    }

    private func fetchValidators() {
        validatorsRequestId = nil
        guard let nomination = nomination,
              let poolStashAddress = try? fetchPoolAccount(for: .stash)?.toAddress(using: chainAsset.chain.chainFormat),
              let activeEra = activeEraInfo?.index else {
            return
        }

        let validatorsWrapper = createValidatorsWrapper(
            for: nomination,
            stashAddress: poolStashAddress,
            activeEra: activeEra
        )

        let requestId = UUID()
        let membershipId = membershipRequestId
        validatorsRequestId = requestId
        validatorsWrapper.targetOperation.completionBlock = { [weak self] in
            DispatchQueue.main.async {
                guard let self, self.membershipRequestId == membershipId,
                      self.validatorsRequestId == requestId else { return }
                do {
                    let result = try validatorsWrapper.targetOperation.extractNoCancellableResultData()
                    self.output?.didReceiveValidators(result: .success(result))
                } catch {
                    self.output?.didReceiveValidators(result: .failure(error))
                }
            }
        }

        operationManager.enqueue(operations: validatorsWrapper.allOperations, in: .transient)
    }

    private func clearAllSubscriptions() {
        clear(dataProvider: &poolMemberProvider)
        clear(dataProvider: &activeEraProvider)
    }

    private func setupSubscriptions() {
        if let accountId = wallet.fetch(for: chainAsset.chain.accountRequest())?.accountId {
            poolMemberProvider = subscribeToPoolMembers(for: accountId, chainAsset: chainAsset)
        }

        activeEraProvider = subscribeActiveEra(for: chainAsset.chain.chainId)
    }

    private func fetchConstants() {
        let requestId = UUID()
        constantsRequestId = requestId
        palletId = nil
        nominationRequestId = nil
        validatorsRequestId = nil
        fetchCompoundConstant(
            for: .nominationPoolsPalletId,
            runtimeCodingService: runtimeService,
            operationManager: operationManager
        ) { [weak self] (result: Result<Data, Error>) in
            guard let self, self.constantsRequestId == requestId else { return }
            switch result {
            case let .success(palletId):
                self.palletId = palletId
                self.provideNomination()
                self.fetchValidators()

            case .failure:
                break
            }

            self.output?.didReceive(palletIdResult: result)
        }
    }
}

extension YourValidatorListPoolStrategy: YourValidatorListStrategy {
    func setup() {
        setupSubscriptions()
        fetchConstants()
    }

    func refresh() {
        membershipRequestId = UUID()
        clearPoolState(publish: stakingPool != nil || nomination != nil)
        clearAllSubscriptions()
        setupSubscriptions()
        fetchConstants()
    }
}

extension YourValidatorListPoolStrategy:
    RelaychainStakingLocalStorageSubscriber,
    RelaychainStakingLocalSubscriptionHandler {
    func handlePoolMember(
        result: Result<StakingPoolMember?, Error>,
        accountId: AccountId,
        chainId: ChainModel.Id
    ) {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { [weak self] in
                self?.handlePoolMember(result: result, accountId: accountId, chainId: chainId)
            }
            return
        }
        guard chainId == chainAsset.chain.chainId,
              accountId == wallet.fetch(for: chainAsset.chain.accountRequest())?.accountId else { return }
        membershipRequestId = UUID()
        let shouldClear = stakingPool != nil || nomination != nil
        clearPoolState(publish: false)
        switch result {
        case let .success(poolMember):
            if let poolId = poolMember?.poolId.value {
                if shouldClear {
                    publishEmptyPool()
                }
                fetchPoolInfo(poolId: poolId.description)
            } else {
                publishEmptyPool()
            }
            output?.didReceive(stakeInfo: poolMember)
        case let .failure(error):
            if shouldClear {
                publishEmptyPool()
            }
            output?.didReceive(error: error)
        }
    }

    func handleActiveEra(result: Result<ActiveEraInfo?, Error>, chainId: ChainModel.Id) {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { [weak self] in
                self?.handleActiveEra(result: result, chainId: chainId)
            }
            return
        }
        guard chainId == chainAsset.chain.chainId else { return }
        activeEraInfo = try? result.get()
        fetchValidators()
    }

    private func clearPoolState(publish: Bool) {
        stakingPool = nil
        nomination = nil
        nominationRequestId = nil
        validatorsRequestId = nil
        if publish {
            publishEmptyPool()
        }
    }

    private func publishEmptyPool() {
        output?.didReceive(stakingPool: nil)
        output?.didReceive(nomination: nil)
        output?.didReceiveValidators(result: .success(.empty()))
    }
}
