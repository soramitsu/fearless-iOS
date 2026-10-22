@testable import fearless
import SoraFoundation
import SoraKeystore
import SoraUI
import UIKit
import XCTest

/// Test doubles shared by the retry delay tests. No device Keychain or LAContext is used.
private enum RetryDelayDoubles {
    final class Clock {
        var wall: TimeInterval = 1_800_000_000
        var boot: TimeInterval = 50000

        var clock: PinAttemptClock {
            PinAttemptClock(wallClock: { self.wall }, sinceBoot: { self.boot })
        }

        func pass(_ seconds: TimeInterval) {
            wall += seconds
            boot += seconds
        }
    }

    final class Secrets: SecretStoreManagerProtocol {
        var loads: [(DispatchQueue, (SecretDataRepresentable?) -> Void)] = []

        func loadSecret(
            for identifier: String,
            completionQueue: DispatchQueue,
            completionBlock: @escaping (SecretDataRepresentable?) -> Void
        ) {
            XCTAssertEqual(identifier, KeystoreTag.pincode.rawValue)
            loads.append((completionQueue, completionBlock))
        }

        func answer(_ index: Int, _ pin: String?) {
            let (queue, completion) = loads[index]
            queue.async { completion(pin) }
        }

        func saveSecret(_: SecretDataRepresentable, for _: String, completionQueue _: DispatchQueue, completionBlock _: @escaping (Bool) -> Void) {
            XCTFail("Authentication must not save a secret")
        }

        func removeSecret(for _: String, completionQueue _: DispatchQueue, completionBlock _: @escaping (Bool) -> Void) {
            XCTFail("Authentication must not remove a secret")
        }

        func checkSecret(for _: String, completionQueue _: DispatchQueue, completionBlock: @escaping (Bool) -> Void) {
            completionBlock(true)
        }

        func checkSecret(for _: String) -> Bool { true }
    }

    final class Biometry: BiometryAuthProtocol {
        var availableBiometryType = AvailableBiometryType.faceId
        var replies: [(DispatchQueue, (Bool) -> Void)] = []
        var cancellations = 0

        func cancelAuthentication() { cancellations += 1 }

        func authenticate(localizedReason _: String, completionQueue: DispatchQueue, completionBlock: @escaping (Bool) -> Void) {
            replies.append((completionQueue, completionBlock))
        }

        func answer(_ index: Int, _ result: Bool) {
            let (queue, completion) = replies[index]
            queue.async { completion(result) }
        }
    }

    final class Output: LocalAuthInteractorOutputProtocol {
        var completions = 0
        var wrongPins = 0
        var retryDelays: [TimeInterval] = []

        func didEnterWrongPincode() { wrongPins += 1 }
        func didReceiveRetryDelay(_ remaining: TimeInterval) {
            XCTAssertTrue(Thread.isMainThread)
            retryDelays.append(remaining)
        }

        func didChangeState(to _: LocalAuthInteractor.LocalAuthState) {}
        func didCompleteAuth() { completions += 1 }
        func didUnexpectedFail() { XCTFail("Unexpected authentication failure") }
    }

    final class View: UIViewController, PinSetupViewProtocol {
        var wrongPins = 0
        var retryDelays: [TimeInterval] = []

        func didRequestBiometryUsage(biometryType _: AvailableBiometryType, completionBlock _: @escaping (Bool) -> Void) {}
        func didChangeAccessoryState(enabled _: Bool, availableBiometryType _: AvailableBiometryType) {}
        func didFailSavingPin() {}
        func didReceiveWrongPincode() { wrongPins += 1 }
        func didReceiveRetryDelay(_ remaining: TimeInterval) { retryDelays.append(remaining) }
    }

    @MainActor
    static func settle() async throws {
        try await Task.sleep(nanoseconds: 100_000_000)
    }

    @MainActor
    static func descendants(_ view: UIView) -> [UIView] {
        [view] + view.subviews.flatMap(descendants)
    }

    @MainActor
    static func waitUntil(_ description: String, _ condition: () -> Bool) async throws {
        for _ in 0 ..< 100 {
            if condition() { return }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        XCTFail(description)
    }
}

/// The PIN check every lock and authorization screen uses.
@MainActor
final class LocalAuthRetryDelayTests: XCTestCase {
    private typealias Doubles = RetryDelayDoubles

    @MainActor
    private final class Fixture {
        let secrets = Doubles.Secrets()
        let settings = InMemorySettingsManager()
        let biometry = Doubles.Biometry()
        let clock: Doubles.Clock
        let limiter: PinAttemptLimiter
        let interactor: LocalAuthInteractor

        init(biometric: Bool = false, keystore: KeystoreProtocol = InMemoryKeychain(), clock: Doubles.Clock = .init()) {
            self.clock = clock
            settings.biometryEnabled = biometric
            limiter = PinAttemptLimiter(keystore: keystore, clock: clock.clock)
            interactor = LocalAuthInteractor(
                secretManager: secrets,
                settingsManager: settings,
                biometryAuth: biometry,
                locale: Locale(identifier: "en"),
                attemptLimiter: limiter
            )
        }

        func enterWrongPins(_ count: Int) async throws {
            for _ in 0 ..< count {
                let index = secrets.loads.count
                interactor.process(pin: "000000")
                XCTAssertEqual(secrets.loads.count, index + 1)
                secrets.answer(index, "123456")
                try await Doubles.settle()
            }
        }
    }

    func testFifthWrongPinPausesChecksUntilTheDelayEnds() async throws {
        let fixture = Fixture()
        let output = Doubles.Output()
        fixture.interactor.startAuth(with: output)
        try await Doubles.settle()
        XCTAssertTrue(output.retryDelays.isEmpty)
        try await fixture.enterWrongPins(4)
        XCTAssertTrue(output.retryDelays.isEmpty, "Four wrong PINs do not delay the next attempt")
        try await fixture.enterWrongPins(1)
        XCTAssertEqual(output.wrongPins, 5)
        XCTAssertEqual(output.retryDelays, [30])

        fixture.interactor.process(pin: "123456")
        try await Doubles.settle()
        XCTAssertEqual(fixture.secrets.loads.count, 5, "No PIN is read during the delay, not even the right one")
        XCTAssertEqual(output.retryDelays, [30, 30])
        XCTAssertEqual(output.completions, 0)
        XCTAssertEqual(fixture.interactor.state, .waitingPincode)

        fixture.clock.pass(30)
        fixture.interactor.process(pin: "123456")
        XCTAssertEqual(fixture.secrets.loads.count, 6)
        fixture.secrets.answer(5, "123456")
        try await Doubles.settle()
        XCTAssertEqual(output.completions, 1)
        XCTAssertEqual(fixture.limiter.remainingDelay(), 0)
        XCTAssertEqual(fixture.limiter.registerFailure(), 0, "The right PIN cleared the count")
    }

    func testBiometricsStayUsableDuringADelayAndClearTheCount() async throws {
        let fixture = Fixture(biometric: true)
        for _ in 1 ... 6 { fixture.limiter.registerFailure() }
        let output = Doubles.Output()
        fixture.interactor.startAuth(with: output)
        try await Doubles.settle()
        XCTAssertEqual(output.retryDelays, [60], "An opening screen shows the running delay")
        XCTAssertEqual(fixture.biometry.replies.count, 1, "Biometrics are offered during the delay")
        let cancellations = fixture.biometry.cancellations
        fixture.interactor.process(pin: "123456")
        try await Doubles.settle()
        XCTAssertTrue(fixture.secrets.loads.isEmpty)
        XCTAssertEqual(fixture.biometry.cancellations, cancellations, "A refused PIN leaves the biometric prompt running")
        fixture.biometry.answer(0, true)
        try await Doubles.settle()
        XCTAssertEqual(output.completions, 1)
        XCTAssertEqual(fixture.limiter.remainingDelay(), 0)
    }

    func testDelayFromBeforeARestartIsShownWhenTheNextScreenOpens() async throws {
        let keystore = InMemoryKeychain()
        let clock = Doubles.Clock()
        let beforeRestart = Fixture(keystore: keystore, clock: clock)
        for _ in 1 ... 5 { beforeRestart.limiter.registerFailure() }
        clock.pass(10)

        let afterRestart = Fixture(keystore: keystore, clock: clock)
        let output = Doubles.Output()
        afterRestart.interactor.startAuth(with: output)
        try await Doubles.settle()
        XCTAssertEqual(output.retryDelays, [20])
        afterRestart.interactor.process(pin: "123456")
        try await Doubles.settle()
        XCTAssertTrue(afterRestart.secrets.loads.isEmpty)
    }

    func testUnreadableStoredPinIsNotCountedAsAGuess() async throws {
        let fixture = Fixture()
        let output = Doubles.Output()
        fixture.interactor.startAuth(with: output)
        for index in 0 ..< 8 {
            fixture.interactor.process(pin: "123456")
            fixture.secrets.answer(index, nil)
            try await Doubles.settle()
        }
        XCTAssertEqual(output.wrongPins, 8)
        XCTAssertTrue(output.retryDelays.isEmpty)
        XCTAssertEqual(fixture.limiter.remainingDelay(), 0)
    }

    func testEveryPinScreenSharesOneCount() async throws {
        let fixture = Fixture()
        let lockOutput = Doubles.Output()
        fixture.interactor.startAuth(with: lockOutput)
        try await fixture.enterWrongPins(3)

        let exportSecrets = Doubles.Secrets()
        let export = LocalAuthInteractor(
            secretManager: exportSecrets,
            settingsManager: fixture.settings,
            biometryAuth: Doubles.Biometry(),
            locale: Locale(identifier: "en"),
            attemptLimiter: fixture.limiter
        )
        let exportOutput = Doubles.Output()
        export.startAuth(with: exportOutput)
        for index in 0 ..< 2 {
            export.process(pin: "111111")
            exportSecrets.answer(index, "123456")
            try await Doubles.settle()
        }
        XCTAssertEqual(exportOutput.retryDelays, [30], "The fifth wrong PIN overall starts the delay")
        fixture.interactor.process(pin: "123456")
        try await Doubles.settle()
        XCTAssertEqual(fixture.secrets.loads.count, 3, "The other screen is paused too")
        XCTAssertEqual(lockOutput.retryDelays, [30])
    }

    func testLockLogoutAndAuthorizationPresentersShowTheDelay() async throws {
        final class MainWireframe: PinSetupWireframeProtocol {
            func showMain(from _: PinSetupViewProtocol?) {}
            func showSignup(from _: PinSetupViewProtocol?) {}
        }
        final class CheckOutput: CheckPincodeModuleOutput {
            func didCheck() {}
            func close(view _: ControllerBackedProtocol?) {}
        }
        final class Completion: ScreenAuthorizationWireframeProtocol {
            func showAuthorizationCompletion(with _: Bool) {}
        }

        let lock = Fixture()
        for _ in 1 ... 5 { lock.limiter.registerFailure() }
        let lockView = Doubles.View()
        let lockPresenter = LocalAuthPresenter(wireframe: MainWireframe(), interactor: lock.interactor)
        lockPresenter.didLoad(view: lockView)

        let logout = Fixture()
        for _ in 1 ... 6 { logout.limiter.registerFailure() }
        let logoutView = Doubles.View()
        let logoutPresenter = CheckPincodePresenter(interactor: logout.interactor, moduleOutput: CheckOutput())
        logoutPresenter.didLoad(view: logoutView)

        let export = Fixture()
        for _ in 1 ... 7 { export.limiter.registerFailure() }
        let exportView = Doubles.View()
        let exportPresenter = ScreenAuthorizationPresenter(wireframe: Completion(), interactor: export.interactor)
        exportPresenter.didLoad(view: exportView)

        try await Doubles.settle()
        XCTAssertEqual(lockView.retryDelays, [30])
        XCTAssertEqual(logoutView.retryDelays, [60])
        XCTAssertEqual(exportView.retryDelays, [120])
    }
}

/// The two PIN screens: the message, the paused keys and the biometric key.
@MainActor
final class PinRetryDelayViewTests: XCTestCase {
    private typealias Doubles = RetryDelayDoubles

    private final class Presenter: PinSetupPresenterProtocol {
        var pins: [String] = []
        var biometrics = 0
        func didLoad(view _: PinSetupViewProtocol) {}
        func cancel() {}
        func activateBiometricAuth() { biometrics += 1 }
        func submit(pin: String) { pins.append(pin) }
    }

    @MainActor
    private struct Keys {
        let digits: [RoundedButton]
        let backspace: RoundedButton
        let biometric: RoundedButton

        init(in view: UIView) throws {
            let keys = Doubles.descendants(view).compactMap { $0 as? RoundedButton }
            let backspaceKey = try XCTUnwrap(keys.first { $0.accessibilityIdentifier == "BackspaceAccessibilityId" })
            digits = keys.filter { Int($0.imageWithTitleView?.title ?? "") != nil }
            backspace = backspaceKey
            biometric = try XCTUnwrap(keys.first { ($0.imageWithTitleView?.title ?? "").isEmpty && $0 !== backspaceKey })
        }
    }

    private static let languages = ["en", "id", "ja", "pt-PT", "ru", "tr", "vi", "zh-Hans"]

    private func scene() throws -> UIWindowScene {
        try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
    }

    private func showSecuredPin(
        language: String,
        category: UIContentSizeCategory = .large
    ) throws -> (controller: PinSetupViewController, presenter: Presenter, window: UIWindow) {
        let presenter = Presenter()
        let controller = PinSetupViewController(nib: R.nib.pinSetupViewController)
        controller.presenter = presenter
        controller.localizationManager = try XCTUnwrap(LocalizationManager(localization: language))
        controller.mode = .securedInput
        controller.cancellable = true
        let window = UIWindow(windowScene: try scene())
        window.frame = CGRect(x: 0, y: 0, width: 320, height: 568)
        window.overrideUserInterfaceStyle = .dark
        if #available(iOS 17.0, *) { window.traitOverrides.preferredContentSizeCategory = category }
        window.rootViewController = controller
        controller.loadViewIfNeeded()
        window.makeKeyAndVisible()
        window.layoutIfNeeded()
        controller.didChangeAccessoryState(enabled: true, availableBiometryType: .faceId)
        window.layoutIfNeeded()
        return (controller, presenter, window)
    }

    private func delayLabel(in view: UIView) throws -> UILabel {
        try XCTUnwrap(Doubles.descendants(view).compactMap { $0 as? UILabel }.first { $0.accessibilityIdentifier == "PinRetryDelay" })
    }

    private func capture(_ window: UIWindow, name: String) {
        let image = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in
            XCTAssertTrue(window.drawHierarchy(in: window.bounds, afterScreenUpdates: true))
        }
        let attachment = XCTAttachment(image: image)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func testDelayMessageIsTranslatedForEveryShippedLanguage() throws {
        let bundle = Bundle(for: PinSetupViewController.self)
        let missing = "<missing>"
        func format(_ language: String) throws -> String {
            let path = try XCTUnwrap(bundle.path(forResource: language, ofType: "lproj"), language)
            let table = try XCTUnwrap(Bundle(path: path), language)
            return table.localizedString(forKey: "pincode.retry.delay", value: missing, table: "Localizable")
        }
        let english = try format("en")
        for language in Self.languages {
            let text = try format(language)
            XCTAssertNotEqual(text, missing, language)
            XCTAssertEqual(text.components(separatedBy: "%@").count, 2, language)
            if language != "en" { XCTAssertNotEqual(text, english, "\(language) must not fall back to English") }

            let shown = try showSecuredPin(language: language, category: .accessibilityExtraExtraExtraLarge)
            defer { shown.window.isHidden = true; shown.window.rootViewController = nil }
            shown.controller.didReceiveRetryDelay(300)
            shown.window.layoutIfNeeded()
            let label = try delayLabel(in: shown.controller.view)
            let locale = try XCTUnwrap(LocalizationManager(localization: language)).selectedLocale
            XCTAssertFalse(label.isHidden, language)
            XCTAssertEqual(label.text, String(format: text, PinRetryCountdown.format(seconds: 300, style: .positional, locale: locale)), language)
            XCTAssertEqual(label.accessibilityLabel, String(format: text, PinRetryCountdown.format(seconds: 300, style: .full, locale: locale)), language)
            let fitting = label.sizeThatFits(CGSize(width: label.bounds.width, height: .greatestFiniteMagnitude))
            XCTAssertLessThanOrEqual(fitting.height, label.bounds.height + 1, "The whole message is visible in \(language)")
            capture(shown.window, name: "pin-retry-delay-\(language)-AX5")
        }
    }

    func testDelayPausesDigitsButKeepsTheBiometricKeyUntilItEnds() async throws {
        let shown = try showSecuredPin(language: "en")
        defer { shown.window.isHidden = true; shown.window.rootViewController = nil }
        let keys = try Keys(in: shown.controller.view)
        XCTAssertEqual(keys.digits.count, 10)
        let pinView = try XCTUnwrap(Doubles.descendants(shown.controller.view).compactMap { $0 as? PinView }.first)
        keys.digits[1].sendActions(for: .touchUpInside)
        XCTAssertFalse(pinView.activeFieldsView.isEmpty)

        shown.controller.didReceiveRetryDelay(0.8)
        XCTAssertTrue(pinView.activeFieldsView.isEmpty, "Digits typed before the delay are cleared")
        XCTAssertTrue(keys.digits.allSatisfy { !$0.isEnabled })
        XCTAssertFalse(keys.backspace.isEnabled)
        XCTAssertTrue(keys.biometric.isEnabled)
        keys.biometric.sendActions(for: .touchUpInside)
        XCTAssertEqual(shown.presenter.biometrics, 1)
        XCTAssertFalse(try delayLabel(in: shown.controller.view).isHidden)
        capture(shown.window, name: "pin-retry-delay-paused-keys")

        try await Doubles.waitUntil("The keys come back when the delay ends") { keys.digits.allSatisfy(\.isEnabled) }
        XCTAssertTrue(keys.backspace.isEnabled)
        XCTAssertTrue(try delayLabel(in: shown.controller.view).isHidden)
        keys.digits[2].sendActions(for: .touchUpInside)
        XCTAssertFalse(pinView.activeFieldsView.isEmpty)
    }

    func testLogoutPinCheckShowsTheDelayAndKeepsBiometrics() throws {
        for (language, size) in [("ja", CGSize(width: 390, height: 844)), ("ru", CGSize(width: 320, height: 568))] {
            let presenter = Presenter()
            let localization = try XCTUnwrap(LocalizationManager(localization: language))
            let controller = CheckPincodeViewController(presenter: presenter, localizationManager: localization)
            let window = UIWindow(windowScene: try scene())
            window.frame = CGRect(origin: .zero, size: size)
            defer { window.isHidden = true; window.rootViewController = nil }
            window.rootViewController = controller
            window.makeKeyAndVisible()
            controller.didChangeAccessoryState(enabled: true, availableBiometryType: .touchId)
            window.layoutIfNeeded()
            let root = controller.rootView
            let keypadFrame = root.pinView.frame

            controller.didReceiveRetryDelay(61)
            window.layoutIfNeeded()
            let label = root.retryDelayLabel
            XCTAssertFalse(label.isHidden, language)
            XCTAssertEqual(
                label.text,
                R.string.localizable.pincodeRetryDelay(
                    PinRetryCountdown.format(seconds: 61, style: .positional, locale: localization.selectedLocale),
                    preferredLanguages: localization.selectedLocale.rLanguages
                ),
                language
            )
            XCTAssertEqual(root.pinView.frame, keypadFrame, "\(language): the message moves nothing")
            let keys = try Keys(in: controller.view)
            let dots = try XCTUnwrap(root.pinView.securedCharacterFieldsView)
            let labelFrame = label.convert(label.bounds, to: root)
            let fitting = label.sizeThatFits(CGSize(width: label.bounds.width, height: .greatestFiniteMagnitude))
            XCTAssertLessThanOrEqual(fitting.height, label.bounds.height + 1, "\(language): the whole message is visible")
            XCTAssertGreaterThanOrEqual(labelFrame.minY, dots.convert(dots.bounds, to: root).maxY, "\(language): below the PIN dots")
            let topRow = keys.digits.map { $0.convert($0.bounds, to: root).minY }.min() ?? 0
            XCTAssertLessThanOrEqual(labelFrame.maxY, topRow, "\(language): above the keypad")
            XCTAssertTrue(keys.digits.allSatisfy { !$0.isEnabled })
            XCTAssertTrue(keys.biometric.isEnabled)
            for key in keys.digits + [keys.backspace, keys.biometric] {
                XCTAssertTrue(root.bounds.contains(key.convert(key.bounds, to: root)), "\(language): every key stays on screen")
            }
            capture(window, name: "pin-retry-delay-logout-check-\(language)-\(Int(size.width))")

            controller.didReceiveRetryDelay(0)
            XCTAssertTrue(label.isHidden)
            XCTAssertTrue(keys.digits.allSatisfy(\.isEnabled))
        }
    }
}

/// Emergency export asks for the same PIN through the same count.
@MainActor
final class EmergencyExportRetryDelayTests: XCTestCase {
    private typealias Doubles = RetryDelayDoubles

    private final class Host: UIViewController, ControllerBackedProtocol {}

    private final class Reader: EmergencyWalletMaterialReading {
        var readCount = 0
        func read() throws -> EmergencyWalletMaterial {
            readCount += 1
            return EmergencyWalletMaterial(records: [], unreadableTags: [])
        }
    }

    func testEmergencyExportWaitsOutTheDelayAndOpensWithTheRightPin() async throws {
        let clock = Doubles.Clock()
        let limiter = PinAttemptLimiter(keystore: InMemoryKeychain(), clock: clock.clock)
        for _ in 1 ... 5 { limiter.registerFailure() }
        let keystore = InMemoryKeychain()
        try keystore.saveKey(Data("123456".utf8), with: KeystoreTag.pincode.rawValue)
        let settings = InMemorySettingsManager()
        let localization = try XCTUnwrap(LocalizationManager(localization: "en"))
        let reader = Reader()
        var screens: [(secrets: Doubles.Secrets, controller: PinSetupViewController)] = []
        let router = RetainedDataRestoreRouter(
            keystore: keystore,
            authorizationViewFactory: { wireframe, cancellable in
                let secrets = Doubles.Secrets()
                let interactor = LocalAuthInteractor(
                    secretManager: secrets,
                    settingsManager: settings,
                    biometryAuth: Doubles.Biometry(),
                    locale: localization.selectedLocale,
                    attemptLimiter: limiter
                )
                let view = PinViewFactory.createScreenAuthorizationView(
                    with: wireframe,
                    cancellable: cancellable,
                    interactor: interactor,
                    localizationManager: localization
                )
                if let controller = view as? PinSetupViewController { screens.append((secrets, controller)) }
                return view
            },
            materialReader: { reader }
        )
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 390, height: 844)
        let host = Host()
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer {
            host.dismiss(animated: false)
            window.isHidden = true
            window.rootViewController = nil
        }

        router.showEmergencyMaterial(from: host)
        try await Doubles.waitUntil("The PIN screen opens") {
            host.presentedViewController is PinSetupViewController && host.transitionCoordinator == nil
        }
        let screen = try XCTUnwrap(screens.first)
        let label = try XCTUnwrap(
            Doubles.descendants(screen.controller.view).compactMap { $0 as? UILabel }.first { $0.accessibilityIdentifier == "PinRetryDelay" }
        )
        try await Doubles.waitUntil("The running delay is shown") { !label.isHidden }

        screen.controller.presenter.submit(pin: "123456")
        try await Doubles.settle()
        XCTAssertTrue(screen.secrets.loads.isEmpty, "No PIN is checked during the delay")
        XCTAssertEqual(reader.readCount, 0, "Nothing is read before authorization")

        clock.pass(30)
        screen.controller.presenter.submit(pin: "123456")
        XCTAssertEqual(screen.secrets.loads.count, 1)
        screen.secrets.answer(0, "123456")
        try await Doubles.waitUntil("Emergency material opens after the delay") {
            (host.presentedViewController as? UINavigationController)?.viewControllers.first is EmergencyWalletMaterialViewController
        }
        XCTAssertEqual(reader.readCount, 1)
        XCTAssertEqual(limiter.remainingDelay(), 0)
        XCTAssertEqual(screens.count, 1)
    }
}
