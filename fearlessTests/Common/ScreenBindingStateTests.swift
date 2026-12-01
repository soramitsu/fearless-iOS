import UIKit
import XCTest
import FearlessWalletConnect
@testable import fearless

final class ScreenBindingStateTests: XCTestCase {
    func testTransactionCompletionShowsNewHashAndRestoresResultAfterConnectionResult() {
        let view = AllDoneViewLayout()
        view.locale = Locale(identifier: "en")
        view.bind(AllDoneViewModel(
            title: "Signed",
            description: "Connection",
            extrinsicHash: nil,
            isWalletConnectResult: true
        ))
        view.bind(AllDoneViewModel(
            title: "Sent",
            description: "Transfer",
            extrinsicHash: "0xnew",
            isWalletConnectResult: false
        ))
        XCTAssertTrue(visibleLabels(in: view)
            .contains { $0.attributedText?.string.hasPrefix("0xnew") == true })
        XCTAssertTrue(visibleLabels(in: view).contains {
            $0.text == R.string.localizable.allDoneAlertSuccessStub(preferredLanguages: ["en"])
        })
        XCTAssertTrue(view.mainCloseButton.isHidden)
    }

    func testTransactionCompletionWithoutHashClearsPreviousHashAndRestoresCloseAction() {
        let view = AllDoneViewLayout()
        view.bind(AllDoneViewModel(
            title: "First",
            description: "Transfer",
            extrinsicHash: "0xold",
            isWalletConnectResult: false
        ))
        view.bind(AllDoneViewModel(
            title: "Next",
            description: "No transaction",
            extrinsicHash: nil,
            isWalletConnectResult: false
        ))
        XCTAssertFalse(visibleLabels(in: view)
            .contains { $0.attributedText?.string.hasPrefix("0xold") == true })
        XCTAssertFalse(view.mainCloseButton.isHidden)
    }

    func testConnectionResultHidesTransactionDetailsAndShowsCloseAction() {
        let view = AllDoneViewLayout()
        view.bind(AllDoneViewModel(
            title: "Sent",
            description: "Transfer",
            extrinsicHash: "0xold",
            isWalletConnectResult: false
        ))
        view.bind(AllDoneViewModel(
            title: "Signed",
            description: "Connection",
            extrinsicHash: nil,
            isWalletConnectResult: true
        ))
        XCTAssertFalse(visibleLabels(in: view)
            .contains { $0.attributedText?.string.hasPrefix("0xold") == true })
        XCTAssertFalse(view.mainCloseButton.isHidden)
        XCTAssertTrue(visibleLabels(in: view).contains { $0.text == "Signed" })
    }

    func testTransactionHashTakesPrecedenceOverWalletConnectionFlag() {
        let view = AllDoneViewLayout()
        view.bind(AllDoneViewModel(
            title: "Sent",
            description: "Transfer",
            extrinsicHash: "0xhash",
            isWalletConnectResult: true
        ))
        XCTAssertTrue(visibleLabels(in: view)
            .contains { $0.attributedText?.string.hasPrefix("0xhash") == true })
        XCTAssertTrue(view.mainCloseButton.isHidden)
    }

    func testRemovingExplorerHidesBothExternalActions() {
        let view = AllDoneViewLayout()
        view.updateState(for: nil)
        XCTAssertTrue(view.subscanButton.isHidden)
        XCTAssertTrue(view.shareButton.isHidden)
    }

    func testWalletConnectionExpiryReusesFooterAndClearsMissingExpiry() throws {
        let view = try WalletConnectProposalViewLayout(status: .active(ScreenSessionFixture.session()))
        view.setExpiryDate(string: "First expiry")
        let firstFooter = view.tableView.tableFooterView
        XCTAssertNotNil(firstFooter)
        view.setExpiryDate(string: "Second expiry")
        XCTAssertTrue(view.tableView.tableFooterView === firstFooter)
        XCTAssertTrue(visibleLabels(in: view).contains { $0.text == "Second expiry" })
        view.setExpiryDate(string: nil)
        XCTAssertNil(view.tableView.tableFooterView)
    }
}

private extension ScreenBindingStateTests {
    func visibleLabels(in view: UIView) -> [UILabel] {
        guard !view.isHidden else { return [] }
        return (view as? UILabel).map { [$0] } ?? view.subviews.flatMap { visibleLabels(in: $0) }
    }
}

enum ScreenSessionFixture {
    static func session() throws -> Session {
        let json = """
        {"topic":"test","pairingTopic":"pair",
        "peer":{"name":"Fixture","description":"Local test","url":"https://example.invalid","icons":[]},
        "requiredNamespaces":{},"namespaces":{},"expiryDate":0}
        """
        return try JSONDecoder().decode(Session.self, from: Data(json.utf8))
    }

    static func proposal() throws -> Session.Proposal {
        let metadata: [String: Any] = [
            "name": "Fixture",
            "description": "Local test",
            "url": "https://example.invalid",
            "icons": []
        ]
        let json: [String: Any] = [
            "id": "test", "pairingTopic": "pair", "proposer": metadata, "requiredNamespaces": [:],
            "proposal": [
                "relays": [],
                "proposer": ["publicKey": "test", "metadata": metadata],
                "requiredNamespaces": [:]
            ]
        ]
        return try JSONDecoder().decode(
            Session.Proposal.self,
            from: JSONSerialization.data(withJSONObject: json)
        )
    }
}
