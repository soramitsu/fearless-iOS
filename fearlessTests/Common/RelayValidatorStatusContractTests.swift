import XCTest
@testable import fearless

final class RelayValidatorStatusContractTests: XCTestCase {
    func testStatusOrderIncludesActiveElectedAndUnelectedTargets() throws {
        let fixture = RelayValidatorMergeFixture()
        let validators = try [fixture.validator(fixture.first), fixture.validator(fixture.second, nominated: false)]
        let factory = try fixture.factory(registry: RelayValidatorRuntimeRegistry(), validators: validators)
        let statuses = try fixture.execute(factory.createStatusesOperation(
            for: [fixture.first, fixture.second, fixture.nominator],
            electedValidatorsOperation: fixture.result(EraStakersInfo(activeEra: 10, validators: validators)),
            nominatorAddress: fixture.address(fixture.nominator)
        ))
        XCTAssertEqual(statuses.count, 3)
        guard case let .active(allocation) = statuses[0], case .elected = statuses[1],
              case .unelected = statuses[2]
        else { return XCTFail("Incorrect nomination statuses") }
        XCTAssertEqual(allocation.amount, 2)
        XCTAssertTrue(allocation.isRewarded)
    }

    func testMissingOptionalRuntimeConstantKeepsActiveAllocation() throws {
        let fixture = RelayValidatorMergeFixture()
        let validator = try fixture.validator(fixture.first)
        let factory = try fixture.factory(registry: RelayValidatorRuntimeRegistry(failing: true))
        let statuses = try fixture.execute(factory.createStatusesOperation(
            for: [fixture.first],
            electedValidatorsOperation: fixture.result(EraStakersInfo(activeEra: 10, validators: [validator])),
            nominatorAddress: fixture.address(fixture.nominator)
        ))
        guard case let .active(allocation) = try XCTUnwrap(statuses.first)
        else { return XCTFail("Missing active allocation") }
        XCTAssertEqual(allocation.amount, 2)
        XCTAssertTrue(allocation.isRewarded)
    }

    func testInvalidNominatorAddressFailsInsteadOfClassifyingAllAsUnelected() throws {
        let fixture = RelayValidatorMergeFixture()
        let factory = try fixture.factory(registry: RelayValidatorRuntimeRegistry())
        XCTAssertThrowsError(try fixture.execute(factory.createStatusesOperation(
            for: [fixture.first],
            electedValidatorsOperation: fixture.result(EraStakersInfo(activeEra: 10, validators: [])),
            nominatorAddress: "not an address"
        )))
    }

    func testStatusDependencyFailurePropagates() throws {
        let fixture = RelayValidatorMergeFixture()
        let factory = try fixture.factory(registry: RelayValidatorRuntimeRegistry())
        XCTAssertThrowsError(try fixture.execute(factory.createStatusesOperation(
            for: [fixture.first], electedValidatorsOperation: fixture.failure(),
            nominatorAddress: fixture.address(fixture.nominator)
        ))) { error in XCTAssertEqual((error as NSError).domain, "fixture") }
    }

    func testMissingRuntimeProducesExplicitFailure() throws {
        let fixture = RelayValidatorMergeFixture()
        XCTAssertThrowsError(try fixture.execute(fixture.factory().createStatusesOperation(
            for: [], electedValidatorsOperation: fixture.result(EraStakersInfo(activeEra: 10, validators: [])),
            nominatorAddress: fixture.address(fixture.nominator)
        )))
    }

    func testStakeInfoPreservesRequestedOrderAndMissingTargets() throws {
        let fixture = RelayValidatorMergeFixture()
        let validator = try fixture.validator(fixture.first)
        let factory = try fixture.factory(registry: RelayValidatorRuntimeRegistry(), validators: [validator])
        let rows = try fixture.execute(factory.createValidatorsStakeInfoWrapper(
            for: [fixture.second, fixture.first],
            electedValidatorsOperation: fixture.result(EraStakersInfo(activeEra: 10, validators: [validator]))
        ))
        XCTAssertEqual(rows.count, 2)
        XCTAssertNil(rows[0])
        let row = try XCTUnwrap(rows[1])
        XCTAssertEqual(row.totalStake, 3)
        XCTAssertEqual(row.ownStake, 1)
        XCTAssertEqual(row.nominators.first?.stake, 2)
        XCTAssertEqual(row.nominators.first?.address, try fixture.address(fixture.nominator))
        XCTAssertNotNil(row.maxNominatorsRewarded)
        XCTAssertGreaterThan(row.stakeReturn, 0)
    }

    func testStakeInfoAllowsMissingOptionalMaximum() throws {
        let fixture = RelayValidatorMergeFixture()
        let validator = try fixture.validator(fixture.first)
        let factory = try fixture.factory(
            registry: RelayValidatorRuntimeRegistry(failing: true),
            validators: [validator]
        )
        let rows = try fixture.execute(factory.createValidatorsStakeInfoWrapper(
            for: [fixture.first],
            electedValidatorsOperation: fixture.result(EraStakersInfo(activeEra: 10, validators: [validator]))
        ))
        let row = try XCTUnwrap(rows.first.flatMap { $0 })
        XCTAssertNil(row.maxNominatorsRewarded)
        XCTAssertEqual(row.totalStake, 3)
    }

    func testStakeInfoRequiredValidatorFailurePropagates() throws {
        let fixture = RelayValidatorMergeFixture()
        let factory = try fixture.factory(registry: RelayValidatorRuntimeRegistry())
        XCTAssertThrowsError(try fixture.execute(factory.createValidatorsStakeInfoWrapper(
            for: [fixture.first], electedValidatorsOperation: fixture.failure()
        ))) { error in XCTAssertEqual((error as NSError).domain, "fixture") }
    }

    func testActiveStakeIncludesOnlyValidatorsNominatingThisAccount() throws {
        let fixture = RelayValidatorMergeFixture()
        let validators = try [fixture.validator(fixture.first), fixture.validator(fixture.second, nominated: false)]
        let factory = try fixture.factory(registry: RelayValidatorRuntimeRegistry(), validators: validators)
        let rows = try fixture.execute(factory.createActiveValidatorsStakeInfo(
            for: fixture.address(fixture.nominator),
            electedValidatorsOperation: fixture.result(EraStakersInfo(activeEra: 10, validators: validators))
        ))
        XCTAssertEqual(Set(rows.keys), [fixture.first])
        XCTAssertEqual(rows[fixture.first]?.totalStake, 3)
        XCTAssertEqual(rows[fixture.first]?.nominators.first?.stake, 2)
    }

    func testActiveStakeForUnrelatedNominatorIsEmpty() throws {
        let fixture = RelayValidatorMergeFixture()
        let validator = try fixture.validator(fixture.first)
        let factory = try fixture.factory(registry: RelayValidatorRuntimeRegistry(), validators: [validator])
        let rows = try fixture.execute(factory.createActiveValidatorsStakeInfo(
            for: fixture.address(fixture.second),
            electedValidatorsOperation: fixture.result(EraStakersInfo(activeEra: 10, validators: [validator]))
        ))
        XCTAssertTrue(rows.isEmpty)
    }

    func testActiveStakeRejectsInvalidAddress() throws {
        let fixture = RelayValidatorMergeFixture()
        let factory = try fixture.factory(registry: RelayValidatorRuntimeRegistry())
        XCTAssertThrowsError(try fixture.execute(factory.createActiveValidatorsStakeInfo(
            for: "malformed", electedValidatorsOperation: fixture.result(EraStakersInfo(activeEra: 10, validators: []))
        )))
    }

    func testActiveStakeAllowsUnavailableOptionalMaximum() throws {
        let fixture = RelayValidatorMergeFixture()
        let validator = try fixture.validator(fixture.first)
        let factory = try fixture.factory(
            registry: RelayValidatorRuntimeRegistry(failing: true),
            validators: [validator]
        )
        let rows = try fixture.execute(factory.createActiveValidatorsStakeInfo(
            for: fixture.address(fixture.nominator),
            electedValidatorsOperation: fixture.result(EraStakersInfo(activeEra: 10, validators: [validator]))
        ))
        let row = try XCTUnwrap(rows[fixture.first])
        XCTAssertNil(row.maxNominatorsRewarded)
        XCTAssertEqual(row.totalStake, 3)
    }
}
