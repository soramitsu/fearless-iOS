import Foundation
import SoraFoundation
import SoraKeystore

class PinViewFactory: PinViewFactoryProtocol {
    static func createPinSetupView() -> PinSetupViewProtocol? {
        createPinSetupView(keystore: Keychain())
    }

    static func createPinSetupView(
        keystore: KeystoreProtocol,
        backupWallet: MetaAccountModel? = nil
    ) -> PinSetupViewProtocol? {
        let wireframe = PinSetupWireframe(backupWallet: backupWallet)
        // Recovery can reach onboarding while the existing PIN still protects
        // retained records and keys. Importing must never replace that PIN.
        // An inaccessible keychain also cannot authorize creating a new PIN.
        guard (try? keystore.checkKey(for: KeystoreTag.pincode.rawValue)) == false else {
            return createSecuredPinView(wireframe: wireframe)
        }
        let pinSetupView = PinSetupViewController(nib: R.nib.pinSetupViewController)

        pinSetupView.mode = .create

        pinSetupView.localizableTopTitle = LocalizableResource { locale in
            R.string.localizable.pincodeSetupTopTitle(preferredLanguages: locale.rLanguages)
        }
        let interactor = PinSetupInteractor(
            secretManager: KeychainManager.shared(with: .userInteractive),
            settingsManager: SettingsManager.shared,
            biometryAuth: BiometryAuth(),
            locale: LocalizationManager.shared.selectedLocale
        )
        let presenter = PinSetupPresenter(
            interactor: interactor,
            wireframe: wireframe
        )

        pinSetupView.presenter = presenter
        interactor.presenter = presenter

        pinSetupView.localizationManager = LocalizationManager.shared

        return pinSetupView
    }

    static func createPinChangeView() -> PinSetupViewProtocol? {
        let pinChangeView = PinSetupViewController(nib: R.nib.pinSetupViewController)

        pinChangeView.mode = .create

        pinChangeView.localizableTopTitle = LocalizableResource { locale in
            R.string.localizable.profilePincodeChangeTitle(preferredLanguages: locale.rLanguages)
        }

        let interactor = PinChangeInteractor(secretManager: KeychainManager.shared(with: .userInteractive))
        let wireframe = PinChangeWireframe(localizationManager: LocalizationManager.shared)
        let presenter = PinSetupPresenter(
            interactor: interactor,
            wireframe: wireframe
        )

        pinChangeView.presenter = presenter
        interactor.presenter = presenter

        pinChangeView.localizationManager = LocalizationManager.shared

        return pinChangeView
    }

    static func createSecuredPinView() -> PinSetupViewProtocol? {
        createSecuredPinView(wireframe: PinSetupWireframe())
    }

    private static func createSecuredPinView(wireframe: PinSetupWireframe) -> PinSetupViewProtocol? {
        let pinVerifyView = PinSetupViewController(nib: R.nib.pinSetupViewController)

        pinVerifyView.modalPresentationStyle = .fullScreen

        pinVerifyView.mode = .securedInput

        let interactor = LocalAuthInteractor(
            secretManager: KeychainManager.shared(with: .userInteractive),
            settingsManager: SettingsManager.shared,
            biometryAuth: BiometryAuth(),
            locale: LocalizationManager.shared.selectedLocale
        )
        let presenter = LocalAuthPresenter(
            wireframe: wireframe,
            interactor: interactor
        )

        pinVerifyView.presenter = presenter
        pinVerifyView.localizationManager = LocalizationManager.shared

        return pinVerifyView
    }

    static func createScreenAuthorizationView(
        with wireframe: ScreenAuthorizationWireframeProtocol,
        cancellable: Bool
    ) -> PinSetupViewProtocol? {
        let interactor = LocalAuthInteractor(
            secretManager: KeychainManager.shared(with: .userInteractive),
            settingsManager: SettingsManager.shared,
            biometryAuth: BiometryAuth(),
            locale: LocalizationManager.shared.selectedLocale
        )
        return createScreenAuthorizationView(
            with: wireframe,
            cancellable: cancellable,
            interactor: interactor,
            localizationManager: LocalizationManager.shared
        )
    }

    static func createScreenAuthorizationView(
        with wireframe: ScreenAuthorizationWireframeProtocol,
        cancellable: Bool,
        interactor: LocalAuthInteractorInputProtocol,
        localizationManager: LocalizationManagerProtocol
    ) -> PinSetupViewProtocol? {
        let pinVerifyView = PinSetupViewController(nib: R.nib.pinSetupViewController)
        pinVerifyView.cancellable = cancellable
        pinVerifyView.mode = .securedInput
        pinVerifyView.presenter = ScreenAuthorizationPresenter(wireframe: wireframe, interactor: interactor)
        pinVerifyView.localizationManager = localizationManager
        return pinVerifyView
    }

    static func createPinCheckView() -> PinSetupViewProtocol? {
        let pinVerifyView = PinSetupViewController(nib: R.nib.pinSetupViewController)
        let wireframe = CheckPincodeWireframe()

        pinVerifyView.modalPresentationStyle = .fullScreen

        pinVerifyView.mode = .securedInput

        let interactor = LocalAuthInteractor(
            secretManager: KeychainManager.shared(with: .userInteractive),
            settingsManager: SettingsManager.shared,
            biometryAuth: BiometryAuth(),
            locale: LocalizationManager.shared.selectedLocale
        )
        let presenter = LocalAuthPresenter(
            wireframe: wireframe,
            interactor: interactor
        )

        pinVerifyView.presenter = presenter
        pinVerifyView.localizationManager = LocalizationManager.shared

        return pinVerifyView
    }
}
