import SoraFoundation
import SoraUI
import UIKit
import XCTest
@testable import fearless

final class AccountExportPasswordScreenFixture {
    let screen = AccountExportPasswordViewController(nib: R.nib.accountExportPasswordViewController)
    let output: AccountExportPasswordScreenOutput
    let locale: LocalizationManager
    let passwordHandler: InputHandler
    let confirmationHandler: InputHandler
    private var window: UIWindow?

    init(single: Bool = false, load: Bool = true, bind: Bool = true, digitsOnly: Bool = false) throws {
        let wallet = AccountGenerator.generateMetaAccount()
        let flow: ExportFlow = single
            ? .single(chain: ChainModelGenerator.generateChain(generatingAssets: 0, addressPrefix: 0), address: "synthetic-address", wallet: wallet)
            : .multiple(wallet: wallet, accounts: [])
        output = AccountExportPasswordScreenOutput(flow: flow)
        locale = try XCTUnwrap(LocalizationManager(localization: "en"))
        passwordHandler = InputHandler(validCharacterSet: digitsOnly ? .decimalDigits : nil, predicate: NSPredicate.notEmpty)
        confirmationHandler = InputHandler(validCharacterSet: digitsOnly ? .decimalDigits : nil, predicate: NSPredicate.notEmpty)
        screen.presenter = output
        screen.localizationManager = locale
        if load {
            screen.loadViewIfNeeded()
            if bind {
                screen.setPasswordInputViewModel(InputViewModel(inputHandler: passwordHandler))
                screen.setPasswordConfirmationViewModel(InputViewModel(inputHandler: confirmationHandler))
            }
        }
    }

    deinit {
        screen.viewDidDisappear(false)
        window?.isHidden = true
        window?.rootViewController = nil
    }

    func descendants<T: UIView>(_: T.Type) -> [T] {
        func visit(_ view: UIView) -> [UIView] {
            [view] + view.subviews.flatMap(visit)
        }
        return visit(screen.view).compactMap { $0 as? T }
    }

    func password() throws -> AnimatedTextField {
        try XCTUnwrap(descendants(AnimatedTextField.self).first {
            $0.title == R.string.localizable.commonSetPassword(preferredLanguages: locale.selectedLocale.rLanguages)
        })
    }

    func confirmation() throws -> AnimatedTextField {
        try XCTUnwrap(descendants(AnimatedTextField.self).first {
            $0.title == R.string.localizable.commonConfirmPassword(preferredLanguages: locale.selectedLocale.rLanguages)
        })
    }

    func control(_ action: String) throws -> UIControl {
        try XCTUnwrap(descendants(UIControl.self).first {
            ($0.actions(forTarget: screen, forControlEvent: .touchUpInside) ?? []).contains(action)
        })
    }

    func next() throws -> TriangularedButton {
        try XCTUnwrap(control("actionNext") as? TriangularedButton)
    }

    @discardableResult
    func replace(_ field: AnimatedTextField, with value: String) -> Bool {
        let old = field.text ?? ""
        let range = NSRange(location: 0, length: (old as NSString).length)
        let accepted = screen.animatedTextField(field, shouldChangeCharactersIn: range, replacementString: value)
        if accepted {
            field.text = value
        }
        field.sendActions(for: .editingChanged)
        return accepted
    }

    func errors() -> [UIView] {
        let message = AccountExportPasswordError.passwordMismatch.toErrorContent(for: locale.selectedLocale).message
        if FWAppearance.accountExportPasswordRestyled {
            return descendants(UILabel.self).filter { $0.text == message && $0.superview?.isHidden == false }
        }
        return descendants(ImageWithTitleView.self).filter { $0.title == message }
    }

    func spacingBelowConfirmation() throws -> CGFloat {
        let field = try confirmation()
        if FWAppearance.accountExportPasswordRestyled {
            screen.view.layoutIfNeeded()
            let row = try XCTUnwrap(field.superview)
            let action = try next()
            return action.convert(action.bounds, to: screen.view).minY - row.convert(row.bounds, to: screen.view).maxY
        }
        let constraints = descendants(UIView.self).flatMap(\.constraints).filter { constraint in
            guard constraint.firstAttribute == .bottom, constraint.secondAttribute == .bottom,
                  let content = constraint.firstItem as? UIView,
                  let row = constraint.secondItem as? UIView else { return false }
            return row !== field && row.superview === content && field.isDescendant(of: row)
        }
        XCTAssertEqual(constraints.count, 1)
        return try XCTUnwrap(constraints.first).constant
    }

    func show() {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        window.rootViewController = screen
        window.makeKeyAndVisible()
        screen.view.layoutIfNeeded()
        self.window = window
    }
}

final class AccountExportPasswordScreenOutput: AccountExportPasswordPresenterProtocol {
    let flow: ExportFlow
    var setups = 0
    var proceeds = 0
    init(flow: ExportFlow) {
        self.flow = flow
    }

    func setup() {
        setups += 1
    }

    func proceed() {
        proceeds += 1
    }
}
