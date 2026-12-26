import Foundation
import XCTest
@testable import fearless

final class ValidatorConfirmationReviewTests: XCTestCase {
    func testForeignRelayRecipientCannotBorrowTheWalletName() throws {
        let fixture = try ExistingConfirmReviewFixture(pool: false)
        let recipient = try fixture.destination()
        XCTAssertEqual(recipient.address, fixture.recipient)
        XCTAssertEqual(recipient.username, "")
        XCTAssertNotEqual(recipient.username, fixture.fixture.wallet.name)
    }

    func testForeignPoolRecipientCannotBorrowTheWalletName() throws {
        let fixture = try ExistingConfirmReviewFixture(pool: true)
        let recipient = try fixture.destination()
        XCTAssertEqual(recipient.address, fixture.recipient)
        XCTAssertEqual(recipient.username, "")
        XCTAssertNotEqual(recipient.username, fixture.fixture.wallet.name)
    }

    func testOwnedRelayRecipientKeepsTheCorrectWalletLabel() throws {
        let fixture = try ExistingConfirmReviewFixture(pool: false, ownRecipient: true)
        let recipient = try fixture.destination()
        XCTAssertEqual(recipient.address, fixture.recipient)
        XCTAssertEqual(recipient.username, fixture.fixture.wallet.name)
    }

    func testOwnedPoolRecipientKeepsTheCorrectWalletLabel() throws {
        let fixture = try ExistingConfirmReviewFixture(pool: true, ownRecipient: true)
        let recipient = try fixture.destination()
        XCTAssertEqual(recipient.address, fixture.recipient)
        XCTAssertEqual(recipient.username, fixture.fixture.wallet.name)
    }

    func testEmptyExistingRelayTargetsCannotBypassFullNominatorCapacity() throws {
        let fixture = try ExistingConfirmReviewFixture(pool: false, prior: .empty)
        fixture.fillCapacity()
        fixture.fixture.check(fixture.state, errors: [nil, "error", nil])
    }

    func testEmptyExistingPoolTargetsCannotBypassFullNominatorCapacity() throws {
        let fixture = try ExistingConfirmReviewFixture(pool: true, prior: .empty)
        fixture.fillCapacity()
        fixture.fixture.check(fixture.state, errors: ["error", nil])
    }

    func testMissingPriorTargetsDoNotClaimAnExistingNominationInTheModel() throws {
        for pool in [false, true] {
            let fixture = try ExistingConfirmReviewFixture(pool: pool, prior: .missing)
            XCTAssertFalse(try fixture.model().hasExistingNomination)
        }
    }

    func testEmptyPriorTargetsDoNotClaimAnExistingNominationInTheModel() throws {
        for pool in [false, true] {
            let fixture = try ExistingConfirmReviewFixture(pool: pool, prior: .empty)
            XCTAssertFalse(try fixture.model().hasExistingNomination)
        }
    }

    func testActualPriorTargetsKeepExistingNominationInModelAndValidation() throws {
        for pool in [false, true] {
            let fixture = try ExistingConfirmReviewFixture(pool: pool, prior: .populated)
            XCTAssertTrue(try fixture.model().hasExistingNomination)
            fixture.fillCapacity()
            fixture.fixture.check(fixture.state, errors: pool ? [nil, nil] : [nil, nil, nil])
        }
    }

    func testDefaultElectionFlagWithoutExposureCannotCreateElectedPoolRows() throws {
        let fixture = ValidatorInfoFactoryFixture()
        let validator = SelectedValidatorInfo(address: "missing-exposure", commission: Decimal(5) / 100)
        for mode in ValidatorInfoFactoryFixture.Mode.allCases {
            let model = try fixture.model(mode, validator: validator)
            guard case let .unelected(commission) = model.staking.status else {
                XCTFail("No exposure is available for an elected model: \(mode)")
                continue
            }
            XCTAssertEqual(commission, "5.00%")
        }
    }
}
