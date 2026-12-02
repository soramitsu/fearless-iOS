import FearlessWalletConnect
import UIKit
import XCTest
@testable import fearless

@MainActor
final class WCProposalSetupTests: WCProposalTestCase {
    func testWalletsThenChainsPublishesOnlyAfterBothInputs() async throws {
        let fixture = try WCProposalHarness()
        fixture.load(ready: false)
        XCTAssertEqual(fixture.transport.setups, 1)
        fixture.transport.output?.didReceive(walletsResult: .success(fixture.data.wallets))
        await drain()
        XCTAssertTrue(fixture.view.models.isEmpty)
        fixture.transport.output?.didReceive(chainsResult: .success(fixture.data.chains))
        await drain()
        XCTAssertEqual(fixture.view.models.count, 1)
        XCTAssertEqual(try fixture.selectedWallets(), ["alice"])
    }

    func testChainsThenWalletsPublishesTheSameSelection() async throws {
        let fixture = try WCProposalHarness()
        fixture.load(ready: false)
        fixture.transport.output?.didReceive(chainsResult: .success(fixture.data.chains))
        await drain()
        XCTAssertTrue(fixture.view.models.isEmpty)
        fixture.transport.output?.didReceive(walletsResult: .success(fixture.data.wallets))
        await drain()
        XCTAssertEqual(try fixture.selectedWallets(), ["alice"])
    }

    func testSynchronousSetupOutputCanReachTheAlreadyAttachedView() async throws {
        let fixture = try WCProposalHarness()
        fixture.transport.onSetup = { output in
            output.didReceive(walletsResult: .success(fixture.data.wallets))
            output.didReceive(chainsResult: .success(fixture.data.chains))
        }
        fixture.load(ready: false)
        fixture.transport.onSetup = nil
        await drain()
        XCTAssertEqual(fixture.view.models.count, 1)
        XCTAssertEqual(try fixture.selectedWallets(), ["alice"])
    }

    func testEmptyWalletInputWaitsForAUsableWalletRefresh() async throws {
        let fixture = try WCProposalHarness()
        fixture.load(ready: false)
        fixture.transport.output?.didReceive(chainsResult: .success(fixture.data.chains))
        fixture.transport.output?.didReceive(walletsResult: .success([]))
        await drain()
        XCTAssertTrue(fixture.view.models.isEmpty)
        fixture.transport.output?.didReceive(walletsResult: .success([fixture.data.wallets[1]]))
        await drain()
        XCTAssertEqual(try fixture.selectedWallets(), ["bob"])
    }

    func testEmptyChainsWaitForAUsableCatalogueRefresh() async throws {
        let fixture = try WCProposalHarness()
        fixture.load(ready: false)
        fixture.transport.output?.didReceive(walletsResult: .success(fixture.data.wallets))
        fixture.transport.output?.didReceive(chainsResult: .success([]))
        await drain()
        XCTAssertTrue(fixture.view.models.isEmpty)
        fixture.transport.output?.didReceive(chainsResult: .success(fixture.data.chains))
        await drain()
        XCTAssertEqual(fixture.view.models.count, 1)
    }

    func testWalletRepositoryFailureIsLoggedWithoutInventingWalletRows() async throws {
        let fixture = try WCProposalHarness()
        fixture.load(ready: false)
        fixture.transport.output?.didReceive(chainsResult: .success(fixture.data.chains))
        fixture.transport.output?.didReceive(walletsResult: .failure(NSError(domain: "wallets", code: 1)))
        await drain()
        XCTAssertEqual(fixture.logger.errorCount, 1)
        XCTAssertTrue(fixture.view.models.isEmpty)
        XCTAssertTrue(fixture.transport.submitted.isEmpty)
    }

    func testChainRepositoryFailureIsLoggedWithoutInventingChains() async throws {
        let fixture = try WCProposalHarness()
        fixture.load(ready: false)
        fixture.transport.output?.didReceive(walletsResult: .success(fixture.data.wallets))
        fixture.transport.output?.didReceive(chainsResult: .failure(NSError(domain: "chains", code: 1)))
        await drain()
        XCTAssertEqual(fixture.logger.errorCount, 1)
        XCTAssertTrue(fixture.view.models.isEmpty)
    }

    func testUnresolvableRequiredChainShowsAnErrorAndNoApproval() async throws {
        let fixture = try WCProposalHarness()
        let shown = expectation(description: "factory failure is presented")
        fixture.router.onAlert = { shown.fulfill() }
        fixture.load(ready: false)
        fixture.transport.output?.didReceive(walletsResult: .success(fixture.data.wallets))
        fixture.transport.output?.didReceive(chainsResult: .success([fixture.data.chains[1]]))
        await fulfillment(of: [shown], timeout: 2)
        XCTAssertTrue(fixture.view.models.isEmpty)
        XCTAssertTrue(fixture.transport.submitted.isEmpty)
        XCTAssertEqual(fixture.router.alerts.first?.message, AutoNamespacesError.requiredChainsNotSatisfied.localizedDescription)
        fixture.router.alerts.first?.dismissCompletion?()
        XCTAssertEqual(fixture.router.dismissals, 1)
    }

    func testRequiredNetworksRouteIsReadOnlyAndContainsOnlyRequiredChains() async throws {
        let fixture = try await ready()
        let row = try fixture.row { if case .requiredNetworks = $0 { return true }; return false }
        fixture.presenter.didSelectRowAt(row)
        let routed = try XCTUnwrap(fixture.router.networks.last)
        XCTAssertFalse(routed.canSelect)
        XCTAssertEqual(routed.data, [fixture.data.chains[0].chainId])
        XCTAssertEqual(routed.selected, routed.data)
        XCTAssertTrue(routed.output === fixture.presenter)
    }

    func testOptionalNetworksRouteUsesTheCurrentExplicitSelection() async throws {
        let fixture = try await ready()
        fixture.presenter.selectedChain(ids: [])
        let row = try fixture.row { if case .optionalNetworks = $0 { return true }; return false }
        fixture.presenter.didSelectRowAt(row)
        let routed = try XCTUnwrap(fixture.router.networks.last)
        XCTAssertTrue(routed.canSelect)
        XCTAssertEqual(routed.data, [fixture.data.chains[1].chainId])
        XCTAssertEqual(routed.selected, [])
    }

    func testInvalidAndInformationalRowsDoNotNavigateOrChangeSelection() async throws {
        let fixture = try await ready()
        let count = fixture.view.models.count
        fixture.presenter.didSelectRowAt(IndexPath(row: -1, section: 0))
        fixture.presenter.didSelectRowAt(IndexPath(row: 999, section: 0))
        fixture.presenter.didSelectRowAt(IndexPath(row: 0, section: 0))
        XCTAssertEqual(fixture.view.models.count, count)
        XCTAssertTrue(fixture.router.networks.isEmpty)
        XCTAssertEqual(try fixture.selectedWallets(), ["alice"])
    }

    func testOptionalDeselectionSurvivesWalletRepositoryRefresh() async throws {
        let fixture = try await ready()
        fixture.presenter.selectedChain(ids: [])
        fixture.transport.output?.didReceive(walletsResult: .success(fixture.data.wallets))
        await drain()
        let row = try fixture.row { if case .optionalNetworks = $0 { return true }; return false }
        fixture.presenter.didSelectRowAt(row)
        XCTAssertEqual(fixture.router.networks.last?.selected, [])
    }

    func testWalletSelectionSurvivesEquivalentChainRefresh() async throws {
        let fixture = try await ready()
        let alice = try fixture.row { if case let .wallet(row) = $0 { return row.metaId == "alice" }; return false }
        let bob = try fixture.row { if case let .wallet(row) = $0 { return row.metaId == "bob" }; return false }
        fixture.presenter.didSelectRowAt(alice)
        fixture.presenter.didSelectRowAt(bob)
        XCTAssertEqual(try fixture.selectedWallets(), ["bob"])
        fixture.transport.output?.didReceive(chainsResult: .success(fixture.data.chains))
        await drain()
        XCTAssertEqual(try fixture.selectedWallets(), ["bob"])
    }

    func testNilOptionalSelectionSurvivesRefreshAndIsExcludedFromApproval() async throws {
        let fixture = try await ready()
        defer { fixture.transport.close() }
        fixture.presenter.selectedChain(ids: nil)
        fixture.transport.output?.didReceive(walletsResult: .success(fixture.data.wallets))
        await drain()
        let row = try fixture.row { if case .optionalNetworks = $0 { return true }; return false }
        fixture.presenter.didSelectRowAt(row)
        XCTAssertNil(fixture.router.networks.last?.selected)
        await start(fixture) { fixture.presenter.mainActionButtonDidTapped() }
        let namespace = try XCTUnwrap(approved(fixture)["polkadot"])
        XCTAssertEqual(namespace.accounts.map { $0.blockchain.absoluteString }, [fixture.data.caip(0)])
    }

    func testAllWalletsDeselectedRemainDeselectedAcrossRefresh() async throws {
        let fixture = try await ready()
        let alice = try fixture.row { if case let .wallet(row) = $0 { return row.metaId == "alice" }; return false }
        fixture.presenter.didSelectRowAt(alice)
        XCTAssertEqual(try fixture.selectedWallets(), [])
        fixture.transport.output?.didReceive(chainsResult: .success(fixture.data.chains))
        await drain()
        XCTAssertEqual(try fixture.selectedWallets(), [])
    }

    func testRemovedSelectedWalletIsNotReplacedByAnUnchosenWallet() async throws {
        let fixture = try await ready()
        let alice = try fixture.row { if case let .wallet(row) = $0 { return row.metaId == "alice" }; return false }
        let bob = try fixture.row { if case let .wallet(row) = $0 { return row.metaId == "bob" }; return false }
        fixture.presenter.didSelectRowAt(alice)
        fixture.presenter.didSelectRowAt(bob)
        fixture.transport.output?.didReceive(walletsResult: .success([fixture.data.wallets[0]]))
        await drain()
        XCTAssertEqual(try fixture.selectedWallets(), [])
    }
}
