import SoraKeystore
import SoraFoundation

final class CheckPincodeViewFactory {
    static func createView(
        moduleOutput: CheckPincodeModuleOutput
    ) -> PinSetupViewProtocol {
        let interactor = LocalAuthInteractor(
            secretManager: KeychainManager.shared(with: .userInteractive),
            settingsManager: SettingsManager.shared,
            biometryAuth: BiometryAuth(),
            locale: LocalizationManager.shared.selectedLocale,
            attemptLimiter: PinAttemptLimiter.shared
        )
        let presenter = CheckPincodePresenter(
            interactor: interactor,
            moduleOutput: moduleOutput
        )

        let pinVerifyView = CheckPincodeViewController(
            presenter: presenter,
            localizationManager: LocalizationManager.shared
        )

        return pinVerifyView
    }
}
