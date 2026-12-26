import BigInt
import SoraFoundation
import SSFModels
import XCTest
@testable import fearless

final class RelaychainBalanceCoverageTests: XCTestCase {
    private let locale = Locale(identifier: "en")

    func testUnknownStateDoesNotCreateAZeroBalanceScreen() {
        let fixture = RelayBalanceFixture()
        XCTAssertNil(fixture.factory.buildViewModel(viewModelState: fixture.state, priceData: nil))
    }

    func testLoadedScreenSeparatesBondedUnbondingAndRedeemableUnits() throws {
        let fixture = RelayBalanceFixture()
        try fixture.load(active: 500, unlocking: [(100, 2), (200, 3), (400, 4)])
        let model = try fixture.model()
        XCTAssertEqual(model.widgetViewModel.itemViewModels.map(\.tokenAmountText), ["5 DOT", "4 DOT", "3 DOT"])
        XCTAssertEqual(model.unbondingViewModel.unbondings.count, 1)
        XCTAssertEqual(model.unbondingViewModel.unbondings[0].tokenAmountText, "4 DOT")
        XCTAssertTrue(model.actionsViewModel.stakeLessActionAvailable)
        XCTAssertTrue(model.actionsViewModel.redeemActionIsAvailable)
    }

    func testMatureUnlockingDoesNotDisableUnbondingOfSeparateActiveStake() throws {
        let fixture = RelayBalanceFixture()
        try fixture.load(active: 500, unlocking: [(500, 3)])
        let model = try fixture.model()
        XCTAssertTrue(model.actionsViewModel.stakeLessActionAvailable)
        XCTAssertTrue(model.actionsViewModel.redeemActionIsAvailable)
    }

    func testNoActiveStakeDisablesUnbondingEvenWhenFundsAreRedeemable() throws {
        let fixture = RelayBalanceFixture()
        try fixture.load(active: 0, unlocking: [(500, 3)])
        let model = try fixture.model()
        XCTAssertFalse(model.actionsViewModel.stakeLessActionAvailable)
        XCTAssertTrue(model.actionsViewModel.redeemActionIsAvailable)
    }

    func testFutureUnlockingRowsAreSortedAndMatureErasAreExcluded() throws {
        let fixture = RelayBalanceFixture()
        try fixture.load(active: 100, unlocking: [(600, 6), (200, 2), (400, 4), (500, 5)])
        let rows = try fixture.model().unbondingViewModel.unbondings
        XCTAssertEqual(rows.map(\.tokenAmountText), ["4 DOT", "5 DOT", "6 DOT"])
        XCTAssertEqual(try XCTUnwrap(rows[0].timeInterval), 210, accuracy: 1)
        XCTAssertEqual(try XCTUnwrap(rows[1].timeInterval), 570, accuracy: 1)
        XCTAssertEqual(try XCTUnwrap(rows[2].timeInterval), 930, accuracy: 1)
    }

    func testPriceAppliesToEachTokenBalanceWithoutDoubleScaling() throws {
        let fixture = RelayBalanceFixture()
        try fixture.load(active: 500, unlocking: [(300, 3), (200, 4)])
        let price = PriceData(
            currencyId: "USD",
            priceId: "DOT",
            price: "2",
            fiatDayChange: nil,
            coingeckoPriceId: nil
        )
        let model = try fixture.model(price: price)
        let values = model.widgetViewModel.itemViewModels.compactMap(\.usdAmountText)
        XCTAssertEqual(values.count, 3)
        XCTAssertTrue(values[0].contains("10"))
        XCTAssertTrue(values[1].contains("4"))
        XCTAssertTrue(values[2].contains("6"))
        XCTAssertTrue(model.unbondingViewModel.unbondings[0].usdAmountText?.contains("4") == true)
    }

    func testEmptyUnlockingHasNoRowsAndNoRedeemAction() throws {
        let fixture = RelayBalanceFixture()
        try fixture.load(active: 500, unlocking: [])
        let model = try fixture.model()
        XCTAssertTrue(model.unbondingViewModel.unbondings.isEmpty)
        XCTAssertFalse(model.unbondingViewModel.emptyListDescription.isEmpty)
        XCTAssertFalse(model.actionsViewModel.redeemActionIsAvailable)
    }

    func testMissingPriceKeepsTokenBalancesAndNoFiatText() throws {
        let fixture = RelayBalanceFixture()
        try fixture.load(active: 500, unlocking: [(200, 4)])
        let model = try fixture.model()
        XCTAssertTrue(model.widgetViewModel.itemViewModels.allSatisfy { $0.usdAmountText == nil })
        XCTAssertNil(model.unbondingViewModel.unbondings[0].usdAmountText)
    }

    func testLedgerFailureInvalidatesPreviouslyLoadedScreenAndNotifies() throws {
        let fixture = RelayBalanceFixture()
        try fixture.load(active: 500, unlocking: [])
        let changes = fixture.listener.changes
        fixture.state.didReceive(ledgerResult: .failure(URLError(.badServerResponse)))
        XCTAssertNil(fixture.factory.buildViewModel(viewModelState: fixture.state, priceData: nil))
        XCTAssertEqual(fixture.listener.changes, changes + 1)
    }

    func testActiveEraFailureInvalidatesPreviouslyLoadedScreenAndNotifies() throws {
        let fixture = RelayBalanceFixture()
        try fixture.load(active: 500, unlocking: [])
        let changes = fixture.listener.changes
        fixture.state.didReceive(activeEraResult: .failure(URLError(.badServerResponse)))
        XCTAssertNil(fixture.state.stakingBalanceData)
        XCTAssertEqual(fixture.listener.changes, changes + 1)
    }

    func testCountdownFailureStopsTimerAndImmediatelyInvalidatesLoadedScreen() throws {
        let fixture = RelayBalanceFixture()
        try fixture.load(active: 500, unlocking: [])
        let changes = fixture.listener.changes
        fixture.state.didReceive(eraCountdownResult: .failure(URLError(.badServerResponse)))
        XCTAssertNil(fixture.state.stakingBalanceData)
        XCTAssertEqual(fixture.timer.stops, 1)
        XCTAssertEqual(fixture.listener.changes, changes + 1)
    }

    func testMissingCountdownStillNotifiesWhenTimerWasAlreadyStopped() {
        let fixture = RelayBalanceFixture()
        fixture.state.didReceive(eraCountdownResult: .failure(URLError(.badServerResponse)))
        XCTAssertEqual(fixture.listener.changes, 1)
    }

    func testDisappearingStashFinishesFlowButFetchFailureDoesNotDismiss() {
        let fixture = RelayBalanceFixture()
        fixture.state.didReceive(stashItemResult: .failure(URLError(.notConnectedToInternet)))
        XCTAssertEqual(fixture.listener.finishes, 0)
        fixture.state.didReceive(stashItemResult: .success(nil))
        XCTAssertEqual(fixture.listener.finishes, 1)
    }

    func testAllRebondOptionsRouteToExpectedConfirmationOrAmountSelection() {
        let fixture = RelayBalanceFixture()
        fixture.state.decideRebondFlow(option: .all)
        fixture.state.decideRebondFlow(option: .last)
        fixture.state.decideRebondFlow(option: .customAmount)
        XCTAssertEqual(fixture.listener.routes, ["all", "last", "custom"])
    }

    func testRemovingListenerStopsFurtherScreenNotifications() {
        let fixture = RelayBalanceFixture()
        fixture.state.setStateListener(nil)
        fixture.state.didReceive(activeEraResult: .success(3))
        fixture.state.didReceive(stashItemResult: .success(nil))
        XCTAssertEqual(fixture.listener.changes, 0)
        XCTAssertEqual(fixture.listener.finishes, 0)
    }

    func testCountdownTickAndStopRefreshDisplayedDurations() {
        let fixture = RelayBalanceFixture()
        fixture.state.didStart(with: 100)
        fixture.state.didCountdown(remainedInterval: 50)
        fixture.state.didStop(with: 0)
        XCTAssertEqual(fixture.listener.changes, 3)
    }

    func testReleasingStateStopsItsCountdownTimer() {
        let timer = RelayBalanceTimer()
        weak var released: StakingBalanceRelaychainViewModelState?
        autoreleasepool {
            let state = StakingBalanceRelaychainViewModelState(
                countdownTimer: timer,
                dataValidatingFactory: StakingDataValidatingFactory(presentable: RelayBalanceErrorPresenter())
            )
            released = state
            XCTAssertNotNil(released)
        }
        XCTAssertNil(released)
        XCTAssertEqual(timer.stops, 1)
    }
}
