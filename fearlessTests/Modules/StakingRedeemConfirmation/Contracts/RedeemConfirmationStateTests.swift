import BigInt
import XCTest
@testable import fearless

@MainActor
final class RedeemConfirmationStateTests: XCTestCase {
    func testMissingFeeBlocksEveryFlowAndRequestsRefresh() throws {
        for mode in RedeemConfirmationFixture.Mode.allCases {
            let f = RedeemConfirmationFixture(); let h = try f.handle(mode)
            f.check(h, "error")
            XCTAssertEqual(f.output.events, ["estimate"])
        }
    }

    func testExactFeePrecisionAndZeroReplaceEarlierQuote() throws {
        for mode in RedeemConfirmationFixture.Mode.allCases {
            let f = RedeemConfirmationFixture(); let h = try f.handle(mode)
            h.fee(.success(RuntimeDispatchInfo(feeValue: 125)))
            XCTAssertEqual(h.state.fee, Decimal(125) / 100)
            h.fee(.success(RuntimeDispatchInfo(feeValue: 0)))
            XCTAssertEqual(h.state.fee, 0)
            f.check(h, nil)
            XCTAssertEqual(f.output.events, ["fee", "fee"])
        }
    }

    func testFailedFeeRefreshCannotKeepAUsableOldQuote() throws {
        for mode in RedeemConfirmationFixture.Mode.allCases {
            let f = RedeemConfirmationFixture(); let h = try f.handle(mode)
            h.fee(.success(RuntimeDispatchInfo(feeValue: 125)))
            h.fee(.failure(f.data.error))
            XCTAssertNil(h.state.fee)
            f.check(h, "error")
            XCTAssertEqual(f.output.events.filter { $0 == "fee" }.count, 2)
            XCTAssertEqual((f.output.errors.last as NSError?)?.code, 71)
        }
    }

    func testUnrepresentableFeeCannotReusePreviousQuote() throws {
        for mode in RedeemConfirmationFixture.Mode.allCases {
            let f = RedeemConfirmationFixture(); let h = try f.handle(mode)
            h.fee(.success(RuntimeDispatchInfo(feeValue: 125)))
            h.fee(.success(RuntimeDispatchInfo(feeValue: BigUInt(1) << 1024)))
            XCTAssertNil(h.state.fee)
            f.check(h, "error")
        }
    }

    func testFreshQuoteRestoresValidationAfterFailure() throws {
        for mode in RedeemConfirmationFixture.Mode.allCases {
            let f = RedeemConfirmationFixture(); let h = try f.handle(mode)
            h.fee(.failure(f.data.error)); f.check(h, "error")
            h.fee(.success(RuntimeDispatchInfo(feeValue: 250)))
            XCTAssertEqual(h.state.fee, Decimal(250) / 100); f.check(h, nil)
        }
    }

    func testReservedOrFrozenFundsCannotPayFeeAndExactAvailableCan() throws {
        for mode in RedeemConfirmationFixture.Mode.allCases {
            let f = RedeemConfirmationFixture(); let h = try f.handle(mode)
            h.fee(.success(RuntimeDispatchInfo(feeValue: 250)))
            h.account(.success(f.data.account(free: 1000, frozen: 800)))
            f.check(h, balance: true, "error")
            h.account(.success(f.data.account(free: 1050, frozen: 800)))
            f.check(h, balance: true, nil)
        }
    }

    func testRemovedAccountInvalidatesPriorSpendableBalance() throws {
        for mode in RedeemConfirmationFixture.Mode.allCases {
            let f = RedeemConfirmationFixture(); let h = try f.handle(mode)
            h.fee(.success(RuntimeDispatchInfo(feeValue: 125)))
            h.account(.success(f.data.account())); f.check(h, balance: true, nil)
            h.account(.success(nil)); f.check(h, balance: true, "error")
        }
    }

    func testAccountFailureIsReportedWithoutSubmitting() throws {
        for mode in RedeemConfirmationFixture.Mode.allCases {
            let f = RedeemConfirmationFixture(); let h = try f.handle(mode)
            h.account(.failure(f.data.error))
            XCTAssertEqual((f.output.errors.last as NSError?)?.code, 71)
            XCTAssertTrue(f.output.submissions.isEmpty)
        }
    }

    func testStatesDoNotRetainTheirPresenterListener() throws {
        for mode in RedeemConfirmationFixture.Mode.allCases {
            let f = RedeemConfirmationFixture(); let h = try f.handle(mode)
            var output: RedeemConfirmationOutput? = RedeemConfirmationOutput()
            weak var weakOutput = output
            h.state.setStateListener(output); output = nil
            XCTAssertNil(weakOutput); XCTAssertNil(h.state.stateListener)
        }
    }

    func testSubmissionResultPreservesHashAndOriginalError() throws {
        for mode in RedeemConfirmationFixture.Mode.allCases {
            let f = RedeemConfirmationFixture(); let h = try f.handle(mode)
            h.submit(.success("synthetic-redeem-hash")); h.submit(.failure(f.data.error))
            XCTAssertEqual(f.output.submissions.count, 2)
            XCTAssertEqual(try f.output.submissions[0].get(), "synthetic-redeem-hash")
            XCTAssertThrowsError(try f.output.submissions[1].get()) { XCTAssertEqual(($0 as NSError).code, 71) }
        }
    }

    func testRelayNeedsSlashingStateBeforeConstructingWithdrawal() throws {
        let f = RedeemConfirmationFixture(); let state = try f.relay(ready: false)
        XCTAssertNil(state.builderClosure)
        state.didReceiveSlashingSpans(result: .success(nil))
        XCTAssertEqual(try f.build(state).calls, ["withdraw"])
        XCTAssertEqual(f.calls.spans, [1]); XCTAssertEqual(state.reuseIdentifier, "1")
    }

    func testPoolWithdrawalBindsExactWalletAccountAndSpanCount() throws {
        let f = RedeemConfirmationFixture(); let state = try f.pool(ready: false)
        XCTAssertNil(state.builderClosure)
        let spans = try f.data.decode(SlashingSpans.self, ["lastNonzeroSlash": "4", "prior": ["1", "2", "3"]])
        state.didReceiveSlashingSpans(result: .success(spans))
        XCTAssertEqual(try f.build(state).calls, ["poolWithdraw"])
        XCTAssertEqual(f.calls.spans, [4]); XCTAssertEqual(f.calls.accounts, try [f.data.accountId()])
        XCTAssertEqual(state.reuseIdentifier, "4")
    }

    func testParachainWithdrawalBindsDelegatorAndChosenCollator() throws {
        let f = RedeemConfirmationFixture(); let state = try f.parachain()
        XCTAssertEqual(try f.build(state).calls, ["executeDelegation"])
        XCTAssertEqual(f.calls.accounts, try [f.data.accountId(), Data(repeating: 7, count: 32)])
        XCTAssertEqual(state.reuseIdentifier, "executeDelegation")
    }

    func testBuilderErrorsCannotBecomeSuccessfulWithdrawalCalls() throws {
        for mode in RedeemConfirmationFixture.Mode.allCases {
            let f = RedeemConfirmationFixture(); let h = try f.handle(mode)
            let builder = SelectConfirmBuilder(); builder.failure = f.data.error
            XCTAssertThrowsError(try XCTUnwrap(h.state.builderClosure)(builder)) { XCTAssertEqual(($0 as NSError).code, 71) }
            XCTAssertTrue(builder.calls.isEmpty)
        }
    }

    func testRemovedControllerCannotRemainAvailableForRelayConfirmation() throws {
        let f = RedeemConfirmationFixture(); let state = try f.relay()
        XCTAssertNotNil(state.controller)
        state.didReceiveController(result: .success(nil))
        XCTAssertNil(state.controller)
        f.data.validation.check(state.validators(using: f.data.validation.locale)[3], "error")
        XCTAssertEqual(f.output.events, ["confirmation", "estimate"])
    }

    func testRemovedStashClearsTheDisplayedRelayController() throws {
        let f = RedeemConfirmationFixture(); let state = try f.relay()
        XCTAssertEqual(state.address, "synthetic-controller")
        state.didReceiveStashItem(result: .success(nil)); XCTAssertNil(state.address)
    }

    func testRelayRedeemabilityChangesAtMaturityAndOnLedgerRemoval() throws {
        let f = RedeemConfirmationFixture(); let state = try f.relay()
        let check = { (problem: String?) in
            f.data.validation.check(state.validators(using: f.data.validation.locale)[0], problem)
        }
        state.didReceiveActiveEra(result: .success(ActiveEraInfo(index: 6))); check("error")
        state.didReceiveActiveEra(result: .success(ActiveEraInfo(index: 7))); check(nil)
        state.didReceiveStakingLedger(result: .success(nil)); check("error")
        XCTAssertNil(state.stakingLedger)
    }

    func testRemovedPoolMembershipAndEraClearAvailableRedemptionState() throws {
        let f = RedeemConfirmationFixture(); let state = try f.pool()
        XCTAssertEqual(state.stakeInfo?.redeemable(inEra: 7), 500)
        state.didReceiveStakeInfo(result: .success(nil)); state.didReceiveActiveEra(result: .success(nil))
        XCTAssertNil(state.stakeInfo); XCTAssertNil(state.activeEra)
        XCTAssertEqual(f.output.events, ["asset", "confirmation", "asset", "confirmation"])
    }

    func testRelaySubscriptionErrorsReachListenerWithoutCompleting() throws {
        let f = RedeemConfirmationFixture(); let state = try f.relay()
        state.didReceiveStakingLedger(result: .failure(f.data.error))
        state.didReceiveController(result: .failure(f.data.error))
        state.didReceiveStashItem(result: .failure(f.data.error))
        state.didReceiveSlashingSpans(result: .failure(f.data.error))
        state.didReceiveActiveEra(result: .failure(f.data.error))
        state.didReceiveExistentialDeposit(result: .failure(f.data.error))
        XCTAssertEqual(f.output.errors.map { ($0 as NSError).code }, Array(repeating: 71, count: 6))
        XCTAssertTrue(f.output.events.isEmpty); XCTAssertTrue(f.output.submissions.isEmpty)
    }

    func testPoolSubscriptionErrorsReachListenerWithoutCompleting() throws {
        let f = RedeemConfirmationFixture(); let state = try f.pool()
        state.didReceiveStakeInfo(result: .failure(f.data.error))
        state.didReceiveSlashingSpans(result: .failure(f.data.error))
        state.didReceiveActiveEra(result: .failure(f.data.error))
        state.didReceiveExistentialDeposit(result: .failure(f.data.error))
        XCTAssertEqual(f.output.errors.map { ($0 as NSError).code }, Array(repeating: 71, count: 4))
        XCTAssertTrue(f.output.events.isEmpty); XCTAssertTrue(f.output.submissions.isEmpty)
    }

    func testDepositChangesKeepBaseUnitsAndRefreshPresentationAndQuote() throws {
        let f = RedeemConfirmationFixture(); let state = try f.parachain()
        state.didReceiveExistentialDeposit(result: .success(123))
        XCTAssertEqual(state.minimalBalance, 123)
        XCTAssertEqual(f.output.events, ["asset", "estimate"])
        state.didReceiveExistentialDeposit(result: .failure(f.data.error))
        XCTAssertEqual((f.output.errors.last as NSError?)?.code, 71)
    }
}
