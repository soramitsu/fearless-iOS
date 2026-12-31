import UIKit
import RobinHood
import SSFUtils
import SSFModels
import SSFRuntimeCodingService

final class BalanceInfoInteractor {
    // MARK: - Private properties

    private weak var output: BalanceInfoInteractorOutput?

    var balanceInfoType: BalanceInfoType {
        didSet { requestId = UUID() }
    }

    private var requestId = UUID()
    private var balanceListener: WalletBalanceSubscriptionListener?
    private let walletBalanceSubscriptionAdapter: WalletBalanceSubscriptionAdapterProtocol
    private let operationManager: OperationManagerProtocol
    private let storageRequestFactory: StorageRequestFactoryProtocol
    private let dependencyContainer: BalanceInfoDependencyPreparing

    init(
        balanceInfoType: BalanceInfoType,
        walletBalanceSubscriptionAdapter: WalletBalanceSubscriptionAdapterProtocol,
        operationManager: OperationManagerProtocol,
        storageRequestFactory: StorageRequestFactoryProtocol,
        dependencyContainer: BalanceInfoDependencyPreparing = BalanceInfoDepencyContainer()
    ) {
        self.balanceInfoType = balanceInfoType
        self.walletBalanceSubscriptionAdapter = walletBalanceSubscriptionAdapter
        self.operationManager = operationManager
        self.storageRequestFactory = storageRequestFactory
        self.dependencyContainer = dependencyContainer
    }

    deinit {
        if let balanceListener { walletBalanceSubscriptionAdapter.unsubscribe(listener: balanceListener) }
    }
}

// MARK: - BalanceInfoInteractorInput

extension BalanceInfoInteractor: BalanceInfoInteractorInput {
    func setup(
        with output: BalanceInfoInteractorOutput
    ) {
        self.output = output
        fetchBalanceInfo()
    }

    func fetchBalanceInfo() {
        let requestId = UUID()
        self.requestId = requestId
        let balanceInfoType = balanceInfoType
        subscribeOnBalance(type: balanceInfoType, requestId: requestId)
        guard self.requestId == requestId else { return }
        if case let .chainAsset(wallet, chainAsset) = balanceInfoType {
            guard let dependencies = dependencyContainer.prepareDepencies(chainAsset: chainAsset) else {
                return
            }
            fetchMinimalBalance(for: chainAsset, service: dependencies.existentialDepositService, requestId: requestId)

            if let runtimeService = dependencies.runtimeService,
               let connection = dependencies.connection {
                fetchBalanceLocks(
                    for: wallet,
                    chainAsset: chainAsset,
                    runtimeService: runtimeService,
                    connection: connection,
                    requestId: requestId
                )
            }
        }
    }
}

private extension BalanceInfoInteractor {
    func subscribeOnBalance(type: BalanceInfoType, requestId: UUID) {
        if let balanceListener { walletBalanceSubscriptionAdapter.unsubscribe(listener: balanceListener) }
        let listener = BalanceInfoSubscriptionListener(type: type.walletBalanceListenerType) { [weak self] result in
            DispatchQueue.main.async {
                guard let self, self.requestId == requestId else { return }
                self.output?.didReceiveWalletBalancesResult(result)
            }
        }
        balanceListener = listener
        switch type {
        case let .wallet(metaAccount):
            walletBalanceSubscriptionAdapter.subscribeWalletBalance(
                wallet: metaAccount,
                listener: listener
            )
        case let .chainAsset(metaAccount, chainAsset):
            walletBalanceSubscriptionAdapter.subscribeChainAssetBalance(
                wallet: metaAccount,
                chainAsset: chainAsset,
                listener: listener
            )
        case let .chainAssets(chainAssets, wallet):
            walletBalanceSubscriptionAdapter.subscribeChainAssetsBalance(
                chainAssets: chainAssets,
                wallet: wallet,
                listener: listener
            )
        case let .networkManagement(wallet):
            walletBalanceSubscriptionAdapter.subscribeNetworkManagementBalance(
                wallet: wallet,
                listener: listener
            )
        }
    }

    func fetchMinimalBalance(
        for chainAsset: ChainAsset,
        service: ExistentialDepositServiceProtocol,
        requestId: UUID
    ) {
        service.fetchExistentialDeposit(
            chainAsset: chainAsset
        ) { [weak self] result in
            DispatchQueue.main.async {
                guard let self, self.requestId == requestId else { return }
                self.output?.didReceiveMinimumBalance(result: result)
            }
        }
    }

    func fetchBalanceLocks(
        for wallet: MetaAccountModel,
        chainAsset: ChainAsset,
        runtimeService: RuntimeCodingServiceProtocol,
        connection: JSONRPCEngine,
        requestId: UUID
    ) {
        if let accountId = wallet.fetch(for: chainAsset.chain.accountRequest())?.accountId {
            let balanceLocksOperation = createBalanceLocksFetchOperation(
                for: accountId,
                runtimeService: runtimeService,
                connection: connection
            )
            balanceLocksOperation.targetOperation.completionBlock = { [weak self] in
                DispatchQueue.main.async {
                    guard let self, self.requestId == requestId else { return }
                    do {
                        let balanceLocks = try balanceLocksOperation.targetOperation.extractNoCancellableResultData()
                        self.output?.didReceiveBalanceLocks(result: .success(balanceLocks))
                    } catch {
                        self.output?.didReceiveBalanceLocks(result: .failure(error))
                    }
                }
            }
            operationManager.enqueue(
                operations: balanceLocksOperation.allOperations,
                in: .transient
            )
        }
    }

    func createBalanceLocksFetchOperation(
        for accountId: AccountId,
        runtimeService: RuntimeCodingServiceProtocol,
        connection: JSONRPCEngine
    ) -> CompoundOperationWrapper<BalanceLocks?> {
        let coderFactoryOperation = runtimeService.fetchCoderFactoryOperation()

        let wrapper: CompoundOperationWrapper<[StorageResponse<BalanceLocks>]> = storageRequestFactory.queryItems(
            engine: connection,
            keyParams: { [accountId] },
            factory: { try coderFactoryOperation.extractNoCancellableResultData() },
            storagePath: .balanceLocks
        )

        let mapOperation = ClosureOperation<BalanceLocks?> {
            try wrapper.targetOperation.extractNoCancellableResultData().first?.value
        }

        wrapper.allOperations.forEach { $0.addDependency(coderFactoryOperation) }

        let dependencies = [coderFactoryOperation] + wrapper.allOperations

        dependencies.forEach { mapOperation.addDependency($0) }

        return CompoundOperationWrapper(targetOperation: mapOperation, dependencies: dependencies)
    }
}

private extension BalanceInfoType {
    var walletBalanceListenerType: WalletBalanceListenerType {
        switch self {
        case let .wallet(wallet): return .wallet(wallet: wallet)
        case let .chainAsset(wallet, chainAsset): return .chainAsset(wallet: wallet, chainAsset: chainAsset)
        case let .chainAssets(chainAssets, wallet): return .chainAssets(chainAssets: chainAssets, wallet: wallet)
        case let .networkManagement(wallet): return .networkManagement(wallet: wallet)
        }
    }
}

private final class BalanceInfoSubscriptionListener: WalletBalanceSubscriptionListener {
    let type: WalletBalanceListenerType
    private let receive: (WalletBalancesResult) -> Void

    init(type: WalletBalanceListenerType, receive: @escaping (WalletBalancesResult) -> Void) {
        self.type = type
        self.receive = receive
    }

    func handle(result: WalletBalancesResult) {
        receive(result)
    }
}
