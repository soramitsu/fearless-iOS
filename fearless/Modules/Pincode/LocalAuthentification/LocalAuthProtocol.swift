import Foundation

protocol LocalAuthInteractorInputProtocol: AnyObject {
    var allowManualBiometryAuth: Bool { get }
    var availableBiometryType: AvailableBiometryType { get }

    func startAuth(with output: LocalAuthInteractorOutputProtocol)
    func process(pin: String)
    func cancelAuth()
}

protocol LocalAuthInteractorOutputProtocol: AnyObject {
    func didEnterWrongPincode()
    /// PIN entry is paused for `remaining` seconds after repeated wrong PINs. Biometrics stay available.
    func didReceiveRetryDelay(_ remaining: TimeInterval)
    func didChangeState(to state: LocalAuthInteractor.LocalAuthState)
    func didCompleteAuth()
    func didUnexpectedFail()
}
