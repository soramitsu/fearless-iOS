import SSFModels
import UIKit
import XCTest
@testable import fearless

final class WalletDetailsScreenFixture {
    let output = WalletDetailsScreenOutput()
    let screen: WalletDetailsViewController
    private var window: UIWindow?

    init() {
        screen = WalletDetailsViewController(output: output)
        screen.loadViewIfNeeded()
        screen.didReceive(locale: Locale(identifier: "en"))
    }

    deinit {
        window?.isHidden = true
        window?.rootViewController = nil
        screen.clearKeyboardHandler()
    }

    var layout: WalletDetailsViewLayout {
        screen.rootView
    }

    var table: UITableView {
        layout.tableView
    }

    func row(
        id: String = "first", missing: Bool = false, supported: Bool = true,
        actions: Bool = true, unused: Bool = false
    ) -> WalletDetailsCellViewModel {
        let chain = ChainModel(
            rank: nil, disabled: false, chainId: "synthetic-screen-\(id)", paraId: nil,
            name: "Network \(id)", xcm: nil, nodes: [], addressPrefix: 42, icon: nil,
            externalApi: nil, iosMinAppVersion: supported ? nil : "9999.0.0", identityChain: nil
        )
        let account = missing ? nil : fearless.ChainAccountResponse(
            chainId: chain.chainId, accountId: Data(repeating: 0x51, count: 32),
            publicKey: Data(repeating: 0x51, count: 32), name: "Synthetic \(id)", cryptoType: .sr25519,
            addressPrefix: 42, isEthereumBased: false, isChainAccount: true, walletId: "synthetic-wallet-\(id)"
        )
        return WalletDetailsCellViewModel(
            chainImageViewModel: nil, account: account, chain: chain, address: "address-\(id)",
            accountMissing: missing, actionsAvailable: actions, locale: Locale(identifier: "en"), chainUnused: unused
        )
    }

    func sections() -> [WalletDetailsSection] {
        [
            WalletDetailsSection(title: "Primary networks", viewModels: [row(id: "first")]),
            WalletDetailsSection(title: "Additional networks", viewModels: [row(id: "second"), row(id: "third")])
        ]
    }

    func bind(exporting: Bool = false, sections: [WalletDetailsSection]? = nil, name: String = "Synthetic wallet") {
        let sections = sections ?? self.sections()
        if exporting {
            screen.didReceive(state: .export(viewModel: WalletExportViewModel(
                navigationTitle: "Export accounts", walletName: name, sections: sections
            )))
        } else {
            screen.didReceive(state: .normal(viewModel: WalletDetailsViewModel(
                navigationTitle: "Wallet details", walletName: name, sections: sections
            )))
        }
        screen.view.layoutIfNeeded()
        table.layoutIfNeeded()
    }

    func show() {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        window.rootViewController = screen
        window.makeKeyAndVisible()
        screen.view.layoutIfNeeded()
        table.layoutIfNeeded()
        self.window = window
    }

    func cell(row: Int = 0, section: Int = 0) throws -> WalletDetailsTableCell {
        try XCTUnwrap(table.cellForRow(at: IndexPath(row: row, section: section)) as? WalletDetailsTableCell)
    }

    static func descendants<T: UIView>(_ root: UIView, of type: T.Type) -> [T] {
        root.subviews.flatMap { view -> [T] in
            let own = (view as? T).map { [$0] } ?? []
            return own + descendants(view, of: type)
        }
    }

    static func label(_ text: String, in view: UIView) throws -> UILabel {
        try XCTUnwrap(descendants(view, of: UILabel.self).first { $0.text == text })
    }
}

final class WalletDetailsScreenOutput: WalletDetailsViewOutputProtocol {
    weak var view: WalletDetailsViewProtocol?
    var loads = 0
    var closes = 0
    var exports = 0
    var searches: [String?] = []
    var actions: [(chain: ChainModel, account: fearless.ChainAccountResponse?)] = []

    func didLoad(ui: WalletDetailsViewProtocol) {
        loads += 1; view = ui
    }

    func didTapCloseButton() {
        closes += 1
    }

    func didTapExportButton() {
        exports += 1
    }

    func showActions(for chain: ChainModel, account: fearless.ChainAccountResponse?) {
        actions.append((chain, account))
    }

    func searchTextDidChanged(_ text: String?) {
        searches.append(text)
    }
}
