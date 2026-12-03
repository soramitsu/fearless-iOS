import Foundation
import UIKit
import XCTest
@testable import fearless

final class PinAuthOutput: PinSetupInteractorOutputProtocol, LocalAuthInteractorOutputProtocol {
    private let lock = NSLock()
    private var savedCount = 0
    private var authCount = 0
    private var wrongCount = 0
    private var failedCount = 0
    private var localStates: [String] = []
    private var setupStates: [String] = []
    var onSave: (() -> Void)?
    var onAuth: (() -> Void)?
    var onWrong: (() -> Void)?
    var onLocalState: (() -> Void)?
    var decisions: [(AvailableBiometryType, (Bool) -> Void)] = []
    var saved: Int { lock.withLock { savedCount } }
    var authenticated: Int { lock.withLock { authCount } }
    var wrong: Int { lock.withLock { wrongCount } }
    var failures: Int { lock.withLock { failedCount } }
    var localStateNames: [String] { lock.withLock { localStates } }
    var setupStateNames: [String] { lock.withLock { setupStates } }

    func didSavePin() { lock.withLock { savedCount += 1 }; onSave?() }
    func didCompleteAuth() { lock.withLock { authCount += 1 }; onAuth?() }
    func didEnterWrongPincode() { lock.withLock { wrongCount += 1 }; onWrong?() }
    func didUnexpectedFail() { lock.withLock { failedCount += 1 } }
    func didChangeState(to state: LocalAuthInteractor.LocalAuthState) {
        lock.withLock { localStates.append(String(describing: state)) }
        onLocalState?()
    }

    func didChangeState(to state: PinSetupInteractor.PinSetupState) {
        lock.withLock { setupStates.append(String(describing: state)) }
    }

    func didStartWaitingBiometryDecision(type: AvailableBiometryType, completionBlock: @escaping (Bool) -> Void) {
        decisions.append((type, completionBlock))
    }
}

final class PinViewProbe: UIViewController, PinSetupViewProtocol {
    func didFailSavingPin() {}

    var accessory: [(Bool, AvailableBiometryType)] = []
    var decisions: [(AvailableBiometryType, (Bool) -> Void)] = []
    var starts = 0
    var stops = 0
    var wrong = 0
    var onWrong: (() -> Void)?
    var onDecision: (() -> Void)?

    func didChangeAccessoryState(enabled: Bool, availableBiometryType: AvailableBiometryType) {
        accessory.append((enabled, availableBiometryType))
    }

    func didRequestBiometryUsage(biometryType: AvailableBiometryType, completionBlock: @escaping (Bool) -> Void) {
        decisions.append((biometryType, completionBlock)); onDecision?()
    }

    func didStartLoading() { starts += 1 }
    func didStopLoading() { stops += 1 }
    func didReceiveWrongPincode() { wrong += 1; onWrong?() }
}

final class PinRouteProbe: PinSetupWireframeProtocol, ScreenAuthorizationWireframeProtocol, CheckPincodeModuleOutput {
    var mainCount = 0
    var signupCount = 0
    var checks = 0
    var closes = 0
    var results: [Bool] = []
    var mainThreadFlags: [Bool] = []
    weak var lastView: ControllerBackedProtocol?
    var onMain: (() -> Void)?
    var onResult: ((Bool) -> Void)?
    var onCheck: (() -> Void)?

    func showMain(from view: PinSetupViewProtocol?) {
        mainCount += 1; lastView = view; mainThreadFlags.append(Thread.isMainThread); onMain?()
    }

    func showSignup(from view: PinSetupViewProtocol?) {
        signupCount += 1; lastView = view; mainThreadFlags.append(Thread.isMainThread)
    }

    func showAuthorizationCompletion(with result: Bool) {
        results.append(result); mainThreadFlags.append(Thread.isMainThread); onResult?(result)
    }

    func didCheck() { checks += 1; mainThreadFlags.append(Thread.isMainThread); onCheck?() }
    func close(view: ControllerBackedProtocol?) { closes += 1; lastView = view }
}

class PinAuthTestCase: XCTestCase {
    func onMain(_ action: @escaping () -> Void) {
        let done = XCTestExpectation(description: "Main action completed")
        DispatchQueue.main.async { action(); done.fulfill() }
        wait(for: [done], timeout: 3)
    }

    func drainMain() { onMain {} }
    func delivered(_ event: XCTestExpectation) { wait(for: [event], timeout: 3) }
    func forbidden(_ description: String) -> XCTestExpectation {
        let event = XCTestExpectation(description: description); event.isInverted = true
        return event
    }

    func absent(_ event: XCTestExpectation) { wait(for: [event], timeout: 1); drainMain() }
}
