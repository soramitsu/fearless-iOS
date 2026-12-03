@testable import fearless
import UIKit
import XCTest

private typealias SessionFixture = IrohaSessionContractCase.Fixture

final class IrohaCoordinatorPairing {
    private let fixture = SessionFixture.make()
    private var delivery: ((Error?) -> Void)?
    var service: IrohaConnectSessionService { fixture.service }
    var transport: IrohaConnectFakeTransport { fixture.transport }
    var signer: IrohaConnectFixedSigner { fixture.signer }

    init() {
        // Hold the two approvals until the test acknowledges relay delivery. Rejections and
        // wallet closes are sent immediately, as they are by the normal in-memory transport.
        let approvals = Array(IrohaSessionVectors.walletFrames.prefix(2))
        transport.onSend = { [weak self] frame, completion in
            if approvals.contains(frame) {
                self?.delivery = completion
            } else {
                completion(nil)
            }
        }
    }

    func settle() async { await fixture.settle() }

    func frame(_ frame: Data) async {
        transport.onMessage?(frame)
        await settle()
    }

    func completeSend() async throws {
        let complete = try XCTUnwrap(delivery)
        delivery = nil
        complete(nil)
        await settle()
    }

    func remoteClose() async {
        transport.onClose?(nil)
        await settle()
    }
}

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
    private var available: [IrohaCoordinatorPairing] = []
    private var sessions: [IrohaCoordinatorPairing] = []
    private weak var previousKeyWindow: UIWindow?
    private let previousAnimationState = UIView.areAnimationsEnabled

    private static func pairingPolicy() throws -> IrohaConnectReleasePolicy {
        #if DEBUG
            return .enabledForTests
        #else
            throw XCTSkip("Iroha Connect pairing is disabled in the Release app.")
        #endif
    }

    init() throws {
        let policy = try Self.pairingPolicy()
        scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        previousKeyWindow = scene.windows.first(where: \.isKeyWindow)
        window = UIWindow(windowScene: scene)
        window.frame = scene.coordinateSpace.bounds
        window.rootViewController = UIViewController()
        window.makeKeyAndVisible()
        UIView.setAnimationsEnabled(false)
        let sessionFactory: (IrohaConnectWalletURI) throws -> IrohaConnectSessionService = { [weak self] handoff in
            guard let self else { throw NSError(domain: "coordinator.fixture.released", code: 1) }
            self.requestedHandoffs.append(handoff)
            if let error = self.factoryError {
                throw error
            }
            guard !self.available.isEmpty else {
                XCTFail("Unexpected session construction")
                throw NSError(domain: "coordinator.fixture.unexpected-session", code: 2)
            }
            return self.available.removeFirst().service
        }
        let environment = IrohaConnectCoordinatorEnvironment(
            isApplicationActive: { [weak self] in self?.isActive ?? false },
            activeWindow: { [weak self] in self?.exposesWindow == true ? self?.window : nil },
            requestAuthorization: { [weak self] controller, completion in
                self?.authorizations.append((controller, completion))
            },
            showError: { [weak self] message, _ in self?.errors.append(message) }
        )
        coordinator = IrohaConnectCoordinator(
            policy: policy, sessionFactory: sessionFactory,
            notificationCenter: center, environment: environment
        )
    }

    func pair() async throws -> IrohaCoordinatorPairing {
        let fixture = IrohaCoordinatorPairing()
        sessions.append(fixture)
        available.append(fixture)
        try XCTUnwrap(coordinator).start(with: XCTUnwrap(URL(string: IrohaSessionVectors.walletURI)))
        await fixture.settle()
        XCTAssertEqual(fixture.transport.openCount, 1)
        fixture.transport.onOpen?(fixture.service.handoff.webSocketSubprotocol)
        await fixture.frame(IrohaSessionVectors.appFrames[0])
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
        try button(signature ? "Sign with PIN" : "Connect with PIN", in: prompt).sendActions(for: .touchUpInside)
    }

    func approveConnection(_ fixture: IrohaCoordinatorPairing) async throws {
        try requestApproval()
        let completion = try XCTUnwrap(authorizations.last?.1)
        completion(true)
        await fixture.settle()
        try await fixture.completeSend()
        await settle()
    }

    func cleanup() async {
        for fixture in sessions {
            fixture.service.close()
            await fixture.settle()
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
