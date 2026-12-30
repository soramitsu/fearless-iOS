import BigInt
@testable import fearless
import Foundation
import SoraFoundation
import SSFModels
import UIKit
import XCTest

@MainActor
enum AssetNetworkContractData {
    static func wallet(unused: [String]? = nil, hasAccount: Bool = true) -> fearless.MetaAccountModel {
        let key = Data(repeating: 0x63, count: 32)
        return fearless.MetaAccountModel(
            metaId: "synthetic-network-" + UUID().uuidString, name: "Synthetic networks",
            substrateAccountId: hasAccount ? key : nil, substrateCryptoType: 0,
            substratePublicKey: hasAccount ? key : nil, ethereumAddress: nil, ethereumPublicKey: nil,
            chainAccounts: [], assetKeysOrder: nil, canExportEthereumMnemonic: false,
            unusedChainIds: unused, selectedCurrency: Currency.defaultCurrency(),
            networkManagmentFilter: nil, assetsVisibility: [], hasBackup: false, favouriteChainIds: []
        )
    }

    static func asset(_ name: String, rank: UInt16? = nil, precision: UInt16 = 2, price: String? = nil) -> ChainAsset {
        let identity = "synthetic-network-" + UUID().uuidString.lowercased()
        let chain = ChainModel(rank: rank, disabled: false, chainId: identity, paraId: nil, name: name,
                               xcm: nil, nodes: [], addressPrefix: 42, icon: nil, externalApi: nil,
                               iosMinAppVersion: nil, identityChain: nil)
        let asset = AssetModel(id: "0", name: "Synthetic DOT", symbol: "DOT", precision: precision,
                               icon: nil, price: nil, fiatDayChange: nil, currencyId: "0", existentialDeposit: nil,
                               color: nil, isUtility: true, isNative: true, staking: nil, purchaseProviders: nil,
                               type: nil, ethereumType: nil, priceProvider: nil, coingeckoPriceId: price == nil ? nil : identity)
        chain.assets.insert(asset)
        if let price, let priceId = asset.priceId {
            // Unique synthetic key; local in-memory price input, never a transport or persisted price.
            ExactAssetPriceCache.shared.upsert([PriceData(currencyId: Currency.defaultCurrency().id,
                                                          priceId: priceId, price: price, fiatDayChange: nil, coingeckoPriceId: asset.coingeckoPriceId)])
        }
        return ChainAsset(chain: chain, asset: asset)
    }

    static func balances(_ wallet: fearless.MetaAccountModel, _ values: [(ChainAsset, UInt64)]) throws -> [ChainAssetKey: AccountInfo?] {
        var result: [ChainAssetKey: AccountInfo?] = [:]
        for (asset, amount) in values {
            let account = try XCTUnwrap(wallet.fetch(for: asset.chain.accountRequest()))
            result[asset.uniqueKey(accountId: account.accountId)] = AccountInfo(ethBalance: BigUInt(amount))
        }
        return result
    }

    static func drainMain() async {
        await withCheckedContinuation { continuation in DispatchQueue.main.async { continuation.resume() } }
    }
}

@MainActor
final class AssetNetworkContractFixture {
    let wallet = AssetNetworkContractData.wallet()
    let input = AssetNetworkInputProbe()
    let router = AssetNetworkRouteProbe()
    let view = AssetNetworkViewProbe()
    let factory = AssetNetworkFactoryProbe()
    let presenter: AssetNetworksPresenter
    init() throws {
        presenter = try AssetNetworksPresenter(interactor: input, router: router,
                                               localizationManager: XCTUnwrap(LocalizationManager(localization: "en")), wallet: wallet, viewModelFactory: factory)
        presenter.didLoad(view: view)
    }
}

final class AssetNetworkInputProbe: AssetNetworksInteractorInput {
    weak var output: AssetNetworksInteractorOutput?
    var setups = 0
    func setup(with output: AssetNetworksInteractorOutput) {
        self.output = output; setups += 1
    }
}

final class AssetNetworkFactoryProbe: AssetNetworksViewModelFactoryProtocol {
    struct Request {
        let assets: [ChainAsset]
        let balances: [ChainAssetKey: AccountInfo?]
        let filter: AssetNetworksFilter
        let sort: AssetNetworksSortType
        let issues: [ChainIssue]
        let settings: [ChainSettings]
    }

    var requests: [Request] = []
    private let actual = AssetNetworksViewModelFactory(balanceViewModelFactory: AssetBalanceFormatterFactory())
    func buildViewModels(chainAssets: [ChainAsset], accountInfos: [ChainAssetKey: AccountInfo?], wallet: fearless.MetaAccountModel, locale: Locale, filter: AssetNetworksFilter, sort: AssetNetworksSortType, chainsWithIssue: [ChainIssue], chainSettings: [ChainSettings]) -> [AssetNetworksTableCellModel] {
        requests.append(Request(assets: chainAssets, balances: accountInfos, filter: filter, sort: sort, issues: chainsWithIssue, settings: chainSettings))
        return actual.buildViewModels(chainAssets: chainAssets, accountInfos: accountInfos, wallet: wallet,
                                      locale: locale, filter: filter, sort: sort, chainsWithIssue: chainsWithIssue, chainSettings: chainSettings)
    }
}

final class AssetNetworkViewProbe: UIViewController, AssetNetworksViewInput {
    var models: [[AssetNetworksTableCellModel]] = []
    var draggableView: UIView {
        view
    }

    weak var delegate: DraggableDelegate?
    var scrollPanRecognizer: UIPanGestureRecognizer? {
        nil
    }

    func didReceive(viewModels: [AssetNetworksTableCellModel]) {
        models.append(viewModels)
    }

    func set(dragableState _: DraggableState, animated _: Bool) {}
    func set(contentInsets _: UIEdgeInsets, for _: DraggableState) {}
    func canDrag(from _: DraggableState) -> Bool {
        true
    }

    func animate(progress _: Double, from _: DraggableState, to _: DraggableState, finalFrame _: CGRect) {}
}

final class AssetNetworkRouteProbe: AssetNetworksRouterInput {
    var details: [(ControllerBackedProtocol?, ChainAsset)] = []
    var filters: [(String?, [FilterSet], ControllerBackedProtocol?)] = []
    weak var filterOutput: FiltersModuleOutput?
    var warnings: [(ControllerBackedProtocol?, [ChainIssue], fearless.MetaAccountModel)] = []
    func showDetails(from view: ControllerBackedProtocol?, chainAsset: ChainAsset) {
        details.append((view, chainAsset))
    }

    func showFilters(title: String?, filters: [FilterSet], moduleOutput: FiltersModuleOutput?, from view: ControllerBackedProtocol?) {
        self.filters.append((title, filters, view)); filterOutput = moduleOutput
    }

    func showIssueNotification(from view: ControllerBackedProtocol?, issues: [ChainIssue], wallet: fearless.MetaAccountModel) {
        warnings.append((view, issues, wallet))
    }
}
