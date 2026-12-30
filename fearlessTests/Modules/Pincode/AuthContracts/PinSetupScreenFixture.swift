import SoraFoundation
import SoraUI
import UIKit
import XCTest
@testable import fearless

final class PinSetupScreenFixture {
    let screen = PinSetupViewController(nib: R.nib.pinSetupViewController)
    let output = PinSetupScreenOutput()
    let navigation = PinSetupScreenNavigation()
    let locale: LocalizationManager
    private var window: UIWindow?

    init(mode: PinView.Mode = .create, cancellable: Bool = false, load: Bool = true, navigation: Bool = true) throws {
        locale = try XCTUnwrap(LocalizationManager(localization: "en"))
        screen.presenter = output
        screen.mode = mode
        screen.cancellable = cancellable
        screen.mainViewAccessibilityId = "pin-main"
        screen.inputFieldAccessibilityId = "pin-input"
        screen.keyPrefixAccessibilityId = "pin-key-"
        screen.backspaceAccessibilityId = "pin-backspace"
        screen.localizableTopTitle = LocalizableResource { "Wallet \($0.identifier)" }
        screen.localizationManager = locale
        if navigation {
            screen.navigationControlling = self.navigation
        }
        if load {
            screen.loadViewIfNeeded()
        }
    }

    deinit {
        screen.dismiss(animated: false)
        window?.isHidden = true
        window?.rootViewController = nil
    }

    func descendants<T: UIView>(_: T.Type) -> [T] {
        func visit(_ view: UIView) -> [UIView] {
            [view] + view.subviews.flatMap(visit)
        }
        return visit(screen.view).compactMap { $0 as? T }
    }

    func pin() throws -> PinView {
        try XCTUnwrap(descendants(PinView.self).first)
    }

    func bar() throws -> UINavigationBar {
        try XCTUnwrap(descendants(UINavigationBar.self).first)
    }

    func control(_ id: String) throws -> UIControl {
        try XCTUnwrap(descendants(UIControl.self).first { $0.accessibilityIdentifier == id })
    }

    func enter(_ digits: String) throws {
        for digit in digits {
            try control("pin-key-" + String(digit)).sendActions(for: .touchUpInside)
        }
    }

    func cancel() -> UIButton? {
        descendants(UIButton.self).first {
            ($0.actions(forTarget: screen, forControlEvent: .touchUpInside) ?? []).contains("actionCancel")
        }
    }

    func show() {
        let window = UIWindow(frame: UIScreen.main.bounds)
        window.rootViewController = screen
        window.makeKeyAndVisible()
        screen.view.layoutIfNeeded()
        self.window = window
    }

    var texts: [String] {
        descendants(UILabel.self).compactMap(\.text)
    }
}

final class PinSetupScreenOutput: PinSetupPresenterProtocol {
    var loads = 0
    var cancellations = 0
    var biometricRequests = 0
    var pins: [String] = []
    weak var loadedView: PinSetupViewProtocol?
    func didLoad(view: PinSetupViewProtocol) {
        loads += 1; loadedView = view
    }

    func cancel() {
        cancellations += 1
    }

    func activateBiometricAuth() {
        biometricRequests += 1
    }

    func submit(pin: String) {
        pins.append(pin)
    }
}

final class PinSetupScreenNavigation: NavigationControlling {
    var isNavigationBarHidden = false
    var changes: [(Bool, Bool)] = []
    func setNavigationBarHidden(_ hidden: Bool, animated: Bool) {
        isNavigationBarHidden = hidden
        changes.append((hidden, animated))
    }
}
