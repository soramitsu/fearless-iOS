import UIKit
import SSFXCM
import RobinHood
import BigInt
import SSFExtrinsicKit
import SSFModels

protocol CrossChainInteractorOutput: AnyObject {
    func didReceiveAccountInfo(
        result: Result<AccountInfo?, Error>,
        accountId: AccountId,
        chainAsset: ChainAsset
    )
    func didReceiveAvailableDestChainAssets(_ chainAssets: [ChainAsset])
    /// The destination fee in units of the origin asset, compiled with the reviewed route.
    func didReceiveDestinationFee(result: Result<Decimal, Error>)
    func didReceiveOriginFee(result: Result<BigUInt, Error>)
    func didReceiveOrigin(chainAssets: [ChainAsset])
    func didSetup()
    func didReceiveExistentialDeposit(result: Result<BigUInt, Error>)
    func didReceiveDestinationAccountInfo(accountInfo: AccountInfo?)
    func didReceiveDestinationAccountInfoError(error: Error)
    func didReceiveDestinationExistentialDeposit(result: Result<BigUInt, Error>)
    func didReceiveAssetAccountInfo(assetAccountInfo: AssetAccountInfo?)
    func didReceiveAssetAccountInfoError(error: Error)
}

enum CrossChainFormError: LocalizedError, Equatable {
    case destinationAssetUnavailable
    case destinationExistentialDepositUnavailable

    var errorDescription: String? {
        switch self {
        case .destinationAssetUnavailable:
            return NSLocalizedString(
                "cross_chain.destination_asset_unavailable",
                value: "The asset this route delivers is missing from the destination network's current registry, so the transfer cannot be reviewed.",
                comment: ""
            )
        case .destinationExistentialDepositUnavailable:
            return NSLocalizedString(
                "cross_chain.destination_minimum_unavailable",
                value: "The destination network's minimum balance is unavailable. Try again in a moment.",
                comment: ""
            )
        }
    }
}

final class CrossChainInteractor {
    // MARK: - Private properties

    private weak var output: CrossChainInteractorOutput?

    private let reviewedRoute: ReviewedCrossChainRouteContext
    private let chainAssetFetching: ChainAssetFetchingProtocol
    private let accountInfoSubscriptionAdapter: AccountInfoSubscriptionAdapterProtocol
    private let depsContainer: CrossChainDepsContainer
    private let originFeeEstimator: ReviewedCrossChainOriginFeeEstimating
    private let runtimeItemRepository: AnyDataProviderRepository<RuntimeMetadataItem>
    private let operationQueue: OperationQueue
    private let logger: LoggerProtocol
    private let wallet: MetaAccountModel
    private let addressChainDefiner: AddressChainDefiner
    private let existentialDepositService: ExistentialDepositServiceProtocol
    private var destinationChain: ChainModel?
    private var originalChainAsset: ChainAsset?
    private let storageRequestPerformer: StorageRequestPerformer?
    private var runtimeItems: [RuntimeMetadataItem] = []
    private var feeRequestId = UUID()
    private var feeTasks: [Task<Void, Never>] = []
    private var accountRequestId = UUID()
    private var accountInfoHandler: CrossChainAccountInfoHandler?

    private let depsLock = ReaderWriterLock()
    private var _deps: CrossChainDepsContainer.CrossChainConfirmationDeps?
    var deps: CrossChainDepsContainer.CrossChainConfirmationDeps? {
        set {
            depsLock.exclusivelyWrite { [weak self] in
                self?._deps = newValue
            }
        }
        get {
            depsLock.concurrentlyRead {
                _deps
            }
        }
    }

    init(
        reviewedRoute: ReviewedCrossChainRouteContext,
        chainAssetFetching: ChainAssetFetchingProtocol,
        accountInfoSubscriptionAdapter: AccountInfoSubscriptionAdapterProtocol,
        depsContainer: CrossChainDepsContainer,
        originFeeEstimator: ReviewedCrossChainOriginFeeEstimating,
        runtimeItemRepository: AnyDataProviderRepository<RuntimeMetadataItem>,
        operationQueue: OperationQueue,
        logger: LoggerProtocol,
        wallet: MetaAccountModel,
        addressChainDefiner: AddressChainDefiner,
        existentialDepositService: ExistentialDepositServiceProtocol,
        storageRequestPerformer: StorageRequestPerformer?
    ) {
        self.reviewedRoute = reviewedRoute
        self.chainAssetFetching = chainAssetFetching
        self.accountInfoSubscriptionAdapter = accountInfoSubscriptionAdapter
        self.depsContainer = depsContainer
        self.originFeeEstimator = originFeeEstimator
        self.runtimeItemRepository = runtimeItemRepository
        self.operationQueue = operationQueue
        self.logger = logger
        self.wallet = wallet
        self.addressChainDefiner = addressChainDefiner
        self.existentialDepositService = existentialDepositService
        self.storageRequestPerformer = storageRequestPerformer
    }

    deinit {
        feeTasks.forEach { $0.cancel() }
        accountInfoSubscriptionAdapter.reset()
    }

    // MARK: - Private methods

    private func invalidateFees() {
        feeRequestId = UUID()
        feeTasks.forEach { $0.cancel() }
        feeTasks = []
    }

    private func fetchRuntimeItems() {
        let runtimeItemsOperation = runtimeItemRepository.fetchAllOperation(with: RepositoryFetchOptions())

        runtimeItemsOperation.completionBlock = { [weak self] in
            do {
                let items = try runtimeItemsOperation.extractNoCancellableResultData()
                DispatchQueue.main.async { [weak self] in
                    self?.runtimeItems = items
                    self?.output?.didSetup()
                }
            } catch {
                self?.logger.error(error.localizedDescription)
            }
        }

        operationQueue.addOperation(runtimeItemsOperation)
    }

    /// The container builds the read-only XCM services once per origin chain, runtime and destination and returns the
    /// same instance afterwards, so calling this on every amount change costs a dictionary lookup.
    private func refreshDeps(originalChainAsset: ChainAsset?) throws {
        guard let originalChainAsset else {
            return
        }

        guard let originalRuntimeMetadataItem = runtimeItems.first(where: { $0.chain == originalChainAsset.chain.chainId }) else {
            throw ConvenienceError(error: "missing runtime item")
        }
        deps = try depsContainer.prepareDepsFor(
            originalChainAsset: originalChainAsset,
            originalRuntimeMetadataItem: originalRuntimeMetadataItem,
            destChainModel: destinationChain
        )
    }

    private func subscribeToAccountInfo(for chainAssets: [ChainAsset]) {
        accountInfoSubscriptionAdapter.reset()
        accountInfoHandler = nil
        guard !chainAssets.isEmpty else { return }
        let requestId = accountRequestId
        let handler = CrossChainAccountInfoHandler { [weak self] result, accountId, chainAsset in
            DispatchQueue.main.async { [weak self] in
                guard let self, self.accountRequestId == requestId else { return }
                self.handleAccountInfo(result: result, accountId: accountId, chainAsset: chainAsset)
            }
        }
        accountInfoHandler = handler
        accountInfoSubscriptionAdapter.subscribe(chainsAssets: chainAssets, handler: handler, deliveryOn: .main)
    }

    /// Destinations and selectable origin assets come from the reviewed definition. SSFXCM's discovery matches by
    /// symbol and would also list directions the registry does not review.
    private func provideReviewedChainAssets(for chainAsset: ChainAsset) {
        let originChainAssets = chainAsset.chain.chainAssets.filter { reviewedRoute.validates(origin: $0) }

        chainAssetFetching.fetch(
            shouldUseCache: true,
            filters: [.chainIds(Array(reviewedRoute.destinationChainIds))],
            sortDescriptors: []
        ) { [weak self] result in
            DispatchQueue.main.async {
                switch result {
                case let .success(destinationChainAssets):
                    self?.output?.didReceiveAvailableDestChainAssets(destinationChainAssets)
                default:
                    self?.output?.didReceiveAvailableDestChainAssets([])
                }
                self?.output?.didReceiveOrigin(chainAssets: originChainAssets)
            }
        }
    }

    private func reviewedDestinationChainAsset(in destinationChain: ChainModel) -> ChainAsset? {
        ReviewedXcmRouteRegistry.definition(for: reviewedRoute).flatMap {
            ReviewedXcmRouteRegistry.destinationChainAsset(for: $0, in: destinationChain)
        }
    }

    private func getExistentialDeposit(for chainAsset: ChainAsset) {
        let requestId = accountRequestId
        existentialDepositService.fetchExistentialDeposit(
            chainAsset: chainAsset
        ) { [weak self] result in
            DispatchQueue.main.async {
                guard let self, self.accountRequestId == requestId else { return }
                self.output?.didReceiveExistentialDeposit(result: result)
            }
        }
    }

    private func getTokensStatus(for chainAsset: ChainAsset) {
        guard
            let currencyId = chainAsset.currencyId,
            let accountId = wallet.fetch(for: chainAsset.chain.accountRequest())?.accountId
        else {
            DispatchQueue.main.async { [weak self] in
                self?.output?.didReceiveAssetAccountInfo(assetAccountInfo: nil)
            }
            return
        }

        Task {
            do {
                let request = AssetsAccountRequest(accountId: accountId, currencyId: currencyId)
                let assetAccountInfo: AssetAccountInfo? = try await storageRequestPerformer?.performSingle(request)

                await MainActor.run {
                    output?.didReceiveAssetAccountInfo(assetAccountInfo: assetAccountInfo)
                }
            } catch {
                await MainActor.run {
                    output?.didReceiveAssetAccountInfoError(error: error)
                }
            }
        }
    }
}

// MARK: - CrossChainInteractorInput

extension CrossChainInteractor: CrossChainInteractorInput {
    func estimateFee(originChainAsset: ChainAsset, destinationChainModel _: ChainModel, amount: Decimal?) {
        let unwrappedAmount = amount.or(0)
        let inputAmount = (unwrappedAmount > 0) ? unwrappedAmount : 1
        let substrateAmount = inputAmount.toSubstrateAmount(precision: Int16(originChainAsset.asset.precision)) ?? BigUInt(1)

        let definition = ReviewedXcmRouteRegistry.definition(for: reviewedRoute)

        // Every request ends in a callback, so the form never waits forever on a quote that failed.
        Task { [weak self] in
            guard let self else { return }
            let result: Result<BigUInt, Error>
            if let definition, reviewedRoute.validates(origin: originChainAsset) {
                do {
                    let fee = try await originFeeEstimator.estimateOriginFee(
                        definition: definition,
                        wallet: wallet,
                        amount: substrateAmount
                    )
                    result = .success(fee)
                } catch {
                    result = .failure(error)
                }
            } else {
                result = .failure(ReviewedCrossChainSubmissionError.unreviewedRoute)
            }
            await MainActor.run {
                self.output?.didReceiveOriginFee(result: result)
            }
        }
        // The destination fee is compiled with the reviewed route; the unsigned remote fee file is not read for it.
        let destinationFee = Result<Decimal, Error> {
            guard let definition, reviewedRoute.validates(origin: originChainAsset) else {
                throw ReviewedCrossChainSubmissionError.unreviewedRoute
            }
            let fee = try ReviewedXcmRouteRegistry.destinationFee(for: definition)
            guard let value = Decimal.fromSubstrateAmount(fee, precision: Int16(definition.originPrecision)) else {
                throw ReviewedCrossChainSubmissionError.destinationFeeUnavailable
            }
            return value
        }
        DispatchQueue.main.async { [weak self] in
            self?.output?.didReceiveDestinationFee(result: destinationFee)
        }
        feeTasks = [originTask, destinationTask]
    }

    func setup(with output: CrossChainInteractorOutput) {
        self.output = output
        fetchRuntimeItems()
    }

    func didReceive(originChainAsset: ChainAsset?) {
        invalidateFees()
        accountRequestId = UUID()
        originalChainAsset = originChainAsset
        let originalUtilityChainAsset = originChainAsset?.chain.utilityChainAssets().first
        let chainAssets: [ChainAsset] = [originalUtilityChainAsset, originChainAsset].compactMap { $0 }
        subscribeToAccountInfo(for: chainAssets)
        guard let originChainAsset = originChainAsset else {
            return
        }
        provideReviewedChainAssets(for: originChainAsset)
        guard let edChainAsset = originalUtilityChainAsset else {
            return
        }
        getExistentialDeposit(for: edChainAsset)
        getTokensStatus(for: originChainAsset)
    }

    func validate(address: String?, for chain: ChainModel) -> AddressValidationResult {
        addressChainDefiner.validate(address: address, for: chain)
    }

    func didReceive(destinationChain: ChainModel) {
        invalidateFees()
        self.destinationChain = destinationChain
        try? refreshDeps(originalChainAsset: originalChainAsset)

        // The recipient receives the asset the reviewed definition names on the destination chain. Its catalog ID
        // differs from the origin's, so it is never looked up by the origin asset ID or by symbol.
        guard
            let destinationAsset = ReviewedXcmRouteRegistry.definition(for: reviewedRoute)?.execution.destinationAsset,
            let destinationChainAsset = reviewedDestinationChainAsset(in: destinationChain)
        else {
            DispatchQueue.main.async { [weak self] in
                self?.output?.didReceiveDestinationExistentialDeposit(
                    result: .failure(CrossChainFormError.destinationAssetUnavailable)
                )
            }
            return
        }

        switch destinationAsset.existentialDeposit {
        case .none:
            DispatchQueue.main.async { [weak self] in
                self?.output?.didReceiveDestinationExistentialDeposit(result: .success(.zero))
            }
        case .balancesConstant:
            guard let existentialDepositService = deps?.destinationExistentialDepositService else {
                DispatchQueue.main.async { [weak self] in
                    self?.output?.didReceiveDestinationExistentialDeposit(
                        result: .failure(CrossChainFormError.destinationExistentialDepositUnavailable)
                    )
                }
                return
            }
            existentialDepositService.fetchExistentialDeposit(chainAsset: destinationChainAsset) { [weak self] result in
                DispatchQueue.main.async {
                    self?.output?.didReceiveDestinationExistentialDeposit(result: result)
                }
            }
        }
    }

    func fetchDestinationAccountInfo(address: String) {
        guard let destinationChain, address.isNotEmpty else {
            return
        }
        guard let chainAsset = reviewedDestinationChainAsset(in: destinationChain) else {
            DispatchQueue.main.async { [weak self] in
                self?.output?.didReceiveDestinationAccountInfoError(error: CrossChainFormError.destinationAssetUnavailable)
            }
            return
        }

        Task {
            do {
                let accountId = try AddressFactory.accountId(from: address, chain: destinationChain)
                let request = SystemAccountRequest(accountId: accountId, chainAsset: chainAsset)
                let accountInfo: AccountInfo? = try await deps?.destinationStorageRequestPerformer?.performSingle(request)

                await MainActor.run {
                    output?.didReceiveDestinationAccountInfo(accountInfo: accountInfo)
                }
            } catch {
                await MainActor.run {
                    output?.didReceiveDestinationAccountInfoError(error: error)
                }
            }
        }
    }
}

// MARK: - AccountInfoSubscriptionAdapterHandler

extension CrossChainInteractor: AccountInfoSubscriptionAdapterHandler {
    func handleAccountInfo(
        result: Result<AccountInfo?, Error>,
        accountId: AccountId,
        chainAsset: ChainAsset
    ) {
        guard let originalChainAsset,
              wallet.fetch(for: originalChainAsset.chain.accountRequest())?.accountId == accountId,
              chainAsset.chainAssetId == originalChainAsset.chainAssetId ||
              chainAsset.chainAssetId == originalChainAsset.chain.utilityChainAssets().first?.chainAssetId else { return }
        output?.didReceiveAccountInfo(
            result: result,
            accountId: accountId,
            chainAsset: chainAsset
        )
    }
}

private final class CrossChainAccountInfoHandler: AccountInfoSubscriptionAdapterHandler {
    private let receive: (Result<AccountInfo?, Error>, AccountId, ChainAsset) -> Void

    init(receive: @escaping (Result<AccountInfo?, Error>, AccountId, ChainAsset) -> Void) {
        self.receive = receive
    }

    func handleAccountInfo(result: Result<AccountInfo?, Error>, accountId: AccountId, chainAsset: ChainAsset) {
        receive(result, accountId, chainAsset)
    }
}
