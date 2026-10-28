import BigInt
import XCTest
@testable import fearless

@MainActor
final class CrowdloanConfirmValidationTests: XCTestCase {
    func testMissingFeeRequestsFreshEstimateAndCurrentFeeAllowsRetry() throws {
        let fixture = try CrowdloanConfirmFixture(); try fixture.ready(fee: nil)
        fixture.presenter.confirm()
        XCTAssertEqual(fixture.router.validationErrors, ["fee"])
        XCTAssertEqual(fixture.interactor.fees, [1234])
        XCTAssertTrue(fixture.interactor.submissions.isEmpty)
        fixture.presenter.didReceiveFee(result: .success(RuntimeDispatchInfo(feeValue: 100)))
        fixture.presenter.confirm()
        XCTAssertEqual(fixture.interactor.submissions, [1234])
    }

    func testInsufficientBalanceRejectsContribution() throws {
        let fixture = try CrowdloanConfirmFixture(); try fixture.ready(balance: 1300)
        fixture.presenter.confirm()
        XCTAssertEqual(fixture.router.validationErrors, ["balance"])
        XCTAssertTrue(fixture.interactor.submissions.isEmpty)
    }

    func testMinimumContributionRejectsBelowBoundaryAndAcceptsEquality() throws {
        for amount in [99, 100] {
            let fixture = try CrowdloanConfirmFixture(amount: Decimal(amount) / 100); try fixture.ready()
            fixture.presenter.confirm()
            XCTAssertEqual(fixture.interactor.submissions, amount == 100 ? [100] : [])
            XCTAssertEqual(fixture.router.validationErrors, amount == 100 ? [] : ["minimum"])
        }
    }

    func testCapRejectsOneAtomicUnitOverButAcceptsExactRemainingCapacity() throws {
        for cap in [1333, 1334] {
            let fixture = try CrowdloanConfirmFixture(); try fixture.ready()
            fixture.presenter.didReceiveCrowdloan(result: .success(try fixture.fund(cap: UInt64(cap))))
            fixture.presenter.confirm()
            XCTAssertEqual(fixture.interactor.submissions, cap == 1334 ? [1234] : [])
            XCTAssertEqual(fixture.router.validationErrors, cap == 1334 ? [] : ["cap"])
        }
    }

    func testPrivateCrowdloanIsRejectedBeforeFeeOrSubmission() throws {
        let fixture = try CrowdloanConfirmFixture(); try fixture.ready()
        fixture.presenter.didReceiveCrowdloan(result: .success(try fixture.fund(verifier: true)))
        fixture.presenter.confirm()
        XCTAssertEqual(fixture.router.validationErrors, ["private"])
        XCTAssertTrue(fixture.interactor.submissions.isEmpty)
    }

    func testEndBlockAndDisabledDisplayInfoRejectContribution() throws {
        for disabled in [false, true] {
            let fixture = try CrowdloanConfirmFixture(); try fixture.ready()
            if disabled {
                fixture.presenter.didReceiveDisplayInfo(result: .success(fixture.display(disabled: true)))
            } else {
                fixture.presenter.didReceiveBlockNumber(result: .success(200))
            }
            fixture.presenter.confirm()
            XCTAssertEqual(fixture.router.validationErrors, ["ended"])
            XCTAssertTrue(fixture.interactor.submissions.isEmpty)
        }
    }

    func testForbiddenExistentialDepositViolationCannotProceedViaWarning() throws {
        let fixture = try CrowdloanConfirmFixture(); try fixture.ready(balance: 1343)
        fixture.presenter.confirm()
        XCTAssertEqual(fixture.router.validationErrors, ["deposit"])
        XCTAssertTrue(fixture.router.depositWarnings.isEmpty)
        for action in fixture.router.depositWarnings { action() }
        XCTAssertTrue(fixture.interactor.submissions.isEmpty)
    }

    func testExactExistentialDepositRemainingIsAccepted() throws {
        let fixture = try CrowdloanConfirmFixture(); try fixture.ready(balance: 1344)
        fixture.presenter.confirm()
        XCTAssertEqual(fixture.interactor.submissions, [1234])
        XCTAssertTrue(fixture.router.depositWarnings.isEmpty)
        XCTAssertTrue(fixture.router.validationErrors.isEmpty)
    }

    func testAllowedExistentialDepositWarningStillRequiresOneAcknowledgement() throws {
        let fixture = try CrowdloanConfirmFixture()
        let validator = fixture.validator.exsitentialDepositIsNotViolated(
            spendingAmount: 1334, totalAmount: 1343, minimumBalance: 10,
            locale: Locale(identifier: "en"), chainAsset: fixture.asset, canProceedIfViolated: true
        )
        var completions = 0
        let runner = DataValidationRunner(validators: [validator])
        runner.runValidation { completions += 1 }
        XCTAssertEqual(completions, 0)
        XCTAssertTrue(fixture.router.validationErrors.isEmpty)
        let action = try XCTUnwrap(fixture.router.depositWarnings.first)
        action(); action()
        XCTAssertEqual(completions, 1)
    }

    func testBalanceChangeWhileWarningIsHeldCannotSubmitObsoleteValidation() throws {
        let fixture = try CrowdloanConfirmFixture(); try fixture.ready()
        fixture.validator.holdsValidation = true
        fixture.presenter.confirm()
        fixture.presenter.didReceiveAccountInfo(result: .success(AccountInfo(ethBalance: 0)))
        try XCTUnwrap(fixture.validator.delegates.first).didCompleteWarningHandling()
        XCTAssertTrue(fixture.interactor.submissions.isEmpty)
    }

    func testCrowdloanCompletionWhileWarningIsHeldCannotSubmitObsoleteValidation() throws {
        let fixture = try CrowdloanConfirmFixture(); try fixture.ready()
        fixture.validator.holdsValidation = true
        fixture.presenter.confirm()
        fixture.presenter.didReceiveBlockNumber(result: .success(200))
        try XCTUnwrap(fixture.validator.delegates.first).didCompleteWarningHandling()
        XCTAssertTrue(fixture.interactor.submissions.isEmpty)
    }
}
