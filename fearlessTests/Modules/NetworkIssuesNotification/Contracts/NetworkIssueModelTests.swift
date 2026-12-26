@testable import fearless
import Foundation
import SSFModels
import XCTest

@MainActor
final class NetworkIssueModelTests: XCTestCase {
    private let factory = NetworkIssuesNotificationViewModelFactory()
    private let locale = Locale(identifier: "en")

    func testEmptyIssuesProduceNoInventedRows() {
        XCTAssertTrue(factory.buildViewModel(for: [], locale: locale, chainSettings: []).isEmpty)
    }

    func testEmptyGroupsProduceNoRows() {
        XCTAssertTrue(factory.buildViewModel(for: [.network(chains: []), .missingAccount(chains: [])], locale: locale, chainSettings: []).isEmpty)
    }

    func testSingleNodeFailureOffersResolveWithExactNetworkLabel() throws {
        let chain = NetworkIssueContractFixture.chain("single")
        let row = try XCTUnwrap(factory.buildViewModel(for: [.network(chains: [chain])], locale: locale, chainSettings: []).first)
        XCTAssertEqual(row.chain.chainId, "single")
        XCTAssertEqual(row.chainNameTitle, "Network single " + R.string.localizable.commonNetwork(preferredLanguages: ["en"]))
        XCTAssertEqual(row.issueDescription, R.string.localizable.networkIssueStub(preferredLanguages: ["en"]))
        guard case let .networkUnavailible(title) = row.buttonType else { return XCTFail("Expected resolve for the sole failed endpoint") }
        XCTAssertEqual(title, R.string.localizable.commonResolve(preferredLanguages: ["en"]))
    }

    func testMultipleEndpointsOfferSwitchNode() throws {
        let row = try XCTUnwrap(factory.buildViewModel(for: [.network(chains: [NetworkIssueContractFixture.chain(nodes: 2)])], locale: locale, chainSettings: []).first)
        guard case let .switchNode(title) = row.buttonType else { return XCTFail("Alternative endpoint must be selectable") }
        XCTAssertEqual(title, R.string.localizable.switchNode(preferredLanguages: ["en"]))
        XCTAssertEqual(row.issueDescription, R.string.localizable.networkIssueNodeUnavailable(preferredLanguages: ["en"]))
    }

    func testNoConfiguredEndpointCannotOfferSwitchingToANonexistentNode() throws {
        let row = try XCTUnwrap(factory.buildViewModel(for: [.network(chains: [NetworkIssueContractFixture.chain(nodes: 0)])], locale: locale, chainSettings: []).first)
        guard case .networkUnavailible = row.buttonType else { return XCTFail("No endpoint exists to switch to") }
    }

    func testMutedNetworkIsRemovedWithoutRemovingOtherNetworks() {
        let a = NetworkIssueContractFixture.chain("a"), b = NetworkIssueContractFixture.chain("b")
        let rows = factory.buildViewModel(for: [.network(chains: [a, b])], locale: locale, chainSettings: [ChainSettings(chainId: "a", autobalanced: true, issueMuted: true)])
        XCTAssertEqual(rows.map { $0.chain.chainId }, ["b"])
    }

    func testUnmutedSettingsPreserveNetwork() {
        let a = NetworkIssueContractFixture.chain("a")
        let rows = factory.buildViewModel(for: [.network(chains: [a])], locale: locale, chainSettings: [.defaultSettings(for: "a")])
        XCTAssertEqual(rows.map { $0.chain.chainId }, ["a"])
    }

    func testUnrelatedMutedSettingsDoNotHideCurrentNetwork() {
        let rows = factory.buildViewModel(for: [.network(chains: [NetworkIssueContractFixture.chain("a")])], locale: locale, chainSettings: [ChainSettings(chainId: "other", autobalanced: false, issueMuted: true)])
        XCTAssertEqual(rows.map { $0.chain.chainId }, ["a"])
    }

    func testMissingAccountRemainsActionableWhenNetworkIssueIsMuted() throws {
        let a = NetworkIssueContractFixture.chain("a")
        let rows = factory.buildViewModel(for: [.network(chains: [a]), .missingAccount(chains: [a])], locale: locale, chainSettings: [ChainSettings(chainId: "a", autobalanced: true, issueMuted: true)])
        XCTAssertEqual(rows.count, 1)
        let row = try XCTUnwrap(rows.first)
        guard case let .missingAccount(title) = row.buttonType else { return XCTFail("Only the account issue must remain") }
        XCTAssertEqual(title, R.string.localizable.accountsAddAccount(preferredLanguages: ["en"]))
        XCTAssertEqual(row.chainNameTitle, "Network a")
        XCTAssertEqual(row.issueDescription, R.string.localizable.manageAssetsAccountMissingText(preferredLanguages: ["en"]))
    }

    func testDistinctIssueGroupsAndTheirNetworkOrderArePreserved() {
        let a = NetworkIssueContractFixture.chain("a"), b = NetworkIssueContractFixture.chain("b"), c = NetworkIssueContractFixture.chain("c")
        let rows = factory.buildViewModel(for: [.missingAccount(chains: [c]), .network(chains: [b, a])], locale: locale, chainSettings: [])
        XCTAssertEqual(rows.map { $0.chain.chainId }, ["c", "b", "a"])
        guard case .missingAccount = rows[0].buttonType, case .networkUnavailible = rows[1].buttonType else { return XCTFail("Issue identity must survive flattening") }
    }

    func testMissingIconDoesNotInventRemoteImageWork() {
        let rows = factory.buildViewModel(for: [.network(chains: [NetworkIssueContractFixture.chain()]), .missingAccount(chains: [NetworkIssueContractFixture.chain("b")])], locale: locale, chainSettings: [])
        XCTAssertEqual(rows.count, 2)
        XCTAssertTrue(rows.allSatisfy { $0.imageViewViewModel == nil })
    }

    func testLocaleControlsBothIssueDescriptionAndButtonTitle() throws {
        let row = try XCTUnwrap(factory.buildViewModel(for: [.missingAccount(chains: [NetworkIssueContractFixture.chain()])], locale: Locale(identifier: "ja"), chainSettings: []).first)
        XCTAssertEqual(row.issueDescription, R.string.localizable.manageAssetsAccountMissingText(preferredLanguages: ["ja"]))
        guard case let .missingAccount(title) = row.buttonType else { return XCTFail("Missing-account action expected") }
        XCTAssertEqual(title, R.string.localizable.accountsAddAccount(preferredLanguages: ["ja"]))
    }
}
