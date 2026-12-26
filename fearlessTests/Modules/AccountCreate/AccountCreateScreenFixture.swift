import SoraFoundation
import SoraUI
import UIKit
import XCTest
@testable import fearless

final class AccountCreateScreenFixture {
    let output: AccountCreateScreenOutput
    let screen: AccountCreateViewController
    let locale: LocalizationManager
    let substrate = InputHandler(value: "//synthetic-substrate")
    let ethereum = InputHandler(value: "synthetic-ethereum-path")

    init(flow: AccountCreateFlow = .wallet, load: Bool = true) throws {
        output = AccountCreateScreenOutput(flow: flow)
        screen = AccountCreateViewController(presenter: output)
        locale = try XCTUnwrap(LocalizationManager(localization: "en"))
        screen.localizationManager = locale
        if load {
            screen.loadViewIfNeeded()
        }
    }

    deinit {
        if screen.isViewLoaded {
            screen.viewDidDisappear(false)
        }
    }

    var layout: AccountCreateViewLayout {
        screen.rootView
    }

    func bind() {
        screen.bind(substrateViewModel: InputViewModel(inputHandler: substrate, placeholder: "//example"))
        screen.bind(ethereumViewModel: InputViewModel(inputHandler: ethereum, placeholder: "ethereum-example"))
    }

    func descendants<T: UIView>(_: T.Type) -> [T] {
        func visit(_ node: UIView) -> [UIView] {
            [node] + node.subviews.flatMap(visit)
        }
        return visit(screen.view).compactMap { $0 as? T }
    }

    func replace(_ field: UITextField, with text: String) -> Bool {
        let old = field.text ?? ""
        let accepted = screen.textField(field, shouldChangeCharactersIn: NSRange(location: 0, length: (old as NSString).length), replacementString: text)
        if accepted {
            field.text = text
        }
        return accepted
    }
}

final class AccountCreateScreenOutput: AccountCreatePresenterProtocol {
    let flow: AccountCreateFlow
    var setups = 0
    var selections = 0
    var infos = 0
    var substrateValidations = 0
    var ethereumValidations = 0
    var proceeds = 0
    var replacedFlows = 0
    var backups = 0

    init(flow: AccountCreateFlow) {
        self.flow = flow
    }

    func setup() {
        setups += 1
    }

    func selectSubstrateCryptoType() {
        selections += 1
    }

    func activateInfo() {
        infos += 1
    }

    func validateSubstrate() {
        substrateValidations += 1
    }

    func validateEthereum() {
        ethereumValidations += 1
    }

    func proceed(withReplaced flow: AccountCreateFlow?) {
        proceeds += 1
        if flow != nil {
            replacedFlows += 1
        }
    }

    func didTapBackupButton() {
        backups += 1
    }
}
