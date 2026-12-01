import SoraFoundation
import XCTest
@testable import fearless

@MainActor
final class CrowdloanSetupOwnershipTests: XCTestCase {
    func testAmountChangeCannotUsePreviousAmountFeeForConfirmation() throws {
        let fixture = try CrowdloanSetupFixture()
        try fixture.ready()
        fixture.presenter.updateAmount(20)
        fixture.presenter.proceed()
        XCTAssertTrue(fixture.router.routes.isEmpty)
        fixture.presenter.didReceiveFee(result: .success(RuntimeDispatchInfo(feeValue: 100)))
        fixture.presenter.proceed()
        XCTAssertEqual(fixture.router.routes.last?.amount, 20)
    }

    func testNewBonusCannotUseFeeEstimatedWithoutItsOnchainCall() throws {
        let fixture = try CrowdloanSetupFixture()
        try fixture.ready()
        let bonus = CrowdloanSetupBonus()
        fixture.presenter.didReceive(bonusService: bonus)
        fixture.presenter.proceed()
        XCTAssertTrue(fixture.router.routes.isEmpty)
        fixture.presenter.didReceiveFee(result: .success(RuntimeDispatchInfo(feeValue: 100)))
        fixture.presenter.proceed()
        XCTAssertTrue(fixture.router.routes.last?.bonus === bonus)
    }

    func testFeeFailureInvalidatesPreviousFeeAndRecoveryAllowsRetry() throws {
        let fixture = try CrowdloanSetupFixture()
        try fixture.ready()
        fixture.presenter.didReceiveFee(result: .failure(fixture.failure))
        fixture.presenter.proceed()
        XCTAssertTrue(fixture.router.routes.isEmpty)
        fixture.presenter.didReceiveFee(result: .success(RuntimeDispatchInfo(feeValue: 100)))
        fixture.presenter.proceed()
        XCTAssertEqual(fixture.router.routes.count, 1)
    }

    func testBalanceFailureInvalidatesPriorSpendabilityUntilRecovery() throws {
        let fixture = try CrowdloanSetupFixture()
        try fixture.ready()
        fixture.presenter.didReceiveAccountInfo(result: .failure(fixture.failure))
        fixture.presenter.proceed()
        XCTAssertTrue(fixture.router.routes.isEmpty)
        fixture.presenter.didReceiveAccountInfo(result: .success(AccountInfo(ethBalance: 10000)))
        fixture.presenter.proceed()
        XCTAssertEqual(fixture.router.routes.count, 1)
    }

    func testCrowdloanFailureInvalidatesPriorEligibilityUntilRecovery() throws {
        let fixture = try CrowdloanSetupFixture()
        try fixture.ready()
        fixture.presenter.didReceiveCrowdloan(result: .failure(fixture.failure))
        fixture.presenter.proceed()
        XCTAssertTrue(fixture.router.routes.isEmpty)
        fixture.presenter.didReceiveCrowdloan(result: .success(try fixture.fund()))
        fixture.presenter.proceed()
        XCTAssertEqual(fixture.router.routes.count, 1)
    }

    func testPercentageBalanceRefreshUpdatesVisibleInputRewardsAndFeeTogether() throws {
        let fixture = try CrowdloanSetupFixture()
        try fixture.ready()
        fixture.presenter.didReceiveDisplayInfo(result: .success(fixture.display()))
        fixture.presenter.selectAmountPercentage(0.5)
        XCTAssertEqual(fixture.view.inputs.last?.decimalAmount, Decimal(string: "49.5"))
        fixture.presenter.didReceiveAccountInfo(result: .success(AccountInfo(ethBalance: 20000)))
        XCTAssertEqual(fixture.view.inputs.last?.decimalAmount, Decimal(string: "99.5"))
        XCTAssertEqual(fixture.input.fees.last?.amount, 9950)
        XCTAssertEqual(fixture.view.rewards.last ?? nil, fixture.models.createEstimatedRewardViewModel(
            inputAmount: Decimal(string: "99.5") ?? 0, displayInfo: fixture.display(),
            locale: fixture.locale.selectedLocale
        ))
    }

    func testPercentageFeeRefreshRecalculatesRewardAndBonusForDisplayedAmount() throws {
        let fixture = try CrowdloanSetupFixture()
        try fixture.ready()
        fixture.presenter.didReceiveDisplayInfo(result: .success(fixture.display()))
        let bonus = CrowdloanSetupBonus()
        fixture.presenter.didReceive(bonusService: bonus)
        fixture.presenter.selectAmountPercentage(0.5)
        fixture.presenter.didReceiveFee(result: .success(RuntimeDispatchInfo(feeValue: 200)))
        XCTAssertEqual(fixture.view.inputs.last?.decimalAmount, 49)
        XCTAssertEqual(fixture.view.rewards.last ?? nil, fixture.models.createEstimatedRewardViewModel(
            inputAmount: 49, displayInfo: fixture.display(), locale: fixture.locale.selectedLocale
        ))
        XCTAssertEqual(fixture.view.bonuses.last ?? nil, fixture.models.createAdditionalBonusViewModel(
            inputAmount: 49, displayInfo: fixture.display(), bonusRate: bonus.bonusRate,
            locale: fixture.locale.selectedLocale
        ))
    }

    func testAmountEditInvalidatesHeldValidationAndFreshAttemptUsesNewAmount() throws {
        let fixture = try CrowdloanSetupFixture()
        try fixture.ready()
        fixture.validator.holdsValidation = true
        fixture.presenter.proceed()
        let held = try XCTUnwrap(fixture.validator.delegates.first)
        fixture.presenter.updateAmount(20)
        held.didCompleteWarningHandling()
        XCTAssertTrue(fixture.router.routes.isEmpty)
        fixture.validator.holdsValidation = false
        fixture.presenter.didReceiveFee(result: .success(RuntimeDispatchInfo(feeValue: 100)))
        fixture.presenter.proceed()
        XCTAssertEqual(fixture.router.routes.map(\.amount), [20])
    }

    func testBalanceChangeInvalidatesHeldValidationEvenWhenOldAmountWasAffordable() throws {
        let fixture = try CrowdloanSetupFixture()
        try fixture.ready()
        fixture.validator.holdsValidation = true
        fixture.presenter.proceed()
        let held = try XCTUnwrap(fixture.validator.delegates.first)
        fixture.presenter.didReceiveAccountInfo(result: .success(AccountInfo(ethBalance: 0)))
        held.didCompleteWarningHandling()
        XCTAssertTrue(fixture.router.routes.isEmpty)
    }

    func testCompletedFundInvalidatesHeldValidation() throws {
        let fixture = try CrowdloanSetupFixture()
        try fixture.ready()
        fixture.validator.holdsValidation = true
        fixture.presenter.proceed()
        let held = try XCTUnwrap(fixture.validator.delegates.first)
        fixture.presenter.didReceiveBlockNumber(result: .success(200))
        held.didCompleteWarningHandling()
        XCTAssertTrue(fixture.router.routes.isEmpty)
    }

    func testDetachedViewCannotRouteImmediatelyOrAfterHeldValidation() throws {
        for deferred in [false, true] {
            let fixture = try CrowdloanSetupFixture()
            try fixture.ready()
            fixture.validator.holdsValidation = deferred
            if deferred { fixture.presenter.proceed() }
            fixture.presenter.view = nil
            if deferred {
                try XCTUnwrap(fixture.validator.delegates.first).didCompleteWarningHandling()
            } else {
                fixture.presenter.proceed()
            }
            XCTAssertTrue(fixture.router.routes.isEmpty)
        }
    }

    func testRepeatedProceedDoesNotPushTheSameConfirmationTwice() throws {
        let fixture = try CrowdloanSetupFixture()
        try fixture.ready()
        fixture.presenter.proceed()
        fixture.presenter.proceed()
        XCTAssertEqual(fixture.router.routes.count, 1)
    }
}
