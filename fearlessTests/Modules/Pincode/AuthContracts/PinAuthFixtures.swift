import Foundation
import SoraKeystore
@testable import fearless

final class PinSetupFixture {
    let secrets: PinSecretProbe
    let settings: SoraKeystore.InMemorySettingsManager
    let output: PinAuthOutput
    let biometry: PinBiometryProbe
    let interactor: PinSetupInteractor

    init(_ type: AvailableBiometryType = .none) {
        let secrets = PinSecretProbe()
        let settings = SoraKeystore.InMemorySettingsManager()
        let output = PinAuthOutput()
        let biometry = PinBiometryProbe(type)
        self.secrets = secrets; self.settings = settings; self.output = output; self.biometry = biometry
        interactor = PinSetupInteractor(
            secretManager: secrets, settingsManager: settings, biometryAuth: biometry, locale: Locale(identifier: "en"),
            attemptLimiter: PincodeAttemptLimiter(keystore: InMemoryKeychain()), enrollmentGuard: PinEnrollmentStub(),
            saveCoordinator: PinSaveCoordinator()
        )
        interactor.presenter = output
    }
}

final class PinLocalFixture {
    let secrets: PinSecretProbe
    let settings: SoraKeystore.InMemorySettingsManager
    let output: PinAuthOutput
    let biometry: PinBiometryProbe
    let interactor: LocalAuthInteractor

    init(_ type: AvailableBiometryType = .none, enabled: Bool? = nil) {
        let secrets = PinSecretProbe()
        let settings = SoraKeystore.InMemorySettingsManager()
        let output = PinAuthOutput()
        let biometry = PinBiometryProbe(type)
        self.secrets = secrets; self.settings = settings; self.output = output; self.biometry = biometry
        settings.biometryEnabled = enabled
        interactor = LocalAuthInteractor(
            secretManager: secrets, settingsManager: settings, biometryAuth: biometry, locale: Locale(identifier: "en"),
            attemptLimiter: PincodeAttemptLimiter(keystore: InMemoryKeychain()), enrollmentGuard: PinEnrollmentStub()
        )
    }
}
