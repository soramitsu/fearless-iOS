import Foundation

final class ScreenAuthorizationPresenter {
    private weak var view: PinSetupViewProtocol?
    private var wireframe: ScreenAuthorizationWireframeProtocol
    private var interactor: LocalAuthInteractorInputProtocol
    private var finished = false

    init(
        wireframe: ScreenAuthorizationWireframeProtocol,
        interactor: LocalAuthInteractorInputProtocol
    ) {
        self.wireframe = wireframe
        self.interactor = interactor
    }
}

extension ScreenAuthorizationPresenter: PinSetupPresenterProtocol {
    func didLoad(view: PinSetupViewProtocol) {
        self.view = view

        self.view?.didChangeAccessoryState(
            enabled: interactor.allowManualBiometryAuth,
            availableBiometryType: interactor.availableBiometryType
        )
        interactor.startAuth(with: self)
    }

    func cancel() {
        finish(with: false)
    }

    private func finish(with result: Bool) {
        guard !finished else { return }
        finished = true
        interactor.cancelAuth()
        wireframe.showAuthorizationCompletion(with: result)
    }

    func activateBiometricAuth() {
        guard !finished else { return }
        interactor.startAuth(with: self)
    }

    func submit(pin: String) {
        guard !finished else { return }
        interactor.process(pin: pin)
    }
}

extension ScreenAuthorizationPresenter: LocalAuthInteractorOutputProtocol {
    func didEnterWrongPincode() {
        DispatchQueue.main.async { [weak self] in
            guard let self = self, !self.finished else { return }
            self.view?.didReceiveWrongPincode()
        }
    }

    func didChangeState(to _: LocalAuthInteractor.LocalAuthState) {}

    func didCompleteAuth() {
        DispatchQueue.main.async { [weak self] in
            self?.finish(with: true)
        }
    }

    func didUnexpectedFail() {
        DispatchQueue.main.async { [weak self] in
            self?.finish(with: false)
        }
    }
}
