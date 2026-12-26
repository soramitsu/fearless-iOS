import SoraFoundation
import UIKit
import XCTest
@testable import fearless

@MainActor
struct ImportUIFixture {
    let output: ImportUIOutput
    let locale: LocalizationManager
    let view: AccountImportViewController

    var root: AccountImportViewLayout { view.rootView }

    init(load: Bool = true) throws {
        output = ImportUIOutput()
        locale = try XCTUnwrap(LocalizationManager(localization: "en"))
        view = AccountImportViewController(presenter: output)
        view.localizationManager = locale
        if load {
            view.loadViewIfNeeded()
        }
    }

    func model(_ value: String = "", required: Bool = true, placeholder: String = "") -> InputViewModel {
        InputViewModel(inputHandler: InputHandler(value: value, required: required), placeholder: placeholder)
    }

    func bindTextSource(_ value: String = "", name: String = "") {
        view.setSource(type: .mnemonic, chainType: .both, selectable: true)
        view.setSource(viewModel: model(value))
        view.setName(viewModel: model(name), visible: true)
    }

    func layout(width: CGFloat = 390, height: CGFloat = 844) {
        root.frame = CGRect(x: 0, y: 0, width: width, height: height)
        root.setNeedsLayout()
        root.layoutIfNeeded()
        root.contentView.stackView.layoutIfNeeded()
        root.advancedStackView.layoutIfNeeded()
    }

    func showAdvanced() {
        view.setSource(type: .mnemonic, chainType: .both, selectable: true)
        view.show(chainType: .both)
        root.expandableControl.sendActions(for: .touchUpInside)
        layout()
    }
}

final class ImportUIOutput: AccountImportPresenterProtocol {
    let flow: AccountImportFlow = .wallet(step: .substrate)
    var actions: [String] = []
    var inputs: [String] = []

    func setup() { actions.append("setup") }
    func selectSourceType() { actions.append("source") }
    func selectCryptoType() { actions.append("crypto") }
    func activateUpload() { actions.append("upload") }
    func validateSubstrateDerivationPath() { actions.append("substrate") }
    func validateEthereumDerivationPath() { actions.append("ethereum") }
    func proceed() { actions.append("proceed") }
    func validateInput(value: String) { inputs.append(value) }
}
