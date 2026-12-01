import UIKit
import RobinHood
import SSFModels
import SSFRuntimeCodingService

final class StakingPoolManagementInteractor: RuntimeConstantFetching {
    // MARK: - Private properties

    private weak var output: StakingPoolManagementInteractorOutput?
    private var stakingPoolOperationFactory: StakingPoolOperationFactoryProtocol
    private var chainAsset: ChainAsset
    private var wallet: MetaAccountModel
    private var eraValidatorService: EraValidatorServiceProtocol
    private let operationManager: OperationManagerProtocol
    private let chainRegistry: ChainRegistryProtocol
    private var eraCountdownOperationFactory: EraCountdownOperationFactoryProtocol
    private(set) var stakingLocalSubscriptionFactory: RelaychainStakingLocalSubscriptionFactoryProtocol
    private let accountInfoSubscriptionAdapter: AccountInfoSubscriptionAdapter
    private let stakingDurationOperationFactory: StakingDurationOperationFactoryProtocol
    private let runtimeService: RuntimeCodingServiceProtocol
    private let accountOperationFactory: AccountOperationFactoryProtocol
    private let existentialDepositService: ExistentialDepositServiceProtocol
    private let validatorOperationFactory: ValidatorOperationFactoryProtocol

    private var poolMemberProvider: AnyDataProvider<DecodedPoolMember>?
    private var nominationProvider: AnyDataProvider<DecodedNomination>?
    private var membershipIdentity = UUID()
    private var balanceIdentity = UUID()
    private var nominationIdentity = UUID()

    init(
        stakingPoolOperationFactory: StakingPoolOperationFactoryProtocol,
        chainAsset: ChainAsset,
        wallet: MetaAccountModel,
        eraValidatorService: EraValidatorServiceProtocol,
        operationManager: OperationManagerProtocol,
        chainRegistry: ChainRegistryProtocol,
        eraCountdownOperationFactory: EraCountdownOperationFactoryProtocol,
        stakingLocalSubscriptionFactory: RelaychainStakingLocalSubscriptionFactoryProtocol,
        accountInfoSubscriptionAdapter: AccountInfoSubscriptionAdapter,
        stakingDurationOperationFactory: StakingDurationOperationFactoryProtocol,
        runtimeService: RuntimeCodingServiceProtocol,
        accountOperationFactory: AccountOperationFactoryProtocol,
        existentialDepositService: ExistentialDepositServiceProtocol,
        validatorOperationFactory: ValidatorOperationFactoryProtocol
    ) {
        self.stakingPoolOperationFactory = stakingPoolOperationFactory
        self.chainAsset = chainAsset
        self.wallet = wallet
        self.eraValidatorService = eraValidatorService
        self.operationManager = operationManager
        self.chainRegistry = chainRegistry
        self.eraCountdownOperationFactory = eraCountdownOperationFactory
        self.stakingLocalSubscriptionFactory = stakingLocalSubscriptionFactory
        self.accountInfoSubscriptionAdapter = accountInfoSubscriptionAdapter
        self.stakingDurationOperationFactory = stakingDurationOperationFactory
        self.runtimeService = runtimeService
        self.accountOperationFactory = accountOperationFactory
        self.existentialDepositService = existentialDepositService
        self.validatorOperationFactory = validatorOperationFactory
    }

    private func provideEraStakersInfo() {
        let operation = eraValidatorService.fetchInfoOperation()

        operation.completionBlock = { [weak self] in
            DispatchQueue.main.async { [weak self] in
                do {
                    let info = try operation.extractNoCancellableResultData()
                    self?.output?.didReceive(eraStakersInfo: info)
                    self?.fetchEraCompletionTime()
                } catch {
                    self?.output?.didReceive(eraStakersInfoError: error)
                }
            }
        }

        operationManager.enqueue(operations: [operation], in: .transient)
    }

    private func fetchEraCompletionTime() {
        let chainId = chainAsset.chain.chainId

        guard let runtimeService = chainRegistry.getRuntimeProvider(for: chainId) else {
            output?.didReceive(eraCountdownResult: .failure(ChainRegistryError.runtimeMetadaUnavailable))
            return
        }

        guard let connection = chainRegistry.getConnection(for: chainId) else {
            output?.didReceive(eraCountdownResult: .failure(ChainRegistryError.connectionUnavailable))
            return
        }

        let operationWrapper = eraCountdownOperationFactory.fetchCountdownOperationWrapper(
            for: connection,
            runtimeService: runtimeService
        )

        operationWrapper.targetOperation.completionBlock = { [weak self] in
            DispatchQueue.main.async {
                do {
                    let result = try operationWrapper.targetOperation.extractNoCancellableResultData()
                    self?.output?.didReceive(eraCountdownResult: .success(result))
                } catch {
                    self?.output?.didReceive(eraCountdownResult: .failure(error))
                }
            }
        }
        operationManager.enqueue(operations: operationWrapper.allOperations, in: .transient)
    }

    private func fetchPoolInfo(poolId: String) {
        let identity = membershipIdentity
        let fetchPoolInfoOperation = stakingPoolOperationFactory.fetchBondedPoolOperation(poolId: poolId)
        fetchPoolInfoOperation.targetOperation.completionBlock = { [weak self] in
            DispatchQueue.main.async {
                guard let self = self, self.membershipIdentity == identity else { return }
                do {
                    let stakingPool = try fetchPoolInfoOperation.targetOperation.extractNoCancellableResultData()
                    self.output?.didReceive(stakingPool: stakingPool)
                } catch {
                    self.output?.didReceive(error: error)
                }
            }
        }

        operationManager.enqueue(operations: fetchPoolInfoOperation.allOperations, in: .transient)
    }

    private func fetchStakingDuration() {
        let durationOperation = stakingDurationOperationFactory.createDurationOperation(from: runtimeService)

        durationOperation.targetOperation.completionBlock = { [weak self] in
            DispatchQueue.main.async {
                do {
                    let stakingDuration = try durationOperation.targetOperation.extractNoCancellableResultData()
                    self?.output?.didReceive(stakingDuration: stakingDuration)
                } catch {
                    self?.output?.didReceive(error: error)
                }
            }
        }

        operationManager.enqueue(operations: durationOperation.allOperations, in: .transient)
    }

    private func fetchPoolRewards(poolId: String) {
        let identity = membershipIdentity
        let stakeInfoOperation = stakingPoolOperationFactory.fetchPoolRewardsOperation(poolId: poolId)

        stakeInfoOperation.targetOperation.completionBlock = { [weak self] in
            DispatchQueue.main.async {
                guard let self = self, self.membershipIdentity == identity else { return }
                do {
                    let poolRewards = try stakeInfoOperation.targetOperation.extractNoCancellableResultData()
                    self.output?.didReceive(poolRewards: poolRewards)
                } catch {
                    self.output?.didReceive(poolRewardsError: error)
                }
            }
        }

        operationManager.enqueue(operations: stakeInfoOperation.allOperations, in: .transient)
    }

    private func prepareRecommendedValidatorList() {
        let wrapper = validatorOperationFactory.allElectedOperation()

        wrapper.targetOperation.completionBlock = { [weak self] in
            DispatchQueue.main.async {
                do {
                    let validators = try wrapper.targetOperation.extractNoCancellableResultData()
                    self?.output?.didReceiveValidators(result: .success(validators))
                } catch {
                    self?.output?.didReceiveValidators(result: .failure(error))
                }
            }
        }

        operationManager.enqueue(operations: wrapper.allOperations, in: .transient)
    }
}

// MARK: - StakingPoolManagementInteractorInput

extension StakingPoolManagementInteractor: StakingPoolManagementInteractorInput {
    func setup(with output: StakingPoolManagementInteractorOutput) {
        self.output = output

        if let accountId = wallet.fetch(for: chainAsset.chain.accountRequest())?.accountId {
            poolMemberProvider = subscribeToPoolMembers(for: accountId, chainAsset: chainAsset)
        }

        if let accountId = wallet.fetch(for: chainAsset.chain.accountRequest())?.accountId {
            accountInfoSubscriptionAdapter.subscribe(
                chainAsset: chainAsset,
                accountId: accountId,
                handler: self
            )
        }

        fetchCompoundConstant(
            for: .nominationPoolsPalletId,
            runtimeCodingService: runtimeService,
            operationManager: operationManager
        ) { [weak self] (result: Result<Data, Error>) in
            self?.output?.didReceive(palletIdResult: result)
        }

        existentialDepositService.fetchExistentialDeposit(chainAsset: chainAsset) { [weak self] result in
            self?.output?.didReceive(existentialDepositResult: result)
        }

        prepareRecommendedValidatorList()
        provideEraStakersInfo()
        fetchStakingDuration()

        if let accountId = wallet.fetch(for: chainAsset.chain.accountRequest())?.accountId {
            let pendingRewardsOperation = stakingPoolOperationFactory.fetchPendingRewards(accountId: accountId)
            pendingRewardsOperation.targetOperation.completionBlock = { [weak self] in
                DispatchQueue.main.async {
                    do {
                        let result = try pendingRewardsOperation.targetOperation.extractNoCancellableResultData()
                        self?.output?.didReceive(pendingRewards: result)
                    } catch {
                        self?.output?.didReceive(pendingRewardsError: error)
                    }
                }
            }
            operationManager.enqueue(operations: pendingRewardsOperation.allOperations, in: .transient)
        }
    }

    func fetchPoolBalance(poolAccountId: AccountId) {
        let identity = UUID()
        balanceIdentity = identity
        let fetchAccountInfoOperation = accountOperationFactory.createAccountInfoFetchOperation(poolAccountId)

        fetchAccountInfoOperation.targetOperation.completionBlock = { [weak self] in
            DispatchQueue.main.async { [weak self] in
                guard let self = self, self.balanceIdentity == identity else { return }
                do {
                    let poolAccountInfo = try fetchAccountInfoOperation.targetOperation.extractNoCancellableResultData()
                    self.output?.didReceive(poolAccountInfo: poolAccountInfo)
                } catch {
                    self.output?.didReceive(error: error)
                }
            }
        }

        operationManager.enqueue(operations: fetchAccountInfoOperation.allOperations, in: .transient)
    }

    func fetchPoolNomination(poolStashAccountId: AccountId) {
        let identity = UUID()
        nominationIdentity = identity
        let nominationOperation = validatorOperationFactory.nomination(accountId: poolStashAccountId)
        nominationOperation.targetOperation.completionBlock = { [weak self] in
            DispatchQueue.main.async {
                guard let self = self, self.nominationIdentity == identity else { return }
                do {
                    let nomination = try nominationOperation.targetOperation.extractNoCancellableResultData()
                    self.output?.didReceive(nomination: nomination)
                } catch {
                    self.output?.didReceive(error: error)
                }
            }
        }

        operationManager.enqueue(operations: nominationOperation.allOperations, in: .transient)
    }
}

extension StakingPoolManagementInteractor:
    RelaychainStakingLocalStorageSubscriber,
    RelaychainStakingLocalSubscriptionHandler {
    func handlePoolMember(
        result: Result<StakingPoolMember?, Error>,
        accountId: AccountId,
        chainId: ChainModel.Id
    ) {
        guard chainId == chainAsset.chain.chainId,
              accountId == wallet.fetch(for: chainAsset.chain.accountRequest())?.accountId else { return }
        let identity = UUID()
        membershipIdentity = identity
        balanceIdentity = UUID()
        nominationIdentity = UUID()
        switch result {
        case let .success(poolMember):
            if let poolId = poolMember?.poolId.value {
                fetchPoolInfo(poolId: poolId.description)
                fetchPoolRewards(poolId: poolId.description)
            }

            DispatchQueue.main.async { [weak self] in
                guard let self = self, self.membershipIdentity == identity else { return }
                self.output?.didReceive(stakeInfo: poolMember)
                if poolMember == nil {
                    self.output?.didReceive(stakingPool: nil)
                    self.output?.didReceive(poolRewards: nil)
                    self.output?.didReceive(poolAccountInfo: nil)
                    self.output?.didReceive(nomination: nil)
                }
            }
        case let .failure(error):
            DispatchQueue.main.async { [weak self] in
                guard let self = self, self.membershipIdentity == identity else { return }
                self.output?.didReceive(stakeInfoError: error)
            }
        }
    }
}

extension StakingPoolManagementInteractor: AccountInfoSubscriptionAdapterHandler {
    func handleAccountInfo(result: Result<AccountInfo?, Error>, accountId: AccountId, chainAsset: ChainAsset) {
        guard chainAsset.chainAssetId == self.chainAsset.chainAssetId,
              accountId == wallet.fetch(for: self.chainAsset.chain.accountRequest())?.accountId else { return }
        output?.didReceiveAccountInfo(result: result)
    }
}
