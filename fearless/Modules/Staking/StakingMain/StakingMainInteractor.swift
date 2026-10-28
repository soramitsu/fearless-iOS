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

    var selectedAccount: ChainAccountResponse? {
        didSet {
            if oldValue != selectedAccount { networkRequestId = UUID() }
        }
    }

    var selectedChainAsset: ChainAsset? {
        didSet {
            if oldValue?.chainAssetId != selectedChainAsset?.chainAssetId {
                chainContextId = UUID()
            }
        }
    }

    var stashContextId = UUID()
    var chainContextId = UUID()
    var hasSetup = false
    var stashSubscription: StakingMainStorageSubscription?
    var balanceSubscription: StakingMainBalanceSubscription?
    var stashAccountId: AccountId?
    var controllerAccountId: AccountId?
    var rewardRequestId = UUID()
    var eraRequestId = UUID()
    var networkRequestId = UUID()
    var countdownRequestId = UUID()
    var rewardAssetRequestId = UUID()
    var rewardChainAsset: ChainAsset? {
        didSet {
            presenter?.didReceive(rewardChainAsset: rewardChainAsset)
        }
    }

    var isActive: Bool = false

    private var chainSubscriptionId: UUID?
    var accountSubscriptionId: UUID?

    var balanceProvider: AnyDataProvider<DecodedAccountInfo>?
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
        guard chainSubscriptionId == nil, let chainId = selectedChainAsset?.chain.chainId else {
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
        accountSubscriptionId = nil
        balanceSubscription = nil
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

//    Parachain

    func handleDelegatorState(
        delegatorState: ParachainStakingDelegatorState?,
        chainAsset _: ChainAsset
    ) {
        if let state = delegatorState {
            fetchCollatorsDelegations(accountIds: state.delegations.map(\.owner))

            let idsOperation: BaseOperation<[AccountId]> = ClosureOperation { state.delegations.map(\.owner) }
            let idsWrapper = CompoundOperationWrapper(targetOperation: idsOperation)

            let collatorInfosOperation = collatorOperationFactory.candidateInfos(for: idsWrapper)
            collatorInfosOperation.targetOperation.completionBlock = { [weak self] in

                DispatchQueue.main.async {
                    do {
                        let collators = try collatorInfosOperation.targetOperation
                            .extractNoCancellableResultData() ?? []

                        self?.collatorIds = collators.map(\.owner)

                        let delegationInfos: [ParachainStakingDelegationInfo] = state.delegations
                            .compactMap { delegation in
                                guard let collator = collators.first(where: { $0.owner == delegation.owner }) else {
                                    return nil
                                }
                                return ParachainStakingDelegationInfo(
                                    delegation: delegation,
                                    collator: collator
                                )
                            }
                        self?.presenter?.didReceive(delegationInfos: delegationInfos)
                    } catch {
                        self?.logger?.error("handleDelegatorState.error: \(error)")
                    }
                }
            }
            operationManager.enqueue(operations: collatorInfosOperation.allOperations, in: .transient)
        } else {
            presenter?.didReceive(delegationInfos: nil)
        }
    }
}
