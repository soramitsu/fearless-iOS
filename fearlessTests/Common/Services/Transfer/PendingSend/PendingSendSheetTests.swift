import SoraFoundation
import UIKit
import XCTest
@testable import fearless

/// Closing the "status is unknown" sheet must not leave an idle confirm button behind.
@MainActor
final class PendingSendSheetTests: XCTestCase {
    private let unknown = PendingSendError.outcomeUnknown(hash: "0x" + String(repeating: "5a", count: 32))
    private let locale = Locale(identifier: "en")
    private var window: UIWindow?

    override func tearDown() async throws {
        await MainActor.run {
            CovDFixtures.tearDown(window)
            window = nil
        }
        try await super.tearDown()
    }

    func testClosingAnUnknownOutcomeLeavesAPushedConfirmation() async throws {
        let root = UIViewController()
        let confirmation = Confirmation()
        let navigation = UINavigationController()
        navigation.viewControllers = [root, UIViewController(), confirmation]
        window = try CovDFixtures.host(navigation)

        XCTAssertTrue(Presenter().presentPendingSend(unknown, from: confirmation, locale: locale))
        try await closeSheet(over: confirmation)

        await eventually("the confirmation is left") { navigation.viewControllers == [root] }
    }

    func testClosingAnUnknownOutcomeDismissesAModalConfirmation() async throws {
        let root = UIViewController()
        let confirmation = Confirmation()
        window = try CovDFixtures.host(root)
        let navigation = UINavigationController(rootViewController: confirmation)
        root.present(navigation, animated: false)

        XCTAssertTrue(Presenter().presentPendingSend(unknown, from: confirmation, locale: locale))
        try await closeSheet(over: confirmation)

        await eventually("the flow is dismissed") { root.presentedViewController == nil }
    }

    /// The lock screen dismisses the sheet and shows the PIN. The confirmation goes; the PIN stays.
    func testTheLockScreenLeavesAPushedConfirmationAndStays() async throws {
        let root = UIViewController()
        let confirmation = Confirmation()
        let navigation = UINavigationController()
        navigation.viewControllers = [root, confirmation]
        window = try CovDFixtures.host(navigation)
        XCTAssertTrue(Presenter().presentPendingSend(unknown, from: confirmation, locale: locale))
        await eventually("the sheet is shown") { self.sheet(over: confirmation)?.viewIfLoaded?.window != nil }

        let pin = UIViewController()
        navigation.dismiss(animated: false) { navigation.present(pin, animated: false) }

        await eventually("the confirmation is left") { navigation.viewControllers == [root] }
        await eventually("the PIN is shown") { navigation.presentedViewController === pin }
    }

    func testClosingAHeldOperationKeepsTheConfirmation() async throws {
        let root = UIViewController()
        let confirmation = Confirmation()
        let navigation = UINavigationController()
        navigation.viewControllers = [root, confirmation]
        window = try CovDFixtures.host(navigation)

        XCTAssertTrue(Presenter().presentPendingSend(
            PendingSendError.priorSendUnresolved(canReplace: false), from: confirmation, locale: locale
        ))
        try await closeSheet(over: confirmation)

        await eventually("the sheet is gone") { navigation.presentedViewController == nil }
        XCTAssertEqual(navigation.viewControllers, [root, confirmation])
    }

    /// It sent nothing, so the screen stays; the hash can be copied, and every language has the text.
    func testAnUnverifiedEarlierTransferNamesItInEveryLanguage() {
        let hash = "0x" + String(repeating: "5a", count: 32)
        let error = PendingSendError.priorSendUnverified(hash: hash)
        XCTAssertTrue(error.provesNothingWasSent)
        XCTAssertFalse(error.walletConnectError.message.contains(hash))
        XCTAssertFalse("\(error)".contains(hash))
        let english = error.message(locale: locale)
        XCTAssertEqual(error.sheetViewModel(locale: locale).actions.count, 1)
        for language in ["en", "id", "ja", "pt-PT", "ru", "tr", "vi", "zh-Hans"] {
            let message = error.message(locale: Locale(identifier: language))
            XCTAssertTrue(message.hasSuffix("\n" + hash), language)
            if language != "en" {
                XCTAssertNotEqual(message, english, language)
                XCTAssertNotEqual(error.title(locale: Locale(identifier: language)), error.title(locale: locale), language)
            }
        }
    }

    func testOtherErrorsAreLeftToTheScreen() throws {
        let confirmation = Confirmation()
        window = try CovDFixtures.host(confirmation)

        XCTAssertFalse(Presenter().presentPendingSend(CommonError.network, from: confirmation, locale: locale))

        XCTAssertNil(confirmation.presentedViewController)
    }

    private func sheet(over controller: UIViewController) -> SheetAletViewController? {
        controller.presentedViewController as? SheetAletViewController
            ?? controller.navigationController?.presentedViewController as? SheetAletViewController
    }

    private func closeSheet(over controller: UIViewController) async throws {
        await eventually("the sheet is shown") {
            let sheet = self.sheet(over: controller)
            return sheet?.viewIfLoaded?.window != nil && sheet?.isBeingPresented == false
        }
        try XCTUnwrap(sheet(over: controller)).rootView.closeButton.sendActions(for: .touchUpInside)
    }
}

private final class Presenter: SheetAlertPresentable {}

private final class Confirmation: UIViewController, ControllerBackedProtocol {}
