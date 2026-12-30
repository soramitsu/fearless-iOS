import FearlessWalletConnect
import XCTest
@testable import fearless

@MainActor
final class WCProposalActionTests: WCProposalTestCase {
    func testApprovalContainsOnlyTheSelectedWalletAndPermittedChains() async throws {
        let fixture = try await ready()
        defer { fixture.transport.close() }
        await start(fixture) { fixture.presenter.mainActionButtonDidTapped() }
        // The two chains ask for different methods, so each one is granted only its own.
        let namespaces = try approved(fixture)
        XCTAssertEqual(Set(namespaces.keys), [fixture.data.caip(0), fixture.data.caip(1)])
        for (chain, method) in ["polkadot_signMessage", "polkadot_signTransaction"].enumerated() {
            let namespace = try XCTUnwrap(namespaces[fixture.data.caip(chain)])
            XCTAssertEqual(
                namespace.accounts.map(\.absoluteString),
                [fixture.data.caip(chain) + ":" + (try fixture.data.address(0, chain: chain))]
            )
            XCTAssertEqual(namespace.methods, [method])
        }
        await succeed(fixture)
        XCTAssertEqual(fixture.view.stops, 1)
        XCTAssertEqual(fixture.router.dismissals, 0)
        fixture.router.completions[0]()
        XCTAssertEqual(fixture.router.dismissals, 1)
    }

    func testDeselectedOptionalChainsNeverReachApproval() async throws {
        let fixture = try await ready()
        defer { fixture.transport.close() }
        fixture.presenter.selectedChain(ids: nil)
        await start(fixture) { fixture.presenter.mainActionButtonDidTapped() }
        let namespace = try XCTUnwrap(approved(fixture)["polkadot"])
        XCTAssertEqual(namespace.accounts.map { $0.blockchain.absoluteString }, [fixture.data.caip(0)])
        XCTAssertEqual(namespace.methods, ["polkadot_signMessage"])
        XCTAssertEqual(namespace.events, ["accountsChanged"])
    }

    func testWalletToggleChangesTheActualApprovedAccounts() async throws {
        let fixture = try await ready()
        defer { fixture.transport.close() }
        fixture.presenter
            .didSelectRowAt(
                try fixture
                    .row { if case let .wallet(row) = $0 { return row.metaId == "alice" }; return false }
            )
        fixture.presenter
            .didSelectRowAt(
                try fixture
                    .row { if case let .wallet(row) = $0 { return row.metaId == "bob" }; return false }
            )
        await start(fixture) { fixture.presenter.mainActionButtonDidTapped() }
        let namespaces = try approved(fixture)
        XCTAssertEqual(Set(namespaces.keys), [fixture.data.caip(0), fixture.data.caip(1)])
        XCTAssertEqual(
            Set(namespaces.values.flatMap(\.accounts).map(\.address)),
            [try fixture.data.address(1), try fixture.data.address(1, chain: 1)]
        )
    }

    func testNoSelectedWalletFailsBeforeSubmitting() async throws {
        let fixture = try await ready()
        let shown = expectation(description: "missing required account is shown")
        fixture.router.onAlert = { shown.fulfill() }
        fixture.presenter.didSelectRowAt(try fixture.row { if case .wallet = $0 { return true }; return false })
        fixture.presenter.mainActionButtonDidTapped()
        await fulfillment(of: [shown], timeout: 2)
        XCTAssertTrue(fixture.transport.submitted.isEmpty)
        XCTAssertEqual(fixture.router.alerts.first?.message, AutoNamespacesError.requiredAccountsNotSatisfied.localizedDescription)
    }

    func testExplicitRejectSubmitsTheOriginalProposal() async throws {
        let fixture = try await ready()
        defer { fixture.transport.close() }
        await start(fixture) { fixture.presenter.rejectButtonDidTapped() }
        guard case let .reject(proposal) = try XCTUnwrap(fixture.transport.submitted.first)
        else { return XCTFail("Expected rejection") }
        XCTAssertEqual(proposal.id, try fixture.data.proposal().id)
        XCTAssertEqual(proposal.requiredNamespaces, try fixture.data.proposal().requiredNamespaces)
        await succeed(fixture)
        XCTAssertEqual(fixture.router.completions.count, 1)
        XCTAssertTrue(fixture.transport.disconnected.isEmpty)
    }

    func testDisconnectUsesTheActiveSessionTopicAndLoadingLifecycle() async throws {
        let fixture = try await ready(active: true)
        defer { fixture.transport.close() }
        await start(fixture) { fixture.presenter.mainActionButtonDidTapped() }
        XCTAssertEqual(fixture.transport.disconnected, ["fixture-topic"])
        XCTAssertEqual(fixture.view.starts, 1)
        await succeed(fixture)
        XCTAssertEqual(fixture.view.stops, 1)
        XCTAssertTrue(fixture.transport.submitted.isEmpty)
    }

    func testDisconnectFailureStopsLoadingAndPresentsTheActualError() async throws {
        let fixture = try await ready(active: true)
        defer { fixture.transport.close() }
        await start(fixture) { fixture.presenter.mainActionButtonDidTapped() }
        let shown = expectation(description: "disconnect failure presented")
        fixture.router.onAlert = { shown.fulfill() }
        fixture.transport
            .finish(.failure(NSError(
                domain: "Fixture",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: "Disconnected RPC"]
            )))
        await fulfillment(of: [shown], timeout: 2)
        XCTAssertEqual(fixture.view.stops, 1)
        XCTAssertEqual(fixture.router.alerts.first?.message, "Disconnected RPC")
        XCTAssertTrue(fixture.router.completions.isEmpty)
    }

    func testApprovalFailureCanBeRetriedBeforeClosingItsError() async throws {
        let fixture = try await ready()
        defer { fixture.transport.close() }
        await start(fixture) { fixture.presenter.mainActionButtonDidTapped() }
        let shown = expectation(description: "approval failure presented")
        fixture.router.onAlert = { shown.fulfill() }
        fixture.transport.finish(.failure(NSError(domain: "Fixture", code: 2)))
        await fulfillment(of: [shown], timeout: 2)
        fixture.router.onAlert = nil
        await start(fixture) { fixture.presenter.mainActionButtonDidTapped() }
        XCTAssertEqual(fixture.transport.submitted.count, 2)
        await succeed(fixture)
        XCTAssertEqual(fixture.router.completions.count, 1)
    }

    func testUnsupportedMethodWaitsForTheWarningDecision() async throws {
        let fixture = try await ready(unsupported: true)
        defer { fixture.transport.close() }
        fixture.presenter.mainActionButtonDidTapped()
        XCTAssertTrue(fixture.transport.submitted.isEmpty)
        let actions = try XCTUnwrap(fixture.router.warnings.first)
        XCTAssertEqual(actions.count, 2)
        let shown = expectation(description: "the refusal is presented")
        fixture.router.onAlert = { shown.fulfill() }
        await noSubmission(fixture) { actions[0].handler?() }
        await fulfillment(of: [shown], timeout: 2)
        XCTAssertEqual(
            fixture.router.alerts.first?.message,
            AutoNamespacesError.requiredMethodsNotSatisfied.localizedDescription
        )
        XCTAssertTrue(fixture.transport.submitted.isEmpty, "Approving past the warning must not grant an unsupported method")
        XCTAssertTrue(fixture.router.completions.isEmpty)
    }

    func testUnsupportedMethodWarningCanRejectWithoutApproval() async throws {
        let fixture = try await ready(unsupported: true)
        defer { fixture.transport.close() }
        fixture.presenter.mainActionButtonDidTapped()
        let actions = try XCTUnwrap(fixture.router.warnings.first)
        await start(fixture) { actions[1].handler?() }
        guard case .reject = try XCTUnwrap(fixture.transport.submitted.first) else { return XCTFail("Expected reject") }
        XCTAssertEqual(fixture.transport.submitted.count, 1)
    }

    func testActiveSessionRejectButtonDoesNotSubmitAProposal() async throws {
        let fixture = try await ready(active: true)
        await noSubmission(fixture) { fixture.presenter.rejectButtonDidTapped() }
        XCTAssertTrue(fixture.transport.submitted.isEmpty)
        XCTAssertTrue(fixture.transport.disconnected.isEmpty)
    }
}
