import XCTest
@testable import fearless

final class RelaySelectionListTests: XCTestCase {
    func testPendingRowsPreserveRequestedOrderAndIdentity() throws {
        let fixture = try RelaySelectionFixture()
        fixture.validators = try [fixture.base.validator(fixture.base.first)]
        let name = AccountIdentity(name: "validator", parentName: nil)
        fixture.identity.identities = [try fixture.base.address(fixture.base.second): name]
        let rows = try fixture
            .execute(
                fixture.factory
                    .pendingValidatorsOperation(for: [fixture.base.second, fixture.base.first])
            )
        XCTAssertEqual(
            rows.map(\.address),
            try [fixture.base.address(fixture.base.second), fixture.base.address(fixture.base.first)]
        )
        XCTAssertEqual(rows[0].identity, name)
        XCTAssertNil(rows[0].stakeInfo)
        XCTAssertEqual(rows[1].totalStake, 3)
        XCTAssertNil(rows[1].myNomination)
        XCTAssertEqual(fixture.identity.requestedAccounts, [fixture.base.second, fixture.base.first])
    }

    func testEmptyPendingSelectionProducesNoRows() throws {
        let fixture = try RelaySelectionFixture()
        XCTAssertTrue(try fixture.execute(fixture.factory.pendingValidatorsOperation(for: [])).isEmpty)
        XCTAssertTrue(fixture.identity.requestedAccounts.isEmpty)
    }

    func testPendingIdentityFailurePropagates() throws {
        let fixture = try RelaySelectionFixture()
        fixture.identity.failure = fixture.error
        XCTAssertThrowsError(
            try fixture
                .execute(fixture.factory.pendingValidatorsOperation(for: [fixture.base.first]))
        ) {
            XCTAssertEqual(($0 as NSError).domain, "relay selection")
        }
    }

    func testPendingRowsFailWithoutRuntime() throws {
        let fixture = try RelaySelectionFixture()
        fixture.registry.hasRuntime = false
        XCTAssertThrowsError(try fixture.execute(fixture.factory.pendingValidatorsOperation(for: [])))
    }

    func testPendingRowsFailWithoutConnection() throws {
        let fixture = try RelaySelectionFixture()
        fixture.registry.hasConnection = false
        XCTAssertThrowsError(try fixture.execute(fixture.factory.pendingValidatorsOperation(for: [])))
    }

    func testActiveRowsContainOnlyThisNominatorAndPreserveAllocation() throws {
        let fixture = try RelaySelectionFixture()
        fixture.validators = try [
            fixture.base.validator(fixture.base.first),
            fixture.base.validator(fixture.base.second, nominated: false)
        ]
        let rows = try fixture
            .execute(
                fixture.factory
                    .activeValidatorsOperation(for: fixture.base.address(fixture.base.nominator))
            )
        let row = try XCTUnwrap(rows.first)
        XCTAssertEqual(rows.count, 1)
        XCTAssertEqual(row.address, try fixture.base.address(fixture.base.first))
        XCTAssertEqual(row.totalStake, 3)
        guard case let .active(allocation) = row.myNomination else { return XCTFail("Missing allocation") }
        XCTAssertEqual(allocation.amount, 2)
        XCTAssertTrue(allocation.isRewarded)
        XCTAssertEqual(fixture.identity.requestedAccounts, [fixture.base.first])
    }

    func testUnrelatedNominatorDoesNotReceiveAnotherAccountsRows() throws {
        let fixture = try RelaySelectionFixture()
        fixture
            .validators = try [fixture.base.validator(fixture.base.first)]
        XCTAssertTrue(
            try fixture
                .execute(
                    fixture.factory
                        .activeValidatorsOperation(for: fixture.base.address(fixture.base.second))
                )
                .isEmpty
        )
    }

    func testActiveRowsRejectInvalidAddress() throws {
        let fixture = try RelaySelectionFixture()
        XCTAssertThrowsError(try fixture.execute(fixture.factory.activeValidatorsOperation(for: "invalid")))
    }

    func testActiveRowsPropagateIdentityFailure() throws {
        let fixture = try RelaySelectionFixture()
        fixture.identity.failure = fixture.error
        XCTAssertThrowsError(
            try fixture
                .execute(
                    fixture.factory
                        .activeValidatorsOperation(for: fixture.base.address(fixture.base.first))
                )
        )
    }

    func testSelectedRowsJoinStatusCommissionIdentityAndSlashes() throws {
        let fixture = try RelaySelectionFixture()
        fixture.validators = try [
            fixture.base.validator(fixture.base.first),
            fixture.base.validator(fixture.base.second, nominated: false)
        ]
        try fixture.slash(fixture.base.first, era: 8)
        try fixture.slash(fixture.base.second, era: 7)
        let rows = try fixture.select([fixture.base.first, fixture.base.second, fixture.base.nominator])
        XCTAssertEqual(
            rows.map(\.address),
            try [fixture.base.first, fixture.base.second, fixture.base.nominator].map(fixture.base.address)
        )
        guard case .active = rows[0].myNomination, case .elected = rows[1].myNomination,
              case .unelected = rows[2].myNomination else { return XCTFail("Incorrect statuses") }
        XCTAssertEqual(rows.map(\.hasSlashes), [true, false, false])
        XCTAssertEqual(rows.map(\.commission), [Decimal(1) / 5, Decimal(1) / 5, 0])
        XCTAssertEqual(rows[0].ownStake, 1)
        XCTAssertNil(rows[2].stakeInfo)
    }

    func testSelectedRowsPropagateSlashFailure() throws {
        let fixture = try RelaySelectionFixture()
        fixture.storage.failures["SlashingSpans"] = fixture.error
        XCTAssertThrowsError(try fixture.select([fixture.base.first])) {
            XCTAssertEqual(($0 as NSError).domain, "relay selection")
        }
    }

    func testSelectedRowsPropagateIdentityFailure() throws {
        let fixture = try RelaySelectionFixture()
        fixture.identity.failure = fixture.error
        XCTAssertThrowsError(try fixture.select([fixture.base.first]))
    }

    func testEmptySelectedTargetsDoNotInventValidators() throws {
        let fixture = try RelaySelectionFixture()
        fixture
            .validators = try [fixture.base.validator(fixture.base.first)]
        XCTAssertTrue(try fixture.select([]).isEmpty)
    }
}
