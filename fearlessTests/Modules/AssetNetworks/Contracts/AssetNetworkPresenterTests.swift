import BigInt
@testable import fearless
import Foundation
import SSFModels
import XCTest

@MainActor
final class AssetNetworkPresenterTests: XCTestCase {
    func testLoadConnectsExactInteractorOutputOnce() throws {
        let f = try AssetNetworkContractFixture()
        XCTAssertEqual(f.input.setups, 1)
        XCTAssertTrue(f.input.output === f.presenter)
        XCTAssertTrue(f.view.models.isEmpty)
    }

    func testAvailableNetworksRenderWhenRegistryArrivesBeforeBalances() async throws {
        let f = try AssetNetworkContractFixture(), a = AssetNetworkContractData.asset("Available")
        f.presenter.didReceiveChainAssets([a])
        await AssetNetworkContractData.drainMain()
        XCTAssertEqual(f.view.models.last?.map(\.chainAsset.chain.chainId), [a.chain.chainId])
        XCTAssertEqual(f.view.models.last?.first?.cryptoBalanceLabelText, "0 DOT")
    }

    func testAbsentInitialBalanceCannotLeaveAvailableNetworkInvisible() async throws {
        let f = try AssetNetworkContractFixture(), a = AssetNetworkContractData.asset("Available")
        f.presenter.didReceiveChainAssets([a])
        f.presenter.didReceiveAccountInfo(result: .success(nil), for: a)
        await AssetNetworkContractData.drainMain()
        XCTAssertEqual(f.view.models.last?.map(\.chainAsset.chain.chainId), [a.chain.chainId])
    }

    func testRemovingRegistryAssetsClearsPreviouslyVisibleRows() async throws {
        let f = try AssetNetworkContractFixture(), a = AssetNetworkContractData.asset("Old")
        f.presenter.didReceiveChainAssets([a])
        f.presenter.didReceive(chainSettings: [])
        await AssetNetworkContractData.drainMain()
        XCTAssertEqual(f.view.models.last?.count, 1)
        f.presenter.didReceiveChainAssets([])
        await AssetNetworkContractData.drainMain()
        XCTAssertEqual(f.view.models.last?.count, 0)
    }

    func testBalanceUpdateRendersExactAssetAmount() async throws {
        let f = try AssetNetworkContractFixture(), a = AssetNetworkContractData.asset("A")
        f.presenter.didReceiveChainAssets([a])
        f.presenter.didReceiveAccountInfo(result: .success(AccountInfo(ethBalance: 275)), for: a)
        await AssetNetworkContractData.drainMain()
        XCTAssertEqual(f.view.models.last?.first?.cryptoBalanceLabelText, "2.75 DOT")
        XCTAssertEqual(f.view.models.last?.first?.chainAsset.chain.chainId, a.chain.chainId)
    }

    func testIdenticalBalanceSnapshotDoesNotRedeliverRows() async throws {
        let f = try AssetNetworkContractFixture(), a = AssetNetworkContractData.asset("A")
        f.presenter.didReceiveChainAssets([a])
        let info = AccountInfo(ethBalance: 275)
        f.presenter.didReceiveAccountInfo(result: .success(info), for: a)
        await AssetNetworkContractData.drainMain()
        let count = f.view.models.count, builds = f.factory.requests.count
        f.presenter.didReceiveAccountInfo(result: .success(info), for: a)
        await AssetNetworkContractData.drainMain()
        XCTAssertEqual(f.view.models.count, count)
        XCTAssertEqual(f.factory.requests.count, builds)
    }

    func testClearingPreviouslyFundedAccountRemovesItFromMyNetworks() async throws {
        let f = try AssetNetworkContractFixture(), a = AssetNetworkContractData.asset("A")
        f.presenter.didReceiveChainAssets([a])
        f.presenter.didReceiveAccountInfo(result: .success(AccountInfo(ethBalance: 275)), for: a)
        f.presenter.didChangeNetworkSwitcher(segmentIndex: 1)
        await AssetNetworkContractData.drainMain()
        XCTAssertEqual(f.view.models.last?.count, 1)
        f.presenter.didReceiveAccountInfo(result: .success(nil), for: a)
        await AssetNetworkContractData.drainMain()
        XCTAssertEqual(f.view.models.last?.count, 0)
    }

    func testBalanceFailurePreservesLastKnownDisplayedAmount() async throws {
        let f = try AssetNetworkContractFixture(), a = AssetNetworkContractData.asset("A")
        f.presenter.didReceiveChainAssets([a])
        f.presenter.didReceiveAccountInfo(result: .success(AccountInfo(ethBalance: 275)), for: a)
        await AssetNetworkContractData.drainMain()
        let count = f.view.models.count
        f.presenter.didReceiveAccountInfo(result: .failure(NSError(domain: "SyntheticOffline", code: 1)), for: a)
        await AssetNetworkContractData.drainMain()
        XCTAssertEqual(f.view.models.count, count)
        XCTAssertEqual(f.view.models.last?.first?.cryptoBalanceLabelText, "2.75 DOT")
    }

    func testSwitchingMyAndAvailableNetworksRestoresUnfundedRows() async throws {
        let f = try AssetNetworkContractFixture(), a = AssetNetworkContractData.asset("A"), b = AssetNetworkContractData.asset("B")
        f.presenter.didReceiveChainAssets([a, b])
        f.presenter.didReceiveAccountInfo(result: .success(AccountInfo(ethBalance: 100)), for: a)
        f.presenter.didChangeNetworkSwitcher(segmentIndex: 1)
        await AssetNetworkContractData.drainMain()
        XCTAssertEqual(f.view.models.last?.map(\.chainAsset.chain.chainId), [a.chain.chainId])
        f.presenter.didChangeNetworkSwitcher(segmentIndex: 0)
        await AssetNetworkContractData.drainMain()
        XCTAssertEqual(Set(f.view.models.last?.map(\.chainAsset.chain.chainId) ?? []), Set([a.chain.chainId, b.chain.chainId]))
        XCTAssertEqual(f.factory.requests.last?.filter, .allNetworks)
    }

    func testInvalidSwitcherIndexCannotChangeActiveFilterOrEmitRows() async throws {
        let f = try AssetNetworkContractFixture()
        f.presenter.didChangeNetworkSwitcher(segmentIndex: 1)
        await AssetNetworkContractData.drainMain()
        let count = f.view.models.count
        f.presenter.didChangeNetworkSwitcher(segmentIndex: -1)
        f.presenter.didChangeNetworkSwitcher(segmentIndex: 2)
        await AssetNetworkContractData.drainMain()
        XCTAssertEqual(f.view.models.count, count)
        XCTAssertEqual(f.factory.requests.last?.filter, .myNetworks)
    }

    func testSortSheetUsesExactOwnerAndSingleCurrentSelection() throws {
        let f = try AssetNetworkContractFixture()
        f.presenter.didTapSortButton()
        let route = try XCTUnwrap(f.router.filters.first)
        XCTAssertEqual(f.router.filters.count, 1)
        XCTAssertTrue(route.2 === f.view)
        XCTAssertTrue(f.router.filterOutput === f.presenter)
        XCTAssertEqual(route.1.count, 1)
        let choices = try XCTUnwrap(route.1.first?.items as? [AssetNetworksSort])
        XCTAssertEqual(choices.map(\.id), ["fiat", "popularity", "name"])
        XCTAssertEqual(choices.map(\.selected), [true, false, false])
    }

    func testSelectedSortReordersRealRowsAndIsRememberedByNextSheet() async throws {
        let f = try AssetNetworkContractFixture(), z = AssetNetworkContractData.asset("Zulu"), a = AssetNetworkContractData.asset("Alpha")
        f.presenter.didReceiveChainAssets([z, a])
        f.presenter.didFinishWithFilters(filters: [FilterSet(title: nil, items: AssetNetworksSort.defaultFilters(selected: .name))])
        await AssetNetworkContractData.drainMain()
        XCTAssertEqual(f.view.models.last?.map(\.chainNameLabelText), ["Alpha", "Zulu"])
        f.presenter.didTapSortButton()
        let choices = try XCTUnwrap(f.router.filters.last?.1.first?.items as? [AssetNetworksSort])
        XCTAssertEqual(choices.map(\.selected), [false, false, true])
    }

    func testMissingOrUnselectedSortCannotOverwriteCurrentSelection() async throws {
        let f = try AssetNetworkContractFixture()
        f.presenter.didFinishWithFilters(filters: [FilterSet(title: nil, items: AssetNetworksSort.defaultFilters(selected: .name))])
        await AssetNetworkContractData.drainMain()
        let count = f.factory.requests.count
        f.presenter.didFinishWithFilters(filters: [])
        f.presenter.didFinishWithFilters(filters: [FilterSet(title: nil, items: [AssetNetworksSort(type: .fiat)])])
        await AssetNetworkContractData.drainMain()
        XCTAssertEqual(f.factory.requests.count, count)
        XCTAssertEqual(f.factory.requests.last?.sort, .name)
    }

    func testSelectingNetworkRoutesExactAssetAndAttachedScreen() throws {
        let f = try AssetNetworkContractFixture(), a = AssetNetworkContractData.asset("A")
        f.presenter.didSelect(chainAsset: a)
        XCTAssertEqual(f.router.details.count, 1)
        XCTAssertTrue(f.router.details.first?.0 === f.view)
        XCTAssertEqual(f.router.details.first?.1.chain.chainId, a.chain.chainId)
    }

    func testWarningRouteContainsOnlySelectedNetworkIssuesAndExactWallet() throws {
        let f = try AssetNetworkContractFixture(), a = AssetNetworkContractData.asset("A"), b = AssetNetworkContractData.asset("B")
        f.presenter.didReceiveChainsWithIssues([.network(chains: [a.chain, b.chain]), .missingAccount(chains: [a.chain, b.chain])])
        f.presenter.didTapResolveIssue(for: a)
        let route = try XCTUnwrap(f.router.warnings.first)
        XCTAssertEqual(f.router.warnings.count, 1)
        XCTAssertTrue(route.0 === f.view)
        XCTAssertEqual(route.2.metaId, f.wallet.metaId)
        XCTAssertEqual(route.1.count, 2)
        guard case let .network(networks) = route.1[0], case let .missingAccount(accounts) = route.1[1] else { return XCTFail("Issue kinds must retain identity") }
        XCTAssertEqual(networks.map(\.chainId), [a.chain.chainId])
        XCTAssertEqual(accounts.map(\.chainId), [a.chain.chainId])
    }

    func testIssueAndMuteUpdatesRebuildVisibleWarningState() async throws {
        let f = try AssetNetworkContractFixture(), a = AssetNetworkContractData.asset("A")
        f.presenter.didReceiveChainAssets([a])
        f.presenter.didReceiveChainsWithIssues([.network(chains: [a.chain])])
        await AssetNetworkContractData.drainMain()
        XCTAssertEqual(f.view.models.last?.first?.hasIssues, true)
        f.presenter.didReceive(chainSettings: [ChainSettings(chainId: a.chain.chainId, autobalanced: true, issueMuted: true)])
        await AssetNetworkContractData.drainMain()
        XCTAssertEqual(f.view.models.last?.first?.hasIssues, false)
        f.presenter.didReceive(chainSettings: [])
        await AssetNetworkContractData.drainMain()
        XCTAssertEqual(f.view.models.last?.first?.hasIssues, true)
    }

    func testQueuedOldModelCannotBeDeliveredToReplacementScreen() async throws {
        let f = try AssetNetworkContractFixture(), a = AssetNetworkContractData.asset("Old")
        f.presenter.didReceiveChainAssets([a])
        f.presenter.didReceive(chainSettings: [])
        f.presenter.didReceiveChainAssets([AssetNetworkContractData.asset("Current")])
        let replacement = AssetNetworkViewProbe()
        f.presenter.didLoad(view: replacement)
        await AssetNetworkContractData.drainMain()
        XCTAssertFalse(replacement.models.flatMap { $0 }.contains { $0.chainNameLabelText == "Old" }, "An obsolete model queued for the old owner must not reach its replacement")
        f.presenter.didReceive(chainSettings: [])
        await AssetNetworkContractData.drainMain()
        XCTAssertEqual(replacement.models.last?.first?.chainNameLabelText, "Current")
    }

    func testPresenterDoesNotRetainAttachedScreen() throws {
        let f = try AssetNetworkContractFixture()
        weak var old: AssetNetworkViewProbe?
        autoreleasepool {
            let temporary = AssetNetworkViewProbe()
            old = temporary
            f.presenter.didLoad(view: temporary)
        }
        XCTAssertNil(old)
    }
}
