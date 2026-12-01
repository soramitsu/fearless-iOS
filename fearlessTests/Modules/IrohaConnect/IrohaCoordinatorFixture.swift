@testable import fearless
import UIKit
import XCTest

@MainActor
final class IrohaCoordinatorFixture {
    let scene: UIWindowScene
    let window: UIWindow
    let center = NotificationCenter()
    var isActive = true
    var exposesWindow = true
    var factoryError: Error?
    var requestedHandoffs: [IrohaConnectWalletURI] = []
    var authorizations: [(IrohaConnectPromptViewController, AuthorizationCompletionBlock)] = []
    var errors: [String] = []
    var coordinator: IrohaConnectCoordinator?
    private var available: [IrohaSessionFixture] = []
    private var sessions: [IrohaSessionFixture] = []
    private weak var previousKeyWindow: UIWindow?
    private let previousAnimationState = UIView.areAnimationsEnabled

    init() throws {
        scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        previousKeyWindow = scene.windows.first(where: \.isKeyWindow)
        window = UIWindow(windowScene: scene)
        window.frame = scene.coordinateSpace.bounds
        window.rootViewController = UIViewController()
        window.makeKeyAndVisible()
        UIView.setAnimationsEnabled(false)
        let environment = IrohaConnectCoordinatorEnvironment(
            createSession: { [weak self] handoff in
                guard let self else { throw NSError(domain: "coordinator.fixture.released", code: 1) }
                self.requestedHandoffs.append(handoff)
                if let error = self.factoryError {
                    throw error
                }
                guard !self.available.isEmpty else {
                    XCTFail("Unexpected session construction")
                    throw NSError(domain: "coordinator.fixture.unexpected-session", code: 2)
                }
                return self.available.removeFirst().session
            },
            isApplicationActive: { [weak self] in self?.isActive ?? false },
            activeWindow: { [weak self] in self?.exposesWindow == true ? self?.window : nil },
            requestAuthorization: { [weak self] controller, completion in
                self?.authorizations.append((controller, completion))
            },
            showError: { [weak self] message, _ in self?.errors.append(message) },
            notificationCenter: center
        )
        coordinator = IrohaConnectCoordinator(environment: environment)
    }

    func pair() async throws -> IrohaSessionFixture {
        let fixture = try IrohaSessionFixture()
        sessions.append(fixture)
        available.append(fixture)
        try XCTUnwrap(coordinator).start(with: XCTUnwrap(URL(string: IrohaSessionVectors.walletURI)))
        XCTAssertEqual(fixture.io.started.wait(timeout: .now() + 3), .success)
        await fixture.settle()
        try await fixture.open()
        try await fixture.frame(IrohaSessionVectors.openFrameHex)
        await settle()
        return fixture
    }

    func settle() async {
        for fixture in sessions {
            await fixture.settle()
        }
        await withCheckedContinuation { continuation in
            DispatchQueue.main.async { continuation.resume() }
        }
    }

    var visiblePrompts: [IrohaConnectPromptViewController] {
        scene.windows.filter { !$0.isHidden }.compactMap { $0.rootViewController as? IrohaConnectPromptViewController }
    }

    func prompt() throws -> IrohaConnectPromptViewController {
        XCTAssertEqual(visiblePrompts.count, 1)
        let prompt = try XCTUnwrap(visiblePrompts.first)
        prompt.loadViewIfNeeded()
        return prompt
    }

    func button(_ title: String, in controller: IrohaConnectPromptViewController) throws -> UIButton {
        func find(_ view: UIView) -> UIButton? {
            if let button = view as? UIButton, button.configuration?.title == title {
                return button
            }
            return view.subviews.compactMap(find).first
        }
        return try XCTUnwrap(find(controller.view))
    }

    func requestApproval(signature: Bool = false) throws {
        let prompt = try prompt()
        try button(signature ? "Review with PIN" : "Connect with PIN", in: prompt).sendActions(for: .touchUpInside)
    }

    func approveConnection(_ fixture: IrohaSessionFixture) async throws {
        try requestApproval()
        let completion = try XCTUnwrap(authorizations.last?.1)
        completion(true)
        await fixture.settle()
        try await fixture.completeSend()
        await settle()
    }

    func cleanup() async {
        for fixture in sessions {
            await fixture.close()
        }
        await settle()
        coordinator = nil
        window.isHidden = true
        window.rootViewController = nil
        previousKeyWindow?.makeKeyAndVisible()
        UIView.setAnimationsEnabled(previousAnimationState)
        XCTAssertTrue(visiblePrompts.isEmpty)
    }
}

@MainActor
class IrohaCoordinatorContractCase: XCTestCase {
    private var fixtures: [IrohaCoordinatorFixture] = []

    func fixture() throws -> IrohaCoordinatorFixture {
        let value = try IrohaCoordinatorFixture()
        fixtures.append(value)
        return value
    }

    override func tearDown() async throws {
        for fixture in fixtures.reversed() {
            await fixture.cleanup()
        }
        fixtures.removeAll()
        try await super.tearDown()
    }
}
