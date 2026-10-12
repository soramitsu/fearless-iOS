import Cuckoo
@testable import fearless
import SoraFoundation
import SoraKeystore
import UIKit
import XCTest

final class StartupRecoveryPresenterTests: XCTestCase {
    func testUnavailableExistingPINCannotBecomeNewPINSetup() throws {
        let keystore = MockKeystoreProtocol()
        stub(keystore) { $0.checkKey(for: KeystoreTag.pincode.rawValue).thenThrow(KeystoreError.unexpectedFail) }
        let controller = try XCTUnwrap(PinViewFactory.createPinSetupView(keystore: keystore) as? PinSetupViewController)
        XCTAssertEqual(controller.mode, .securedInput)
        verify(keystore, times(0)).addKey(any(), with: any())
    }

    func testOnboardingAfterRecoveryVerifiesTheExistingPINInsteadOfReplacingIt() throws {
        let keystore = InMemoryKeychain()
        let original = Data("existing recovery authentication".utf8)
        try keystore.saveKey(original, with: KeystoreTag.pincode.rawValue)
        let controller = try XCTUnwrap(PinViewFactory.createPinSetupView(keystore: keystore) as? PinSetupViewController)
        XCTAssertEqual(controller.mode, .securedInput)
        XCTAssertEqual(try keystore.fetchKey(for: KeystoreTag.pincode.rawValue), original)
        try keystore.deleteKeyIfExists(for: KeystoreTag.pincode.rawValue)
        let freshController = try XCTUnwrap(PinViewFactory.createPinSetupView(keystore: keystore) as? PinSetupViewController)
        XCTAssertEqual(freshController.mode, .create)
    }

    func testMinimalRecoveryInteractorOnlyRetriesWithoutDeletingAnything() {
        let interactor = RecoveryRetryOnlyInteractor()
        interactor.recover(.restoreWalletAccess)
        XCTAssertEqual(interactor.requestedMigrations, [true])
    }

    func testEveryFailureOffersRetryEmergencyAccessAndPreviousDataWithoutWalletDetails() {
        for phase in [
            RootSetupPhase.languageMigration,
            .userStorageMigration,
            .substrateMigration,
            .substratePreflight,
            .selectedWalletOpening
        ] {
            let model = StartupRecoveryViewModel(
                failure: .init(
                    phase: phase,
                    incidentCode: .walletRecordRejected,
                    elapsedTime: 1,
                    recoveryAction: .retry
                ),
                consecutiveFailures: 1
            )
            XCTAssertTrue(model.actions.contains(.retry))
            XCTAssertTrue(model.actions.contains(.emergencyExport))
            XCTAssertTrue(model.actions.contains(.previousData))
            XCTAssertEqual(model.incidentCode, "WALLET_RECORD_REJECTED")
            XCTAssertFalse(model.message.contains("install the latest"))
        }
    }

    func testTransientNetworkFailureEscalatesOnlyAfterSecondAttempt() {
        let failure = RootSetupFailure(
            phase: .substratePreflight,
            incidentCode: .substratePreflightFailed,
            elapsedTime: 2,
            recoveryAction: .retry
        )
        XCTAssertFalse(StartupRecoveryViewModel(failure: failure, consecutiveFailures: 1).actions
            .contains(.freshNetworkData))
        XCTAssertTrue(StartupRecoveryViewModel(failure: failure, consecutiveFailures: 2).actions
            .contains(.freshNetworkData))
        let known = RootSetupFailure(
            phase: .substrateMigration,
            incidentCode: .substrateCompatibilityMissing,
            elapsedTime: 0,
            recoveryAction: .continueWithFreshNetworkData
        )
        XCTAssertTrue(StartupRecoveryViewModel(failure: known, consecutiveFailures: 1).actions
            .contains(.freshNetworkData))
    }

    func testLanguageAndWalletFailureEscalationAndHelpContainOnlyIncident() throws {
        let failure = RootSetupFailure(
            phase: .languageMigration,
            incidentCode: .languageMigrationFailed,
            elapsedTime: 0,
            recoveryAction: .retry
        )
        let model = StartupRecoveryViewModel(failure: failure, consecutiveFailures: 2)
        XCTAssertTrue(model.actions.contains(.continueInEnglish))
        let components = try XCTUnwrap(URLComponents(url: XCTUnwrap(model.helpURL), resolvingAgainstBaseURL: false))
        XCTAssertEqual(components.queryItems, [URLQueryItem(name: "body", value: "LANGUAGE_MIGRATION_FAILED")])
        let wallet = RootSetupFailure(
            phase: .userStorageMigration,
            incidentCode: .userStorageMigrationFailed,
            elapsedTime: 0,
            recoveryAction: .retry
        )
        XCTAssertTrue(StartupRecoveryViewModel(failure: wallet, consecutiveFailures: 2).actions
            .contains(.restoreWalletAccess))
    }

    func testRecoveryStringsExistInEveryShippedLocaleAndAvoidDestructiveAdvice() {
        let keys = [
            "title",
            "network_message",
            "wallet_message",
            "free_storage",
            "retry",
            "fresh_network",
            "restore_access",
            "english",
            "export",
            "previous_data",
            "help",
            "authenticate",
            "read_failed",
            "close",
            "share",
            "export_warning",
            "locked",
            "restore_access_warning",
            "continue",
            "advanced",
            "archive_message",
            "no_archives",
            "checking",
            "wallet_data",
            "network_data",
            "restore",
            "not_ready",
            "restore_warning",
            "restore_queued"
        ]
        for locale in ["en", "id", "ja", "pt", "pt-PT", "ru", "tr", "vi", "zh-Hans"] {
            for key in keys {
                let text = RecoveryText.string(key, locale: locale)
                XCTAssertNotEqual(text, "recovery." + key, "\(locale):\(key)")
                for forbidden in ["reinstall", "re-install", "install the latest", "delete the app", "update the app"] {
                    XCTAssertFalse(text.lowercased().contains(forbidden))
                }
            }
        }
    }

    @MainActor
    func testSuccessfulRecoveryResumesStartupAndReadableWalletImportDoesNotSetAside() {
        let wireframe = RecoveryRecordingWireframe()
        let interactor = RecoveryRecordingInteractor()
        let presenter = RootPresenter(
            localizationManager: LocalizationManager.shared,
            startViewHelper: RecoveryStartViewHelper()
        )
        presenter.wireframe = wireframe
        presenter.interactor = interactor
        presenter.window = UIWindow()
        presenter.recoverAfterFailure(.freshNetworkData, phase: .substratePreflight)
        XCTAssertEqual(interactor.actions, [.freshNetworkData])
        presenter.didUpdateSetup(.ready)
        XCTAssertEqual(wireframe.mainCount, 1)
        presenter.recoverAfterFailure(.restoreWalletAccess, phase: .selectedWalletOpening)
        XCTAssertEqual(wireframe.mainCount, 2)
        XCTAssertEqual(interactor.actions, [.freshNetworkData], "Readable wallet rows must not be set aside for import")
    }

    @MainActor
    func testEmergencyPreviewClearsMaterialAndShareActionBeforeAppSnapshot() throws {
        let record = EmergencyWalletMaterial.Record(
            tag: "historical-entropy",
            bytesBase64: Data([1, 2, 3]).base64EncodedString()
        )
        let controller = EmergencyWalletMaterialViewController(material: .init(records: [record], unreadableTags: []))
        controller.loadViewIfNeeded()
        let text = try XCTUnwrap(controller.view.subviews.compactMap { $0 as? UITextView }.first)
        XCTAssertTrue(text.text.contains("historical-entropy"))
        XCTAssertNotNil(controller.navigationItem.rightBarButtonItem)
        NotificationCenter.default.post(name: UIApplication.willResignActiveNotification, object: nil)
        XCTAssertFalse(text.text.contains("historical-entropy"))
        XCTAssertNil(controller.navigationItem.rightBarButtonItem)
    }

    @MainActor
    func testRecoveryActionsRemainReachableWithAccessibilityTextInSmallSceneWindow() throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 320, height: 568)
        let failure = RootSetupFailure(
            phase: .substrateMigration,
            incidentCode: .substrateMigrationFailed,
            elapsedTime: 0,
            recoveryAction: .retry
        )
        let model = StartupRecoveryViewModel(failure: failure, consecutiveFailures: 2)
        let controller = StartupRecoveryViewController(model: model, handler: { _ in })
        window.rootViewController = controller
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        if #available(iOS 17.0, *) {
            controller.traitOverrides.preferredContentSizeCategory = .accessibilityExtraExtraExtraLarge
        }
        controller.view.layoutIfNeeded()
        let layout = try XCTUnwrap(controller.view as? StartupRecoveryViewLayout)
        let buttons = layout.stack.arrangedSubviews.compactMap { $0 as? UIButton }
        XCTAssertEqual(buttons.count, model.actions.count)
        for button in buttons {
            XCTAssertGreaterThanOrEqual(button.bounds.height, 48)
            XCTAssertGreaterThan(button.bounds.width, 200)
            XCTAssertFalse(button.isHidden)
            let titleHeight = button.titleLabel?.sizeThatFits(CGSize(
                width: button.bounds.width,
                height: .greatestFiniteMagnitude
            )).height ?? 0
            XCTAssertGreaterThanOrEqual(
                button.bounds.height,
                ceil(titleHeight),
                "The action title must fit at accessibility text sizes"
            )
        }
        let image = UIGraphicsImageRenderer(bounds: controller.view.bounds).image { _ in
            controller.view.drawHierarchy(in: controller.view.bounds, afterScreenUpdates: true)
        }
        let attachment = XCTAttachment(image: image)
        attachment.name = "recovery-320pt-maximum-text"
        attachment.lifetime = .keepAlways
        add(attachment)
        let scroll = try XCTUnwrap(layout.subviews.compactMap { $0 as? UIScrollView }.first)
        for button in buttons {
            scroll.scrollRectToVisible(button.convert(button.bounds, to: scroll), animated: false)
            layout.layoutIfNeeded()
            let center = button.convert(CGPoint(x: button.bounds.midX, y: button.bounds.midY), to: window)
            let target = window.hitTest(center, with: nil)
            XCTAssertTrue(target === button || target?.isDescendant(of: button) == true)
        }
        let actionsImage = UIGraphicsImageRenderer(bounds: controller.view.bounds).image { _ in
            controller.view.drawHierarchy(in: controller.view.bounds, afterScreenUpdates: true)
        }
        let actionsAttachment = XCTAttachment(image: actionsImage)
        actionsAttachment.name = "recovery-actions-320pt-maximum-text"
        actionsAttachment.lifetime = .keepAlways
        add(actionsAttachment)
    }
}

private struct RecoveryStartViewHelper: StartViewHelperProtocol {
    func startView(onboardingConfig _: OnboardingConfigWrapper?) throws -> StartView {
        .login
    }
}

private final class RecoveryRecordingInteractor: RootInteractorInputProtocol {
    var actions: [StartupRecoveryViewModel.Action] = []
    func recover(_ action: StartupRecoveryViewModel.Action) {
        actions.append(action)
    }

    func setup(runMigrations _: Bool) {}
    func fetchOnboardingConfig() async throws -> OnboardingConfigWrapper? {
        nil
    }
}

private final class RecoveryRecordingWireframe: RootWireframeProtocol {
    var mainCount = 0
    func showSplash(splashView _: ControllerBackedProtocol?, on _: UIWindow) {}
    func showLocalAuthentication(on _: UIWindow) {}
    func showMain(on _: UIWindow) {
        mainCount += 1
    }

    func showPincodeSetup(on _: UIWindow) {}
    func showBroken(on _: UIWindow) {}
    func showOnboarding(on _: UIWindow, with _: OnboardingConfigWrapper) {}
}

private final class RecoveryRetryOnlyInteractor: RootInteractorInputProtocol {
    var requestedMigrations: [Bool] = []
    func setup(runMigrations: Bool) {
        requestedMigrations.append(runMigrations)
    }

    func fetchOnboardingConfig() async throws -> OnboardingConfigWrapper? {
        nil
    }
}
