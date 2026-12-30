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

    var selectedAccount: ChainAccountResponse?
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
    var stashControllerObserver: NSObject?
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

        do {
            let eraValidatorService = try stakingServiceFactory.createEraValidatorService(
                for: chainAsset.chain
            )

            let rewardCalculatorService = try stakingServiceFactory.createRewardCalculatorService(
                for: chainAsset,
                assetPrecision: Int16(chainAsset.asset.precision),
                validatorService: eraValidatorService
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
