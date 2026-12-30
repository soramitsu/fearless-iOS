@testable import fearless
import Foundation
import XCTest

@MainActor
final class NetworkIssuePresenterTests: XCTestCase {
    func testLoadConnectsExactOutputOnceWithoutPrematureRows() throws {
        let f = try NetworkIssueContractFixture()
        XCTAssertTrue(f.input.output === f.presenter)
        XCTAssertEqual(f.input.setups, 1)
        XCTAssertTrue(f.view.models.isEmpty)
    }

    func testInitialIssuesWaitForSettingsBeforeRendering() throws {
        let f = try NetworkIssueContractFixture(issues: [.network(chains: [NetworkIssueContractFixture.chain("a")])])
        XCTAssertTrue(f.view.models.isEmpty)
        f.ready()
        XCTAssertEqual(f.currentIds, ["a"])
    }

    func testSettingsReceivedBeforeAttachmentRenderWhenScreenLoads() throws {
        let f = try NetworkIssueContractFixture(issues: [.network(chains: [NetworkIssueContractFixture.chain("a")])], load: false)
        f.ready()
        XCTAssertTrue(f.view.models.isEmpty)
        f.presenter.didLoad(view: f.view)
        XCTAssertEqual(f.currentIds, ["a"])
        XCTAssertEqual(f.view.models.count, 1)
    }

    func testMuteAndUnmuteSettingsRefreshTheSameIssue() throws {
        let f = try NetworkIssueContractFixture(issues: [.network(chains: [NetworkIssueContractFixture.chain("a")])])
        f.ready(); XCTAssertEqual(f.currentIds, ["a"])
        f.ready(settings: [ChainSettings(chainId: "a", autobalanced: true, issueMuted: true)])
        XCTAssertEqual(f.currentIds, [])
        f.ready(); XCTAssertEqual(f.currentIds, ["a"])
    }

    func testAllIssuesScreenAcceptsItsFirstLiveSnapshot() throws {
        let f = try NetworkIssueContractFixture()
        f.ready()
        f.presenter.didReceiveChainsIssues(issues: [.network(chains: [NetworkIssueContractFixture.chain("a")])])
        XCTAssertEqual(f.currentIds, ["a"])
    }

    func testAllIssuesScreenCanReplaceOneLiveNetworkWithAnother() throws {
        let f = try NetworkIssueContractFixture()
        f.ready()
        f.presenter.didReceiveChainsIssues(issues: [.network(chains: [NetworkIssueContractFixture.chain("a")])])
        f.presenter.didReceiveChainsIssues(issues: [.network(chains: [NetworkIssueContractFixture.chain("b")])])
        XCTAssertEqual(f.currentIds, ["b"])
    }

    func testSelectedNetworkScopeRejectsUnrelatedNetworksAndIssueKinds() throws {
        let a = NetworkIssueContractFixture.chain("a"), b = NetworkIssueContractFixture.chain("b")
        let f = try NetworkIssueContractFixture(issues: [.network(chains: [a])])
        f.ready()
        f.presenter.didReceiveChainsIssues(issues: [.missingAccount(chains: [a]), .network(chains: [b, a])])
        XCTAssertEqual(f.currentIds, ["a"])
        guard case .networkUnavailible = try XCTUnwrap(f.view.models.last?.first).buttonType else { return XCTFail("Account issue must not enter network-only scope") }
    }

    func testSelectedAccountScopeRejectsUnrelatedNetworkIssues() throws {
        let a = NetworkIssueContractFixture.chain("a"), b = NetworkIssueContractFixture.chain("b")
        let f = try NetworkIssueContractFixture(issues: [.missingAccount(chains: [a])])
        f.ready()
        f.presenter.didReceiveChainsIssues(issues: [.network(chains: [a]), .missingAccount(chains: [b, a])])
        XCTAssertEqual(f.currentIds, ["a"])
        guard case .missingAccount = try XCTUnwrap(f.view.models.last?.first).buttonType else { return XCTFail("Network issue must not enter account-only scope") }
    }

    func testResolvedSelectedIssueCanReappearWithoutLosingOriginalScope() throws {
        let a = NetworkIssueContractFixture.chain("a"), b = NetworkIssueContractFixture.chain("b")
        let f = try NetworkIssueContractFixture(issues: [.network(chains: [a])])
        f.ready()
        f.presenter.didReceiveChainsIssues(issues: [.network(chains: [])])
        XCTAssertEqual(f.currentIds, [])
        f.presenter.didReceiveChainsIssues(issues: [.network(chains: [b, a])])
        XCTAssertEqual(f.currentIds, ["a"])
    }

    func testEmptyLiveSnapshotClearsRenderedRows() throws {
        let f = try NetworkIssueContractFixture(issues: [.network(chains: [NetworkIssueContractFixture.chain()])])
        f.ready(); XCTAssertEqual(f.currentIds.count, 1)
        f.presenter.didReceiveChainsIssues(issues: [])
        XCTAssertTrue(f.currentIds.isEmpty)
    }

    func testLocalizationRebuildRetainsCurrentIssueIdentity() throws {
        let f = try NetworkIssueContractFixture(issues: [.network(chains: [NetworkIssueContractFixture.chain("a")])])
        f.ready(); let count = f.view.models.count
        f.presenter.applyLocalization()
        XCTAssertEqual(f.currentIds, ["a"])
        XCTAssertEqual(f.view.models.count, count + 1)
    }

    func testNilActionIndexDoesNotNavigateOrMutateSettings() throws {
        let f = try NetworkIssueContractFixture()
        f.presenter.didTapCellAction(indexPath: nil)
        XCTAssertTrue(f.router.sheets.isEmpty && f.router.nodes.isEmpty && f.router.options.isEmpty)
        XCTAssertTrue(f.input.muted.isEmpty && f.input.unused.isEmpty)
    }

    func testDismissRoutesThroughExactAttachedScreen() throws {
        let f = try NetworkIssueContractFixture()
        f.presenter.dissmis()
        XCTAssertEqual(f.router.dismissals.count, 1)
        XCTAssertTrue(f.router.dismissals[0] === f.view)
    }

    func testReplacementScreenReceivesCurrentModelWithoutRedeliveryToOldScreen() throws {
        let f = try NetworkIssueContractFixture(issues: [.network(chains: [NetworkIssueContractFixture.chain("a")])])
        f.ready(); let oldCount = f.view.models.count
        let replacement = NetworkIssueViewProbe()
        f.presenter.didLoad(view: replacement)
        XCTAssertEqual(replacement.models.last?.map { $0.chain.chainId }, ["a"])
        XCTAssertEqual(f.view.models.count, oldCount)
        XCTAssertTrue(f.input.output === f.presenter)
    }
}
