import Foundation

final class ScreenAuthorizationPresenter {
    private weak var view: PinSetupViewProtocol?
    private var wireframe: ScreenAuthorizationWireframeProtocol
    private var interactor: LocalAuthInteractorInputProtocol
    private var isCompleted = false

    init(
        wireframe: ScreenAuthorizationWireframeProtocol,
        interactor: LocalAuthInteractorInputProtocol
    ) {
        self.wireframe = wireframe
        self.interactor = interactor
    }

    private func completeAuthorization(with result: Bool) {
        guard !isCompleted else { return }
        isCompleted = true
        wireframe.showAuthorizationCompletion(with: result)
    }
}

extension ScreenAuthorizationPresenter: PinSetupPresenterProtocol {
    func didLoad(view: PinSetupViewProtocol) {
        guard !isCompleted else { return }
        self.view = view

        self.view?.didChangeAccessoryState(
            enabled: interactor.allowManualBiometryAuth,
            availableBiometryType: interactor.availableBiometryType
        )
        interactor.startAuth(with: self)
    }

    func cancel() {
        completeAuthorization(with: false)
    }

    func activateBiometricAuth() {
        guard !isCompleted else { return }
        interactor.startAuth(with: self)
    }

    func submit(pin: String) {
        guard !isCompleted else { return }
        interactor.process(pin: pin)
    }
}

extension ScreenAuthorizationPresenter: LocalAuthInteractorOutputProtocol {
    func didEnterWrongPincode() {
        DispatchQueue.main.async { [weak self] in
            guard let self = self, !self.isCompleted else { return }
            self.view?.didReceiveWrongPincode()
        }
    }

    func didChangeState(to _: LocalAuthInteractor.LocalAuthState) {}

    func didCompleteAuth() {
        DispatchQueue.main.async { [weak self] in
            self?.completeAuthorization(with: true)
        }
    }

    func didUnexpectedFail() {
        DispatchQueue.main.async { [weak self] in
            self?.completeAuthorization(with: false)
        }
    }
}
