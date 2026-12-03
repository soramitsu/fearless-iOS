import BigInt
import Foundation
import XCTest
@testable import fearless

protocol SelectConfirmRelayState: SelectValidatorsConfirmViewModelState {
    var minNominatorBond: Decimal? { get }
    var counterForNominators: UInt32? { get }
    var maxNominatorsCount: UInt32? { get }
    var stakingDuration: StakingDuration? { get }
    func didReceiveMinBond(result: Swift.Result<BigUInt?, Error>)
    func didReceiveMaxNominatorsCount(result: Swift.Result<UInt32?, Error>)
    func didReceiveCounterForNominators(result: Swift.Result<UInt32?, Error>)
    func didReceiveStakingDuration(result: Swift.Result<StakingDuration, Error>)
}

extension SelectValidatorsConfirmRelaychainExistingViewModelState: SelectConfirmRelayState {}
extension SelectValidatorsConfirmRelaychainInitiatedViewModelState: SelectConfirmRelayState {}
extension SelectValidatorsConfirmPoolExistingViewModelState: SelectConfirmRelayState {}
extension SelectValidatorsConfirmPoolInitiatedViewModelState: SelectConfirmRelayState {}

final class SelectConfirmRelayUpdateTests: XCTestCase {
    func testRelayMinimumUpdatesScaleRetainOnFailureAndClearOnMissingStorage() throws {
        try eachState { fixture, state in
            state.didReceiveMinBond(result: .success(1235))
            XCTAssertEqual(state.minNominatorBond, Decimal(1235) / 100)
            state.didReceiveMinBond(result: .failure(fixture.error))
            XCTAssertEqual(state.minNominatorBond, Decimal(1235) / 100)
            XCTAssertEqual(fixture.output.errors.map { ($0 as NSError).code }, [73])
            state.didReceiveMinBond(result: .success(nil))
            XCTAssertNil(state.minNominatorBond)
        }
    }

    func testUnrepresentableMinimumCannotReusePreviousValue() throws {
        try eachState { _, state in
            state.didReceiveMinBond(result: .success(1))
            XCTAssertNotNil(state.minNominatorBond)
            state.didReceiveMinBond(result: .success(BigUInt(1) << 1024))
            XCTAssertNil(state.minNominatorBond)
        }
    }

    func testCounterFailurePreservesLastCountAndMissingStorageClearsIt() throws {
        try eachState { fixture, state in
            state.didReceiveCounterForNominators(result: .success(7))
            state.didReceiveCounterForNominators(result: .failure(fixture.error))
            XCTAssertEqual(state.counterForNominators, 7)
            XCTAssertEqual(fixture.output.errors.map { ($0 as NSError).code }, [73])
            state.didReceiveCounterForNominators(result: .success(nil))
            XCTAssertNil(state.counterForNominators)
        }
    }

    func testCapacityFailurePreservesLastLimitAndMissingStorageClearsIt() throws {
        try eachState { fixture, state in
            state.didReceiveMaxNominatorsCount(result: .success(10))
            state.didReceiveMaxNominatorsCount(result: .failure(fixture.error))
            XCTAssertEqual(state.maxNominatorsCount, 10)
            XCTAssertEqual(fixture.output.errors.map { ($0 as NSError).code }, [73])
            state.didReceiveMaxNominatorsCount(result: .success(nil))
            XCTAssertNil(state.maxNominatorsCount)
        }
    }

    func testStakingDurationUpdatesHintsAndFailureKeepsLastSchedule() throws {
        try eachState { fixture, state in
            let duration = StakingDuration(session: 60, era: 360, unlocking: 1080)
            state.didReceiveStakingDuration(result: .success(duration))
            XCTAssertEqual(state.stakingDuration?.session, 60)
            XCTAssertEqual(state.stakingDuration?.era, 360)
            XCTAssertEqual(state.stakingDuration?.unlocking, 1080)
            XCTAssertEqual(fixture.output.hintCount, 1)
            state.didReceiveStakingDuration(result: .failure(fixture.error))
            XCTAssertEqual(state.stakingDuration?.unlocking, 1080)
            XCTAssertEqual(fixture.output.hintCount, 1)
            XCTAssertEqual(fixture.output.errors.map { ($0 as NSError).code }, [73])
        }
    }

    func testExistingPoolNameReplacementKeepsTheConfirmedTargets() throws {
        let fixture = SelectConfirmStateFixture()
        let state = fixture.poolExisting()
        fixture.setup(state.didSetup)
        state.didReceive(poolName: "Pool one")
        XCTAssertEqual(state.poolName, "Pool one")
        state.didReceive(poolName: nil)
        XCTAssertNil(state.poolName)
        XCTAssertEqual(fixture.output.confirmationCount, 3)
        XCTAssertEqual(try XCTUnwrap(state.confirmationModel).targets.map(\.address), ["validator-B", "validator-A"])
    }

    private func eachState(_ check: (SelectConfirmStateFixture, SelectConfirmRelayState) throws -> Void) throws {
        for mode in [SelectConfirmStateFixture.Mode.relayExisting, .relayInitiated, .poolExisting, .poolInitiated] {
            let fixture = SelectConfirmStateFixture()
            let state = try XCTUnwrap(try fixture.handle(mode).state as? SelectConfirmRelayState)
            try check(fixture, state)
        }
    }
}
