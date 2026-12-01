@testable import fearless
import Foundation
import SSFModels
import SSFQRService
import XCTest

@MainActor
final class WalletMainPresenterTests: XCTestCase {
    func testLoadConnectsOutputAndBuildsDefaultWalletModel() async throws {
        let f = try WalletMainContractFixture()
        XCTAssertTrue(f.input.output === f.presenter)
        XCTAssertEqual(f.input.setups, 1)
        let request = try XCTUnwrap(f.factory.requests.first)
        XCTAssertEqual(request.filter.identifier, "all")
        XCTAssertEqual(request.wallet, WalletMainContractFixture.wallet())
        XCTAssertTrue(request.chains.isEmpty)
        await WalletMainContractFixture.drainMain()
        XCTAssertEqual(f.view.models.map(\.walletName), [request.wallet.name])
    }

    func testAllNetworksPropagatesFullOrderedChainListWithoutExtraFilters() throws {
        let f = try WalletMainContractFixture()
        let chains = [WalletMainContractFixture.chain("b"), WalletMainContractFixture.chain("a")]
        f.presenter.didReceiveSelected(tuple: (.all, chains))
        XCTAssertEqual(f.factory.requests.last?.chains.map(\.chainId), ["b", "a"])
        XCTAssertEqual(f.nft.selections.last??.map(\.chainId), ["b", "a"])
        XCTAssertEqual(f.assets.requests.last?.filters, [])
        XCTAssertEqual(f.assets.requests.last?.sortCount, 0)
        XCTAssertEqual(f.assets.requests.last?.network?.identifier, "all")
    }

    func testSpecificNetworkUsesExactChainForBothChildModules() throws {
        let f = try WalletMainContractFixture()
        let chains = [WalletMainContractFixture.chain("a"), WalletMainContractFixture.chain("b")]
        f.presenter.didReceiveSelected(tuple: (.chain("b"), chains))
        XCTAssertEqual(f.factory.requests.last?.chains.map(\.chainId), ["b"])
        XCTAssertEqual(f.assets.requests.last?.filters, [.chainId("b")])
        XCTAssertEqual(f.nft.selections.last??.map(\.chainId), ["b"])
    }

    func testPopularNetworksIncludeRankedChainsOnly() throws {
        let f = try WalletMainContractFixture()
        let chains = [WalletMainContractFixture.chain("ranked", ranked: true), WalletMainContractFixture.chain("other")]
        f.presenter.didReceiveSelected(tuple: (.popular, chains))
        XCTAssertEqual(f.assets.requests.last?.filters, [.chainIds(["ranked"])])
        XCTAssertEqual(f.nft.selections.last??.map(\.chainId), ["ranked"])
        XCTAssertEqual(f.factory.requests.last?.filter.identifier, "popular")
    }

    func testPopularEmptySelectionIsAnExplicitEmptyChainFilter() throws {
        let f = try WalletMainContractFixture()
        f.presenter.didReceiveSelected(tuple: (.popular, [WalletMainContractFixture.chain("unranked")]))
        XCTAssertEqual(f.assets.requests.last?.filters, [.chainIds([])])
        XCTAssertEqual(f.nft.selections.last??.count, 0)
    }

    func testFavouriteNetworksUseCurrentWalletAndPreserveNetworkOrder() throws {
        let f = try WalletMainContractFixture(wallet: WalletMainContractFixture.wallet(favourites: ["a", "c"]))
        let chains = ["c", "b", "a"].map { WalletMainContractFixture.chain($0) }
        f.presenter.didReceiveSelected(tuple: (.favourite, chains))
        XCTAssertEqual(f.assets.requests.last?.filters, [.chainIds(["c", "a"])])
        XCTAssertEqual(f.nft.selections.last??.map(\.chainId), ["c", "a"])
    }

    func testFavouriteEmptySelectionDoesNotFallBackToAllNetworks() throws {
        let f = try WalletMainContractFixture()
        f.presenter.didReceiveSelected(tuple: (.favourite, [WalletMainContractFixture.chain("a")]))
        XCTAssertEqual(f.assets.requests.last?.filters, [.chainIds([])])
        XCTAssertEqual(f.factory.requests.last?.chains.count, 0)
    }

    func testUnknownChainDoesNotPublishOrChangeCommittedSelection() throws {
        let f = try WalletMainContractFixture()
        let chains = [WalletMainContractFixture.chain("a")]
        f.presenter.didReceiveSelected(tuple: (.chain("a"), chains))
        let requests = f.factory.requests.count
        f.presenter.didReceiveSelected(tuple: (.chain("missing"), chains))
        XCTAssertEqual(f.factory.requests.count, requests)
        XCTAssertEqual(f.assets.requests.count, 1)
        f.presenter.applyLocalization()
        XCTAssertEqual(f.factory.requests.last?.filter.identifier, "a")
        XCTAssertEqual(f.factory.requests.last?.chains.map(\.chainId), ["a"])
    }

    func testWalletReplacementRefreshesBalanceWithExactNewWallet() throws {
        let f = try WalletMainContractFixture()
        let next = WalletMainContractFixture.wallet(id: "synthetic-main-two")
        f.presenter.didReceiveAccount(next)
        let replacement = try XCTUnwrap(f.balance.replacements.first)
        guard case let .networkManagement(wallet) = replacement else { return XCTFail("Expected network balance context") }
        XCTAssertEqual(wallet, next)
        XCTAssertEqual(f.factory.requests.last?.wallet, next)
    }

    func testWalletReplacementRecomputesFavouriteChildrenForNewOwner() throws {
        let f = try WalletMainContractFixture(wallet: WalletMainContractFixture.wallet(favourites: ["a"]))
        f.presenter.didReceiveSelected(tuple: (.favourite, [WalletMainContractFixture.chain("a"), WalletMainContractFixture.chain("b")]))
        f.presenter.didReceiveAccount(WalletMainContractFixture.wallet(id: "next", favourites: ["b"]))
        XCTAssertEqual(f.assets.requests.last?.filters, [.chainIds(["b"])])
        XCTAssertEqual(f.nft.selections.last??.map(\.chainId), ["b"])
        XCTAssertEqual(f.factory.requests.last?.chains.map(\.chainId), ["b"])
    }

    func testQueuedOldViewModelCannotBeDeliveredToReplacementScreen() async throws {
        let f = try WalletMainContractFixture()
        let replacement = WalletMainViewProbe()
        f.presenter.didLoad(view: replacement)
        await WalletMainContractFixture.drainMain()
        XCTAssertTrue(f.view.models.isEmpty)
        XCTAssertEqual(replacement.models.count, 1)
    }

    func testCurrentSelectedFilterSurvivesLocalization() async throws {
        let f = try WalletMainContractFixture()
        f.presenter.didReceiveSelected(tuple: (.popular, [WalletMainContractFixture.chain("a", ranked: true)]))
        await WalletMainContractFixture.drainMain()
        f.presenter.applyLocalization()
        await WalletMainContractFixture.drainMain()
        XCTAssertEqual(f.view.models.last?.selectedFilter, "popular")
        XCTAssertEqual(f.factory.requests.last?.chains.map(\.chainId), ["a"])
    }

    func testWalletManagementRouteCarriesActualModuleOutput() throws {
        let f = try WalletMainContractFixture()
        f.presenter.didTapOnSwitchWallet()
        XCTAssertEqual(f.router.routes.map(\.name), ["wallets"])
        XCTAssertTrue(f.router.routes.first?.view === f.view)
        XCTAssertTrue(f.router.managementOutput === f.presenter)
    }

    func testScanRouteCarriesActualModuleOutput() throws {
        let f = try WalletMainContractFixture()
        f.presenter.didTapOnQR()
        XCTAssertEqual(f.router.routes.map(\.name), ["qr"])
        XCTAssertTrue(f.router.qrOutput === f.presenter)
        XCTAssertTrue(f.router.routes.first?.view === f.view)
    }

    func testSearchRouteUsesMostRecentlySelectedWallet() throws {
        let f = try WalletMainContractFixture()
        let next = WalletMainContractFixture.wallet(id: "new-search-owner")
        f.presenter.didReceiveAccount(next)
        f.presenter.didTapSearch()
        XCTAssertEqual(f.router.routes.last?.name, "search")
        XCTAssertEqual(f.router.routes.last?.wallet, next)
        XCTAssertTrue(f.router.routes.last?.view === f.view)
    }

    func testNetworkRoutePreservesWalletAndNoSelectionDelegate() throws {
        let f = try WalletMainContractFixture()
        f.presenter.didTapSelectNetwork()
        XCTAssertEqual(f.router.routes.last?.name, "network")
        XCTAssertEqual(f.router.routes.last?.wallet, WalletMainContractFixture.wallet())
        XCTAssertNil(f.router.networkDelegate)
    }

    func testBalanceRoutePreservesWalletAndOwner() throws {
        let f = try WalletMainContractFixture()
        f.presenter.didTapOnBalance()
        XCTAssertEqual(f.router.routes.last?.name, "currency")
        XCTAssertEqual(f.router.routes.last?.wallet, WalletMainContractFixture.wallet())
        XCTAssertTrue(f.router.routes.last?.view === f.view)
    }

    func testAccountScoreUsesPrefixedEthereumAddress() throws {
        let f = try WalletMainContractFixture(wallet: WalletMainContractFixture.wallet(ethereum: true))
        f.presenter.didTapAccountScore()
        XCTAssertEqual(f.router.scoreAddresses, ["0x" + String(repeating: "42", count: 20)])
    }

    func testMissingEthereumAddressDoesNotInventAccountScoreIdentity() throws {
        let f = try WalletMainContractFixture()
        f.presenter.didTapAccountScore()
        XCTAssertEqual(f.router.scoreAddresses.count, 1)
        XCTAssertNil(f.router.scoreAddresses[0])
    }

    func testWalletManagementActionsUseOwningViewAndExplicitImportSource() throws {
        let f = try WalletMainContractFixture()
        f.presenter.showAddNewWallet()
        f.presenter.showImportWallet(defaultSource: .mnemonic)
        f.presenter.showImportGoogle()
        f.presenter.showGetPreinstalledWallet()
        XCTAssertEqual(f.router.routes.map(\.name), ["create", "import", "backup", "preinstalled"])
        XCTAssertTrue(f.router.routes.allSatisfy { $0.view === f.view })
        guard case .mnemonic = try XCTUnwrap(f.router.imports.first) else { return XCTFail("Wrong import source") }
    }

    func testCopiedAddressProducesOneStatusNotification() throws {
        let f = try WalletMainContractFixture()
        f.presenter.addressDidCopied()
        XCTAssertEqual(f.router.statuses, 1)
        XCTAssertTrue(f.router.routes.isEmpty)
    }

    func testInteractorErrorPreservesExactErrorAndOwner() throws {
        let f = try WalletMainContractFixture()
        let error = NSError(domain: "synthetic-main", code: 71)
        f.presenter.didReceiveError(error)
        XCTAssertTrue(f.router.errors.first as NSError? === error)
        XCTAssertTrue(try XCTUnwrap(f.router.errorViews.first) === f.view)
    }

    func testNftAvailabilityCanBeEnabledAndDisabled() throws {
        let f = try WalletMainContractFixture()
        f.presenter.didReceiveNftAvailability(isNftAvailable: true)
        f.presenter.didReceiveNftAvailability(isNftAvailable: false)
        XCTAssertEqual(f.view.availability, [true, false])
    }

    func testStashWarningDoesNotImportUntilItsCapturedActionIsChosen() throws {
        let f = try WalletMainContractFixture()
        f.presenter.didReceiveStashAccountIssue(address: "synthetic-stash-address")
        XCTAssertTrue(f.router.routes.isEmpty)
        let alert = try XCTUnwrap(f.router.alerts.first)
        XCTAssertTrue(alert.0?.contains("synthetic-stash-address") == true)
        XCTAssertEqual(alert.2.count, 1)
        alert.2[0].handler?()
        XCTAssertEqual(f.router.routes.map(\.name), ["import"])
        XCTAssertTrue(f.router.routes.first?.view === f.view)
    }

    func testStaleStashWarningCannotImportThroughReplacementScreen() throws {
        let f = try WalletMainContractFixture()
        f.presenter.didReceiveStashAccountIssue(address: "synthetic-old-stash")
        let action = try XCTUnwrap(f.router.alerts.first?.2.first?.handler)
        let replacement = WalletMainViewProbe()
        f.presenter.didLoad(view: replacement)
        action()
        XCTAssertTrue(f.router.routes.isEmpty)
    }

    func testWalletConnectForwardsExactScannedURIWithoutSendNavigation() async throws {
        let f = try WalletMainContractFixture()
        let called = expectation(description: "Local wallet connect boundary")
        let uri = "wc:synthetic-test-topic@2?relay-protocol=irn"
        f.input.onConnect = { received in XCTAssertEqual(received, uri); called.fulfill() }
        f.presenter.didFinishWith(scanType: .walletConnect(uri))
        await fulfillment(of: [called], timeout: 2)
        XCTAssertEqual(f.input.uris, [uri])
        XCTAssertTrue(f.router.routes.isEmpty)
    }

    func testWalletConnectFailurePresentsExactErrorOnOwningScreen() async throws {
        let f = try WalletMainContractFixture()
        let failed = expectation(description: "Observed local failure")
        let error = NSError(domain: "synthetic-wallet-connect", code: 29)
        f.input.onConnect = { _ in throw error }
        f.router.onError = { failed.fulfill() }
        f.presenter.didFinishWith(scanType: .walletConnect("wc:synthetic-failure@2"))
        await fulfillment(of: [failed], timeout: 2)
        XCTAssertTrue(f.router.errors.first as NSError? === error)
        XCTAssertTrue(try XCTUnwrap(f.router.errorViews.first) === f.view)
    }
}
