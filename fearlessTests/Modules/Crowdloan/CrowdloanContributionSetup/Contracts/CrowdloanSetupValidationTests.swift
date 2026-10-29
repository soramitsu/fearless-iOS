import XCTest
@testable import fearless

@MainActor
final class CrowdloanSetupValidationTests: XCTestCase {
    func testValidContributionRoutesExactFundAmountViewAndNoBonus() throws {
        let fixture = try CrowdloanSetupFixture()
        try fixture.ready()
        fixture.presenter.proceed()
        let route = try XCTUnwrap(fixture.router.routes.first)
        XCTAssertEqual(fixture.router.routes.count, 1)
        XCTAssertEqual(route.paraId, 2000)
        XCTAssertEqual(route.amount, 10)
        XCTAssertTrue(route.view === fixture.view)
        XCTAssertNil(route.bonus)
        XCTAssertTrue(fixture.errors.validationErrors.isEmpty)
    }

    func testMissingFeeRequestsAnotherEstimateAndAValidFeeAllowsRetry() throws {
        let fixture = try CrowdloanSetupFixture()
        try fixture.ready(fee: nil)
        let requests = fixture.input.fees.count
        fixture.presenter.proceed()
        XCTAssertEqual(fixture.input.fees.count, requests + 1)
        XCTAssertEqual(fixture.input.fees.last?.amount, 1000)
        XCTAssertEqual(fixture.errors.validationErrors, ["fee"])
        XCTAssertTrue(fixture.router.routes.isEmpty)
        fixture.presenter.didReceiveFee(result: .success(RuntimeDispatchInfo(feeValue: 100)))
        fixture.presenter.proceed()
        XCTAssertEqual(fixture.router.routes.count, 1)
    }

    func testInsufficientBalanceBlocksAndUpdatedBalanceAllowsRetry() throws {
        let fixture = try CrowdloanSetupFixture()
        try fixture.ready(balance: 1050)
        fixture.presenter.proceed()
        XCTAssertEqual(fixture.errors.validationErrors, ["balance"])
        XCTAssertTrue(fixture.router.routes.isEmpty)
        fixture.presenter.didReceiveAccountInfo(result: .success(AccountInfo(ethBalance: 10000)))
        fixture.presenter.proceed()
        XCTAssertEqual(fixture.router.routes.count, 1)
    }

    func testMinimumContributionBoundaryRejectsBelowAndAcceptsEquality() throws {
        let fixture = try CrowdloanSetupFixture()
        try fixture.ready(amount: Decimal(string: "0.99") ?? 0)
        fixture.presenter.proceed()
        XCTAssertEqual(fixture.errors.validationErrors, ["minimum"])
        XCTAssertTrue(fixture.router.routes.isEmpty)
        fixture.presenter.updateAmount(1)
        fixture.presenter.didReceiveFee(result: .success(RuntimeDispatchInfo(feeValue: 100)))
        fixture.presenter.proceed()
        XCTAssertEqual(fixture.router.routes.last?.amount, 1)
    }

    func testExactRemainingCapacityIsAcceptedButOneAtomicUnitOverIsRejected() throws {
        for cap: UInt64 in [1099, 1100] {
            let fixture = try CrowdloanSetupFixture()
            try fixture.ready()
            fixture.presenter.didReceiveCrowdloan(result: .success(try fixture.fund(cap: cap)))
            fixture.presenter.proceed()
            XCTAssertEqual(fixture.router.routes.count, cap == 1100 ? 1 : 0)
            XCTAssertEqual(fixture.errors.validationErrors, cap == 1100 ? [] : ["cap"])
        }
    }

    func testPrivateAndCompletedFundsCannotReachConfirmation() throws {
        let privateFund = try CrowdloanSetupFixture()
        try privateFund.ready()
        privateFund.presenter.didReceiveCrowdloan(result: .success(try privateFund.fund(privateFund: true)))
        privateFund.presenter.proceed()
        XCTAssertEqual(privateFund.errors.validationErrors, ["private"])
        XCTAssertTrue(privateFund.router.routes.isEmpty)
        for disabled in [false, true] {
            let fixture = try CrowdloanSetupFixture()
            try fixture.ready()
            if disabled {
                fixture.presenter.didReceiveDisplayInfo(result: .success(fixture.display(disabled: true)))
            } else { fixture.presenter.didReceiveBlockNumber(result: .success(200)) }
            fixture.presenter.proceed()
            XCTAssertEqual(fixture.errors.validationErrors, ["ended"])
            XCTAssertTrue(fixture.router.routes.isEmpty)
        }
    }

    func testDepositBoundaryCannotBeBypassedWithAWarning() throws {
        for balance: UInt64 in [1109, 1110] {
            let fixture = try CrowdloanSetupFixture()
            try fixture.ready(balance: .init(balance))
            fixture.presenter.proceed()
            XCTAssertEqual(fixture.router.routes.count, balance == 1110 ? 1 : 0)
            XCTAssertEqual(fixture.errors.validationErrors, balance == 1110 ? [] : ["deposit"])
            XCTAssertTrue(fixture.errors.depositWarnings.isEmpty)
        }
    }

    func testUnchangedHeldValidationCanCompleteExactlyOnce() throws {
        let fixture = try CrowdloanSetupFixture()
        try fixture.ready()
        fixture.validator.holdsValidation = true
        fixture.presenter.proceed()
        XCTAssertTrue(fixture.router.routes.isEmpty)
        let held = try XCTUnwrap(fixture.validator.delegates.first)
        held.didCompleteWarningHandling()
        held.didCompleteWarningHandling()
        XCTAssertEqual(fixture.router.routes.count, 1)
        XCTAssertEqual(fixture.router.routes.first?.amount, 10)
    }

    func testEditingAfterConfirmationPermitsANewValidatedAmount() throws {
        let fixture = try CrowdloanSetupFixture()
        try fixture.ready()
        fixture.presenter.proceed()
        XCTAssertEqual(fixture.router.routes.count, 1)
        fixture.presenter.updateAmount(20)
        fixture.presenter.didReceiveFee(result: .success(RuntimeDispatchInfo(feeValue: 100)))
        fixture.presenter.proceed()
        XCTAssertEqual(fixture.router.routes.map(\.amount), [10, 20])
    }
}
