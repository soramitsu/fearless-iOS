@testable import fearless
import Foundation
import IrohaCrypto
import SSFModels
import UIKit
import XCTest

@MainActor
final class RewardPayoutModelTests: XCTestCase {
    private let locale = Locale(identifier: "en_US")

    func testIdentityNameAndExactPositiveRewardAreDisplayed() throws {
        let f = RewardPayoutContractFixture()
        let model = f.factory.createPayoutsViewModel(payoutsInfo: RewardPayoutContractData.info([RewardPayoutContractData.payout()]), priceData: nil, eraCountdown: nil, erasPerDay: 1).value(for: locale)
        let row = try XCTUnwrap(model.cellViewModels.first)
        XCTAssertEqual(model.cellViewModels.count, 1)
        XCTAssertEqual(row.addressOrName, "Validator A")
        XCTAssertEqual(row.tokenAmountText, "+1.250 DOT")
        XCTAssertNil(row.usdAmountText)
        XCTAssertEqual(row.daysLeftText.string, "")
        XCTAssertNil(model.eraComletionTime)
    }

    func testMissingIdentityUsesExactValidatorAddressWithChainPrefix() throws {
        let f = RewardPayoutContractFixture(), payout = RewardPayoutContractData.payout(name: nil)
        let model = f.factory.createPayoutsViewModel(payoutsInfo: RewardPayoutContractData.info([payout]), priceData: nil, eraCountdown: nil, erasPerDay: 1).value(for: locale)
        let address = try SS58AddressFactory().addressFromAccountId(data: payout.validator, addressPrefix: f.asset.chain.addressPrefix)
        XCTAssertEqual(model.cellViewModels.first?.addressOrName, address)
        XCTAssertFalse(address.isEmpty)
    }

    func testMalformedValidatorBytesDoNotInventAnAddress() {
        let f = RewardPayoutContractFixture()
        let payout = PayoutInfo(era: 10, validator: Data(), reward: 1, identity: nil, page: nil)
        let model = f.factory.createPayoutsViewModel(payoutsInfo: RewardPayoutContractData.info([payout]), priceData: nil, eraCountdown: nil, erasPerDay: 1).value(for: locale)
        XCTAssertEqual(model.cellViewModels.first?.addressOrName, "")
    }

    func testFiatPriceIsMultipliedByExactRewardAmount() {
        let f = RewardPayoutContractFixture()
        let price = PriceData(currencyId: Currency.defaultCurrency().id, priceId: "synthetic-price", price: "2", fiatDayChange: nil, coingeckoPriceId: nil)
        let model = f.factory.createPayoutsViewModel(payoutsInfo: RewardPayoutContractData.info([RewardPayoutContractData.payout()]), priceData: price, eraCountdown: nil, erasPerDay: 1).value(for: locale)
        XCTAssertEqual(model.cellViewModels.first?.usdAmountText, "$2.5")
    }

    func testBottomActionTotalsEveryPayoutWithoutRoundingBeforeAddition() throws {
        let f = RewardPayoutContractFixture()
        let payouts = try [RewardPayoutContractData.payout(reward: XCTUnwrap(Decimal(string: "1.25"))), RewardPayoutContractData.payout(era: 11, reward: XCTUnwrap(Decimal(string: "2.125")), name: "B")]
        let model = f.factory.createPayoutsViewModel(payoutsInfo: RewardPayoutContractData.info(payouts), priceData: nil, eraCountdown: nil, erasPerDay: 1).value(for: locale)
        XCTAssertEqual(model.bottomButtonTitle, R.string.localizable.stakingRewardPayoutsPayoutAll("3.375 DOT", preferredLanguages: ["en"]))
        XCTAssertEqual(model.cellViewModels.map { $0.tokenAmountText }, ["+1.250 DOT", "+2.125 DOT"])
    }

    func testRowsPreservePayoutOrderAndValidatorIdentity() {
        let f = RewardPayoutContractFixture()
        let model = f.factory.createPayoutsViewModel(payoutsInfo: RewardPayoutContractData.info([RewardPayoutContractData.payout(era: 12, name: "Second era"), RewardPayoutContractData.payout(era: 10, name: "First era")]), priceData: nil, eraCountdown: nil, erasPerDay: 1).value(for: locale)
        XCTAssertEqual(model.cellViewModels.map { $0.addressOrName }, ["Second era", "First era"])
    }

    func testEmptyPayoutsDoNotStartExpiryTimer() {
        let f = RewardPayoutContractFixture()
        let model = f.factory.createPayoutsViewModel(payoutsInfo: RewardPayoutContractData.info([]), priceData: nil, eraCountdown: RewardPayoutContractData.countdown(), erasPerDay: 1).value(for: locale)
        XCTAssertTrue(model.cellViewModels.isEmpty)
        XCTAssertNil(model.eraComletionTime)
    }

    func testOverallTimerUsesLatestPayoutExpiryRatherThanFirstArrayEntry() throws {
        let f = RewardPayoutContractFixture()
        let model = f.factory.createPayoutsViewModel(payoutsInfo: RewardPayoutContractData.info([RewardPayoutContractData.payout(era: 10), RewardPayoutContractData.payout(era: 20)]), priceData: nil, eraCountdown: RewardPayoutContractData.countdown(), erasPerDay: 1).value(for: locale)
        let interval = try XCTUnwrap(model.eraComletionTime)
        XCTAssertGreaterThan(interval, 280)
        XCTAssertLessThanOrEqual(interval, 290)
    }

    func testExpiredPayoutHasExplicitExpiredLabelAndWarningColor() {
        let f = RewardPayoutContractFixture()
        let text = f.factory.timeLeftString(at: 0, payoutsInfo: RewardPayoutContractData.info([RewardPayoutContractData.payout(era: 0)]), eraCountdown: RewardPayoutContractData.countdown(), erasPerDay: 1).value(for: locale)
        XCTAssertEqual(text.string, R.string.localizable.stakingPayoutExpired(preferredLanguages: ["en"]))
        XCTAssertEqual(text.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? UIColor, R.color.colorRed())
        XCTAssertTrue(f.time.values.isEmpty)
    }

    func testLessThanDayUsesFormatterAndWarningColor() {
        let f = RewardPayoutContractFixture()
        let text = f.factory.timeLeftString(at: 0, payoutsInfo: RewardPayoutContractData.info([RewardPayoutContractData.payout()]), eraCountdown: RewardPayoutContractData.countdown(), erasPerDay: 1).value(for: locale)
        XCTAssertEqual(text.string, R.string.localizable.commonTimeLeftFormat("countdown", preferredLanguages: ["en"]))
        XCTAssertEqual(f.time.values.count, 1)
        XCTAssertGreaterThan(f.time.values.first ?? 0, 80)
        XCTAssertLessThanOrEqual(f.time.values.first ?? .infinity, 90)
        XCTAssertEqual(text.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? UIColor, R.color.colorRed())
    }

    func testSeveralDaysUseLocalizedDayCountAndNormalColor() {
        let f = RewardPayoutContractFixture()
        let text = f.factory.timeLeftString(at: 0, payoutsInfo: RewardPayoutContractData.info([RewardPayoutContractData.payout()]), eraCountdown: RewardPayoutContractData.countdown(sessionLength: 43200), erasPerDay: 1).value(for: locale)
        XCTAssertEqual(text.string, R.string.localizable.commonDaysLeftFormat(format: 4, format: 4, preferredLanguages: ["en"]))
        XCTAssertEqual(text.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? UIColor, R.color.colorLightGray())
        XCTAssertTrue(f.time.values.isEmpty)
    }

    func testUnavailableCountdownDoesNotInventAnExpiryLabel() {
        let f = RewardPayoutContractFixture()
        let text = f.factory.timeLeftString(at: 0, payoutsInfo: RewardPayoutContractData.info([RewardPayoutContractData.payout()]), eraCountdown: nil, erasPerDay: 1).value(for: locale)
        XCTAssertEqual(text.string, "")
        XCTAssertTrue(f.time.values.isEmpty)
    }

    func testFormatterFailureProducesLocalizedFallbackWithoutCrashing() {
        let f = RewardPayoutContractFixture(); f.time.fails = true
        let text = f.factory.timeLeftString(at: 0, payoutsInfo: RewardPayoutContractData.info([RewardPayoutContractData.payout()]), eraCountdown: RewardPayoutContractData.countdown(), erasPerDay: 1).value(for: locale)
        XCTAssertEqual(text.string, R.string.localizable.commonTimeLeftFormat("", preferredLanguages: ["en"]))
        XCTAssertEqual(f.time.values.count, 1)
    }

    func testLocalizationIsEvaluatedWhenTheResourceIsRendered() {
        let f = RewardPayoutContractFixture()
        let resource = f.factory.createPayoutsViewModel(payoutsInfo: RewardPayoutContractData.info([RewardPayoutContractData.payout(era: 0)]), priceData: nil, eraCountdown: RewardPayoutContractData.countdown(), erasPerDay: 1)
        let japanese = resource.value(for: Locale(identifier: "ja"))
        XCTAssertEqual(japanese.cellViewModels.first?.daysLeftText.string, R.string.localizable.stakingPayoutExpired(preferredLanguages: ["ja"]))
        XCTAssertEqual(japanese.cellViewModels.first?.locale.identifier, "ja")
        XCTAssertEqual(resource.value(for: locale).cellViewModels.first?.daysLeftText.string, R.string.localizable.stakingPayoutExpired(preferredLanguages: ["en"]))
    }

    func testNegativeCountdownIndexDoesNotInventOrFormatAnotherReward() {
        let f = RewardPayoutContractFixture()
        let result = f.factory.timeLeftString(at: -1, payoutsInfo: RewardPayoutContractData.info([RewardPayoutContractData.payout()]), eraCountdown: RewardPayoutContractData.countdown(), erasPerDay: 1).value(for: locale)
        XCTAssertEqual(result.string, "")
        XCTAssertTrue(f.time.values.isEmpty)
    }

    func testEndAndEmptyCountdownIndicesCannotReadOutsideCurrentSnapshot() {
        let f = RewardPayoutContractFixture()
        for (rows, index) in [([RewardPayoutContractData.payout()], 1), ([], 0)] {
            let result = f.factory.timeLeftString(at: index, payoutsInfo: RewardPayoutContractData.info(rows), eraCountdown: RewardPayoutContractData.countdown(), erasPerDay: 1).value(for: locale)
            XCTAssertEqual(result.string, "")
        }
        XCTAssertTrue(f.time.values.isEmpty)
    }
}
