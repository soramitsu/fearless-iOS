import Foundation
import SoraFoundation
import SSFModels

final class StakingAssetSelectionPresenter {
    weak var view: ChainSelectionViewProtocol?
    let wireframe: AssetSelectionWireframeProtocol
    let interactor: ChainSelectionInteractorInputProtocol
    let selectedChainAsset: ChainAsset?
    let type: AssetSelectionStakingType
    let assetFilter: AssetSelectionFilter
    let assetBalanceFormatterFactory: AssetBalanceFormatterFactoryProtocol
    let selectedMetaAccount: MetaAccountModel

    private var assets: [(ChainModel.Id, AssetModel)] = []
    private var chains: [ChainModel.Id: ChainModel] = [:]

    private var accountInfoResults: [ChainAssetKey: Result<AccountInfo?, Error>] = [:]

    private var viewModels: [AssetSelectionTableViewCellModel] = []

    init(
        interactor: ChainSelectionInteractorInputProtocol,
        wireframe: AssetSelectionWireframeProtocol,
        assetFilter: @escaping AssetSelectionFilter,
        type: AssetSelectionStakingType,
        selectedMetaAccount: MetaAccountModel,
        assetBalanceFormatterFactory: AssetBalanceFormatterFactoryProtocol,
        localizationManager: LocalizationManagerProtocol
    ) {
        self.interactor = interactor
        self.wireframe = wireframe
        self.assetFilter = assetFilter
        selectedChainAsset = type.chainAsset
        self.selectedMetaAccount = selectedMetaAccount
        self.assetBalanceFormatterFactory = assetBalanceFormatterFactory
        self.type = type
        self.localizationManager = localizationManager
    }

    private func extractBalance(for chainAsset: ChainAsset) -> String? {
        guard
            let accountId = selectedMetaAccount.fetch(for: chainAsset.chain.accountRequest())?.accountId,
            let accountInfoResult = accountInfoResults[chainAsset.uniqueKey(accountId: accountId)],
            case let .success(accountInfo) = accountInfoResult else {
            return nil
        }

        let assetInfo = chainAsset.asset.displayInfo

        let maybeBalance: Decimal?

        if let accountInfo = accountInfo {
            maybeBalance = Decimal.fromSubstrateAmount(
                accountInfo.data.stakingAvailable,
                precision: assetInfo.assetPrecision
            )
        } else {
            maybeBalance = 0.0
        }

        guard let balance = maybeBalance else {
            return nil
        }

        let tokenFormatter = assetBalanceFormatterFactory.createTokenFormatter(for: assetInfo, usageCase: .listCrypto)
            .value(for: selectedLocale)

        return tokenFormatter.stringFromDecimal(balance)
    }

    private func updateView() {
        // Each staking screen lists only its own kind of staking: neither screen can switch to the other,
        // so a row of the other kind only stored its asset under the wrong screen.
        viewModels = assets.compactMap { assetPair in
            guard let chain = chains[assetPair.0] else {
                return nil
            }

            let asset = assetPair.1
            let chainAsset = ChainAsset(chain: chain, asset: asset)
            let stakingType: AssetSelectionStakingType

            switch type {
            case .normal:
                stakingType = .normal(chainAsset: chainAsset)
            case .pool:
                guard chain.options?.contains(.poolStaking) == true else {
                    return nil
                }

                stakingType = .pool(chainAsset: chainAsset)
            }

            let icon = (asset.icon ?? chain.icon).map { RemoteImageViewModel(url: $0) }

            return AssetSelectionTableViewCellModel(
                title: chain.name,
                subtitle: extractBalance(for: chainAsset) ?? "",
                icon: icon,
                isSelected: stakingType == type,
                stakingType: stakingType
            )
        }

        view?.didReload()
    }
}

extension StakingAssetSelectionPresenter: ChainSelectionPresenterProtocol {
    var numberOfItems: Int {
        viewModels.count
    }

    func item(at index: Int) -> SelectableViewModelProtocol {
        viewModels[index]
    }

    func selectItem(at index: Int) {
        let viewModel = viewModels[index]

        guard let view = view, let chainAsset = viewModel.stakingType.chainAsset else {
            return
        }

        wireframe.complete(on: view, selecting: chainAsset, context: viewModel.stakingType)
    }

    func setup() {
        interactor.setup()
    }
}

extension StakingAssetSelectionPresenter: ChainSelectionInteractorOutputProtocol {
    func didReceiveChains(result: Result<[ChainModel], Error>) {
        switch result {
        case let .success(fetchedChains):
            // The repository filters the stored flag only; the mapper also disables a chain it cannot use.
            let chains = fetchedChains.filter { !$0.disabled }
            self.chains = chains.reduce(into: [:]) { result, item in
                result[item.chainId] = item
            }

            assets = chains.reduce(into: []) { result, item in
                let assets: [(ChainModel.Id, AssetModel)] = item.assets.compactMap { asset in
                    if assetFilter(asset), selectedMetaAccount.fetch(for: item.accountRequest()) != nil {
                        return (item.chainId, asset)
                    } else {
                        return nil
                    }
                }

                result.append(contentsOf: assets)
            }

            updateView()
        case let .failure(error):
            _ = wireframe.present(error: error, from: view, locale: selectedLocale)
        }
    }

    func didReceiveAccountInfo(result: Result<AccountInfo?, Error>, for chainAssetKey: ChainAssetKey) {
        accountInfoResults[chainAssetKey] = result

        DispatchQueue.main.async {
            self.updateView()
        }
    }
}

extension StakingAssetSelectionPresenter: Localizable {
    func applyLocalization() {
        if let view = view, view.isSetup {
            updateView()
        }
    }
}
