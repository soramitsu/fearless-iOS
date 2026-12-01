import BigInt
import Foundation
import XCTest
@testable import fearless

final class SelectConfirmValidationTests: XCTestCase {
    func testExistingRelayCanRenominateWhenCapacityIsFull() {
        let fixture = SelectConfirmStateFixture()
        let state = fixture.relayExisting()
        state.didReceiveMaxNominatorsCount(result: .success(10))
        state.didReceiveCounterForNominators(result: .success(10))
        state.balance = 1
        state.didReceive(paymentInfo: RuntimeDispatchInfo(feeValue: 100))
        fixture.check(state, errors: [nil, nil, nil])
    }

    func testBondedRelayWithoutPriorNominationStillHonorsCapacity() {
        let fixture = SelectConfirmStateFixture()
        let state = fixture.relayExisting(nominated: false)
        state.didReceiveMaxNominatorsCount(result: .success(10))
        state.didReceiveCounterForNominators(result: .success(10))
        state.balance = 1
        state.didReceive(paymentInfo: RuntimeDispatchInfo(feeValue: 100))
        fixture.check(state, errors: [nil, "error", nil])
        state.didReceiveCounterForNominators(result: .success(9))
        fixture.check(state, errors: [nil, nil, nil])
    }

    func testExistingPoolCanRenominateWhenCapacityIsFull() {
        let fixture = SelectConfirmStateFixture()
        let state = fixture.poolExisting()
        state.didReceiveMaxNominatorsCount(result: .success(10))
        state.didReceiveCounterForNominators(result: .success(10))
        state.balance = 1
        state.didReceive(paymentInfo: RuntimeDispatchInfo(feeValue: 100))
        fixture.check(state, errors: [nil, nil])
    }

    func testPoolWithoutPriorNominationStillHonorsCapacity() {
        let fixture = SelectConfirmStateFixture()
        let state = fixture.poolExisting(nominated: false)
        state.didReceiveMaxNominatorsCount(result: .success(10))
        state.didReceiveCounterForNominators(result: .success(10))
        state.balance = 1
        state.didReceive(paymentInfo: RuntimeDispatchInfo(feeValue: 100))
        fixture.check(state, errors: ["error", nil])
        state.didReceiveMaxNominatorsCount(result: .success(nil))
        fixture.check(state, errors: [nil, nil])
    }

    func testFreshRelayChecksMinimumBondAndCapacityIndependently() {
        let fixture = SelectConfirmStateFixture()
        let state = fixture.relayInitiated()
        state.balance = 100
        state.didReceive(paymentInfo: RuntimeDispatchInfo(feeValue: 10))
        state.didReceiveMinBond(result: .success(1235))
        state.didReceiveMaxNominatorsCount(result: .success(2))
        state.didReceiveCounterForNominators(result: .success(2))
        fixture.check(state, errors: ["error", "error", nil])
        state.didReceiveMinBond(result: .success(1234))
        state.didReceiveCounterForNominators(result: .success(1))
        fixture.check(state, errors: [nil, nil, nil])
    }

    func testFreshPoolHonorsCapacityButDoesNotChargeTheExistingPoolStakeAgain() {
        let fixture = SelectConfirmStateFixture()
        let state = fixture.poolInitiated()
        state.balance = 1
        state.didReceive(paymentInfo: RuntimeDispatchInfo(feeValue: 100))
        state.didReceiveMaxNominatorsCount(result: .success(2))
        state.didReceiveCounterForNominators(result: .success(2))
        fixture.check(state, errors: ["error", nil])
        state.didReceiveCounterForNominators(result: .success(1))
        fixture.check(state, errors: [nil, nil])
    }

    func testFreshRelayRequiresAmountPlusFeeAtExactPlankBoundary() {
        let fixture = SelectConfirmStateFixture()
        let state = fixture.relayInitiated()
        state.didReceive(paymentInfo: RuntimeDispatchInfo(feeValue: 66))
        state.balance = Decimal(1299) / 100
        fixture.check(state, errors: [nil, nil, "error"])
        state.balance = 13
        fixture.check(state, errors: [nil, nil, nil])
    }

    func testExistingRelayOnlySpendsTheNewFee() {
        let fixture = SelectConfirmStateFixture()
        let state = fixture.relayExisting()
        state.didReceive(paymentInfo: RuntimeDispatchInfo(feeValue: 66))
        state.balance = Decimal(65) / 100
        fixture.check(state, errors: [nil, nil, "error"])
        state.balance = Decimal(66) / 100
        fixture.check(state, errors: [nil, nil, nil])
        XCTAssertEqual(state.amount, 0)
    }

    func testExistingPoolRequiresFeeAndRejectsMissingQuote() {
        let fixture = SelectConfirmStateFixture()
        let state = fixture.poolExisting()
        state.balance = Decimal(66) / 100
        fixture.check(state, errors: [nil, "error"])
        state.didReceive(paymentInfo: RuntimeDispatchInfo(feeValue: 66))
        fixture.check(state, errors: [nil, nil])
        state.balance = Decimal(65) / 100
        fixture.check(state, errors: [nil, "error"])
    }

    func testParachainRequiresDelegationAmountPlusFee() throws {
        let fixture = SelectConfirmStateFixture()
        let state = try fixture.parachain()
        state.didReceive(paymentInfo: RuntimeDispatchInfo(feeValue: 66))
        state.balance = Decimal(1299) / 100
        fixture.check(state, errors: [nil, nil, "error"])
        state.balance = 13
        fixture.check(state, errors: [nil, nil, nil])
        XCTAssertEqual(state.amount, fixture.amount)
    }

    func testParachainMinimumUsesChainPrecisionAndRefreshesValidation() throws {
        let fixture = SelectConfirmStateFixture()
        let state = try fixture.parachain()
        state.balance = 100
        state.didReceive(paymentInfo: RuntimeDispatchInfo(feeValue: 10))
        state.didReceiveNetworkStakingInfo(info: fixture.network(minimum: 1235))
        fixture.check(state, errors: ["error", "warning", nil])
        state.didReceiveNetworkStakingInfo(info: fixture.network(minimum: 1234))
        fixture.check(state, errors: [nil, nil, nil])
        XCTAssertEqual(fixture.output.hintCount, 2)
    }
}
