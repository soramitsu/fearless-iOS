@testable import fearless
import UIKit
import XCTest

@MainActor
class IrohaPromptContractCase: XCTestCase {
    let accountID = "0123456789abcdefghijklmnopqrstuvwx0123456789abcdefghijklmnopqrstuvwx"

    func descendants<T: UIView>(_ type: T.Type, in view: UIView) -> [T] {
        ((view as? T).map { [$0] } ?? []) + view.subviews.flatMap { descendants(type, in: $0) }
    }

    func makePrompt(
        kind: IrohaConnectPrompt.Kind = .connection,
        origin: URL? = URL(string: "https://uranai.example.test/contracts?credential=not-for-display")
    ) -> IrohaConnectPromptViewController {
        let controller = IrohaConnectPromptViewController(prompt: IrohaConnectPrompt(
            kind: kind, appName: "Synthetic dApp claim", appURL: origin,
            networkName: "Taira Testnet", accountID: accountID
        ))
        controller.loadViewIfNeeded()
        controller.view.frame = CGRect(x: 0, y: 0, width: 390, height: 844)
        controller.view.layoutIfNeeded()
        return controller
    }

    func labels(_ controller: UIViewController) -> [String] {
        descendants(UILabel.self, in: controller.view).compactMap(\.text)
    }

    func button(_ title: String, in controller: UIViewController) throws -> UIButton {
        try XCTUnwrap(descendants(UIButton.self, in: controller.view).first {
            $0.configuration?.title == title || $0.title(for: .normal) == title
        })
    }

    func row(_ key: String, in controller: UIViewController) throws -> UIStackView {
        try XCTUnwrap(descendants(UIStackView.self, in: controller.view).first {
            ($0.arrangedSubviews.first as? UILabel)?.text == key
        })
    }
}

@MainActor
final class IrohaPromptDisclosureTests: IrohaPromptContractCase {
    func testConnectionDisclosesClaimNetworkAccountAndRestrictedPermission() {
        let controller = makePrompt()
        let text = labels(controller)
        for expected in ["Connect your SORA wallet", "APP CLAIM", "Synthetic dApp claim", "NETWORK", "Taira Testnet", "ACCOUNT", "0123456789ab…opqrstuvwx", "PERMISSION", "Sign Uranai contract calls only"] {
            XCTAssertTrue(text.contains(expected), expected)
        }
        XCTAssertFalse(text.contains("PAYLOAD"))
        XCTAssertFalse(text.contains("SHA-256"))
    }

    func testClaimedOriginDisplaysHostWithoutQueryOrPath() throws {
        let controller = makePrompt()
        let origin = try row("CLAIMED ORIGIN", in: controller)
        XCTAssertEqual((origin.arrangedSubviews.last as? UILabel)?.text, "uranai.example.test")
        XCTAssertFalse(labels(controller).contains { $0.contains("credential=") })
    }

    func testMissingClaimedOriginDoesNotInventOne() {
        let controller = makePrompt(origin: nil)
        XCTAssertFalse(labels(controller).contains("CLAIMED ORIGIN"))
        XCTAssertTrue(labels(controller).contains("Synthetic dApp claim"))
    }

    func testOriginWithoutHostRemainsVisibleAsItsLiteralValue() throws {
        let controller = try makePrompt(origin: XCTUnwrap(URL(string: "urn:synthetic-origin")))
        let origin = try row("CLAIMED ORIGIN", in: controller)
        XCTAssertEqual((origin.arrangedSubviews.last as? UILabel)?.text, "urn:synthetic-origin")
    }

    func testSignatureDisclosesExactByteCountAndKnownSHA256Digest() throws {
        let controller = makePrompt(kind: .signature(payload: Data("abc".utf8)))
        XCTAssertTrue(labels(controller).contains("Approve contract signature"))
        XCTAssertEqual(try (row("PAYLOAD", in: controller).arrangedSubviews.last as? UILabel)?.text, "3 bytes")
        XCTAssertEqual(try (row("SHA-256", in: controller).arrangedSubviews.last as? UILabel)?.text, "ba7816bf8f01cfea…ff61f20015ad")
        XCTAssertEqual(try button("Review with PIN", in: controller).accessibilityHint, "Opens wallet authorization before any signature is created.")
    }

    func testEmptySignatureRemainsASignatureWithZeroByteDisclosure() throws {
        let controller = makePrompt(kind: .signature(payload: Data()))
        XCTAssertEqual(try (row("PAYLOAD", in: controller).arrangedSubviews.last as? UILabel)?.text, "0 bytes")
        XCTAssertEqual(try (row("SHA-256", in: controller).arrangedSubviews.last as? UILabel)?.text, "e3b0c44298fc1c14…991b7852b855")
        XCTAssertNotNil(try button("Review with PIN", in: controller))
    }

    func testAccountAccessibilityRetainsFullIdentityForVerification() throws {
        let account = try row("ACCOUNT", in: makePrompt())
        XCTAssertTrue(account.isAccessibilityElement)
        let accessibilityText = [account.accessibilityLabel, account.accessibilityValue].compactMap { $0 }.joined(separator: " ")
        XCTAssertTrue(accessibilityText.contains(accountID), "Assistive technology must expose the full account being authorized")
    }

    func testSignatureAccessibilityRetainsFullDigestForVerification() throws {
        let digest = try row("SHA-256", in: makePrompt(kind: .signature(payload: Data("abc".utf8))))
        XCTAssertTrue(digest.isAccessibilityElement)
        let accessibilityText = [digest.accessibilityLabel, digest.accessibilityValue].compactMap { $0 }.joined(separator: " ")
        XCTAssertTrue(accessibilityText.contains("ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"))
    }

    func testDetailRowsExposeOneAccessibilityElementWithTheExactLabelAndValue() throws {
        let controller = makePrompt()
        for (key, value) in [("APP CLAIM", "Synthetic dApp claim"), ("CLAIMED ORIGIN", "uranai.example.test"), ("NETWORK", "Taira Testnet"), ("PERMISSION", "Sign Uranai contract calls only")] {
            let detail = try row(key, in: controller)
            XCTAssertTrue(detail.isAccessibilityElement)
            XCTAssertEqual(detail.accessibilityLabel, key)
            XCTAssertEqual(detail.accessibilityValue, value)
        }
    }

    func testPromptContentUsesScrollableSafeAreaAndScalableText() throws {
        let controller = makePrompt(kind: .signature(payload: Data("abc".utf8)))
        let scroll = try XCTUnwrap(descendants(UIScrollView.self, in: controller.view).first)
        XCTAssertTrue(scroll.alwaysBounceVertical)
        XCTAssertGreaterThan(scroll.bounds.width, 0)
        let contentLabels = descendants(UILabel.self, in: scroll).filter { $0.superview is UIStackView }
        XCTAssertFalse(contentLabels.isEmpty)
        XCTAssertTrue(contentLabels.allSatisfy(\.adjustsFontForContentSizeCategory))
        let headers = descendants(UILabel.self, in: scroll).filter { $0.accessibilityTraits.contains(.header) }
        XCTAssertEqual(Set(headers.compactMap(\.text)), ["IROHA CONNECT", "Approve contract signature"])
    }
}

@MainActor
final class IrohaPromptActionTests: IrohaPromptContractCase {
    func testLoadingAndLayoutCannotAuthorizeOrReject() {
        let controller = IrohaConnectPromptViewController(prompt: IrohaConnectPrompt(
            kind: .connection, appName: "Synthetic app", appURL: nil, networkName: "Taira Testnet", accountID: accountID
        ))
        var approvals = 0
        var rejections = 0
        controller.onApprove = { approvals += 1 }
        controller.onReject = { rejections += 1 }
        controller.loadViewIfNeeded()
        controller.view.setNeedsLayout()
        controller.view.layoutIfNeeded()
        XCTAssertEqual(approvals, 0)
        XCTAssertEqual(rejections, 0)
    }

    func testApproveDisablesBothActionsBeforeInvokingAuthorization() throws {
        let controller = makePrompt()
        let approve = try button("Connect with PIN", in: controller)
        let reject = try button("Reject", in: controller)
        var calls = 0
        controller.onApprove = {
            calls += 1
            XCTAssertFalse(approve.isEnabled)
            XCTAssertFalse(reject.isEnabled)
        }
        approve.sendActions(for: .touchUpInside)
        XCTAssertEqual(calls, 1)
        XCTAssertFalse(approve.isEnabled)
        XCTAssertFalse(reject.isEnabled)
    }

    func testCancelledAuthorizationCanRestoreBothActions() throws {
        let controller = makePrompt(kind: .signature(payload: Data([0x01])))
        let approve = try button("Review with PIN", in: controller)
        let reject = try button("Reject", in: controller)
        approve.sendActions(for: .touchUpInside)
        controller.setActionsEnabled(true)
        XCTAssertTrue(approve.isEnabled)
        XCTAssertTrue(reject.isEnabled)
        controller.setActionsEnabled(false)
        XCTAssertFalse(approve.isEnabled)
        XCTAssertFalse(reject.isEnabled)
    }

    func testRejectCallsOnlyRejectionAndExplainsThatNothingIsSigned() throws {
        let controller = makePrompt()
        var approvals = 0
        var rejections = 0
        controller.onApprove = { approvals += 1 }
        controller.onReject = { rejections += 1 }
        let reject = try button("Reject", in: controller)
        XCTAssertEqual(reject.accessibilityHint, "Closes this IrohaConnect request without signing.")
        reject.sendActions(for: .touchUpInside)
        XCTAssertEqual(rejections, 1)
        XCTAssertEqual(approvals, 0)
    }
}

@MainActor
final class IrohaLandingViewTests: IrohaPromptContractCase {
    private func landing() -> IrohaConnectLandingViewController {
        let controller = IrohaConnectLandingViewController()
        controller.loadViewIfNeeded()
        controller.view.frame = CGRect(x: 0, y: 0, width: 390, height: 844)
        controller.view.layoutIfNeeded()
        return controller
    }

    func testLandingExplainsPairingAndPerSignatureApprovalWithoutStartingEitherFlow() {
        let controller = landing()
        XCTAssertEqual(controller.title, "IrohaConnect")
        XCTAssertEqual(controller.navigationItem.largeTitleDisplayMode, .never)
        XCTAssertTrue(labels(controller).contains("Connect to SORA dApps"))
        XCTAssertTrue(labels(controller).contains { $0.contains("Every signature still needs your approval.") })
        XCTAssertTrue(labels(controller).contains { $0.contains("canonical Taira endpoint") })
    }

    func testScanRequestsOnlyScanning() throws {
        let controller = landing()
        var events: [String] = []
        controller.onScan = { events.append("scan") }
        controller.onPaste = { events.append("paste") }
        controller.onClose = { events.append("close") }
        try button("Scan pairing QR", in: controller).sendActions(for: .touchUpInside)
        XCTAssertEqual(events, ["scan"])
    }

    func testPasteRequestsOnlyClipboardPairing() throws {
        let controller = landing()
        var events: [String] = []
        controller.onScan = { events.append("scan") }
        controller.onPaste = { events.append("paste") }
        controller.onClose = { events.append("close") }
        try button("Paste pairing link", in: controller).sendActions(for: .touchUpInside)
        XCTAssertEqual(events, ["paste"])
    }

    func testCloseRequestsOnlyDismissal() throws {
        let controller = landing()
        var events: [String] = []
        controller.onScan = { events.append("scan") }
        controller.onPaste = { events.append("paste") }
        controller.onClose = { events.append("close") }
        let item = try XCTUnwrap(controller.navigationItem.leftBarButtonItem)
        let selector = try XCTUnwrap(item.action)
        XCTAssertTrue(UIApplication.shared.sendAction(selector, to: item.target, from: item, for: nil))
        XCTAssertEqual(events, ["close"])
    }

    func testDecorativeSakuraIsHiddenFromAccessibilityAndDoesNotInterceptActions() throws {
        let controller = landing()
        let sakura = try XCTUnwrap(descendants(IrohaConnectSakuraView.self, in: controller.view).first)
        XCTAssertTrue(sakura.accessibilityElementsHidden)
        XCTAssertFalse(sakura.isUserInteractionEnabled)
        XCTAssertFalse(try button("Scan pairing QR", in: controller).isHidden)
        XCTAssertFalse(try button("Paste pairing link", in: controller).isHidden)
    }
}

@MainActor
final class IrohaSakuraLifecycleTests: IrohaPromptContractCase {
    func testDetachedDecorationDoesNotStartRendering() {
        let view = IrohaConnectSakuraView(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        view.didMoveToWindow()
        XCTAssertTrue((view.layer.sublayers ?? []).isEmpty)
    }

    func testRepeatedWindowAttachmentAndMotionNotificationsDoNotDuplicateDecoration() {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        let view = IrohaConnectSakuraView(frame: window.bounds)
        window.addSubview(view)
        view.layoutIfNeeded()
        let expected = UIAccessibility.isReduceMotionEnabled ? 6 : 1
        XCTAssertEqual(view.layer.sublayers?.count, expected)
        view.didMoveToWindow()
        NotificationCenter.default.post(name: UIAccessibility.reduceMotionStatusDidChangeNotification, object: nil)
        NotificationCenter.default.post(name: UIAccessibility.reduceMotionStatusDidChangeNotification, object: nil)
        XCTAssertEqual(view.layer.sublayers?.count, expected)
        if !UIAccessibility.isReduceMotionEnabled {
            XCTAssertEqual(view.layer.sublayers?.compactMap { $0 as? CAEmitterLayer }.count, 1)
        }
        view.removeFromSuperview()
    }

    func testDecorationFitsChangedViewportWidthInCurrentMotionMode() throws {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        let view = IrohaConnectSakuraView(frame: window.bounds)
        window.addSubview(view)
        view.frame.size.width = 640
        view.setNeedsLayout()
        view.layoutIfNeeded()
        if UIAccessibility.isReduceMotionEnabled {
            let petals = try XCTUnwrap(view.layer.sublayers)
            XCTAssertEqual(petals.count, 6)
            XCTAssertTrue(petals.allSatisfy { $0.position.x >= 0 && $0.position.x <= view.bounds.width })
        } else {
            let emitter = try XCTUnwrap(view.layer.sublayers?.compactMap { $0 as? CAEmitterLayer }.first)
            XCTAssertEqual(emitter.emitterSize.width, 640)
            XCTAssertEqual(emitter.emitterPosition.x, 320)
        }
        view.removeFromSuperview()
    }

    func testNotificationRegistrationDoesNotRetainDiscardedDecoration() {
        weak var discarded: IrohaConnectSakuraView?
        autoreleasepool {
            let view = IrohaConnectSakuraView(frame: .zero)
            discarded = view
        }
        XCTAssertNil(discarded)
        NotificationCenter.default.post(name: UIAccessibility.reduceMotionStatusDidChangeNotification, object: nil)
    }
}
