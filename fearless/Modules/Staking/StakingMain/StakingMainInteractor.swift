import Foundation
import SoraKeystore
import RobinHood
import SSFUtils
import SoraFoundation
import SSFModels
import SSFRuntimeCodingService

final class StakingMainInteractor: RuntimeConstantFetching {
    weak var presenter: StakingMainInteractorOutputProtocol?

    var stakingLocalSubscriptionFactory: RelaychainStakingLocalSubscriptionFactoryProtocol {
        sharedState.relaychainStakingLocalSubscriptionFactory
    }

    var parachainStakingLocalSubscriptionFactory: ParachainStakingLocalSubscriptionFactoryProtocol {
        sharedState.parachainStakingLocalSubscriptionFactory
    }

    var stakingAnalyticsLocalSubscriptionFactory: StakingAnalyticsLocalSubscriptionFactoryProtocol {
        sharedState.stakingAnalyticsLocalSubscriptionFactory
    }

    var stakingSettings: StakingAssetSettings { sharedState.settings }

    let selectedWalletSettings: SelectedWalletSettings
    let sharedState: StakingSharedState
    let chainRegistry: ChainRegistryProtocol
    let stakingRemoteSubscriptionService: StakingRemoteSubscriptionServiceProtocol
    let stakingAccountUpdatingService: StakingAccountUpdatingServiceProtocol
    let accountInfoSubscriptionAdapter: AccountInfoSubscriptionAdapterProtocol
    let stakingServiceFactory: StakingServiceFactoryProtocol
    let accountProviderFactory: AccountProviderFactoryProtocol
    let eventCenter: EventCenterProtocol
    let operationManager: OperationManagerProtocol
    var eraInfoOperationFactory: NetworkStakingInfoOperationFactoryProtocol?
    let applicationHandler: ApplicationHandlerProtocol
    let eraCountdownOperationFactory: EraCountdownOperationFactoryProtocol
    let commonSettings: SettingsManagerProtocol
    let chainAssetFetching: ChainAssetFetchingProtocol

    let logger: LoggerProtocol?
    var collatorOperationFactory: ParachainCollatorOperationFactory

    var selectedAccount: ChainAccountResponse?
    var selectedChainAsset: ChainAsset?
    var rewardChainAsset: ChainAsset? {
        didSet {
            presenter?.didReceive(rewardChainAsset: rewardChainAsset)
        }
    }

    var isActive: Bool = false
    /// Set once no enabled network offers staking to the wallet: the screen is closing.
    var hasNoStakingNetwork = false
    /// A rebuild of the network shown, asked for by a resolution a later one superseded.
    var isRebuildPending = false
    var lastResolutionFailed = false
    var hasRetriedFailedResolution = false
    /// The accounts the stash item's subscriptions are for.
    var stashSubscription: StashSubscription?

    private var chainSubscriptionId: UUID?
    private var accountSubscriptionId: UUID?

    var balanceProvider: AnyDataProvider<DecodedAccountInfo>?
    var stashControllerObserver: NSObject?
    var totalRewardObserver: NSObject?
    var stashControllerProvider: StreamableProvider<StashItem>?
    var validatorProvider: AnyDataProvider<DecodedValidator>?
    var nominatorProvider: AnyDataProvider<DecodedNomination>?
    var ledgerProvider: AnyDataProvider<DecodedLedgerInfo>?
    var totalRewardProvider: AnySingleValueProvider<TotalRewardItem>?
    var payeeProvider: AnyDataProvider<DecodedPayee>?
    var controllerAccountProvider: StreamableProvider<MetaAccountModel>?
    var minNominatorBondProvider: AnyDataProvider<DecodedBigUInt>?
    var counterForNominatorsProvider: AnyDataProvider<DecodedU32>?
    var maxNominatorsCountProvider: AnyDataProvider<DecodedU32>?
    var rewardAnalyticsProvider: AnySingleValueProvider<[SubqueryRewardItemData]>?
    var delegatorStateProvider: AnyDataProvider<DecodedParachainDelegatorState>?
    var collatorIds: [AccountId]?

    init(
        selectedWalletSettings: SelectedWalletSettings,
        sharedState: StakingSharedState,
        chainRegistry: ChainRegistryProtocol,
        stakingRemoteSubscriptionService: StakingRemoteSubscriptionServiceProtocol,
        stakingAccountUpdatingService: StakingAccountUpdatingServiceProtocol,
        accountInfoSubscriptionAdapter: AccountInfoSubscriptionAdapterProtocol,
        stakingServiceFactory: StakingServiceFactoryProtocol,
        accountProviderFactory: AccountProviderFactoryProtocol,
        eventCenter: EventCenterProtocol,
        operationManager: OperationManagerProtocol,
        applicationHandler: ApplicationHandlerProtocol,
        eraCountdownOperationFactory: EraCountdownOperationFactoryProtocol,
        commonSettings: SettingsManagerProtocol,
        logger: LoggerProtocol? = nil,
        collatorOperationFactory: ParachainCollatorOperationFactory,
        chainAssetFetching: ChainAssetFetchingProtocol
    ) {
        self.selectedWalletSettings = selectedWalletSettings
        self.sharedState = sharedState
        self.chainRegistry = chainRegistry
        self.stakingRemoteSubscriptionService = stakingRemoteSubscriptionService
        self.stakingAccountUpdatingService = stakingAccountUpdatingService
        self.accountInfoSubscriptionAdapter = accountInfoSubscriptionAdapter
        self.stakingServiceFactory = stakingServiceFactory
        self.accountProviderFactory = accountProviderFactory
        self.eventCenter = eventCenter
        self.operationManager = operationManager
        self.applicationHandler = applicationHandler
        self.eraCountdownOperationFactory = eraCountdownOperationFactory
        self.commonSettings = commonSettings
        self.logger = logger
        self.collatorOperationFactory = collatorOperationFactory
        self.chainAssetFetching = chainAssetFetching
        eventCenter.add(observer: self, dispatchIn: .main)
    }

    deinit {
        if let selectedChainAsset = selectedChainAsset {
            clearChainRemoteSubscription(for: selectedChainAsset.chain.chainId)
        }

        clearAccountRemoteSubscription()
    }

    func setupSelectedAccountAndChainAsset() {
        guard
            let wallet = selectedWalletSettings.value,
            let chainAsset = stakingSettings.value,
            let response = wallet.fetch(for: chainAsset.chain.accountRequest()) else {
            return
        }

        selectedAccount = response
        selectedChainAsset = chainAsset
    }

    func updateSharedState() {
        let chainRegistry = ChainRegistryFacade.sharedRegistry

        guard let chainAsset = selectedChainAsset else {
            return
        }

        let storageOperationFactory = StorageRequestFactory(
            remoteFactory: StorageKeyFactory(),
            operationManager: operationManager
        )

        let identityOperationFactory = IdentityOperationFactory(requestFactory: storageOperationFactory)

        let rewardOperationFactory = RewardOperationFactory.factory(chain: chainAsset.chain)

        let collatorOperationFactory = ParachainCollatorOperationFactory(
            asset: chainAsset.asset,
            chain: chainAsset.chain,
            storageRequestFactory: storageOperationFactory,
            identityOperationFactory: identityOperationFactory,
            subqueryOperationFactory: rewardOperationFactory,
            chainRegistry: chainRegistry
        )

        self.collatorOperationFactory = collatorOperationFactory

        do {
            let eraValidatorService = try stakingServiceFactory.createEraValidatorService(
                for: chainAsset.chain
            )

            let rewardCalculatorService = try stakingServiceFactory.createRewardCalculatorService(
                for: chainAsset,
                assetPrecision: Int16(chainAsset.asset.precision),
                validatorService: eraValidatorService,
                collatorOperationFactory: collatorOperationFactory
            )

            sharedState.eraValidatorService.throttle()
            sharedState.rewardCalculationService.throttle()

            sharedState.replaceEraValidatorService(eraValidatorService)
            sharedState.replaceRewardCalculatorService(rewardCalculatorService)

            eraValidatorService.setup()
            rewardCalculatorService.setup()
        } catch {
            logger?.error("Couldn't create shared state")
        }
    }

    func clearChainRemoteSubscription(for chainId: ChainModel.Id) {
        if let chainSubscriptionId = chainSubscriptionId {
            stakingRemoteSubscriptionService.detachFromGlobalData(
                for: chainSubscriptionId,
                chainId: chainId,
                queue: nil,
                closure: nil,
                stakingType: selectedChainAsset?.stakingType
            )

            self.chainSubscriptionId = nil
        }
    }

    func setupChainRemoteSubscription() {
        guard let chainId = selectedChainAsset?.chain.chainId else {
            return
        }

        chainSubscriptionId = stakingRemoteSubscriptionService.attachToGlobalData(
            for: chainId,
            queue: nil,
            closure: nil,
            stakingType: selectedChainAsset?.stakingType
        )
    }

    func clearAccountRemoteSubscription() {
        stakingAccountUpdatingService.clearSubscription()
    }

    func setupAccountRemoteSubscription() {
        guard
            let chainAsset = selectedChainAsset,
            let accountId = selectedAccount?.accountId,
            let chainFormat = selectedChainAsset?.chain.chainFormat,
            let stakingType = selectedChainAsset?.stakingType else {
            return
        }

        do {
            try stakingAccountUpdatingService.setupSubscription(
                for: accountId,
                chainAsset: chainAsset,
                chainFormat: chainFormat,
                stakingType: stakingType
            )
        } catch {
            logger?.error("Could setup staking account subscription")
        }
    }

    func provideSelectedAccount() {
        guard let address = selectedAccount?.toAddress() else {
            return
        }

        presenter?.didReceive(selectedAddress: address)
    }

    func provideMaxNominatorsPerValidator(from runtimeService: RuntimeCodingServiceProtocol) {
        guard selectedChainAsset?.stakingType?.isRelaychain == true else {
            return
        }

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

        let chainAssetId = selectedChainAsset?.chainAssetId
        constOperation.completionBlock = { [weak self] in
            let maxNominators = try? constOperation.extractNoCancellableResultData()
            self?.onMainIfSelected(chainAssetId) { interactor in
                interactor.presenter?.didReceiveMaxNominatorsPerValidator(maxNominators)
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

    func provideNetworkStakingInfo() {
        guard let chainId = selectedChainAsset?.chain.chainId, let eraInfoOperationFactory = eraInfoOperationFactory else {
            return
        }

        guard let runtimeService = chainRegistry.getRuntimeProvider(for: chainId) else {
            presenter?.didReceive(networkStakingInfoError: ChainRegistryError.runtimeMetadaUnavailable)
            return
        }

        let chainAssetId = selectedChainAsset?.chainAssetId
        let wrapper = eraInfoOperationFactory.networkStakingOperation(
            for: sharedState.eraValidatorService,
            runtimeService: runtimeService
        )

        wrapper.targetOperation.completionBlock = { [weak self] in
            self?.onMainIfSelected(chainAssetId) { interactor in
                do {
                    let info = try wrapper.targetOperation.extractNoCancellableResultData()
                    interactor.presenter?.didReceive(networkStakingInfo: info)
                } catch {
                    interactor.presenter?.didReceive(networkStakingInfoError: error)
                }
            }
        }

        operationManager.enqueue(operations: wrapper.allOperations, in: .transient)
    }

    func fetchEraCompletionTime() {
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

        let chainAssetId = selectedChainAsset?.chainAssetId
        let operationWrapper = eraCountdownOperationFactory.fetchCountdownOperationWrapper(
            for: connection,
            runtimeService: runtimeService
        )

        operationWrapper.targetOperation.completionBlock = { [weak self] in
            self?.onMainIfSelected(chainAssetId) { interactor in
                do {
                    let result = try operationWrapper.targetOperation.extractNoCancellableResultData()
                    interactor.presenter?.didReceive(eraCountdownResult: .success(result))
                } catch {
                    interactor.presenter?.didReceive(eraCountdownResult: .failure(error))
                }
            }
        }
        operationManager.enqueue(operations: operationWrapper.allOperations, in: .transient)
    }

    func provideRewardChainAsset() {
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
            self?.onMainIfSelected(chainAsset.chainAssetId) { interactor in
                switch result {
                case let .success(chainAssets):
                    let rewardChainAsset = chainAssets.first ?? chainAsset
                    interactor.rewardChainAsset = rewardChainAsset
                case let .failure(error):
                    interactor.logger?.error(error.localizedDescription)
                case .none:
                    break
                }
            }
        }
    }

//    Parachain

    func handleDelegatorState(
        delegatorState: ParachainStakingDelegatorState?,
        chainAsset _: ChainAsset
    ) {
        if let state = delegatorState {
            fetchCollatorsDelegations(accountIds: state.delegations.map(\.owner))

            let idsOperation: BaseOperation<[AccountId]> = ClosureOperation { state.delegations.map(\.owner) }
            let idsWrapper = CompoundOperationWrapper(targetOperation: idsOperation)

            let chainAssetId = selectedChainAsset?.chainAssetId
            let collatorInfosOperation = collatorOperationFactory.candidateInfos(for: idsWrapper)
            collatorInfosOperation.targetOperation.completionBlock = { [weak self] in
                // Collator ids of a network the screen has left must not seed the next one's requests.
                self?.onMainIfSelected(chainAssetId) { interactor in
                    do {
                        let collators = try collatorInfosOperation.targetOperation.extractNoCancellableResultData() ?? []

                        interactor.collatorIds = collators.map(\.owner)

                        let delegationInfos: [ParachainStakingDelegationInfo] = state.delegations.compactMap { delegation in
                            guard let collator = collators.first(where: { $0.owner == delegation.owner }) else {
                                return nil
                            }
                            return ParachainStakingDelegationInfo(
                                delegation: delegation,
                                collator: collator
                            )
                        }
                        interactor.presenter?.didReceive(delegationInfos: delegationInfos)
                    } catch {
                        interactor.logger?.error("handleDelegatorState.error: \(error)")
                    }
                }
            }
            operationManager.enqueue(operations: collatorInfosOperation.allOperations, in: .transient)
        } else {
            presenter?.didReceive(delegationInfos: nil)
        }
    }
}

extension StakingMainInteractor {
    func provideRewardCalculator(from calculatorService: RewardCalculatorServiceProtocol) {
        let chainAssetId = selectedChainAsset?.chainAssetId
        let operation = calculatorService.fetchCalculatorOperation()

        operation.completionBlock = { [weak self] in
            self?.onMainIfSelected(chainAssetId) { interactor in
                // A rebuild for the same network (a node change, say) replaces the service: the stopped
                // one's answer must not overwrite what its replacement delivers.
                let current = interactor.sharedState.rewardCalculationService as AnyObject
                guard current === calculatorService as AnyObject else {
                    return
                }

                do {
                    let engine = try operation.extractNoCancellableResultData()
                    interactor.presenter?.didReceive(calculator: engine)
                } catch {
                    interactor.presenter?.didReceive(calculatorError: error)
                }
            }
        }

        operationManager.enqueue(operations: [operation], in: .transient)
    }

    func provideEraStakersInfo(from eraValidatorService: EraValidatorServiceProtocol) {
        let chainAssetId = selectedChainAsset?.chainAssetId
        let operation = eraValidatorService.fetchInfoOperation()

        operation.completionBlock = { [weak self] in
            self?.onMainIfSelected(chainAssetId) { interactor in
                let current = interactor.sharedState.eraValidatorService as AnyObject
                guard current === eraValidatorService as AnyObject else {
                    return
                }

                do {
                    let info = try operation.extractNoCancellableResultData()
                    interactor.presenter?.didReceive(eraStakersInfo: info)
                    interactor.fetchEraCompletionTime()
                } catch {
                    interactor.presenter?.didReceive(calculatorError: error)
                }
            }
        }

        operationManager.enqueue(operations: [operation], in: .transient)
    }

    /// Runs `body` on main if the screen still shows the network `chainAssetId` was requested for:
    /// results for a network the screen has since left are dropped.
    func onMainIfSelected(_ chainAssetId: ChainAssetId?, _ body: @escaping (StakingMainInteractor) -> Void) {
        DispatchQueue.main.async { [weak self] in
            // A stopped screen shows no network, and nil would match a request made with none selected.
            guard
                let self,
                !self.hasNoStakingNetwork,
                let chainAssetId,
                self.selectedChainAsset?.chainAssetId == chainAssetId
            else {
                return
            }

            body(self)
        }
    }
}
