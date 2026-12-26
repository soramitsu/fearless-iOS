import BigInt
import SoraFoundation
import SSFModels
import SSFUtils
import XCTest
@testable import fearless

final class StakeAnalyticsModelCoverageTests: XCTestCase {
    func testAllChangeTypesPreserveHistoryAndAccumulatedAmounts() throws {
        for (type, sign) in [("bonded", FloatingPointSign.plus), ("rewarded", .plus),
                             ("unbonded", .minus), ("slashed", .minus)] {
            let value = try item(id: type, timestamp: 100, amount: "25", accumulated: "500", type: type)
            XCTAssertEqual(value.amountInHistory, 25)
            XCTAssertEqual(value.amountInChart, 500)
            XCTAssertEqual(value.amountSign, sign)
            XCTAssertEqual(value.date, Date(timeIntervalSince1970: 100))
            XCTAssertFalse(value.typeText(locale: locale).isEmpty)
            XCTAssertEqual(value.typeText(locale: locale), value.type.title(for: locale))
        }
    }

    func testMissingStakeFieldsAndUnknownTypesFailParsing() throws {
        let required = ["id", "timestamp", "address", "amount", "accumulatedAmount", "type"]
        for key in required {
            var dictionary = fields()
            dictionary.removeValue(forKey: key)
            XCTAssertNil(try SubqueryStakeChangeData(from: json(dictionary)))
        }
        var unknown = fields()
        unknown["type"] = "transfer"
        XCTAssertNil(try SubqueryStakeChangeData(from: json(unknown)))
        XCTAssertNil(SubqueryStakeChangeData(from: nil))
    }

    func testMalformedIntegerAmountsAndTimestampsFailParsing() throws {
        for key in ["amount", "accumulatedAmount", "timestamp"] {
            for invalid in ["", "invalid", "1.5"] {
                var dictionary = fields()
                dictionary[key] = invalid
                XCTAssertNil(try SubqueryStakeChangeData(from: json(dictionary)), "\(key): \(invalid)")
            }
        }
    }

    func testStakeFilteringIncludesBothDateBoundaries() throws {
        let factory = makeFactory()
        let data = try [item(id: "before", timestamp: 99), item(id: "first", timestamp: 100),
                        item(id: "last", timestamp: 200), item(id: "after", timestamp: 201)]
        XCTAssertEqual(factory.filterHistoryItems(data, byDateRange: range).map(\.eventId), ["first", "last"])
    }

    func testEmptyPeriodUsesLatestPriorStakeIndependentOfServerOrder() throws {
        let factory = makeFactory()
        let data = try [item(id: "latest", timestamp: 90), item(id: "old", timestamp: 10)]
        XCTAssertEqual(factory.filterHistoryItems(data, byDateRange: range).map(\.eventId), ["latest"])
        XCTAssertEqual(
            factory.filterHistoryItems(Array(data.reversed()), byDateRange: range).map(\.eventId),
            ["latest"]
        )
    }

    func testFutureStakeDoesNotBecomeFallbackForAnEarlierPeriod() throws {
        let data = try [item(id: "future", timestamp: 201)]
        XCTAssertTrue(makeFactory().filterHistoryItems(data, byDateRange: range).isEmpty)
    }

    func testCurrentStakeUsesNewestTimestampInsteadOfLastServerItem() throws {
        let factory = makeFactory()
        let data = try [item(id: "new", timestamp: 200, accumulated: "500"),
                        item(id: "old", timestamp: 100, accumulated: "100")]
        let total = factory.calculateTotalReceivedTokens(historyItems: data, priceData: nil, locale: locale)
        XCTAssertEqual(
            total.amount,
            factory.balanceViewModelFactory.amountFromValue(5, usageCase: .listCrypto).value(for: locale)
        )
        XCTAssertNil(total.price)
    }

    func testChartValuesFollowTimeAndPreserveAccumulatedStake() throws {
        let factory = makeFactory()
        let data = try [item(id: "new", timestamp: 200, accumulated: "500"),
                        item(id: "old", timestamp: 100, accumulated: "100")]
        let chart = factory.selectedChartData(data, by: .week, locale: locale)
        XCTAssertEqual(chart.map(\.yValue), [1, 5])
        XCTAssertTrue(chart.allSatisfy { $0.sections.flatMap(\.items).count == 1 })
    }

    func testStakeChartKeepsZerosAndUnselectedFilledBars() {
        let bars = makeFactory().calculateChartAmounts(chartDoubles: [0, 1.25, 5])
        XCTAssertEqual(bars.map(\.value), [0, 1.25, 5])
        XCTAssertTrue(bars.allSatisfy { $0.filled && !$0.selected })
    }

    func testEmptyStakeSummaryIsZeroWithNoFiat() {
        let factory = makeFactory()
        let value = factory.calculateTotalReceivedTokens(historyItems: [], priceData: nil, locale: locale)
        XCTAssertEqual(
            value.amount,
            factory.balanceViewModelFactory.amountFromValue(0, usageCase: .listCrypto).value(for: locale)
        )
        XCTAssertNil(value.price)
        XCTAssertFalse(SubqueryStakeChangeData.emptyListDescription(for: locale).isEmpty)
    }

    func testRewardDetailsPreserveEventDateTypeAndAssetPrecision() throws {
        let asset = chainAsset()
        let balance = BalanceViewModelFactory(
            targetAssetInfo: asset.assetDisplayInfo,
            selectedMetaAccount: AccountGenerator.generateMetaAccount()
        )
        let factory = AnalyticsRewardDetailsViewModelFactory(
            chainAsset: asset,
            balanceViewModelFactory: balance
        )
        for type in ["bonded", "unbonded", "slashed", "rewarded"] {
            let data = try item(id: "event-\(type)", timestamp: 100, amount: "250", type: type)
            let resource = factory.createViweModel(rewardModel: data)
            for locale in [Locale(identifier: "en"), Locale(identifier: "ja")] {
                let model = resource.value(for: locale)
                XCTAssertEqual(model.eventId, data.eventId)
                XCTAssertEqual(model.date, DateFormatter.txDetails.value(for: locale).string(from: data.date))
                XCTAssertEqual(model.type, data.typeText(locale: locale))
                XCTAssertEqual(
                    model.amount,
                    balance.amountFromValue(2.5, usageCase: .detailsCrypto).value(for: locale)
                )
            }
        }
    }
}

private extension StakeAnalyticsModelCoverageTests {
    var locale: Locale {
        Locale(identifier: "en_US")
    }

    var range: (Date, Date) {
        (Date(timeIntervalSince1970: 100), Date(timeIntervalSince1970: 200))
    }

    func fields() -> [String: String] {
        [
            "id": "event",
            "timestamp": "100",
            "address": "Alice",
            "amount": "25",
            "accumulatedAmount": "500",
            "type": "bonded"
        ]
    }

    func json(_ dictionary: [String: String]) throws -> JSON {
        try JSONDecoder().decode(JSON.self, from: JSONSerialization.data(withJSONObject: dictionary))
    }

    func item(
        id: String,
        timestamp: Int64,
        amount: String = "25",
        accumulated: String = "500",
        type: String = "bonded"
    ) throws -> SubqueryStakeChangeData {
        let dictionary = ["id": id, "timestamp": String(timestamp), "address": "Alice", "amount": amount,
                          "accumulatedAmount": accumulated, "type": type]
        return try XCTUnwrap(SubqueryStakeChangeData(from: json(dictionary)))
    }

    func chainAsset() -> ChainAsset {
        ChainAsset(
            chain: ChainModelGenerator.generate(count: 1)[0],
            asset: ChainModelGenerator.generateAssetWithId("0", symbol: "TEST", assetPresicion: 2)
        )
    }

    func makeFactory() -> AnalyticsStakeViewModelFactory {
        let asset = chainAsset()
        return AnalyticsStakeViewModelFactory(
            assetInfo: asset.assetDisplayInfo,
            balanceViewModelFactory: BalanceViewModelFactory(
                targetAssetInfo: asset.assetDisplayInfo,
                selectedMetaAccount: AccountGenerator.generateMetaAccount()
            ),
            calendar: Calendar(identifier: .gregorian)
        )
    }
}
