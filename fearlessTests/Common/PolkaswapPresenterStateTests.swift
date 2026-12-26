import XCTest
@testable import fearless

final class PolkaswapPresenterStateTests: XCTestCase {
    func testLoadingConnectsTheOutputAndInitialAssetSide() throws {
        for variant in [SwapVariant.desiredInput, .desiredOutput] {
            let fixture = try PolkaswapPresenterFixture(variant: variant)
            XCTAssertEqual(fixture.interactor.setups, 1)
            XCTAssertTrue(fixture.interactor.output === fixture.presenter)
            XCTAssertEqual(fixture.view.markets, [.smart])
            if variant == .desiredInput {
                XCTAssertEqual(fixture.interactor.pairs.first?.0, fixture.data.from)
                XCTAssertNil(fixture.interactor.pairs.first?.1)
            } else {
                XCTAssertNil(fixture.interactor.pairs.first?.0)
                XCTAssertEqual(fixture.interactor.pairs.first?.1, fixture.data.toAsset)
            }
        }
    }

    func testAssetSelectorsExcludeTheOppositeSideAndKeepContextTag() throws {
        let fixture = try PolkaswapPresenterFixture()
        fixture.selectPair()
        fixture.presenter.didTapSelectFromAsset()
        fixture.presenter.didTapSelectToAsset()
        XCTAssertEqual(fixture.router.selections.map(\.tag), [0, 1])
        XCTAssertEqual(fixture.router.selections.map(\.selected), ["aaa", "bbb"])
        XCTAssertEqual(Set(fixture.router.selections[0].assets?.map(\.asset.id) ?? []), ["xor", "aaa"])
        XCTAssertEqual(Set(fixture.router.selections[1].assets?.map(\.asset.id) ?? []), ["xor", "bbb"])
    }

    func testPairActivationSubscribesAndEstimatesNativeFee() throws {
        let fixture = try PolkaswapPresenterFixture()
        fixture.selectPair()
        XCTAssertEqual(fixture.interactor.pairs.last?.0, fixture.data.from)
        XCTAssertEqual(fixture.interactor.pairs.last?.1, fixture.data.toAsset)
        XCTAssertEqual(fixture.interactor.subscriptions, 1)
        XCTAssertEqual(fixture.interactor.fees.last?.from, "aaa")
        XCTAssertEqual(fixture.interactor.fees.last?.destination, "bbb")
    }

    func testDuplicateSettingsDoNotRestartPairSubscriptions() throws {
        let fixture = try PolkaswapPresenterFixture()
        fixture.selectPair()
        let feeCount = fixture.interactor.fees.count
        fixture.presenter.didReceiveSettings(settings: fixture.data.settings)
        XCTAssertEqual(fixture.interactor.subscriptions, 1)
        XCTAssertEqual(fixture.interactor.fees.count, feeCount)
    }

    func testMarketSelectionWithoutPairOffersAssetSelection() throws {
        let fixture = try PolkaswapPresenterFixture()
        fixture.presenter.didTapMarketButton()
        XCTAssertTrue(fixture.router.markets.isEmpty)
        let alert = try XCTUnwrap(fixture.router.alerts.last)
        try XCTUnwrap(alert.actions.first?.handler)()
        XCTAssertEqual(fixture.router.selections.last?.tag, 1)
        XCTAssertFalse(fixture.router.selections.last?.assets?.contains(fixture.data.from) ?? true)
    }

    func testLoadedMarketsReachMarketPickerWithCurrentSettings() throws {
        let fixture = try PolkaswapPresenterFixture()
        fixture.selectPair()
        fixture.presenter.didReceiveDex(
            infos: [PolkaswapDexInfo(dexId: 0, pathIsAvailable: true, markets: ["XYKPool"])],
            fromAssetId: "aaa", toAssetId: "bbb"
        )
        fixture.presenter.didTapMarketButton()
        XCTAssertEqual(fixture.router.markets.last, [.xyk, .smart])
        XCTAssertEqual(fixture.router.selectedMarkets.last, .smart)
        XCTAssertEqual(fixture.router.slippages.last, 0.5)
    }

    func testStaleDexResultCannotReplaceCurrentPairMarkets() throws {
        let fixture = try PolkaswapPresenterFixture()
        fixture.selectPair()
        fixture.presenter.didReceiveDex(
            infos: [PolkaswapDexInfo(dexId: 0, pathIsAvailable: true, markets: ["XYKPool"])],
            fromAssetId: "old", toAssetId: "bbb"
        )
        fixture.presenter.didTapMarketButton()
        XCTAssertEqual(fixture.router.markets.last, [.smart])
    }

    func testNoAvailableDexShowsUnavailableRouteMessage() throws {
        let fixture = try PolkaswapPresenterFixture()
        fixture.selectPair()
        fixture.presenter.didReceiveDex(
            infos: [PolkaswapDexInfo(dexId: 0, pathIsAvailable: false, markets: [])],
            fromAssetId: "aaa", toAssetId: "bbb"
        )
        flush()
        XCTAssertEqual(fixture.view.presentedText.count, 1)
    }

    func testFirstAsynchronousUnreadDisclaimerIsPresented() throws {
        let fixture = try PolkaswapPresenterFixture()
        fixture.presenter.viewDidAppear()
        XCTAssertEqual(fixture.interactor.disclaimerRequests, 1)
        fixture.presenter.didReceiveDisclaimer(isRead: false)
        XCTAssertEqual(fixture.router.disclaimers, 1)
    }

    func testSynchronousAndRepeatedUnreadDisclaimerOnlyPresentOnce() throws {
        let fixture = try PolkaswapPresenterFixture()
        fixture.interactor.onDisclaimer = { [weak fixture] in fixture?.presenter.didReceiveDisclaimer(isRead: false) }
        fixture.presenter.viewDidAppear()
        fixture.presenter.didReceiveDisclaimer(isRead: false)
        fixture.presenter.viewDidAppear()
        XCTAssertEqual(fixture.router.disclaimers, 1)
    }

    func testReadDisclaimerIsNotPresented() throws {
        let fixture = try PolkaswapPresenterFixture()
        fixture.presenter.didReceiveDisclaimer(isRead: true)
        XCTAssertEqual(fixture.router.disclaimers, 0)
    }

    func testBackAndBannerCloseForwardTheirActions() throws {
        let fixture = try PolkaswapPresenterFixture()
        fixture.presenter.didTapBackButton()
        fixture.presenter.didTapCloseBanners()
        flush()
        XCTAssertEqual(fixture.router.dismissals, 1)
        XCTAssertEqual(fixture.view.bannerHides, 1)
    }

    func testNativeFeeUsesNativePrecision() throws {
        let fixture = try PolkaswapPresenterFixture()
        fixture.selectPair()
        fixture.presenter.didReceiveFee(result: .success(RuntimeDispatchInfo(feeValue: 123)))
        flush()
        XCTAssertTrue(fixture.view.fees.last.flatMap { $0 }?.amount.contains("1.23") ?? false)
    }

    func testFailedFeeClearsPreviousFeeDisplay() throws {
        let fixture = try PolkaswapPresenterFixture()
        fixture.presenter.didReceiveFee(result: .success(RuntimeDispatchInfo(feeValue: 100)))
        flush()
        XCTAssertNotNil(fixture.view.fees.last.flatMap { $0 })
        fixture.presenter.didReceiveFee(result: .failure(URLError(.timedOut)))
        flush()
        XCTAssertNil(fixture.view.fees.last.flatMap { $0 })
    }

    func testSameMarketAndSlippageDoNotLeaveButtonLoading() throws {
        let fixture = try PolkaswapPresenterFixture()
        fixture.selectPair()
        fixture.presenter.didReceive(market: .smart, slippadgeTolerance: 0.5)
        flush()
        XCTAssertNotEqual(fixture.view.loading.last, true)
    }

    private func flush() {
        let drained = expectation(description: "Queued UI updates")
        DispatchQueue.main.async { drained.fulfill() }
        wait(for: [drained], timeout: 1)
    }
}
