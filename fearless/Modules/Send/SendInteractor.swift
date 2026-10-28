import UIKit
import RobinHood
import Web3
import SSFModels
import Web3PromiseKit

final class SendInteractor: RuntimeConstantFetching {
    // MARK: - Private properties

    private weak var output: SendInteractorOutput?

    private let accountInfoSubscriptionAdapter: AccountInfoSubscriptionAdapterProtocol
    private let operationManager: OperationManagerProtocol
    private let scamInfoFetching: ScamInfoFetching
    private let chainAssetFetching: ChainAssetFetchingProtocol
    private let addressChainDefiner: AddressChainDefiner
    private var equilibriumTotalBalanceService: EquilibriumTotalBalanceServiceProtocol?
    private let runtimeItemRepository: AsyncAnyRepository<RuntimeMetadataItem>
    private let accountInfoRemoteService: AccountInfoRemoteService

    private let dependencyContainer: SendDependencyPreparing

    private var subscriptionId: UInt16?
    private var dependencies: SendDependencies?
    private var dependenciesRequestId = UUID()
    private var dependenciesTask: Task<Void, Never>?
    private var scamRequestId = UUID()
    private var scamTask: Task<Void, Never>?
    private var feeRequestId = UUID()
    private var feeListener: SendFeeEstimationListener?
    private var accountInfoHandler: SendAccountInfoHandler?

    deinit {
        dependenciesTask?.cancel()
        scamTask?.cancel()
        dependencies?.transferService.unsubscribe()
    }

    init(
        accountInfoSubscriptionAdapter: AccountInfoSubscriptionAdapterProtocol,
        operationManager: OperationManagerProtocol,
        scamInfoFetching: ScamInfoFetching,
        chainAssetFetching: ChainAssetFetchingProtocol,
        dependencyContainer: SendDependencyPreparing,
        addressChainDefiner: AddressChainDefiner,
        runtimeItemRepository: AsyncAnyRepository<RuntimeMetadataItem>,
        accountInfoRemoteService: AccountInfoRemoteService
    ) {
        self.accountInfoSubscriptionAdapter = accountInfoSubscriptionAdapter
        self.operationManager = operationManager
        self.scamInfoFetching = scamInfoFetching
        self.chainAssetFetching = chainAssetFetching
        self.dependencyContainer = dependencyContainer
        self.addressChainDefiner = addressChainDefiner
        self.runtimeItemRepository = runtimeItemRepository
        self.accountInfoRemoteService = accountInfoRemoteService
    }

    // MARK: - Private methods

    private func subscribeToAccountInfo(for chainAsset: ChainAsset, utilityAsset: ChainAsset? = nil) {
        guard let dependencies = dependencies else { return }
        let requestId = dependenciesRequestId

        if UniversalWalletRegistry.bitcoinNetwork(for: chainAsset.chain.chainId) != nil {
            let remoteService = accountInfoRemoteService
            Task { @MainActor [weak self] in
                do {
                    let accountInfo = try await remoteService.fetchAccountInfo(
                        for: chainAsset,
                        wallet: dependencies.wallet
                    )
                    guard let self, self.dependenciesRequestId == requestId else { return }
                    self.output?.didReceiveAccountInfo(result: .success(accountInfo), for: chainAsset)
                } catch {
                    guard let self, self.dependenciesRequestId == requestId,
                          !(error is CancellationError) else { return }
                    self.output?.didReceiveAccountInfo(result: .failure(error), for: chainAsset)
                }
            }
            return
        }

        if let accountId = dependencies.wallet.fetch(for: chainAsset.chain.accountRequest())?.accountId {
            dependencies.accountInfoFetching.fetch(
                for: chainAsset,
                accountId: accountId
            ) { [weak self] receivedAsset, accountInfo in
                DispatchQueue.main.async {
                    guard let self, self.dependenciesRequestId == requestId else { return }
                    let handler = SendAccountInfoHandler { [weak self] result, accountId, asset in
                        self?.deliverAccountInfo(result, accountId: accountId, chainAsset: asset, requestId: requestId)
                    }
                    self.accountInfoHandler = handler
                    let chainAssets = [chainAsset, utilityAsset].compactMap { $0 }
                    self.accountInfoSubscriptionAdapter.subscribe(chainsAssets: chainAssets, handler: handler)
                    guard self.dependenciesRequestId == requestId else { return }
                    self.output?.didReceiveAccountInfo(result: .success(accountInfo), for: receivedAsset)
                }
            }
        }
    }

    private func updateDependencies(for chainAsset: ChainAsset) {
        let requestId = UUID()
        dependenciesRequestId = requestId
        dependenciesTask?.cancel()
        dependencies?.transferService.unsubscribe()
        dependencies = nil
        equilibriumTotalBalanceService = nil
        feeRequestId = UUID()
        feeListener = nil
        scamRequestId = UUID()
        scamTask?.cancel()
        accountInfoHandler = nil
        accountInfoSubscriptionAdapter.reset()
        let container = dependencyContainer

        dependenciesTask = Task { @MainActor [weak self] in
            do {
                let dependencies = try await container.prepareDepencies(chainAsset: chainAsset)
                guard let self, self.dependenciesRequestId == requestId, !Task.isCancelled else { return }
                self.dependencies = dependencies

                if UniversalWalletRegistry.bitcoinNetwork(for: chainAsset.chain.chainId) != nil {
                    output?.didReceiveAssetAccountInfo(assetAccountInfo: nil)
                    subscribeToAccountInfo(for: chainAsset)
                    output?.didReceiveMinimumBalance(result: .success(.zero))
                    output?.didReceiveDependencies(for: chainAsset)
                    return
                }

                getTokensStatus(for: chainAsset)
                if !chainAsset.isUtility, let utilityAsset = getFeePaymentChainAsset(for: chainAsset) {
                    subscribeToAccountInfo(for: chainAsset, utilityAsset: utilityAsset)
                    provideConstants(for: utilityAsset)
                } else {
                    subscribeToAccountInfo(for: chainAsset)
                    provideConstants(for: chainAsset)
                }
                output?.didReceiveDependencies(for: chainAsset)
            } catch {
                guard let self, self.dependenciesRequestId == requestId, !Task.isCancelled else { return }
                output?.didReceiveAssetAccountInfoError(error: error)
                output?.didReceiveFee(result: .failure(error))
            }
        }
    }

    private func deliverAccountInfo(
        _ result: Swift.Result<AccountInfo?, Error>,
        accountId: AccountId,
        chainAsset: ChainAsset,
        requestId: UUID
    ) {
        DispatchQueue.main.async { [weak self] in
            guard let self, self.dependenciesRequestId == requestId,
                  let dependencies = self.dependencies,
                  dependencies.wallet.fetch(for: chainAsset.chain.accountRequest())?.accountId == accountId,
                  chainAsset.identifier == dependencies.chainAsset.identifier ||
                  chainAsset.identifier == self.getFeePaymentChainAsset(for: dependencies.chainAsset)?.identifier
            else { return }
            self.output?.didReceiveAccountInfo(result: result, for: chainAsset)
        }
    }

    private func getTokensStatus(for chainAsset: ChainAsset) {
        let requestId = dependenciesRequestId
        guard let currencyId = chainAsset.currencyId,
              let accountId = dependencies?.wallet.fetch(for: chainAsset.chain.accountRequest())?.accountId else {
            DispatchQueue.main.async { [weak self] in
                guard let self, self.dependenciesRequestId == requestId else { return }
                self.output?.didReceiveAssetAccountInfo(assetAccountInfo: nil)
            }
            return
        }

        let performer = dependencies?.storageRequestPerformer
        Task { @MainActor [weak self] in
            do {
                let accountIdVariant = try AccountIdVariant.build(raw: accountId, chain: chainAsset.chain)
                let request = AssetsAccountRequest(accountId: accountIdVariant, currencyId: currencyId)
                let assetAccountInfo: AssetAccountInfo? = try await performer?.performSingle(request)
                guard let self, self.dependenciesRequestId == requestId else { return }
                output?.didReceiveAssetAccountInfo(assetAccountInfo: assetAccountInfo)
            } catch {
                guard let self, self.dependenciesRequestId == requestId,
                      !(error is CancellationError) else { return }
                output?.didReceiveAssetAccountInfoError(error: error)
            }
        }
    }
}

extension SendInteractor: SendInteractorInput {
    func setup(with output: SendInteractorOutput) {
        self.output = output
    }

    func updateSubscriptions(for chainAsset: ChainAsset) {
        updateDependencies(for: chainAsset)
    }

    func defineAvailableChains(
        for asset: AssetModel,
        wallet: MetaAccountModel,
        completionBlock: @escaping ([ChainModel]?) -> Void
    ) {
        chainAssetFetching.fetch(
            shouldUseCache: true,
            filters: [.enabled(wallet: wallet)],
            sortDescriptors: []
        ) { result in
            DispatchQueue.main.async {
                switch result {
                case let .success(chainAssets):
                    let chains = chainAssets.filter { $0.asset.symbolUppercased == asset.symbolUppercased }.map { $0.chain }
                    completionBlock(chains)
                default:
                    completionBlock(nil)
                }
            }
        }
    }

    func estimateFee(for amount: BigUInt, tip: BigUInt?, for address: String?, chainAsset: ChainAsset) {
        let requestId = UUID()
        feeRequestId = requestId
        feeListener = nil
        guard let dependencies = dependencies, dependencies.chainAsset.identifier == chainAsset.identifier else {
            return
        }

        let senderAddress = UniversalWalletAccountAddressResolver.address(for: chainAsset.chain, wallet: dependencies.wallet) ??
            dependencies.wallet.fetch(for: chainAsset.chain.accountRequest())?.toAddress()

        guard let senderAddress else {
            return
        }

        let address = address ?? senderAddress
        // New SSF ChainOptions no longer exposes .checkAppId; default to nil appId
        let appId: BigUInt? = nil
        let transfer = Transfer(
            chainAsset: chainAsset,
            amount: amount,
            receiver: address,
            tip: tip,
            appId: appId
        )

        let listener = SendFeeEstimationListener { [weak self] result in
            DispatchQueue.main.async {
                guard let self, self.feeRequestId == requestId else { return }
                self.output?.didReceiveFee(result: result)
            }
        }
        feeListener = listener
        dependencies.transferService.subscribeForFee(transfer: transfer, listener: listener)
    }

    func fetchScamInfo(for address: String, chain: ChainModel) {
        let requestId = UUID()
        scamRequestId = requestId
        scamTask?.cancel()
        let fetcher = scamInfoFetching
        scamTask = Task { @MainActor [weak self] in
            do {
                let scamInfo = try await fetcher.fetch(address: address, chain: chain)
                guard let self, self.scamRequestId == requestId, !Task.isCancelled else { return }
                output?.didReceive(scamInfo: scamInfo)
            } catch {
                guard let self, self.scamRequestId == requestId, !Task.isCancelled else { return }
                output?.didReceive(scamInfo: nil)
            }
        }
    }

    func getFeePaymentChainAsset(for chainAsset: ChainAsset?) -> ChainAsset? {
        guard let chainAsset = chainAsset else { return nil }
        if let utilityAsset = chainAsset.chain.utilityChainAssets().first {
            return utilityAsset
        }
        return chainAsset
    }

    func getPossibleChains(for address: String) async -> [ChainModel]? {
        await addressChainDefiner.getPossibleChains(for: address)
    }

    func validate(address: String?, for chain: ChainModel) -> AddressValidationResult {
        addressChainDefiner.validate(address: address, for: chain)
    }

    func calculateEquilibriumBalance(chainAsset: ChainAsset, amount: Decimal) {
        if chainAsset.chain.isEquilibrium {
            let totalBalanceAfterTransfer = equilibriumTotalBalanceService?
                .totalBalanceAfterTransfer(chainAsset: chainAsset, amount: amount) ?? .zero
            output?.didReceive(eqTotalBalance: totalBalanceAfterTransfer)
        }
    }

    func didReceive(xorlessTransfer: XorlessTransfer) {
        let requestId = UUID()
        feeRequestId = requestId
        feeListener = nil
        guard let dependencies = dependencies else { return }

        Task { @MainActor [weak self] in
            do {
                let fee = try await dependencies.transferService.estimateFee(for: xorlessTransfer)
                guard let self, self.feeRequestId == requestId else { return }
                output?.didReceiveFee(result: .success(RuntimeDispatchInfo(feeValue: fee)))
            } catch {
                guard let self, self.feeRequestId == requestId,
                      !(error is CancellationError) else { return }
                output?.didReceiveFee(result: .failure(error))
            }
        }
    }

    func convert(chainAsset: ChainAsset, toChainAsset: ChainAsset, amount: BigUInt) async throws -> SwapValues? {
        guard let polkaswapService = dependencies?.polkaswapService else {
            throw ConvenienceError(error: "Dependencies not ready")
        }
        return try await polkaswapService.fetchQuotes(amount: amount, fromChainAsset: chainAsset, toChainAsset: toChainAsset)
    }

    func provideConstants(for chainAsset: ChainAsset) {
        guard let dependencies = dependencies else {
            return
        }

        guard let runtimeService = dependencies.runtimeService else {
            return
        }

        let requestId = dependenciesRequestId
        dependencies.existentialDepositService.fetchExistentialDeposit(
            chainAsset: chainAsset
        ) { [weak self] result in
            DispatchQueue.main.async {
                guard let self, self.dependenciesRequestId == requestId else { return }
                self.output?.didReceiveMinimumBalance(result: result)
            }
        }

        if chainAsset.chain.isTipRequired {
            fetchConstant(
                for: .defaultTip,
                runtimeCodingService: runtimeService,
                operationManager: operationManager
            ) { [weak self] (result: Swift.Result<BigUInt, Error>) in
                DispatchQueue.main.async {
                    guard let self, self.dependenciesRequestId == requestId else { return }
                    self.output?.didReceiveTip(result: result)
                }
            }
        }
        if chainAsset.chain.isEquilibrium {
            equilibriumTotalBalanceService = dependencies.equilibruimTotalBalanceService
        }
    }
}

extension SendInteractor: AccountInfoSubscriptionAdapterHandler {
    func handleAccountInfo(
        result: Swift.Result<AccountInfo?, Error>,
        accountId: AccountId,
        chainAsset: ChainAsset
    ) {
        deliverAccountInfo(result, accountId: accountId, chainAsset: chainAsset, requestId: dependenciesRequestId)
    }
}
