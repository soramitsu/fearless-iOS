import BigInt
import XCTest
@testable import fearless

final class AnalyticsRewardsFlowFactoryTests: XCTestCase {
    func testUnreceivedHistoryIsDistinctFromSuccessfullyLoadedEmptyHistory() throws {
        for flow in AnalyticsRewardsFlowFixture.Flow.allCases {
            let f = AnalyticsRewardsFlowFixture(flow)
            XCTAssertNil(f.model())
            f.receive([])
            let model = try XCTUnwrap(f.model())
            XCTAssertTrue(model.isEmpty); XCTAssertEqual(model.chartData.averageAmountValue, 0)
            XCTAssertFalse(model.emptyListDescription.isEmpty)
            XCTAssertEqual(model.hasPendingRewards, flow == .relaychain)
        }
    }

    func testFactoriesRejectTheOtherFlowStateWithoutInventingHistory() {
        let relay = AnalyticsRewardsFlowFixture(.relaychain)
        let para = AnalyticsRewardsFlowFixture(.parachain)
        relay.receive([]); para.receive([])
        XCTAssertNil(relay.flowFactory.createViewModel(viewModelState: para.state, priceData: nil, period: .all, selectedChartIndex: nil, locale: relay.locale))
        XCTAssertNil(para.flowFactory.createViewModel(viewModelState: relay.state, priceData: nil, period: .all, selectedChartIndex: nil, locale: para.locale))
    }

    func testAllTimeChartIsIndependentOfAscendingOrDescendingServerOrdering() throws {
        for flow in AnalyticsRewardsFlowFixture.Flow.allCases {
            let f = AnalyticsRewardsFlowFixture(flow)
            let rows = [f.reward("older", date: f.month(-3)), f.reward("newer", date: f.month(-1), amount: 200)]
            f.receive(rows); let ascending = try XCTUnwrap(f.model())
            f.receive(Array(rows.reversed())); let descending = try XCTUnwrap(f.model())
            XCTAssertEqual(ascending, descending)
            XCTAssertEqual(descending.sections.flatMap(\.items).count, 2)
            XCTAssertEqual(descending.summaryViewModel.tokenAmount, f.amount(3))
        }
    }

    func testAllTimeChartIncludesEmptyMonthsThroughTheCurrentMonth() {
        for flow in AnalyticsRewardsFlowFixture.Flow.allCases {
            let f = AnalyticsRewardsFlowFixture(flow)
            let rows = [f.reward("older", date: f.month(-3)), f.reward("newer", date: f.month(-1), amount: 200)]
            let bars = f.factory.selectedChartData(rows, by: .all, locale: f.locale)
            XCTAssertEqual(bars.map(\.yValue), [1, 0, 2, 0])
            XCTAssertEqual(bars.map { $0.sections.flatMap(\.items).count }, [1, 0, 1, 0])
        }
    }

    func testSameMonthRewardsAggregateWithoutLosingTheirDistinctHistoryRows() throws {
        for flow in AnalyticsRewardsFlowFixture.Flow.allCases {
            let f = AnalyticsRewardsFlowFixture(flow)
            f.receive([f.reward("first", date: f.month(0), amount: 125), f.reward("second", date: f.month(0).addingTimeInterval(3600), amount: 225)])
            let model = try XCTUnwrap(f.model())
            XCTAssertEqual(model.chartData.amounts.map(\.value), [3.5])
            XCTAssertEqual(model.sections.flatMap(\.items).count, 2)
            XCTAssertEqual(model.summaryViewModel.tokenAmount, f.amount(3.5))
        }
    }

    func testOnlyRewardsInsideTheInclusiveDateRangeRemain() {
        for flow in AnalyticsRewardsFlowFixture.Flow.allCases {
            let f = AnalyticsRewardsFlowFixture(flow)
            let data = [f.reward("before", date: Date(timeIntervalSince1970: 99)), f.reward("start", date: Date(timeIntervalSince1970: 100)), f.reward("end", date: Date(timeIntervalSince1970: 200)), f.reward("after", date: Date(timeIntervalSince1970: 201)), f.reward("slash", date: Date(timeIntervalSince1970: 150), isReward: false)]
            XCTAssertEqual(f.factory.filterHistoryItems(data, byDateRange: (Date(timeIntervalSince1970: 100), Date(timeIntervalSince1970: 200))).map(\.eventId), ["start", "end"])
        }
    }

    func testSlashesDoNotBecomeRewardTotalsOrHistoryRows() throws {
        for flow in AnalyticsRewardsFlowFixture.Flow.allCases {
            let f = AnalyticsRewardsFlowFixture(flow)
            f.receive([f.reward("reward", amount: 125), f.reward("slash", amount: 900, isReward: false)])
            let model = try XCTUnwrap(f.model())
            XCTAssertEqual(model.summaryViewModel.tokenAmount, f.amount(1.25))
            XCTAssertEqual(model.sections.flatMap(\.items).count, 1)
            XCTAssertNil(model.summaryViewModel.usdAmount)
        }
    }

    func testEachRollingPeriodRetainsItsExpectedBarsAndCurrentReward() throws {
        for flow in AnalyticsRewardsFlowFixture.Flow.allCases {
            let f = AnalyticsRewardsFlowFixture(flow); f.receive([f.reward("today", amount: 250)])
            for (period, count) in [(AnalyticsPeriod.week, 7), (.month, 30), (.year, 12)] {
                let model = try XCTUnwrap(f.model(period: period))
                XCTAssertEqual(model.selectedPeriod, period); XCTAssertEqual(model.chartData.amounts.count, count)
                XCTAssertEqual(model.chartData.amounts.filter(\.filled).map(\.value), [2.5])
                XCTAssertEqual(model.sections.flatMap(\.items).count, 1)
            }
        }
    }

    func testSelectedMonthShowsOnlyThatMonthsRewardAndOneHighlightedBar() throws {
        for flow in AnalyticsRewardsFlowFixture.Flow.allCases {
            let f = AnalyticsRewardsFlowFixture(flow)
            f.receive([f.reward("previous", date: f.month(-1), amount: 125), f.reward("current", date: f.month(0), amount: 225)])
            let model = try XCTUnwrap(f.model(index: 0))
            XCTAssertEqual(model.summaryViewModel.tokenAmount, f.amount(1.25))
            XCTAssertEqual(model.sections.flatMap(\.items).count, 1)
            XCTAssertEqual(model.chartData.amounts.map(\.selected), [true, false])
        }
    }

    func testInvalidSelectionsUseTheWholePeriodWithoutDimmingItsBars() throws {
        for flow in AnalyticsRewardsFlowFixture.Flow.allCases {
            let f = AnalyticsRewardsFlowFixture(flow); f.receive([f.reward("current", amount: 250)])
            let expected = try XCTUnwrap(f.model())
            for invalid in [-1, Int.max] {
                XCTAssertEqual(f.model(index: invalid), expected)
            }
        }
    }

    func testLocaleReformatsTheActualSummaryAndHistoryAmounts() throws {
        for flow in AnalyticsRewardsFlowFixture.Flow.allCases {
            let f = AnalyticsRewardsFlowFixture(flow); f.receive([f.reward("current", amount: 125)])
            let en = try XCTUnwrap(f.model(locale: Locale(identifier: "en_US")))
            let de = try XCTUnwrap(f.model(locale: Locale(identifier: "de_DE")))
            XCTAssertTrue(en.summaryViewModel.tokenAmount.contains("1.25"))
            XCTAssertTrue(de.summaryViewModel.tokenAmount.contains("1,25"))
            XCTAssertEqual(en.sections.flatMap(\.items).count, de.sections.flatMap(\.items).count)
        }
    }

    func testZeroBarsHaveAVisibleMinimumWhilePositiveAmountsRemainExact() {
        for flow in AnalyticsRewardsFlowFixture.Flow.allCases {
            let f = AnalyticsRewardsFlowFixture(flow)
            let bars = f.factory.calculateChartAmounts(chartDoubles: [0, 50, 100])
            XCTAssertEqual(bars.map(\.value), [2, 50, 100]); XCTAssertEqual(bars.map(\.filled), [false, true, true])
            XCTAssertTrue(bars.allSatisfy { !$0.selected })
        }
    }

    func testZeroAndEmptyHistoryBarsStayFiniteWithoutInventedRewards() {
        for flow in AnalyticsRewardsFlowFixture.Flow.allCases {
            let f = AnalyticsRewardsFlowFixture(flow)
            XCTAssertTrue(f.factory.calculateChartAmounts(chartDoubles: []).isEmpty)
            let bars = f.factory.calculateChartAmounts(chartDoubles: [0, 0])
            XCTAssertEqual(bars.map(\.value), [0, 0]); XCTAssertTrue(bars.allSatisfy { !$0.filled && !$0.selected && $0.value.isFinite })
        }
    }
}
