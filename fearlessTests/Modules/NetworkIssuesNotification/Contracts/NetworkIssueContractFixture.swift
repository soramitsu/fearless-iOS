@testable import fearless
import Foundation
import SoraFoundation
import SSFModels
import UIKit
import XCTest

@MainActor
final class NetworkIssueContractFixture {
    let input = NetworkIssueInputProbe()
    let router = NetworkIssueRouteProbe()
    let view = NetworkIssueViewProbe()
    let presenter: NetworkIssuesNotificationPresenter

    init(issues: [ChainIssue] = [], wallet: fearless.MetaAccountModel? = nil, load: Bool = true) throws {
        presenter = try NetworkIssuesNotificationPresenter(
            wallet: wallet ?? Self.wallet(), issues: issues,
            viewModelFactory: NetworkIssuesNotificationViewModelFactory(), interactor: input,
            router: router, localizationManager: XCTUnwrap(LocalizationManager(localization: "en"))
        )
        if load {
            presenter.didLoad(view: view)
        }
    }

    deinit {
        router.sheets.removeAll()
        router.options.removeAll()
    }

    static func wallet(id: String = "synthetic-issue-owner", unused: [String]? = nil) -> fearless.MetaAccountModel {
        let publicKey = Data(repeating: 0x51, count: 32)
        return fearless.MetaAccountModel(
            metaId: id, name: id, substrateAccountId: publicKey, substrateCryptoType: 0,
            substratePublicKey: publicKey, ethereumAddress: nil, ethereumPublicKey: nil,
            chainAccounts: [], assetKeysOrder: nil, canExportEthereumMnemonic: false,
            unusedChainIds: unused, selectedCurrency: Currency.defaultCurrency(),
            networkManagmentFilter: nil, assetsVisibility: [], hasBackup: false, favouriteChainIds: []
        )
    }

    static func chain(_ id: String = "issue-chain-a", nodes: Int = 1) -> ChainModel {
        let endpoints = (0 ..< nodes).map {
            ChainNodeModel(url: URL(string: "wss://node-\($0).invalid")!, name: "Synthetic \($0)", apikey: nil)
        }
        return ChainModel(rank: nil, disabled: false, chainId: id, paraId: nil, name: "Network " + id,
                          xcm: nil, nodes: Set(endpoints), addressPrefix: 42, icon: nil, externalApi: nil,
                          iosMinAppVersion: nil, identityChain: nil)
    }

    func ready(settings: [ChainSettings] = []) {
        presenter.didReceive(chainSettings: settings)
    }

    func select(_ index: Int = 0) {
        presenter.didTapCellAction(indexPath: IndexPath(row: index, section: 0))
    }

    var currentIds: [String] {
        view.models.last?.map { $0.chain.chainId } ?? []
    }
}

final class NetworkIssueInputProbe: NetworkIssuesNotificationInteractorInput {
    weak var output: NetworkIssuesNotificationInteractorOutput?
    var setups = 0
    var muted: [String] = []
    var unused: [String] = []
    func setup(with output: NetworkIssuesNotificationInteractorOutput) {
        self.output = output; setups += 1
    }

    func markUnused(chain: ChainModel) {
        unused.append(chain.chainId)
    }

    func mute(chain: ChainModel) {
        muted.append(chain.chainId)
    }
}

final class NetworkIssueViewProbe: UIViewController, NetworkIssuesNotificationViewInput {
    var models: [[NetworkIssuesNotificationCellViewModel]] = []
    func didReceive(viewModel: [NetworkIssuesNotificationCellViewModel]) {
        models.append(viewModel)
    }
}

final class NetworkIssueRouteProbe: NetworkIssuesNotificationRouterInput {
    struct Options {
        let owner: ControllerBackedProtocol?
        let locale: Locale?
        let values: [MissingAccountOption]
        let model: UniqueChainModel
        let skip: (ChainModel) -> Void
    }

    var options: [Options] = []
    var sheets: [(SheetAlertPresentableViewModel, ControllerBackedProtocol?)] = []
    var nodes: [(String, ControllerBackedProtocol?)] = []
    var dismissals: [ControllerBackedProtocol?] = []
    func dismiss(view: ControllerBackedProtocol?) {
        dismissals.append(view)
    }

    func presentAccountOptions(from view: ControllerBackedProtocol?, locale: Locale?, options: [MissingAccountOption], uniqueChainModel: UniqueChainModel, skipBlock: @escaping (ChainModel) -> Void) {
        self.options.append(Options(owner: view, locale: locale, values: options, model: uniqueChainModel, skip: skipBlock))
    }

    func presentNodeSelection(from view: ControllerBackedProtocol?, chain: ChainModel) {
        nodes.append((chain.chainId, view))
    }

    func present(viewModel: SheetAlertPresentableViewModel, from view: ControllerBackedProtocol?) {
        sheets.append((viewModel, view))
    }

    func present(message: String?, title: String, closeAction: String?, from view: ControllerBackedProtocol?, actions: [SheetAlertPresentableAction]) {
        present(viewModel: SheetAlertPresentableViewModel(title: title, message: message, actions: actions, closeAction: closeAction), from: view)
    }
}

final class NetworkIssueScreenOutputProbe: NetworkIssuesNotificationViewOutput {
    weak var loadedView: NetworkIssuesNotificationViewInput?
    var loads = 0
    var closes = 0
    var selected: [IndexPath?] = []
    func didLoad(view: NetworkIssuesNotificationViewInput) {
        loadedView = view; loads += 1
    }

    func dissmis() {
        closes += 1
    }

    func didTapCellAction(indexPath: IndexPath?) {
        selected.append(indexPath)
    }
}

@MainActor
func networkIssueDescendants<T: UIView>(_ root: UIView, as type: T.Type) -> [T] {
    ((root as? T).map { [$0] } ?? []) + root.subviews.flatMap { networkIssueDescendants($0, as: type) }
}
