import XCTest
@testable import fearless

final class RewardDestSetupRecoveryTests: XCTestCase {
    func testUnchangedHeldValidationCanStillRouteItsReviewedDestination() throws {
        let deferred = StakingDeferredValidatorFactory()
        let fixture = RewardDestSetupFixture(validationFactory: deferred)
        try fixture.ready()
        fixture.selectPayoutWithFee()
        fixture.presenter.proceed()
        XCTAssertTrue(fixture.router.routes.isEmpty)
        XCTAssertEqual(deferred.delegates.count, 1)
        try XCTUnwrap(deferred.delegates.first).didCompleteWarningHandling()
        let route = try XCTUnwrap(fixture.router.routes.first)
        XCTAssertEqual(fixture.router.routes.count, 1)
        XCTAssertEqual(route.destination.payoutAccount?.accountId, try fixture.account().accountId)
        XCTAssertTrue(route.view === fixture.view)
    }

    func testInvalidatedValidationDoesNotPreventANewValidPayoutReview() throws {
        let deferred = StakingDeferredValidatorFactory()
        let fixture = RewardDestSetupFixture(validationFactory: deferred)
        try fixture.ready()
        fixture.selectPayoutWithFee()
        fixture.presenter.proceed()
        let old = try XCTUnwrap(deferred.delegates.first)
        fixture.presenter.selectRestakeDestination()
        old.didCompleteWarningHandling()
        XCTAssertTrue(fixture.router.routes.isEmpty)
        fixture.selectPayoutWithFee()
        fixture.presenter.proceed()
        XCTAssertEqual(deferred.delegates.count, 2)
        try XCTUnwrap(deferred.delegates.last).didCompleteWarningHandling()
        XCTAssertEqual(fixture.router.routes.count, 1)
        XCTAssertEqual(
            fixture.router.routes.last?.destination.payoutAccount?.accountId,
            try fixture.account().accountId
        )
    }

    func testReturningAndChoosingAnotherPayoutAccountAllowsAnotherConfirmation() throws {
        let fixture = RewardDestSetupFixture()
        try fixture.ready()
        fixture.selectPayoutWithFee()
        fixture.presenter.proceed()
        XCTAssertEqual(fixture.router.routes.count, 1)
        let first = try fixture.account()
        let second = try fixture.account(fixture.otherWallet)
        fixture.presenter.didReceiveAccounts(result: .success([first, second]))
        let picker = try XCTUnwrap(fixture.router.picker)
        picker.modalPickerDidSelectModelAtIndex(1, context: fixture.router.context)
        fixture.presenter.didReceiveFee(result: .success(RuntimeDispatchInfo(feeValue: 100)))
        fixture.presenter.proceed()
        XCTAssertEqual(fixture.router.routes.count, 2)
        XCTAssertEqual(fixture.router.routes.first?.destination.payoutAccount?.accountId, first.accountId)
        XCTAssertEqual(fixture.router.routes.last?.destination.payoutAccount?.accountId, second.accountId)
    }
}
