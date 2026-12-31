import BigInt
import SoraFoundation
import SSFModels
import XCTest
@testable import fearless

final class StakingRewardAnalyticsCoverageTests: XCTestCase {
    func testEmptyHistoryHasFiniteZeroAverageForEveryPeriod() {
        let factory = makeFactory()
        for period in AnalyticsPeriod.allCases {
            let model = factory.createViewModel(
                from: [],
                priceData: nil,
                period: period,
                selectedChartIndex: nil,
                hasPendingRewards: false
            ).value(for: locale)
            XCTAssertTrue(model.isEmpty)
            XCTAssertEqual(model.chartData.averageAmountValue, 0)
            XCTAssertTrue(model.chartData.amounts.allSatisfy { $0.value.isFinite })
            XCTAssertFalse(model.emptyListDescription.isEmpty)
            XCTAssertFalse(model.hasPendingRewards)
        }
    }

    func testNegativeSelectionFallsBackToWholePeriodWithoutCrashing() {
        let factory = makeFactory()
        let data = [reward(id: "one", date: Date(), amount: 100)]
        let unselected = model(factory, data: data, index: nil)
        let negative = model(factory, data: data, index: -1)
        XCTAssertEqual(negative.summaryViewModel, unselected.summaryViewModel)
        XCTAssertEqual(negative.sections, unselected.sections)
        XCTAssertEqual(negative.chartData.amounts, unselected.chartData.amounts)
    }

    func testOutOfRangeSelectionFallsBackWithoutDimmingEveryBar() {
        let factory = makeFactory()
        let data = [reward(id: "one", date: Date(), amount: 100)]
        let unselected = model(factory, data: data, index: nil)
        let beyond = model(factory, data: data, index: Int.max)
        XCTAssertEqual(beyond.summaryViewModel, unselected.summaryViewModel)
        XCTAssertEqual(beyond.chartData.amounts, unselected.chartData.amounts)
    }

    func testAllTimeHistoryIsIndependentOfServerOrdering() throws {
        let factory = makeFactory()
        let calendar = Calendar(identifier: .gregorian)
        let older = try XCTUnwrap(calendar.date(byAdding: .month, value: -2, to: Date()))
        let data = [reward(id: "older", date: older, amount: 100), reward(id: "newer", date: Date(), amount: 200)]
        let ascending = model(factory, data: data, period: .all)
        let descending = model(factory, data: Array(data.reversed()), period: .all)
        XCTAssertEqual(ascending.summaryViewModel, descending.summaryViewModel)
        XCTAssertEqual(ascending.sections, descending.sections)
        XCTAssertEqual(ascending.chartData.amounts, descending.chartData.amounts)
        XCTAssertEqual(ascending.sections.flatMap(\.items).count, 2)
    }

    func testOnlyRewardsInsideInclusiveDateRangeAreIncluded() {
        let factory = makeFactory()
        let start = Date(timeIntervalSince1970: 100)
        let end = Date(timeIntervalSince1970: 200)
        let data = [reward(id: "before", date: Date(timeIntervalSince1970: 99)),
                    reward(id: "start", date: start), reward(id: "end", date: end),
                    reward(id: "after", date: Date(timeIntervalSince1970: 201)),
                    reward(id: "slash", date: Date(timeIntervalSince1970: 150), isReward: false)]
        XCTAssertEqual(factory.filterHistoryItems(data, byDateRange: (start, end)).map(\.eventId), ["start", "end"])
    }

    func testTotalsExcludeSlashesAndRespectAssetPrecision() {
        let factory = makeFactory()
        let data = [reward(id: "reward", date: Date(), amount: 250),
                    reward(id: "slash", date: Date(), amount: 900, isReward: false)]
        let total = factory.calculateTotalReceivedTokens(historyItems: data, priceData: nil, locale: locale)
        XCTAssertEqual(
            total.amount,
            factory.balanceViewModelFactory.amountFromValue(2.5, usageCase: .listCrypto).value(for: locale)
        )
        XCTAssertNil(total.price)
    }

    func testRowsAreGroupedByDayNewestFirstWithoutLosingTransactions() throws {
        let factory = makeFactory()
        let calendar = Calendar(identifier: .gregorian)
        let today = calendar.startOfDay(for: Date()).addingTimeInterval(3600)
        let yesterday = try XCTUnwrap(calendar.date(byAdding: .day, value: -1, to: today))
        let data = [reward(id: "old", date: yesterday), reward(id: "new1", date: today),
                    reward(id: "new2", date: today.addingTimeInterval(3600))]
        let sections = factory.createSections(historyItems: data, locale: locale)
        XCTAssertEqual(sections.count, 2)
        XCTAssertEqual(sections[0].items.count, 2)
        XCTAssertEqual(sections[1].items.count, 1)
        XCTAssertFalse(sections[0].title.isEmpty)
        XCTAssertFalse(sections[1].title.isEmpty)
    }

    func testZeroChartBarsHaveVisualMinimumWithoutChangingPositiveAmounts() {
        let amounts = makeFactory().calculateChartAmounts(chartDoubles: [0, 50, 100])
        XCTAssertEqual(amounts.map(\.value), [2, 50, 100])
        XCTAssertEqual(amounts.map(\.filled), [false, true, true])
        XCTAssertTrue(amounts.allSatisfy { !$0.selected })
    }

    func testAllZeroBarsStayFiniteAndUnfilled() {
        let amounts = makeFactory().calculateChartAmounts(chartDoubles: [0, 0])
        XCTAssertEqual(amounts.map(\.value), [0, 0])
        XCTAssertTrue(amounts.allSatisfy { !$0.filled && !$0.selected })
        XCTAssertTrue(makeFactory().calculateChartAmounts(chartDoubles: []).isEmpty)
    }

    func testSelectedBarShowsItsOwnSummaryAndPreservesPendingRewardsFlag() throws {
        let factory = makeFactory()
        let data = [reward(id: "one", date: Date(), amount: 250)]
        let unselected = model(factory, data: data)
        let index = try XCTUnwrap(unselected.chartData.amounts.firstIndex(where: \.filled))
        let selected = factory.createViewModel(
            from: data,
            priceData: nil,
            period: .week,
            selectedChartIndex: index,
            hasPendingRewards: true
        ).value(for: locale)
        XCTAssertEqual(selected.chartData.amounts.filter(\.selected).count, 1)
        XCTAssertTrue(selected.chartData.amounts[index].selected)
        XCTAssertTrue(selected.hasPendingRewards)
        XCTAssertEqual(selected.sections.flatMap(\.items).count, 1)
        XCTAssertEqual(selected.summaryViewModel.tokenAmount, unselected.summaryViewModel.tokenAmount)
    }
}

private extension StakingRewardAnalyticsCoverageTests {
    var locale: Locale {
        Locale(identifier: "en_US")
    }

    func makeFactory() -> AnalyticsRewardsViewModelFactory {
        let asset = ChainModelGenerator.generateAssetWithId("0", symbol: "TEST", assetPresicion: 2)
        let chain = ChainModelGenerator.generate(count: 1)[0]
        let info = ChainAsset(chain: chain, asset: asset).assetDisplayInfo
        return AnalyticsRewardsViewModelFactory(
            assetInfo: info,
            balanceViewModelFactory: BalanceViewModelFactory(
                targetAssetInfo: info,
                selectedMetaAccount: AccountGenerator
                    .generateMetaAccount()
            ),
            calendar: Calendar(identifier: .gregorian)
        )
    }

    func reward(id: String, date: Date, amount: BigUInt = 100, isReward: Bool = true) -> SubqueryRewardItemData {
        SubqueryRewardItemData(
            eventId: id,
            timestamp: Int64(date.timeIntervalSince1970),
            validatorAddress: "Validator",
            era: 1,
            stashAddress: "Stash",
            amount: amount,
            isReward: isReward
        )
    }

    func model(
        _ factory: AnalyticsRewardsViewModelFactory,
        data: [SubqueryRewardItemData],
        index: Int? = nil,
        period: AnalyticsPeriod = .week
    ) -> AnalyticsRewardsViewModel {
        factory.createViewModel(
            from: data,
            priceData: nil,
            period: period,
            selectedChartIndex: index,
            hasPendingRewards: false
        ).value(for: locale)
    }
}
