import XCTest
@testable import fearless

final class RewardDestSetupPresenterOwnershipTests: XCTestCase {
    func testDestinationChangeRequiresAFreshFeeBeforeProceeding() throws {
        let fixture = RewardDestSetupFixture(); try fixture.ready()
        fixture.presenter.selectPayoutDestination(); fixture.presenter.proceed()
        XCTAssertTrue(fixture.router.routes.isEmpty, "A fee for restake cannot authorize a different payout call")
        fixture.presenter.didReceiveFee(result: .success(RuntimeDispatchInfo(feeValue: 100)))
        fixture.presenter.proceed(); XCTAssertEqual(fixture.router.routes.count, 1)
    }

    func testFeeFailureInvalidatesThePreviouslySuccessfulEstimate() throws {
        let fixture = RewardDestSetupFixture(); try fixture.ready(); fixture.selectPayoutWithFee()
        fixture.presenter.didReceiveFee(result: .success(RuntimeDispatchInfo(feeValue: 100)))
        fixture.presenter.didReceiveFee(result: .failure(fixture.failure)); fixture.presenter.proceed()
        XCTAssertTrue(fixture.router.routes.isEmpty)
        XCTAssertNil(fixture.view.fees.last ?? nil, "Failed fee must stop displaying a stale usable estimate")
    }

    func testBalanceFailureInvalidatesPreviousSpendability() throws {
        let fixture = RewardDestSetupFixture(); try fixture.ready(); fixture.selectPayoutWithFee()
        fixture.presenter.didReceiveAccountInfo(result: .failure(fixture.failure)); fixture.presenter.proceed()
        XCTAssertTrue(fixture.router.routes.isEmpty)
    }

    func testControllerFailureInvalidatesPreviousAuthorization() throws {
        let fixture = RewardDestSetupFixture(); try fixture.ready(); fixture.selectPayoutWithFee()
        fixture.presenter.didReceiveController(result: .failure(fixture.failure)); fixture.presenter.proceed()
        XCTAssertTrue(fixture.router.routes.isEmpty)
    }

    func testLedgerFailureClearsPreviouslyActionableRewardModel() throws {
        let fixture = RewardDestSetupFixture(); try fixture.ready(); fixture.selectPayoutWithFee()
        fixture.presenter.didReceiveStakingLedger(result: .failure(fixture.failure))
        XCTAssertNil(fixture.view.rewards.last ?? nil)
    }

    func testDetachedViewCannotTriggerConfirmationNavigation() throws {
        let fixture = RewardDestSetupFixture(); try fixture.ready(); fixture.selectPayoutWithFee()
        fixture.presenter.view = nil; fixture.presenter.proceed()
        XCTAssertTrue(fixture.router.routes.isEmpty)
    }

    func testRepeatedProceedCannotPushDuplicateConfirmationScreens() throws {
        let fixture = RewardDestSetupFixture(); try fixture.ready(); fixture.selectPayoutWithFee()
        fixture.presenter.didReceiveFee(result: .success(RuntimeDispatchInfo(feeValue: 100)))
        fixture.presenter.proceed(); fixture.presenter.proceed()
        XCTAssertEqual(fixture.router.routes.count, 1)
    }

    func testChangedSelectionInvalidatesHeldValidationCompletion() throws {
        let deferred = StakingDeferredValidatorFactory()
        let fixture = RewardDestSetupFixture(validationFactory: deferred); try fixture.ready()
        fixture.selectPayoutWithFee(); fixture.presenter.proceed()
        let held = try XCTUnwrap(deferred.delegates.first)
        fixture.presenter.selectRestakeDestination(); held.didCompleteWarningHandling()
        XCTAssertTrue(
            fixture.router.routes.isEmpty,
            "The acknowledged validation belonged to the previous destination"
        )
    }

    func testDetachedViewInvalidatesHeldValidationCompletion() throws {
        let deferred = StakingDeferredValidatorFactory()
        let fixture = RewardDestSetupFixture(validationFactory: deferred); try fixture.ready()
        fixture.selectPayoutWithFee(); fixture.presenter.proceed()
        let held = try XCTUnwrap(deferred.delegates.first)
        fixture.presenter.view = nil; held.didCompleteWarningHandling()
        XCTAssertTrue(fixture.router.routes.isEmpty)
    }
}
