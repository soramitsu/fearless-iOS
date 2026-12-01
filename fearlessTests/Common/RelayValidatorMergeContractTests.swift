import XCTest
@testable import fearless

final class RelayValidatorMergeContractTests: XCTestCase {
    func testEmptyValidatorSetsProduceEmptyList() throws {
        XCTAssertTrue(try RelayValidatorMergeFixture().merged(all: [], elected: []).isEmpty)
    }

    func testElectedValidatorsAppearBeforeWaitingValidatorsWithoutDuplicateEntries() throws {
        let fixture = RelayValidatorMergeFixture()
        let first = try fixture.validator(fixture.first)
        let second = try fixture.validator(fixture.second)
        let rows = try fixture.merged(all: [first, second], elected: [second])
        XCTAssertEqual(rows.map(\.address), try [fixture.address(fixture.second), fixture.address(fixture.first)])
        XCTAssertEqual(rows.map(\.elected), [true, false])
    }

    func testOnlyElectedMergeExcludesWaitingValidators() throws {
        let fixture = RelayValidatorMergeFixture()
        let first = try fixture.validator(fixture.first)
        let second = try fixture.validator(fixture.second)
        let rows = try fixture.merged(all: [first, second], elected: [second], onlyElected: true)
        XCTAssertEqual(rows.map(\.address), try [fixture.address(fixture.second)])
    }

    func testElectedValidatorWithOnlyOwnStakeRemainsElected() throws {
        let fixture = RelayValidatorMergeFixture()
        let validator = try fixture.validator(fixture.first, nominated: false)
        let rows = try fixture.merged(all: [validator], elected: [validator], onlyElected: true)
        XCTAssertEqual(rows.map(\.elected), [true])
    }

    func testStakeAndNominatorAmountsUseChainAssetPrecision() throws {
        let fixture = RelayValidatorMergeFixture()
        let validator = try fixture.validator(fixture.first)
        let row = try XCTUnwrap(try fixture.merged(all: [validator], elected: [validator]).first)
        XCTAssertEqual(row.totalStake, 3)
        XCTAssertEqual(row.ownStake, 1)
        XCTAssertEqual(row.nominators.first?.stake, 2)
        XCTAssertEqual(row.nominators.first?.address, try fixture.address(fixture.nominator))
        XCTAssertEqual(row.comission, Decimal(string: "0.2"))
    }

    func testBlockedFlagSurvivesBothMergeModes() throws {
        let fixture = RelayValidatorMergeFixture()
        let validator = try fixture.validator(fixture.first, blocked: true)
        for onlyElected in [false, true] {
            let rows = try fixture.merged(all: [validator], elected: [validator], onlyElected: onlyElected)
            XCTAssertEqual(rows.map(\.blocked), [true])
        }
    }

    func testSlashesAreMatchedByExactValidatorIdentity() throws {
        let fixture = RelayValidatorMergeFixture()
        let first = try fixture.validator(fixture.first)
        let second = try fixture.validator(fixture.second)
        for onlyElected in [false, true] {
            let rows = try fixture.merged(
                all: [first, second], elected: [first, second],
                slashed: [fixture.second, fixture.second], onlyElected: onlyElected
            )
            XCTAssertEqual(rows.map(\.hasSlashes), [false, true])
        }
    }

    func testIdentityAttachesToTheEncodedValidatorAddress() throws {
        let fixture = RelayValidatorMergeFixture()
        let validator = try fixture.validator(fixture.first)
        let identity = AccountIdentity(name: "Alice", parentName: "Parent")
        let rows = try fixture.merged(
            all: [validator], elected: [validator], identities: [fixture.address(fixture.first): identity]
        )
        XCTAssertEqual(rows.first?.identity, identity)
        XCTAssertEqual(rows.first?.identity?.displayName, "Parent / Alice")
        XCTAssertEqual(rows.first?.hasIdentity, true)
    }

    func testMissingIdentityDoesNotDropValidator() throws {
        let fixture = RelayValidatorMergeFixture()
        let validator = try fixture.validator(fixture.first)
        let rows = try fixture.merged(all: [validator], elected: [])
        XCTAssertEqual(rows.count, 1)
        XCTAssertNil(rows.first?.identity)
        XCTAssertEqual(rows.first?.hasIdentity, false)
    }

    func testMissingOptionalMaximumKeepsRowsWithoutInventingOversubscription() throws {
        let fixture = RelayValidatorMergeFixture()
        let validator = try fixture.validator(fixture.first)
        let row = try XCTUnwrap(try fixture.merged(
            all: [validator], elected: [validator], maxNominators: nil
        ).first)
        XCTAssertNil(row.maxNominatorsRewarded)
        XCTAssertFalse(row.oversubscribed)
    }

    func testExactlyAtMaximumIsNotOversubscribedButZeroLimitIs() throws {
        let fixture = RelayValidatorMergeFixture()
        let validator = try fixture.validator(fixture.first)
        for maximum: UInt32 in [0, 1, 2] {
            let row = try XCTUnwrap(try fixture.merged(
                all: [validator], elected: [validator], maxNominators: maximum
            ).first)
            XCTAssertEqual(row.oversubscribed, maximum == 0)
        }
    }

    func testUnknownRewardEstimateFallsBackToZeroWithoutDroppingElectedValidator() throws {
        let fixture = RelayValidatorMergeFixture()
        let validator = try fixture.validator(fixture.first)
        let rows = try fixture.merged(all: [], elected: [validator])
        XCTAssertEqual(rows.count, 1)
        XCTAssertEqual(rows.first?.stakeReturn, 0)
        XCTAssertEqual(rows.first?.elected, true)
    }

    func testBothMergeModesUseIndividualValidatorAnnualSimpleEstimate() throws {
        let fixture = RelayValidatorMergeFixture()
        let validator = try fixture.validator(fixture.first)
        let engine = RewardEngineFixture.relay(validators: [validator])
        let expected = try engine.calculateValidatorReturn(
            validatorAccountId: fixture.first, isCompound: false, period: .year
        )
        for onlyElected in [false, true] {
            let rows = try fixture.merged(all: [validator], elected: [validator], onlyElected: onlyElected)
            XCTAssertEqual(rows.first?.stakeReturn, expected)
        }
    }
}
