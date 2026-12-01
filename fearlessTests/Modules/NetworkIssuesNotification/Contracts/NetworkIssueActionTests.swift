@testable import fearless
import Foundation
import SSFModels
import XCTest

@MainActor
final class NetworkIssueActionTests: XCTestCase {
    private func account(_ id: String = "account", unused: Bool = false) throws -> NetworkIssueContractFixture {
        let f = try NetworkIssueContractFixture(issues: [.missingAccount(chains: [NetworkIssueContractFixture.chain(id)])], wallet: NetworkIssueContractFixture.wallet(unused: unused ? [id] : nil))
        f.ready(); f.select(); return f
    }

    func testOrdinaryMissingAccountOffersCreateImportAndSkipForExactWallet() throws {
        let f = try account()
        let request = try XCTUnwrap(f.router.options.first)
        XCTAssertEqual(request.values, [.create, .import, .skip])
        XCTAssertEqual(request.model.chain.chainId, "account")
        XCTAssertEqual(request.model.meta.metaId, "synthetic-issue-owner")
        XCTAssertTrue(request.owner === f.view)
        XCTAssertEqual(request.locale?.languageCode, "en")
        XCTAssertTrue(f.input.unused.isEmpty)
    }

    func testPreviouslySkippedAccountDoesNotOfferSkipAgain() throws {
        let f = try account(unused: true)
        XCTAssertEqual(try XCTUnwrap(f.router.options.first).values, [.create, .import])
    }

    func testBitcoinMainnetOffersRootPhraseImportWithoutIndependentCreation() throws {
        let f = try account(UniversalWalletRegistry.bitcoinMainnet.chainId)
        XCTAssertEqual(try XCTUnwrap(f.router.options.first).values, [.import, .skip])
    }

    func testBitcoinTestnetUsesTheSameRootPhraseRestriction() throws {
        let f = try account(UniversalWalletRegistry.bitcoinTestnet.chainId)
        XCTAssertEqual(try XCTUnwrap(f.router.options.first).values, [.import, .skip])
    }

    func testTairaOffersRootPhraseImportWithoutIndependentCreation() throws {
        let f = try account(UniversalWalletRegistry.taira.chainId)
        XCTAssertEqual(try XCTUnwrap(f.router.options.first).values, [.import, .skip])
    }

    func testSkippedRootPhraseAccountOffersOnlyImport() throws {
        let f = try account(UniversalWalletRegistry.bitcoinMainnet.chainId, unused: true)
        XCTAssertEqual(try XCTUnwrap(f.router.options.first).values, [.import])
    }

    func testCurrentSkipCallbackMarksItsExactSelectedChain() throws {
        let f = try account("selected")
        let request = try XCTUnwrap(f.router.options.first)
        request.skip(request.model.chain)
        XCTAssertEqual(f.input.unused, ["selected"])
        XCTAssertTrue(f.input.muted.isEmpty)
    }

    func testNewAccountActionUsesTheLatestWalletAndItsUnusedFlags() throws {
        let f = try NetworkIssueContractFixture(issues: [.missingAccount(chains: [NetworkIssueContractFixture.chain("a")])])
        f.ready()
        f.presenter.didReceiveWallet(wallet: NetworkIssueContractFixture.wallet(id: "replacement-owner", unused: ["a"]))
        f.select()
        let request = try XCTUnwrap(f.router.options.first)
        XCTAssertEqual(request.model.meta.metaId, "replacement-owner")
        XCTAssertEqual(request.values, [.create, .import])
    }

    func testSingleEndpointWarningWaitsForExplicitMuteAction() throws {
        let chain = NetworkIssueContractFixture.chain("a")
        let f = try NetworkIssueContractFixture(issues: [.network(chains: [chain])])
        f.ready(); f.select()
        let sheet = try XCTUnwrap(f.router.sheets.first)
        XCTAssertTrue(sheet.1 === f.view)
        XCTAssertEqual(sheet.0.title, "Network a " + R.string.localizable.commonNetwork(preferredLanguages: ["en"]))
        XCTAssertEqual(sheet.0.message, R.string.localizable.networkIssueUnavailable(preferredLanguages: ["en"]))
        XCTAssertEqual(sheet.0.actions.count, 1)
        XCTAssertEqual(sheet.0.actions[0].title, R.string.localizable.networkIssuesHideActionTitle(preferredLanguages: ["en"]))
        XCTAssertTrue(f.input.muted.isEmpty)
        try XCTUnwrap(sheet.0.actions[0].handler)()
        XCTAssertEqual(f.input.muted, ["a"])
    }

    func testAlternativeEndpointAlertRoutesOnlyAfterExplicitSwitchAction() throws {
        let f = try NetworkIssueContractFixture(issues: [.network(chains: [NetworkIssueContractFixture.chain("a", nodes: 2)])])
        f.ready(); f.select()
        let sheet = try XCTUnwrap(f.router.sheets.first)
        XCTAssertEqual(sheet.0.actions.count, 2)
        XCTAssertNil(sheet.0.message)
        XCTAssertTrue(f.router.nodes.isEmpty && f.input.muted.isEmpty)
        try XCTUnwrap(sheet.0.actions[0].handler)()
        XCTAssertEqual(f.router.nodes.map { $0.0 }, ["a"])
        XCTAssertTrue(f.router.nodes[0].1 === f.view)
        XCTAssertTrue(f.input.muted.isEmpty)
    }

    func testAlternativeEndpointMuteDoesNotTriggerNodeNavigation() throws {
        let f = try NetworkIssueContractFixture(issues: [.network(chains: [NetworkIssueContractFixture.chain("a", nodes: 2)])])
        f.ready(); f.select()
        try XCTUnwrap(f.router.sheets.first?.0.actions[1].handler)()
        XCTAssertEqual(f.input.muted, ["a"])
        XCTAssertTrue(f.router.nodes.isEmpty)
    }

    func testActionIndexUsesTheCurrentSecondRenderedIssue() throws {
        let f = try NetworkIssueContractFixture(issues: [.network(chains: [NetworkIssueContractFixture.chain("a"), NetworkIssueContractFixture.chain("b", nodes: 2)])])
        f.ready(); f.select(1)
        try XCTUnwrap(f.router.sheets.first?.0.actions.first?.handler)()
        XCTAssertEqual(f.router.nodes.map { $0.0 }, ["b"])
    }

    func testOldSwitchNodeActionCannotNavigateThroughReplacementScreen() throws {
        let f = try NetworkIssueContractFixture(issues: [.network(chains: [NetworkIssueContractFixture.chain("a", nodes: 2)])])
        f.ready(); f.select()
        let action = try XCTUnwrap(f.router.sheets.first?.0.actions.first?.handler)
        let replacement = NetworkIssueViewProbe()
        f.presenter.didLoad(view: replacement)
        action()
        XCTAssertTrue(f.router.nodes.isEmpty)
    }

    func testOldSingleNodeMuteCannotApplyAfterScreenReplacement() throws {
        let f = try NetworkIssueContractFixture(issues: [.network(chains: [NetworkIssueContractFixture.chain()])])
        f.ready(); f.select()
        let action = try XCTUnwrap(f.router.sheets.first?.0.actions.first?.handler)
        let replacement = NetworkIssueViewProbe()
        f.presenter.didLoad(view: replacement)
        action()
        XCTAssertTrue(f.input.muted.isEmpty)
    }

    func testOldAlternativeNodeMuteCannotApplyAfterScreenReplacement() throws {
        let f = try NetworkIssueContractFixture(issues: [.network(chains: [NetworkIssueContractFixture.chain(nodes: 2)])])
        f.ready(); f.select()
        let action = try XCTUnwrap(f.router.sheets.first?.0.actions[1].handler)
        let replacement = NetworkIssueViewProbe()
        f.presenter.didLoad(view: replacement)
        action()
        XCTAssertTrue(f.input.muted.isEmpty)
    }

    func testOldSkipCannotChangeAccountPreferencesAfterScreenReplacement() throws {
        let f = try account()
        let request = try XCTUnwrap(f.router.options.first)
        let replacement = NetworkIssueViewProbe()
        f.presenter.didLoad(view: replacement)
        request.skip(request.model.chain)
        XCTAssertTrue(f.input.unused.isEmpty)
    }

    func testOldSkipCannotChangePreferencesOfAReplacementWallet() throws {
        let f = try account()
        let request = try XCTUnwrap(f.router.options.first)
        f.presenter.didReceiveWallet(wallet: NetworkIssueContractFixture.wallet(id: "new-owner"))
        request.skip(request.model.chain)
        XCTAssertTrue(f.input.unused.isEmpty)
    }

    func testDismissedScreenCannotLaterNavigateUsingItsOldAlert() throws {
        let f = try NetworkIssueContractFixture(issues: [.network(chains: [NetworkIssueContractFixture.chain(nodes: 2)])])
        f.ready(); f.select()
        let action = try XCTUnwrap(f.router.sheets.first?.0.actions.first?.handler)
        f.presenter.dissmis()
        action()
        XCTAssertEqual(f.router.dismissals.count, 1)
        XCTAssertTrue(f.router.nodes.isEmpty)
    }
}
