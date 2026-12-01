import SoraFoundation
import XCTest
@testable import fearless

@MainActor
final class AnalyticsRewardsPresenterTests: XCTestCase {
    func testSetupShowsLoadingAndActualStateDeliveryPublishesRewards() throws {
        for flow in AnalyticsRewardsFlowFixture.Flow.allCases {
            let f = try AnalyticsRewardsPresentationFixture(flow); defer { f.detach() }
            f.presenter.setup()
            XCTAssertEqual(f.input.setups, 1); XCTAssertEqual(f.view.states, [.loading])
            f.data.receive([f.data.reward("current", amount: 125)])
            guard case let .loaded(model) = f.view.states.last else { return XCTFail("Expected actual rewards model") }
            XCTAssertEqual(model.summaryViewModel.tokenAmount, f.data.amount(1.25))
            XCTAssertEqual(model.sections.flatMap(\.items).count, 1)
        }
    }

    func testReloadUsesTheLatestStashAndStopsFetchingAfterRemoval() throws {
        let f = try AnalyticsRewardsPresentationFixture(); defer { f.detach() }
        f.stash("first"); f.presenter.reload(); f.stash("second"); f.presenter.reload()
        f.stash(nil); f.presenter.reload()
        XCTAssertEqual(f.input.addresses, ["first", "second"])
        XCTAssertEqual(f.view.states, [.loading, .loading, .loading])
    }

    func testParachainReloadUsesTheActualWalletHistoryAddress() throws {
        let f = try AnalyticsRewardsPresentationFixture(.parachain); defer { f.detach() }
        let address = try XCTUnwrap(f.data.state.historyAddress)
        f.presenter.reload(); XCTAssertEqual(f.input.addresses, [address])
    }

    func testPeriodChangeClearsASelectedChartBucket() throws {
        let f = try AnalyticsRewardsPresentationFixture(); defer { f.detach() }; f.load()
        f.presenter.didSelectXValue(6)
        f.presenter.didSelectPeriod(.month)
        guard case let .loaded(model) = f.view.states.last else { return XCTFail("Expected month") }
        XCTAssertEqual(model.selectedPeriod, .month); XCTAssertEqual(model.chartData.amounts.count, 30)
        XCTAssertTrue(model.chartData.amounts.allSatisfy { !$0.selected })
        XCTAssertEqual(model.summaryViewModel.tokenAmount, f.data.amount(1.25))
    }

    func testSelectingAndUnselectingAChartBucketRestoresThePeriodSummary() throws {
        let f = try AnalyticsRewardsPresentationFixture(); defer { f.detach() }; f.load()
        f.presenter.didSelectXValue(0)
        guard case let .loaded(selected) = f.view.states.last else { return XCTFail("Expected selected bucket") }
        XCTAssertEqual(selected.summaryViewModel.tokenAmount, f.data.amount(0))
        XCTAssertEqual(selected.chartData.amounts.map(\.selected), [true, false, false, false, false, false, false])
        f.presenter.didUnselectXValue()
        guard case let .loaded(full) = f.view.states.last else { return XCTFail("Expected full period") }
        XCTAssertEqual(full.summaryViewModel.tokenAmount, f.data.amount(1.25))
        XCTAssertTrue(full.chartData.amounts.allSatisfy { !$0.selected })
    }

    func testRewardDetailsPreserveRawRewardWalletChainAndOwner() throws {
        let f = try AnalyticsRewardsPresentationFixture(); defer { f.detach() }
        let reward = f.data.reward("exact-event", amount: 125)
        f.presenter.handleReward(reward)
        let route = try XCTUnwrap(f.router.routes.first)
        XCTAssertEqual(f.router.routes.count, 1); XCTAssertEqual(route.kind, "details")
        XCTAssertEqual(route.reward as? SubqueryRewardItemData, reward)
        XCTAssertTrue(route.view === f.view); XCTAssertEqual(route.wallet.metaId, f.data.wallet.metaId)
        XCTAssertEqual(route.asset.chain.chainId, f.data.chainAsset.chain.chainId)
        XCTAssertEqual(route.asset.asset.id, f.data.chainAsset.asset.id)
    }

    func testPendingRewardsRouteTheCorrectAccountRoleAndCurrentStash() throws {
        for nominator in [true, false] {
            let f = try AnalyticsRewardsPresentationFixture(nominator: nominator); defer { f.detach() }
            f.stash("current-stash"); f.presenter.handlePendingRewardsAction()
            let route = try XCTUnwrap(f.router.routes.first)
            XCTAssertEqual(f.router.routes.count, 1); XCTAssertEqual(route.kind, nominator ? "nominator" : "validator")
            XCTAssertEqual(route.address, "current-stash"); XCTAssertTrue(route.view === f.view)
            XCTAssertEqual(route.wallet.metaId, f.data.wallet.metaId)
            XCTAssertEqual(route.asset.chain.chainId, f.data.chainAsset.chain.chainId)
        }
    }

    func testPendingRewardsDoNotRouteWithoutAStashOrFromParachain() throws {
        for flow in AnalyticsRewardsFlowFixture.Flow.allCases {
            let f = try AnalyticsRewardsPresentationFixture(flow); defer { f.detach() }
            f.presenter.handlePendingRewardsAction(); XCTAssertTrue(f.router.routes.isEmpty)
        }
    }

    func testDetachedScreenCannotNavigateToRewardDetails() throws {
        let f = try AnalyticsRewardsPresentationFixture(); defer { f.detach() }
        f.presenter.view = nil; f.presenter.handleReward(f.data.reward("detached"))
        XCTAssertTrue(f.router.routes.isEmpty)
    }

    func testDetachedScreenCannotNavigateToPendingRewards() throws {
        for nominator in [true, false] {
            let f = try AnalyticsRewardsPresentationFixture(nominator: nominator); defer { f.detach() }
            f.stash(); f.presenter.view = nil; f.presenter.handlePendingRewardsAction()
            XCTAssertTrue(f.router.routes.isEmpty)
        }
    }

    func testLocalizationReformatsAVisibleHistoryWithoutFetchingAgain() throws {
        let f = try AnalyticsRewardsPresentationFixture(); defer { f.detach() }; f.view.loadViewIfNeeded(); f.load()
        f.presenter.localizationManager = try XCTUnwrap(LocalizationManager(localization: "de"))
        f.presenter.applyLocalization()
        guard case let .loaded(model) = f.view.states.last else { return XCTFail("Expected localized rewards") }
        XCTAssertTrue(model.summaryViewModel.tokenAmount.contains("1,25")); XCTAssertTrue(f.input.addresses.isEmpty)
    }

    func testLocalizationBeforeViewSetupDoesNotPublishAViewModel() throws {
        let f = try AnalyticsRewardsPresentationFixture(); defer { f.detach() }
        f.data.receive([f.data.reward("current")]); f.presenter.applyLocalization()
        XCTAssertTrue(f.view.states.isEmpty)
    }

    func testActualStateReleasesItsPresenterWhenTheScreenIsReleased() throws {
        let f = try AnalyticsRewardsPresentationFixture(); f.presenter.setup()
        weak var presenter = f.presenter
        f.presenter = nil
        XCTAssertNil(presenter)
        f.data.state.setStateListener(nil)
    }

    func testFailedHistoryLoadLeavesLoadingAndCanRecoverWithFreshData() throws {
        let f = try AnalyticsRewardsPresentationFixture(); defer { f.detach() }; f.presenter.setup()
        f.data.receive(error: NSError(domain: "analytics.history", code: 7))
        guard case let .error(message) = f.view.states.last else { return XCTFail("Failed history must leave loading with a retryable error") }
        XCTAssertFalse(message.isEmpty)
        f.data.receive([f.data.reward("recovered", amount: 250)])
        guard case let .loaded(model) = f.view.states.last else { return XCTFail("Expected recovered history") }
        XCTAssertEqual(model.summaryViewModel.tokenAmount, f.data.amount(2.5))
    }
}
