import UIKit
import RobinHood
import SSFModels

/// Narrows the fetched assets to the ones the picker's purpose supports.
struct SelectAssetScope {
    let include: ([ChainAsset]) -> [ChainAsset]
    /// Shown instead of an empty picker.
    let emptyError: Error

    static func buyable(_ wallet: MetaAccountModel) -> SelectAssetScope {
        SelectAssetScope(
            include: { PortfolioFundingPolicy.candidates($0, wallet: wallet, action: .buy) },
            emptyError: NoBuyableAssetError()
        )
    }
}

struct NoBuyableAssetError: Error, ErrorContentConvertible {
    func toErrorContent(for locale: Locale?) -> ErrorContent {
        let locale = locale ?? .current
        return ErrorContent(
            title: PortfolioStrings.text("portfolio.buy", locale: locale),
            message: PortfolioStrings.text("portfolio.buy_unavailable", locale: locale)
        )
    }
}

final class SelectAssetInteractor {
    // MARK: - Private properties

    private weak var output: SelectAssetInteractorOutput?

    private let chainAssetFetching: ChainAssetFetchingProtocol
    private let accountInfoSubscriptionAdapter: AccountInfoSubscriptionAdapterProtocol
    private let wallet: MetaAccountModel
    private let scope: SelectAssetScope?

    private var chainAssets: [ChainAsset]?

    private lazy var accountInfosDeliveryQueue = {
        DispatchQueue(label: "co.jp.soramitsu.wallet.chainAssetList.deliveryQueue")
    }()

    init(
        chainAssetFetching: ChainAssetFetchingProtocol,
        accountInfoSubscriptionAdapter: AccountInfoSubscriptionAdapterProtocol,
        chainAssets: [ChainAsset]?,
        wallet: MetaAccountModel,
        scope: SelectAssetScope? = nil
    ) {
        self.chainAssetFetching = chainAssetFetching
        self.accountInfoSubscriptionAdapter = accountInfoSubscriptionAdapter
        self.chainAssets = chainAssets
        self.wallet = wallet
        self.scope = scope
    }

    private func fetchChainAssets() {
        if let chainAssets = self.chainAssets {
            subscribeToAccountInfo(for: chainAssets)
            output?.didReceiveChainAssets(result: .success(chainAssets))
            return
        }
        chainAssetFetching.fetch(
            shouldUseCache: true,
            filters: [.enabled(wallet: wallet)],
            sortDescriptors: []
        ) { [weak self] result in
            guard let result = result else {
                return
            }

            switch result {
            case let .success(fetched):
                let scope = self?.scope
                let chainAssets = scope?.include(fetched) ?? fetched
                self?.chainAssets = chainAssets
                self?.output?.didReceiveChainAssets(result: .success(chainAssets))
                if chainAssets.isEmpty {
                    let error = scope?.emptyError ?? BaseOperationError.parentOperationCancelled
                    self?.output?.didReceiveChainAssets(result: .failure(error))
                }
                self?.subscribeToAccountInfo(for: chainAssets)
            case let .failure(error):
                self?.output?.didReceiveChainAssets(result: .failure(error))
            }
        }
    }
}

// MARK: - SelectAssetInteractorInput

extension SelectAssetInteractor: SelectAssetInteractorInput {
    func setup(with output: SelectAssetInteractorOutput) {
        self.output = output
        fetchChainAssets()
    }

    func update(with chainAssets: [ChainAsset]) {
        self.chainAssets = chainAssets
        output?.didReceiveChainAssets(result: .success(chainAssets))
        if chainAssets.isEmpty {
            output?.didReceiveChainAssets(result: .failure(BaseOperationError.parentOperationCancelled))
        }
        subscribeToAccountInfo(for: chainAssets)
    }
}

extension SelectAssetInteractor: AccountInfoSubscriptionAdapterHandler {
    func handleAccountInfo(result: Result<AccountInfo?, Error>, accountId _: AccountId, chainAsset: ChainAsset) {
        output?.didReceiveAccountInfo(result: result, for: chainAsset)
    }
}

private extension SelectAssetInteractor {
    func subscribeToAccountInfo(for chainAssets: [ChainAsset]) {
        accountInfoSubscriptionAdapter.subscribe(
            chainsAssets: chainAssets,
            handler: self,
            deliveryOn: accountInfosDeliveryQueue
        )
    }
}
