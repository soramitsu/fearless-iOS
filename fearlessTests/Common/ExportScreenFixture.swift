import SoraFoundation
import SoraUI
import SSFModels
import UIKit
import XCTest
@testable import fearless

struct ExportScreenFixture {
    let view: ExportGenericViewController
    let presenter: ExportScreenPresenter
    let locale: LocalizationManager

    init(single: Bool = false, ethereum: Bool = false, main: Bool = true, accessory: Bool = false) throws {
        let wallet = AccountGenerator.generateMetaAccount()
        let chain = ChainModel(
            rank: nil, disabled: false, chainId: "export-test", parentId: nil, paraId: nil,
            name: "Test Network", xcm: nil, nodes: [], addressPrefix: 42, types: nil, icon: nil,
            options: ethereum ? [.ethereum] : nil, externalApi: nil, selectedNode: nil,
            customNodes: nil, iosMinAppVersion: nil, identityChain: nil
        )
        let flow: ExportFlow = single ? .single(chain: chain, address: "synthetic", wallet: wallet)
            : .multiple(wallet: wallet, accounts: [])
        presenter = ExportScreenPresenter(flow: flow)
        locale = try XCTUnwrap(LocalizationManager(localization: "en"))
        let factory = UIFactory()
        view = ExportGenericViewController(
            uiFactory: factory,
            binder: ExportGenericViewModelBinder(uiFactory: factory),
            mainTitle: main ? LocalizableResource { "Main \($0.identifier)" } : nil,
            accessoryTitle: accessory ? LocalizableResource { "Accessory \($0.identifier)" } : nil
        )
        view.presenter = presenter
        view.localizationManager = locale
        view.loadViewIfNeeded()
        view.view.frame = CGRect(x: 0, y: 0, width: 390, height: 844)
    }

    func bind(_ option: ExportOption, models: [ExportGenericViewModelProtocol]) {
        view.set(viewModel: MultiExportViewModel(viewModels: models, option: option, flow: presenter.flow))
        view.view.layoutIfNeeded()
    }

    func string(
        _ option: ExportOption,
        value: String = "synthetic-data",
        ethereum: Bool = false
    ) -> ExportStringViewModel {
        ExportStringViewModel(
            option: option,
            chain: nil,
            cryptoType: ethereum ? .ecdsa : .sr25519,
            derivationPath: ethereum ? "test/eth" : "//test",
            data: value,
            ethereumBased: ethereum
        )
    }

    func mnemonic(_ words: [String], ethereum: Bool = false) -> ExportMnemonicViewModel {
        ExportMnemonicViewModel(
            option: .mnemonic,
            chain: nil,
            cryptoType: ethereum ? .ecdsa : .sr25519,
            derivationPath: ethereum ? "test/eth" : "//test",
            mnemonic: words,
            ethereumBased: ethereum
        )
    }

    func descendants<T: UIView>(_: T.Type) -> [T] {
        func collect(_ view: UIView) -> [UIView] {
            [view] + view.subviews.flatMap(collect)
        }
        return collect(view.view).compactMap { $0 as? T }
    }

    var buttons: [TriangularedButton] {
        descendants(TriangularedButton.self)
    }

    var titles: [String] {
        buttons.compactMap { $0.imageWithTitleView?.title }
    }
}

final class ExportScreenPresenter: ExportGenericPresenterProtocol {
    let flow: ExportFlow
    var setups = 0
    var appearances = 0
    var exports = 0
    var accessories = 0
    var substrateExports = 0
    var ethereumExports = 0

    init(flow: ExportFlow) {
        self.flow = flow
    }

    func setup() {
        setups += 1
    }

    func didLoadView() {
        appearances += 1
    }

    func activateExport() {
        exports += 1
    }

    func activateAccessoryOption() {
        accessories += 1
    }

    func didTapExportSubstrateButton() {
        substrateExports += 1
    }

    func didTapExportEthereumButton() {
        ethereumExports += 1
    }
}
