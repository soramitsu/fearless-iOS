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

    func testParachainBuildsExactDelegationWithCurrentDelegatorCount() throws {
        let fixture = SelectConfirmStateFixture()
        let state = try fixture.parachain()
        state.didReceiveDelegatorState(state: delegator(count: 2))
        let builder = SelectConfirmBuilder()
        _ = try XCTUnwrap(state.createExtrinsicBuilderClosure())(builder)
        let call = try XCTUnwrap(fixture.calls.delegations.first)
        XCTAssertEqual(builder.calls, ["delegate"])
        XCTAssertEqual(call.candidate, Data(repeating: 3, count: 32))
        XCTAssertEqual(call.amount, BigUInt(1234))
        XCTAssertEqual(call.candidateCount, 7)
        XCTAssertEqual(call.delegatorCount, 2)
    }

    func testMissingParachainMetadataOrDelegatorStateCannotInventACall() throws {
        let fixture = SelectConfirmStateFixture()
        let pending = try fixture.parachain()
        let noMetadata = try fixture.parachain(metadata: false)
        noMetadata.didReceiveDelegatorState(state: nil)
        for state in [pending, noMetadata] {
            let builder = SelectConfirmBuilder()
            _ = try XCTUnwrap(state.createExtrinsicBuilderClosure())(builder)
            XCTAssertTrue(builder.calls.isEmpty)
        }
        XCTAssertTrue(fixture.calls.delegations.isEmpty)
    }

    func testFirstDelegationArrivalRequestsFeeAfterEarlierSnapshot() throws {
        let fixture = SelectConfirmStateFixture()
        let state = try fixture.parachain()
        state.didReceiveAtStake(snapshot: ParachainStakingCollatorSnapshot(bond: 100, total: 200, delegations: []))
        XCTAssertEqual(fixture.output.events, ["estimate"])
        state.didReceiveDelegatorState(state: nil)
        XCTAssertEqual(fixture.output.events, ["estimate", "estimate"])
        _ = try XCTUnwrap(state.createExtrinsicBuilderClosure())(SelectConfirmBuilder())
        XCTAssertEqual(fixture.calls.delegations.first?.delegatorCount, 0)
        XCTAssertEqual(fixture.calls.delegations.first?.candidateCount, 7)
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
            (state as? SelectValidatorsConfirmParachainViewModelState)?.didReceiveDelegatorState(state: nil)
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

    private func delegator(count: Int) -> ParachainStakingDelegatorState {
        ParachainStakingDelegatorState(
            id: Data(repeating: 1, count: 32),
            delegations: (0 ..< count).map {
                ParachainStakingDelegation(owner: Data(repeating: UInt8($0 + 10), count: 32), amount: 100)
            },
            total: 200, lessTotal: 0, status: .active
        )
    }
}
