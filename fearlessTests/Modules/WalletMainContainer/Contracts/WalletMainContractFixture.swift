@testable import fearless
import Foundation
import SoraFoundation
import SSFModels
import UIKit
import XCTest

@MainActor
final class WalletMainContractFixture {
    let input = WalletMainInputProbe()
    let router = WalletMainRouteProbe()
    let view = WalletMainViewProbe()
    let factory = WalletMainFactoryProbe()
    let balance = WalletMainBalanceProbe()
    let assets = WalletMainAssetsProbe()
    let nft = WalletMainNftProbe()
    let presenter: WalletMainContainerPresenter

    init(wallet: fearless.MetaAccountModel? = nil, load: Bool = true) throws {
        presenter = try WalletMainContainerPresenter(
            balanceInfoModuleInput: balance, assetListModuleInput: assets, nftModuleInput: nft,
            wallet: wallet ?? Self.wallet(), viewModelFactory: factory, interactor: input, router: router,
            updateSecurityNotice: CovHUpdateNotice(), operatingSystemSecurityNotice: CovHOperatingSystemNotice(),
            localizationManager: XCTUnwrap(LocalizationManager(localization: "en"))
        )
        if load {
            presenter.didLoad(view: view)
        }
    }

    static func wallet(id: String = "synthetic-main-one", favourites: [String] = [], ethereum: Bool = false) -> fearless.MetaAccountModel {
        let key = Data(repeating: 0x71, count: 32)
        return fearless.MetaAccountModel(
            metaId: id, name: id, substrateAccountId: key, substrateCryptoType: 0, substratePublicKey: key,
            ethereumAddress: ethereum ? Data(repeating: 0x42, count: 20) : nil, ethereumPublicKey: nil,
            chainAccounts: [], assetKeysOrder: nil, canExportEthereumMnemonic: false, unusedChainIds: nil,
            selectedCurrency: Currency.defaultCurrency(), networkManagmentFilter: nil, assetsVisibility: [],
            hasBackup: false, favouriteChainIds: favourites
        )
    }

    static func chain(_ id: String, ranked: Bool = false) -> ChainModel {
        ChainModel(rank: ranked ? 1 : nil, disabled: false, chainId: id, paraId: nil, name: "Network " + id,
                   xcm: nil, nodes: [], addressPrefix: 42, icon: nil, externalApi: nil,
                   iosMinAppVersion: nil, identityChain: nil)
    }

    static func drainMain() async {
        await withCheckedContinuation { continuation in DispatchQueue.main.async { continuation.resume() } }
    }
}

final class WalletMainInputProbe: WalletMainContainerInteractorInput {
    func acknowledge(_: StoredWalletRecordsNotice) {}
    func acknowledgeUniversalWalletPasswordNotice() {}
    func switchNoPasswordAccounts(_: [UniversalWalletNoPasswordAccount]) {}
    func acknowledgeOldAddressArrivals(_: [UniversalWalletOldAddressArrival]) {}

    weak var output: WalletMainContainerInteractorOutput?
    var setups = 0
    var uris: [String] = []
    var onConnect: ((String) async throws -> Void)?
    func setup(with output: WalletMainContainerInteractorOutput) {
        self.output = output; setups += 1
    }

    func walletConnect(uri: String) async throws {
        uris.append(uri)
        try await onConnect?(uri)
    }
}

final class WalletMainViewProbe: UIViewController, WalletMainContainerViewInput {
    var models: [WalletMainContainerViewModel] = []
    var availability: [Bool] = []
    func didReceiveViewModel(_ viewModel: WalletMainContainerViewModel) {
        models.append(viewModel)
    }

    func didReceiveNftAvailability(isNftAvailable: Bool) {
        availability.append(isNftAvailable)
    }
}

final class WalletMainFactoryProbe: WalletMainContainerViewModelFactoryProtocol {
    struct Request {
        let filter: NetworkManagmentFilter
        let chains: [ChainModel]
        let wallet: fearless.MetaAccountModel
        let locale: Locale
    }

    var requests: [Request] = []
    func buildViewModel(selectedFilter: NetworkManagmentFilter, selectedChains: [ChainModel], selectedMetaAccount: fearless.MetaAccountModel, locale: Locale) -> WalletMainContainerViewModel {
        requests.append(Request(filter: selectedFilter, chains: selectedChains, wallet: selectedMetaAccount, locale: locale))
        return WalletMainContainerViewModel(walletName: selectedMetaAccount.name, selectedFilter: selectedFilter.identifier, selectedFilterImage: nil, address: nil)
    }
}

final class WalletMainBalanceProbe: BalanceInfoModuleInput {
    var replacements: [BalanceInfoType] = []
    func replace(infoType: BalanceInfoType) {
        replacements.append(infoType)
    }
}

final class WalletMainAssetsProbe: ChainAssetListModuleInput {
    struct Request {
        let filters: [ChainAssetsFetching.Filter]
        let sortCount: Int
        let network: NetworkManagmentFilter?
    }

    var requests: [Request] = []
    func updateChainAssets(using filters: [ChainAssetsFetching.Filter], sorts: [ChainAssetsFetching.SortDescriptor], networkFilter: NetworkManagmentFilter?) {
        requests.append(Request(filters: filters, sortCount: sorts.count, network: networkFilter))
    }
}

final class WalletMainNftProbe: MainNftContainerModuleInput {
    var selections: [[ChainModel]?] = []
    func didSelect(chains: [ChainModel]?) {
        selections.append(chains)
    }
}

final class WalletMainRouteProbe: WalletMainContainerRouterInput {
    func presentNotice(viewModel _: SheetAlertPresentableViewModel, onInterrupted _: @escaping () -> Void, from _: ControllerBackedProtocol?) {}
    func showWalletDetails(from _: WalletMainContainerViewInput?, wallet _: fearless.MetaAccountModel) {}
    func showAssetPicker(from _: WalletMainContainerViewInput?, wallet _: fearless.MetaAccountModel, action _: WalletHomeAction, output _: SelectAssetModuleOutput) {}
    func showReceive(from _: WalletMainContainerViewInput?, wallet _: fearless.MetaAccountModel, chainAsset _: ChainAsset) {}
    func showAssetDetails(from _: WalletMainContainerViewInput?, chainAsset _: ChainAsset) {}
    func showPurchase(from _: WalletMainContainerViewInput?, action _: PurchaseAction) {}
    func showSwap(from _: WalletMainContainerViewInput?) {}
    func showSendHome(from _: WalletMainContainerViewInput?) {}

    struct Route {
        let name: String
        let view: ControllerBackedProtocol?
        let wallet: fearless.MetaAccountModel?
    }

    var routes: [Route] = []
    var controllerAssets: [ChainAsset] = []
    var onRoute: ((String) -> Void)?
    weak var managementOutput: WalletsManagmentModuleOutput?
    weak var qrOutput: ScanQRModuleOutput?
    weak var networkDelegate: NetworkManagmentModuleOutput?
    var imports: [AccountImportSource] = []
    var scoreAddresses: [String?] = []
    var errors: [Error] = []
    var errorViews: [ControllerBackedProtocol?] = []
    var alerts: [(String?, String, [SheetAlertPresentableAction], ControllerBackedProtocol?)] = []
    var statuses = 0
    var onError: (() -> Void)?
    func record(_ name: String, _ view: ControllerBackedProtocol?, _ wallet: fearless.MetaAccountModel? = nil) {
        routes.append(Route(name: name, view: view, wallet: wallet))
        onRoute?(name)
    }

    func showWalletManagment(from view: WalletMainContainerViewInput?, moduleOutput: WalletsManagmentModuleOutput?) {
        record("wallets", view); managementOutput = moduleOutput
    }

    func showScanQr(from view: WalletMainContainerViewInput?, moduleOutput: ScanQRModuleOutput) {
        record("qr", view); qrOutput = moduleOutput
    }

    func showSearch(from view: WalletMainContainerViewInput?, wallet: fearless.MetaAccountModel) {
        record("search", view, wallet)
    }

    func showSelectNetwork(from view: WalletMainContainerViewInput?, wallet: fearless.MetaAccountModel, delegate: NetworkManagmentModuleOutput?) {
        record("network", view, wallet); networkDelegate = delegate
    }

    func showSelectCurrency(from view: WalletMainContainerViewInput?, wallet: fearless.MetaAccountModel) {
        record("currency", view, wallet)
    }

    func showSendFlow(from view: ControllerBackedProtocol?, wallet: fearless.MetaAccountModel, initialData _: SendFlowInitialData) {
        record("send", view, wallet)
    }

    func showControllerAccountFlow(from view: ControllerBackedProtocol?, chainAsset: ChainAsset, wallet: fearless.MetaAccountModel) {
        controllerAssets.append(chainAsset)
        record("controller", view, wallet)
    }

    func showMainStaking(from view: WalletMainContainerViewInput?) {
        record("staking", view)
    }

    func showCreateNewWallet(from view: ControllerBackedProtocol?) {
        record("create", view)
    }

    func showImportWallet(defaultSource: AccountImportSource, from view: ControllerBackedProtocol?) {
        record("import", view); imports.append(defaultSource)
    }

    func showBackupSelectWallet(from view: ControllerBackedProtocol?) {
        record("backup", view)
    }

    func showGetPreinstalledWallet(from view: ControllerBackedProtocol?) {
        record("preinstalled", view)
    }

    func presentAccountScore(address: String?, from view: ControllerBackedProtocol?) {
        record("score", view); scoreAddresses.append(address)
    }

    func present(error: Error, from view: ControllerBackedProtocol?, locale _: Locale?) -> Bool {
        errors.append(error); errorViews.append(view); onError?(); return true
    }

    func present(viewModel: SheetAlertPresentableViewModel, from view: ControllerBackedProtocol?) {
        alerts.append((viewModel.message, viewModel.title, viewModel.actions, view))
    }

    func present(message: String?, title: String, closeAction _: String?, from view: ControllerBackedProtocol?, actions: [SheetAlertPresentableAction]) {
        alerts.append((message, title, actions, view))
    }

    func presentStatus(with _: ApplicationStatusAlertEvent, animated _: Bool) {
        statuses += 1
    }
}
