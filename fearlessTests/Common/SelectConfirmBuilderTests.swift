import BigInt
import Foundation
import XCTest
@testable import fearless

final class SelectConfirmBuilderTests: XCTestCase {
    func testExistingRelayBuildsOnlyOrderedNomination() throws {
        let fixture = SelectConfirmStateFixture()
        let state = fixture.relayExisting()
        let builder = SelectConfirmBuilder()
        let result = try XCTUnwrap(state.createExtrinsicBuilderClosure())(builder)
        XCTAssertTrue(result === builder)
        XCTAssertEqual(builder.calls, ["nominate"])
        XCTAssertEqual(fixture.calls.nominations, [["validator-B", "validator-A"]])
        XCTAssertTrue(fixture.calls.bonds.isEmpty)
        XCTAssertTrue(fixture.calls.poolNominations.isEmpty)
    }

    func testInitiatedRelayBondsExactPlanksBeforeNomination() throws {
        let fixture = SelectConfirmStateFixture()
        let state = fixture.relayInitiated(payout: true)
        let builder = SelectConfirmBuilder()
        _ = try XCTUnwrap(state.createExtrinsicBuilderClosure())(builder)
        XCTAssertEqual(builder.calls, ["bond", "nominate"])
        let bond = try XCTUnwrap(fixture.calls.bonds.first)
        XCTAssertEqual(bond.amount, BigUInt(1234))
        XCTAssertEqual(bond.controller, state.walletAccountAddress)
        guard case let .payout(address) = bond.reward else { return XCTFail("Payout call lost") }
        XCTAssertEqual(address, fixture.payout.toAddress())
        XCTAssertEqual(fixture.calls.nominations, [["validator-B", "validator-A"]])
    }

    func testInitiatedRelayRestakeIsRetainedInBondCall() throws {
        let fixture = SelectConfirmStateFixture()
        let state = fixture.relayInitiated()
        _ = try XCTUnwrap(state.createExtrinsicBuilderClosure())(SelectConfirmBuilder())
        let bond = try XCTUnwrap(fixture.calls.bonds.first)
        guard case .restake = bond.reward else { return XCTFail("Restake call lost") }
        XCTAssertEqual(bond.amount, BigUInt(1234))
    }

    func testExistingPoolBuildsOnlyTheOwnedPoolNomination() throws {
        let fixture = SelectConfirmStateFixture()
        let state = fixture.poolExisting()
        let builder = SelectConfirmBuilder()
        _ = try XCTUnwrap(state.createExtrinsicBuilderClosure())(builder)
        XCTAssertEqual(builder.calls, ["poolNominate"])
        XCTAssertEqual(fixture.calls.poolNominations.first?.0, 37)
        XCTAssertEqual(fixture.calls.poolNominations.first?.1, ["validator-B", "validator-A"])
        XCTAssertTrue(fixture.calls.bonds.isEmpty)
        XCTAssertTrue(fixture.calls.nominations.isEmpty)
    }

    func testInitiatedPoolNominationDoesNotCreateAnotherBond() throws {
        let fixture = SelectConfirmStateFixture()
        let state = fixture.poolInitiated()
        let builder = SelectConfirmBuilder()
        _ = try XCTUnwrap(state.createExtrinsicBuilderClosure())(builder)
        XCTAssertEqual(builder.calls, ["poolNominate"])
        XCTAssertEqual(fixture.calls.poolNominations.first?.0, 37)
        XCTAssertEqual(fixture.calls.poolNominations.first?.1, ["validator-B", "validator-A"])
        XCTAssertTrue(fixture.calls.bonds.isEmpty)
    }

    func testCallFactoryErrorsPropagateWithoutAddingAnyCall() throws {
        for mode in [SelectConfirmStateFixture.Mode.relayExisting, .relayInitiated, .poolExisting, .poolInitiated] {
            let fixture = SelectConfirmStateFixture()
            fixture.calls.error = fixture.error
            let state = try fixture.handle(mode).state
            let builder = SelectConfirmBuilder()
            XCTAssertThrowsError(try XCTUnwrap(state.createExtrinsicBuilderClosure())(builder)) {
                XCTAssertEqual(($0 as NSError).code, 73)
            }
            XCTAssertTrue(builder.calls.isEmpty)
        }
    }

    func testBuilderErrorsPropagateForEveryFlow() throws {
        for mode in SelectConfirmStateFixture.Mode.allCases {
            let fixture = SelectConfirmStateFixture()
            let state = try fixture.handle(mode).state
            let builder = SelectConfirmBuilder()
            builder.failure = fixture.error
            XCTAssertThrowsError(try XCTUnwrap(state.createExtrinsicBuilderClosure())(builder)) {
                XCTAssertEqual(($0 as NSError).code, 73)
            }
            XCTAssertTrue(builder.calls.isEmpty)
        }
    }

    func testRetainedBuilderClosureDoesNotKeepDepartedStateAlive() throws {
        let fixture = SelectConfirmStateFixture()
        var state: SelectValidatorsConfirmRelaychainInitiatedViewModelState? = fixture.relayInitiated()
        weak var weakState = state
        let closure = try XCTUnwrap(state?.createExtrinsicBuilderClosure())
        state = nil
        XCTAssertNil(weakState)
        let builder = SelectConfirmBuilder()
        _ = try closure(builder)
        XCTAssertTrue(builder.calls.isEmpty)
        XCTAssertTrue(fixture.calls.bonds.isEmpty)
    }
}
