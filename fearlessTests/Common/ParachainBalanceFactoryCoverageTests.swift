import BigInt
import SoraFoundation
import SSFModels
import XCTest
@testable import fearless

final class ParachainBalanceFactoryCoverageTests: XCTestCase {
    private let locale = Locale(identifier: "en")

    func testInitialBalanceKeepsBondedAmountWithoutPendingRequests() throws {
        let fixture = try ParachainBalanceFixture()
        let model = try fixture.model()
        XCTAssertEqual(model.widgetViewModel.itemViewModels.count, 3)
        XCTAssertTrue(model.widgetViewModel.itemViewModels[0].tokenAmountText.contains("5"))
        XCTAssertTrue(model.widgetViewModel.itemViewModels[1].tokenAmountText.contains("0"))
        XCTAssertTrue(model.widgetViewModel.itemViewModels[2].tokenAmountText.contains("0"))
        XCTAssertTrue(model.widgetViewModel.itemViewModels.allSatisfy { $0.usdAmountText == nil })
        XCTAssertTrue(model.actionsViewModel.stakeMoreActionAvailable)
        XCTAssertTrue(model.actionsViewModel.stakeLessActionAvailable)
        XCTAssertFalse(model.actionsViewModel.redeemActionIsAvailable)
    }

    func testScheduledAndMatureRequestsUseSeparateBalances() throws {
        let fixture = try ParachainBalanceFixture()
        try fixture.setRound(10)
        fixture.state.didReceiveScheduledRequests(requests: try [
            fixture.request(round: 9, amount: 100), fixture.request(
                round: 10,
                amount: 50,
                action: "decrease"
            ),
            fixture.request(round: 11, amount: 200, action: "decrease")
        ])
        let model = try fixture.model()
        XCTAssertTrue(model.widgetViewModel.itemViewModels[1].tokenAmountText.contains("2"))
        XCTAssertTrue(model.widgetViewModel.itemViewModels[2].tokenAmountText.contains("1.5"))
        XCTAssertEqual(fixture.state.calculateRevokeAmount(), 150)
        XCTAssertTrue(model.actionsViewModel.redeemActionIsAvailable)
        XCTAssertFalse(model.actionsViewModel.stakeLessActionAvailable)
    }

    func testOnlyRequestsForSelectedDelegatorAffectBalance() throws {
        let fixture = try ParachainBalanceFixture()
        try fixture.setRound(10)
        fixture.state.didReceiveScheduledRequests(requests: try [
            fixture.request(round: 9, amount: 100),
            fixture.request(round: 9, amount: 999, delegator: Data(repeating: 255, count: 32))
        ])
        XCTAssertEqual(fixture.state.requests?.count, 1)
        XCTAssertEqual(fixture.state.calculateRevokeAmount(), 100)
    }

    func testClearingRequestsRemovesOldUnbondingAndRedeemableBalances() throws {
        let fixture = try ParachainBalanceFixture()
        try fixture.setRound(10)
        fixture.state.didReceiveScheduledRequests(requests: try [fixture.request(round: 9, amount: 100)])
        fixture.state.didReceiveScheduledRequests(requests: nil)
        XCTAssertEqual(fixture.state.requests, [])
        XCTAssertEqual(fixture.state.calculateRevokeAmount(), 0)
        XCTAssertFalse(try fixture.model().actionsViewModel.redeemActionIsAvailable)
    }

    func testActionsReflectNoBondAllUnbondingAndAllRedeemableBoundaries() throws {
        let fixture = try ParachainBalanceFixture()
        let cases = [
            BalanceActionCase(0, 0, 0, more: false, less: false, redeem: false),
            BalanceActionCase(5, 0, 0, more: true, less: true, redeem: false),
            BalanceActionCase(5, 5, 0, more: false, less: false, redeem: false),
            BalanceActionCase(5, 0, 5, more: false, less: false, redeem: true),
            BalanceActionCase(5, 1, 0, more: true, less: false, redeem: false),
            BalanceActionCase(5, 0, 1, more: true, less: false, redeem: true)
        ]
        for item in cases {
            let model = fixture.factory.createActionsViewModel(
                redeemableDecimal: item.redeemable,
                bondedDecimal: item.bonded,
                unbondedDecimal: item.unbonding,
                locale: locale
            )
            XCTAssertEqual(model.stakeMoreActionAvailable, item.more)
            XCTAssertEqual(model.stakeLessActionAvailable, item.less)
            XCTAssertEqual(model.redeemActionIsAvailable, item.redeem)
            XCTAssertFalse(model.bondTitle.isEmpty)
            XCTAssertFalse(model.redeemTitle.isEmpty)
        }
    }

    func testWidgetPriceUsesTokenAmountWithoutApplyingPrecisionTwice() throws {
        let fixture = try ParachainBalanceFixture()
        let price = PriceData(
            currencyId: "USD",
            priceId: "DOT",
            price: "2",
            fiatDayChange: nil,
            coingeckoPriceId: nil
        )
        let model = try XCTUnwrap(fixture.factory.buildViewModel(
            viewModelState: fixture.state,
            priceData: price
        ))
        .value(for: locale)
        XCTAssertTrue(model.widgetViewModel.itemViewModels[0].usdAmountText?.contains("10") == true)
        XCTAssertTrue(model.widgetViewModel.itemViewModels[1].usdAmountText?.contains("0") == true)
    }

    func testMalformedPriceDoesNotAffectTokenBalances() throws {
        let fixture = try ParachainBalanceFixture()
        let price = PriceData(
            currencyId: "USD",
            priceId: "DOT",
            price: "invalid",
            fiatDayChange: nil,
            coingeckoPriceId: nil
        )
        let model = try XCTUnwrap(fixture.factory.buildViewModel(
            viewModelState: fixture.state,
            priceData: price
        ))
        .value(for: locale)
        XCTAssertEqual(model.widgetViewModel.itemViewModels[0].usdAmountText, "")
        XCTAssertTrue(model.widgetViewModel.itemViewModels[0].tokenAmountText.contains("5"))
    }

    func testMissingRoundOrRequestDataProducesNoHistoryRows() throws {
        let fixture = try ParachainBalanceFixture()
        XCTAssertTrue(try fixture.model().unbondingViewModel.unbondings.isEmpty)
        try fixture.setRound(10)
        XCTAssertTrue(try fixture.model().unbondingViewModel.unbondings.isEmpty)
        fixture.state.didReceiveScheduledRequests(requests: [])
        XCTAssertTrue(try fixture.model().unbondingViewModel.unbondings.isEmpty)
    }

    func testPendingRequestIsShownBeforeOptionalIndexerHistoryArrives() throws {
        let fixture = try ParachainBalanceFixture()
        try fixture.setRound(10)
        fixture.state.didReceiveScheduledRequests(requests: try [fixture.request(round: 11, amount: 125)])
        let rows = try fixture.model().unbondingViewModel.unbondings
        XCTAssertEqual(rows.count, 1)
        XCTAssertTrue(rows.first?.tokenAmountText.contains("1.25") == true)
    }

    func testHistoryIncludesPendingRequestsThenCompletedIndexerItems() throws {
        let fixture = try ParachainBalanceFixture()
        try fixture.setRound(10)
        fixture.state.didReceiveCurrentBlock(currentBlock: 150)
        fixture.state.didReceiveScheduledRequests(requests: try [fixture.request(round: 11, amount: 125)])
        fixture.state.didReceiveSubqueryData(BalanceHistoryStub(items: [BalanceHistoryItem(
            blockNumber: 50,
            amount: 250
        )]))
        let rows = try fixture.model().unbondingViewModel.unbondings
        XCTAssertEqual(rows.count, 2)
        XCTAssertTrue(rows[0].tokenAmountText.contains("1.25"))
        XCTAssertTrue(rows[1].tokenAmountText.contains("2.5"))
        XCTAssertEqual(rows[0].timeInterval, 43200)
        XCTAssertEqual(rows[1].timeInterval, 0)
    }

    func testRequestCountdownIncludesRemainingCurrentRoundThenFullRounds() throws {
        let fixture = try ParachainBalanceFixture()
        try fixture.prepareHistory(current: 10, first: 100, length: 100, block: 150, target: 12)
        XCTAssertEqual(try fixture.model().unbondingViewModel.unbondings.first?.timeInterval, 129_600)
    }

    func testExecutableRequestHasZeroCountdownAtBoundary() throws {
        let fixture = try ParachainBalanceFixture()
        try fixture.prepareHistory(current: 10, first: 100, length: 100, block: 150, target: 10)
        XCTAssertEqual(try fixture.model().unbondingViewModel.unbondings.first?.timeInterval, 0)
    }

    func testMissingCurrentBlockKeepsCountdownUnknown() throws {
        let fixture = try ParachainBalanceFixture()
        try fixture.prepareHistory(current: 10, first: 100, length: 100, block: nil, target: 11)
        XCTAssertNil(try fixture.model().unbondingViewModel.unbondings.first?.timeInterval)
    }

    func testZeroRoundLengthDoesNotProduceInfiniteCountdown() throws {
        let fixture = try ParachainBalanceFixture()
        try fixture.prepareHistory(current: 10, first: 100, length: 0, block: 100, target: 11)
        XCTAssertNil(try fixture.model().unbondingViewModel.unbondings.first?.timeInterval)
    }

    func testStaleRoundBehindCurrentBlockClampsCountdownAtZero() throws {
        let fixture = try ParachainBalanceFixture()
        try fixture.prepareHistory(current: 10, first: 100, length: 100, block: 201, target: 11)
        XCTAssertEqual(try fixture.model().unbondingViewModel.unbondings.first?.timeInterval, 0)
    }

    func testSeveralElapsedRoundsDoNotLeaveAFalseFutureCountdown() throws {
        let fixture = try ParachainBalanceFixture()
        try fixture.prepareHistory(current: 10, first: 100, length: 100, block: 350, target: 12)
        XCTAssertEqual(try fixture.model().unbondingViewModel.unbondings.first?.timeInterval, 0)
    }

    func testRoundDataFromFutureBlockKeepsCountdownUnknown() throws {
        let fixture = try ParachainBalanceFixture()
        try fixture.prepareHistory(current: 10, first: 100, length: 100, block: 99, target: 11)
        XCTAssertNil(try fixture.model().unbondingViewModel.unbondings.first?.timeInterval)
    }

    func testLargeRoundIndicesDoNotNarrowToSignedIntegers() throws {
        let fixture = try ParachainBalanceFixture()
        try fixture.prepareHistory(
            current: UInt32.max - 1,
            first: 100,
            length: 100,
            block: 150,
            target: UInt32.max
        )
        XCTAssertEqual(try fixture.model().unbondingViewModel.unbondings.first?.timeInterval, 43200)
    }

    func testRoundEndAdditionDoesNotOverflowBlockWidth() throws {
        let fixture = try ParachainBalanceFixture()
        try fixture.prepareHistory(
            current: 10,
            first: UInt32.max - 10,
            length: 100,
            block: UInt32.max,
            target: 11
        )
        XCTAssertEqual(try fixture.model().unbondingViewModel.unbondings.first?.timeInterval, 77760)
    }

    func testIndexerBlockAheadOfLocalSyncIsNotTreatedAsARoundNumber() throws {
        let fixture = try ParachainBalanceFixture()
        try fixture.setRound(10)
        fixture.state.didReceiveCurrentBlock(currentBlock: 150)
        fixture.state.didReceiveScheduledRequests(requests: [])
        fixture.state.didReceiveSubqueryData(BalanceHistoryStub(items: [
            BalanceHistoryItem(blockNumber: 151, amount: 100)
        ]))
        let rows = try fixture.model().unbondingViewModel.unbondings
        XCTAssertEqual(rows.count, 1)
        XCTAssertNil(rows.first?.timeInterval)
    }

    func testHistoricalHeightBeyondBlockWidthKeepsCountdownUnknown() throws {
        let fixture = try ParachainBalanceFixture()
        try fixture.setRound(10)
        fixture.state.didReceiveCurrentBlock(currentBlock: 150)
        fixture.state.didReceiveScheduledRequests(requests: [])
        fixture.state.didReceiveSubqueryData(BalanceHistoryStub(items: [
            BalanceHistoryItem(blockNumber: Int(UInt32.max) + 1, amount: 100)
        ]))
        let rows = try fixture.model().unbondingViewModel.unbondings
        XCTAssertEqual(rows.count, 1)
        XCTAssertNil(rows.first?.timeInterval)
    }

    func testRevocationAndDecreaseUseDistinctHistoryLabels() throws {
        let fixture = try ParachainBalanceFixture()
        try fixture.setRound(10)
        fixture.state.didReceiveSubqueryData(BalanceHistoryStub(items: []))
        fixture.state.didReceiveScheduledRequests(requests: try [fixture.request(round: 11, amount: 100),
                                                                 fixture.request(
                                                                     round: 11,
                                                                     amount: 100,
                                                                     action: "decrease"
                                                                 )])
        let rows = try fixture.model().unbondingViewModel.unbondings
        XCTAssertEqual(rows.count, 2)
        XCTAssertNotEqual(rows[0].addressOrName, rows[1].addressOrName)
        XCTAssertFalse(rows[0].addressOrName.isEmpty)
        XCTAssertFalse(rows[1].addressOrName.isEmpty)
    }

    func testRemovingDelegationDisablesStakingFlowsAndZerosBalance() throws {
        let fixture = try ParachainBalanceFixture()
        XCTAssertNotNil(fixture.state.unbondFlow)
        fixture.state.didReceiveDelegation(nil)
        XCTAssertNil(fixture.state.unbondFlow)
        XCTAssertNil(fixture.state.revokeFlow)
        XCTAssertTrue(try fixture.model().widgetViewModel.itemViewModels[0].tokenAmountText.contains("0"))
    }
}

private struct BalanceActionCase {
    let bonded: Decimal
    let unbonding: Decimal
    let redeemable: Decimal
    let more: Bool
    let less: Bool
    let redeem: Bool
    init(
        _ bonded: Decimal,
        _ unbonding: Decimal,
        _ redeemable: Decimal,
        more: Bool,
        less: Bool,
        redeem: Bool
    ) {
        self.bonded = bonded
        self.unbonding = unbonding
        self.redeemable = redeemable
        self.more = more
        self.less = less
        self.redeem = redeem
    }
}
