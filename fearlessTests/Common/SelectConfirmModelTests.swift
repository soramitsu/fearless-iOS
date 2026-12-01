import Foundation
import XCTest
@testable import fearless

final class SelectConfirmModelTests: XCTestCase {
    func testExistingRelayPayoutKeepsTheActualRecipient() throws {
        let fixture = SelectConfirmStateFixture()
        let state = fixture.relayExisting(payout: true)
        fixture.setup(state.didSetup)
        let model = try XCTUnwrap(state.confirmationModel)
        guard case let .payout(recipient) = model.rewardDestination else {
            return XCTFail("Payout destination lost")
        }
        XCTAssertEqual(recipient.address, fixture.payout.toAddress())
        XCTAssertEqual(state.payoutAccountAddress, fixture.payout.toAddress())
        XCTAssertNotEqual(recipient.address, state.walletAccountAddress)
    }

    func testExistingPoolPayoutKeepsTheActualRecipient() throws {
        let fixture = SelectConfirmStateFixture()
        let state = fixture.poolExisting(payout: true)
        fixture.setup(state.didSetup)
        let model = try XCTUnwrap(state.confirmationModel)
        guard case let .payout(recipient) = model.rewardDestination else {
            return XCTFail("Payout destination lost")
        }
        XCTAssertEqual(recipient.address, fixture.payout.toAddress())
        XCTAssertNotEqual(recipient.address, state.walletAccountAddress)
    }

    func testExistingRelayConfirmationKeepsControllerStakeAndOrderedTargets() throws {
        let fixture = SelectConfirmStateFixture()
        let state = fixture.relayExisting()
        fixture.setup(state.didSetup)
        let model = try XCTUnwrap(state.confirmationModel)
        XCTAssertEqual(model.wallet.address, fixture.validation.account().toAddress())
        XCTAssertEqual(model.amount, Decimal(1234) / 100)
        XCTAssertEqual(model.targets.map(\.address), ["validator-B", "validator-A"])
        XCTAssertEqual(model.maxTargets, 16)
        XCTAssertTrue(model.hasExistingBond)
        XCTAssertTrue(model.hasExistingNomination)
        XCTAssertNil(state.payoutAccountAddress)
        guard case .restake = model.rewardDestination else { return XCTFail("Restake changed") }
    }

    func testExistingPoolWithoutTargetsIsNotAlreadyNominating() throws {
        let fixture = SelectConfirmStateFixture()
        let state = fixture.poolExisting(nominated: false)
        fixture.setup(state.didSetup)
        let model = try XCTUnwrap(state.confirmationModel)
        XCTAssertTrue(model.hasExistingBond)
        XCTAssertFalse(model.hasExistingNomination)
        XCTAssertEqual(model.targets.map(\.address), ["validator-B", "validator-A"])
        XCTAssertEqual(model.amount, fixture.amount)
        XCTAssertNil(state.payoutAccountAddress)
    }

    func testInitiatedRelayConfirmationKeepsPayoutNameAndFreshBondFlags() throws {
        let fixture = SelectConfirmStateFixture()
        let state = fixture.relayInitiated(payout: true)
        state.didSetup()
        let model = try XCTUnwrap(state.confirmationModel)
        guard case let .payout(recipient) = model.rewardDestination else { return XCTFail("Payout lost") }
        XCTAssertEqual(recipient.address, fixture.payout.toAddress())
        XCTAssertEqual(recipient.username, "Separate recipient")
        XCTAssertEqual(model.wallet.address, state.walletAccountAddress)
        XCTAssertEqual(model.amount, fixture.amount)
        XCTAssertFalse(model.hasExistingBond)
        XCTAssertFalse(model.hasExistingNomination)
    }

    func testInitiatedPoolConfirmationKeepsRecipientAndPoolNameUpdates() throws {
        let fixture = SelectConfirmStateFixture()
        let state = fixture.poolInitiated(payout: true)
        state.didSetup()
        state.didReceive(poolName: "Reviewed pool")
        let model = try XCTUnwrap(state.confirmationModel)
        guard case let .payout(recipient) = model.rewardDestination else { return XCTFail("Payout lost") }
        XCTAssertEqual(recipient.address, fixture.payout.toAddress())
        XCTAssertEqual(state.poolName, "Reviewed pool")
        XCTAssertEqual(fixture.output.confirmationCount, 2)
        state.didReceive(poolName: nil)
        XCTAssertNil(state.poolName)
        XCTAssertEqual(fixture.output.confirmationCount, 3)
    }

    func testInitiatedRestakeModelsDoNotInventPayoutAccounts() throws {
        let fixture = SelectConfirmStateFixture()
        let relay = fixture.relayInitiated()
        let pool = fixture.poolInitiated()
        relay.didSetup()
        pool.didSetup()
        for model in try [XCTUnwrap(relay.confirmationModel), XCTUnwrap(pool.confirmationModel)] {
            guard case .restake = model.rewardDestination else { return XCTFail("Restake changed") }
            XCTAssertEqual(model.targets.map(\.address), ["validator-B", "validator-A"])
            XCTAssertEqual(model.maxTargets, 16)
        }
        XCTAssertNil(relay.payoutAccountAddress)
        XCTAssertNil(pool.payoutAccountAddress)
    }

    func testParachainConfirmationRetainsSelectedCollatorAndStake() throws {
        let fixture = SelectConfirmStateFixture()
        let state = try fixture.parachain()
        state.didSetup()
        let model = try XCTUnwrap(state.confirmationModel)
        XCTAssertEqual(model.target.owner, Data(repeating: 3, count: 32))
        XCTAssertEqual(model.target.address, "collator")
        XCTAssertEqual(model.amount, Decimal(1234) / 100)
        XCTAssertEqual(model.wallet.address, state.walletAccountAddress)
        XCTAssertEqual(model.maxTargets, 1)
        XCTAssertEqual(state.collatorAddress, "collator")
    }
}
