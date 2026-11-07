import BigInt
import Foundation
import XCTest
@testable import fearless

final class BondMoreSetupStateTests: XCTestCase {
    func testTypedAmountPreservesItsExactDecimalAndRefreshesFee() throws {
        for mode in BondMoreSetupFixture.Mode.allCases {
            let f = BondMoreSetupFixture(); let h = try f.handle(mode)
            h.state.updateAmount(Decimal(1234) / 100)
            XCTAssertEqual(h.state.amount, Decimal(1234) / 100)
            XCTAssertEqual(f.output.events, ["asset", "estimate"])
            XCTAssertEqual(f.output.estimates, [h.state.feeReuseIdentifier])
        }
    }

    func testPercentageReservesFeeAndExistentialDepositFromSpendableBalance() throws {
        for mode in BondMoreSetupFixture.Mode.allCases {
            let f = BondMoreSetupFixture(); let h = try f.handle(mode); h.fund(f.data)
            h.account(.success(f.data.account(free: 11000, frozen: 1000)))
            f.output.events = []
            h.state.selectAmountPercentage(0.25)
            XCTAssertEqual(h.state.amount, Decimal(241_875) / 10000)
            XCTAssertEqual(f.output.events, ["input", "asset"])
            h.state.selectAmountPercentage(1)
            XCTAssertEqual(h.state.amount, Decimal(9675) / 100)
        }
    }

    func testPercentageWaitsForEveryRequiredBalanceInput() throws {
        for mode in BondMoreSetupFixture.Mode.allCases {
            let f = BondMoreSetupFixture(); let h = try f.handle(mode)
            h.state.updateAmount(7); f.output.events = []
            h.state.selectAmountPercentage(1)
            h.account(.success(f.data.account())); h.state.selectAmountPercentage(1)
            h.fee(.success(RuntimeDispatchInfo(feeValue: 125))); h.state.selectAmountPercentage(1)
            XCTAssertEqual(h.state.amount, 7)
            XCTAssertFalse(f.output.events.contains("input"))
            h.deposit(.success(200)); h.state.selectAmountPercentage(1)
            XCTAssertEqual(h.state.amount, Decimal(9675) / 100)
        }
    }

    func testInsufficientPercentageKeepsPreviousAmountAndReportsFailure() throws {
        for mode in BondMoreSetupFixture.Mode.allCases {
            let f = BondMoreSetupFixture(); let h = try f.handle(mode); h.fund(f.data)
            h.state.updateAmount(7); h.account(.success(f.data.account(free: 300)))
            f.output.events = []; h.state.selectAmountPercentage(1)
            XCTAssertEqual(h.state.amount, 7); XCTAssertEqual(f.output.events, ["insufficient"])
        }
    }

    func testAccountReplacementUsesFreeMinusFrozenAndClearsRemovedAccount() throws {
        for mode in BondMoreSetupFixture.Mode.allCases {
            let f = BondMoreSetupFixture(); let h = try f.handle(mode)
            h.account(.success(f.data.account(free: 10000, frozen: 8766)))
            XCTAssertEqual(h.state.balance, Decimal(1234) / 100)
            h.account(.success(nil)); XCTAssertNil(h.state.balance)
            XCTAssertEqual(f.output.events, ["asset", "asset"])
        }
    }

    func testAccountAndDepositFailuresPreserveOriginalErrors() throws {
        for mode in BondMoreSetupFixture.Mode.allCases {
            let f = BondMoreSetupFixture(); let h = try f.handle(mode); h.fund(f.data)
            h.account(.failure(f.data.error)); h.deposit(.failure(f.data.error))
            XCTAssertEqual(h.state.balance, 100)
            XCTAssertEqual(f.output.errors.map { $0 as NSError }, [f.data.error, f.data.error])
        }
    }

    func testFeeQuotesUseAssetPrecisionAndZeroIsAValidQuote() throws {
        for mode in BondMoreSetupFixture.Mode.allCases {
            let f = BondMoreSetupFixture(); let h = try f.handle(mode)
            h.fee(.success(RuntimeDispatchInfo(feeValue: 125)))
            XCTAssertEqual(h.state.fee, Decimal(125) / 100)
            h.fee(.success(RuntimeDispatchInfo(feeValue: 0)))
            XCTAssertEqual(h.state.fee, 0); XCTAssertEqual(f.output.events, ["fee", "fee"])
        }
    }

    func testUnrepresentableFeeRevokesThePreviousQuote() throws {
        for mode in BondMoreSetupFixture.Mode.allCases {
            let f = BondMoreSetupFixture(); let h = try f.handle(mode)
            h.fee(.success(RuntimeDispatchInfo(feeValue: 125)))
            h.fee(.success(RuntimeDispatchInfo(feeValue: BigUInt(1) << 1024)))
            XCTAssertNil(h.state.fee); XCTAssertEqual(f.output.events, ["fee", "fee"])
        }
    }

    func testFailedFeeRefreshRevokesTheQuoteAndPublishesItsAbsence() throws {
        for mode in BondMoreSetupFixture.Mode.allCases {
            let f = BondMoreSetupFixture(); let h = try f.handle(mode)
            h.fee(.success(RuntimeDispatchInfo(feeValue: 125))); f.output.events = []
            h.fee(.failure(f.data.error))
            XCTAssertNil(h.state.fee); XCTAssertEqual(f.output.events, ["fee"])
            XCTAssertEqual(f.output.errors.map { $0 as NSError }, [f.data.error])
        }
    }

    func testMissingFeeBlocksValidationAndRequestsTheMatchingEstimate() throws {
        for mode in BondMoreSetupFixture.Mode.allCases {
            let f = BondMoreSetupFixture(); let h = try f.handle(mode)
            f.data.validation.check(h.state.validators(using: f.data.validation.locale)[0], "error")
            XCTAssertEqual(f.output.events, ["estimate"])
            XCTAssertEqual(f.output.estimates, [h.state.feeReuseIdentifier])
        }
    }

    func testAmountPlusFeeUsesExactSpendableBoundary() throws {
        for mode in BondMoreSetupFixture.Mode.allCases {
            let f = BondMoreSetupFixture(); let h = try f.handle(mode); h.fund(f.data)
            h.state.updateAmount(Decimal(9875) / 100)
            f.data.validation.check(h.state.validators(using: f.data.validation.locale)[1], nil)
            h.state.updateAmount(Decimal(9876) / 100)
            f.data.validation.check(h.state.validators(using: f.data.validation.locale)[1], "error")
        }
    }

    func testExistentialDepositBoundaryIsEnforcedWithoutAWarningBypass() throws {
        for mode in BondMoreSetupFixture.Mode.allCases {
            let f = BondMoreSetupFixture(); let h = try f.handle(mode); h.fund(f.data)
            h.state.updateAmount(98)
            try f.data.validation.check(XCTUnwrap(h.state.validators(using: f.data.validation.locale).last), nil)
            h.state.updateAmount(Decimal(9801) / 100)
            try f.data.validation.check(XCTUnwrap(h.state.validators(using: f.data.validation.locale).last), "error")
        }
    }

    func testFeeBuildersUseTheMaximumEncodedAmountAndCorrectFlowIdentity() throws {
        for (mode, call) in [(BondMoreSetupFixture.Mode.relay, "bondExtra"), (.pool, "poolBondMore"), (.delegator, "delegatorBondMore"), (.collator, "candidateBondMore")] {
            let f = BondMoreSetupFixture(); let h = try f.handle(mode); h.state.updateAmount(12)
            let builder = SelectConfirmBuilder(); f.calls.amounts = []; f.calls.candidates = []
            XCTAssertTrue(try XCTUnwrap(h.state.builderClosure)(builder) === builder)
            XCTAssertEqual(builder.calls, [call])
            XCTAssertEqual(f.calls.amounts, try [XCTUnwrap(StakingConstants.maxAmount.toSubstrateAmount(precision: 2))])
            XCTAssertEqual(f.calls.candidates, mode == .delegator ? [Data(repeating: 7, count: 32)] : [])
            XCTAssertEqual(h.state.feeReuseIdentifier, call)
        }
    }

    func testFeeBuilderPropagatesOriginalConstructionFailure() throws {
        for mode in BondMoreSetupFixture.Mode.allCases {
            let f = BondMoreSetupFixture(); let h = try f.handle(mode); let b = SelectConfirmBuilder()
            b.failure = f.data.error
            XCTAssertThrowsError(try XCTUnwrap(h.state.builderClosure)(b)) { XCTAssertEqual($0 as NSError, f.data.error) }
        }
    }

    func testPoolFeeBuilderKeepsItsCallAfterStateRelease() throws {
        let f = BondMoreSetupFixture(); var state: StakingBondMorePoolViewModelState? = f.pool()
        let closure = try XCTUnwrap(state?.builderClosure); weak var weakState = state
        state = nil; XCTAssertNil(weakState)
        let builder = SelectConfirmBuilder(); _ = try closure(builder)
        XCTAssertEqual(builder.calls, ["poolBondMore"])
    }

    func testParachainFeeBuilderKeepsItsCandidateAfterStateRelease() throws {
        let f = BondMoreSetupFixture(); var state: StakingBondMoreParachainViewModelState? = try f.parachain()
        let closure = try XCTUnwrap(state?.builderClosure); weak var weakState = state
        state = nil; XCTAssertNil(weakState)
        let builder = SelectConfirmBuilder(); _ = try closure(builder)
        XCTAssertEqual(builder.calls, ["delegatorBondMore"]); XCTAssertEqual(f.calls.candidates, [Data(repeating: 7, count: 32)])
    }

    func testConfirmationFlowsCarryTheExactUserAmountAndCandidate() throws {
        for mode in BondMoreSetupFixture.Mode.allCases {
            let f = BondMoreSetupFixture(); let h = try f.handle(mode)
            XCTAssertNil(h.state.bondMoreConfirmationFlow)
            h.state.updateAmount(Decimal(1234) / 100)
            switch try XCTUnwrap(h.state.bondMoreConfirmationFlow) {
            case let .relaychain(amount): XCTAssertEqual(mode, .relay); XCTAssertEqual(amount, Decimal(1234) / 100)
            case let .pool(amount): XCTAssertEqual(mode, .pool); XCTAssertEqual(amount, Decimal(1234) / 100)
            case let .parachain(amount, candidate):
                XCTAssertTrue(mode == .delegator || mode == .collator)
                XCTAssertEqual(amount, Decimal(1234) / 100)
                XCTAssertEqual(candidate.owner, mode == .collator ? try f.data.accountId() : Data(repeating: 7, count: 32))
            }
        }
    }

    func testRelayRequiresAnOwnedStashAndRevokesRemovedOwnership() {
        let f = BondMoreSetupFixture(); let state = f.relay()
        state.didReceiveStashItem(result: .success(StashItem(stash: "selected-stash", controller: "controller")))
        f.data.validation.check(state.validators(using: f.data.validation.locale)[2], "error")
        state.didReceiveStash(result: .success(f.data.validation.account()))
        f.data.validation.check(state.validators(using: f.data.validation.locale)[2], nil)
        state.didReceiveStash(result: .success(nil))
        f.data.validation.check(state.validators(using: f.data.validation.locale)[2], "error")
    }

    func testRelayOwnershipFailuresPreserveOriginalError() {
        let f = BondMoreSetupFixture(); let state = f.relay()
        state.didReceiveStashItem(result: .failure(f.data.error)); state.didReceiveStash(result: .failure(f.data.error))
        XCTAssertEqual(f.output.errors.map { $0 as NSError }, [f.data.error, f.data.error])
    }

    func testStrategySetupRequestsAccountAndCollatorPresentation() throws {
        let f = BondMoreSetupFixture(); f.pool().didSetup(); try f.parachain().didSetup()
        XCTAssertEqual(f.output.events, ["account", "collator", "account", "collator"])
    }

    func testServiceReplacementRefreshesTheCorrectFeeCall() throws {
        for mode in BondMoreSetupFixture.Mode.allCases {
            let f = BondMoreSetupFixture(); let h = try f.handle(mode); h.serviceUpdated()
            XCTAssertEqual(f.output.events, ["estimate"]); XCTAssertEqual(f.output.estimates, [h.state.feeReuseIdentifier])
        }
    }

    func testStatesDoNotRetainTheirPresenterListener() throws {
        for mode in BondMoreSetupFixture.Mode.allCases {
            let f = BondMoreSetupFixture(); let h = try f.handle(mode)
            var listener: BondMoreSetupOutput? = BondMoreSetupOutput(); weak var weakListener = listener
            h.state.setStateListener(listener); listener = nil
            XCTAssertNil(weakListener); XCTAssertNil(h.state.stateListener)
        }
    }
}
