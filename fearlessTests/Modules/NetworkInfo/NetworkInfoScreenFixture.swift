import SoraFoundation
import SoraUI
import UIKit
import XCTest
@testable import fearless

final class NetworkInfoScreenFixture {
    let screen = NetworkInfoViewController(nib: R.nib.networkInfoViewController)
    let output = NetworkInfoScreenOutput()
    let locale: LocalizationManager
    let nameHandler: InputHandler
    let nodeHandler: InputHandler
    private var window: UIWindow?

    init(nameEnabled: Bool = true, nodeEnabled: Bool = true, bind: Bool = true, load: Bool = true, digitsOnly: Bool = false) throws {
        locale = try XCTUnwrap(LocalizationManager(localization: "en"))
        nameHandler = InputHandler(
            value: digitsOnly ? "123" : "Synthetic node",
            enabled: nameEnabled,
            validCharacterSet: digitsOnly ? .decimalDigits : nil,
            predicate: NSPredicate.notEmpty
        )
        nodeHandler = InputHandler(
            value: digitsOnly ? "456" : "wss://synthetic.invalid",
            enabled: nodeEnabled,
            validCharacterSet: digitsOnly ? .decimalDigits : nil,
            predicate: NSPredicate.notEmpty
        )
        screen.presenter = output
        screen.localizationManager = locale
        if load {
            screen.loadViewIfNeeded()
            if bind {
                screen.set(nameViewModel: InputViewModel(inputHandler: nameHandler))
                screen.set(nodeViewModel: InputViewModel(inputHandler: nodeHandler))
            }
        }
    }

    deinit {
        window?.isHidden = true
        window?.rootViewController = nil
    }

    func descendants<T: UIView>(_: T.Type) -> [T] {
        func visit(_ node: UIView) -> [UIView] {
            [node] + node.subviews.flatMap(visit)
        }
        return visit(screen.view).compactMap { $0 as? T }
    }

    func name() throws -> AnimatedTextField {
        try XCTUnwrap(descendants(AnimatedTextField.self).first {
            $0.title == R.string.localizable.networkInfoName(preferredLanguages: locale.selectedLocale.rLanguages)
        })
    }

    func node() throws -> AnimatedTextField {
        try XCTUnwrap(descendants(AnimatedTextField.self).first {
            $0.title == R.string.localizable.networkInfoAddress(preferredLanguages: locale.selectedLocale.rLanguages)
        })
    }

    func controls(_ action: String) -> [UIControl] {
        descendants(UIControl.self).filter {
            ($0.actions(forTarget: screen, forControlEvent: .touchUpInside) ?? []).contains(action)
        }
    }

    func update() throws -> TriangularedButton {
        let buttons = controls("actionUpdate")
        XCTAssertEqual(buttons.count, 1)
        return try XCTUnwrap(buttons.first as? TriangularedButton)
    }

    @discardableResult
    func replace(_ field: AnimatedTextField, with value: String) -> Bool {
        let old = field.text ?? ""
        let accepted = screen.animatedTextField(field, shouldChangeCharactersIn: NSRange(location: 0, length: (old as NSString).length), replacementString: value)
        if accepted {
            field.text = value
        }
        if accepted || field.text != old {
            field.sendActions(for: .editingChanged)
        }
        return accepted
    }

    func show() {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        window.rootViewController = screen
        window.makeKeyAndVisible()
        screen.view.layoutIfNeeded()
        self.window = window
    }
}

final class NetworkInfoScreenOutput: NetworkInfoPresenterProtocol {
    var setups = 0
    var copies = 0
    var closes = 0
    var updates = 0
    func setup() {
        setups += 1
    }

    func activateCopy() {
        copies += 1
    }

    func activateClose() {
        closes += 1
    }

    func activateUpdate() {
        updates += 1
    }
}
