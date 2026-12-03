import Foundation
import XCTest
@testable import fearless

final class SelectedValidatorPresenterFlowTests: XCTestCase {
    func testInitiatedRelayConfirmationPreservesExactAmountAndRestaking() throws {
        let fixture = try SelectedValidatorPresenterFixture(.relayInitiated)
        fixture.presenter.proceed()
        guard case let .relaychainInitiated(targets, limit, bonding) = try fixture.confirmation() else {
            return XCTFail("Expected initiated relay confirmation")
        }
        XCTAssertEqual(targets.map(\.address), ["A", "B", "C"])
        XCTAssertEqual(limit, 3)
        XCTAssertEqual(bonding.amount, Decimal(1234) / 100)
        guard case .restake = bonding.rewardDestination else { return XCTFail("Restaking changed") }
    }

    func testExistingRelayConfirmationPreservesControllerStashAndPayoutRecipient() throws {
        let fixture = try SelectedValidatorPresenterFixture(.relayExisting)
        fixture.presenter.proceed()
        guard case let .relaychainExisting(targets, limit, bonding) = try fixture.confirmation() else {
            return XCTFail("Expected existing relay confirmation")
        }
        XCTAssertEqual(targets.map(\.address), ["A", "B", "C"])
        XCTAssertEqual(limit, 3)
        XCTAssertEqual(bonding.stashAddress, "stash")
        XCTAssertEqual(bonding.controllerAccount.accountId, Data(repeating: 9, count: 32))
        XCTAssertEqual(bonding.amount, Decimal(1234) / 100)
        guard case let .payout(account) = bonding.rewardDestination else { return XCTFail("Payout changed") }
        XCTAssertEqual(account, "separate-recipient")
    }

    func testInitiatedPoolConfirmationRetainsPoolIdentityAndBondAmount() throws {
        let fixture = try SelectedValidatorPresenterFixture(.poolInitiated)
        fixture.presenter.proceed()
        guard case let .poolInitiated(poolId, targets, limit, bonding) = try fixture.confirmation() else {
            return XCTFail("Expected initiated pool confirmation")
        }
        XCTAssertEqual(poolId, 73)
        XCTAssertEqual(targets.map(\.address), ["A", "B", "C"])
        XCTAssertEqual(limit, 3)
        XCTAssertEqual(bonding.amount, Decimal(1234) / 100)
    }

    func testExistingPoolConfirmationRetainsPoolAndExistingPayout() throws {
        let fixture = try SelectedValidatorPresenterFixture(.poolExisting)
        fixture.presenter.proceed()
        guard case let .poolExisting(poolId, targets, limit, bonding) = try fixture.confirmation() else {
            return XCTFail("Expected existing pool confirmation")
        }
        XCTAssertEqual(poolId, 73)
        XCTAssertEqual(targets.map(\.address), ["A", "B", "C"])
        XCTAssertEqual(limit, 3)
        XCTAssertEqual(bonding.stashAddress, "stash")
        guard case let .payout(account) = bonding.rewardDestination else { return XCTFail("Payout changed") }
        XCTAssertEqual(account, "separate-recipient")
    }

    func testConfirmationCarriesCurrentWalletAndChainAssetForEveryFlow() throws {
        for mode in SelectedValidatorPresenterFixture.Mode.allCases {
            let fixture = try SelectedValidatorPresenterFixture(mode, count: 1, limit: 1)
            fixture.presenter.proceed()
            let routed = try XCTUnwrap(fixture.router.confirmations.first)
            XCTAssertEqual(routed.wallet.metaId, fixture.wallet.metaId)
            XCTAssertEqual(routed.asset.chain.chainId, fixture.asset.chain.chainId)
            XCTAssertEqual(routed.asset.asset.id, fixture.asset.asset.id)
        }
    }

    func testRemovingMiddleValidatorChangesConfirmationWithoutReorderingOthers() throws {
        for mode in [
            SelectedValidatorPresenterFixture.Mode.relayInitiated,
            .relayExisting,
            .poolInitiated,
            .poolExisting
        ] {
            let fixture = try SelectedValidatorPresenterFixture(mode)
            fixture.presenter.removeItem(at: 1)
            fixture.presenter.proceed()
            XCTAssertEqual(try ValidatorPresenterPayload.targets(fixture.confirmation()), ["A", "C"])
            XCTAssertEqual(fixture.delegate.addresses, ["B"])
        }
    }

    func testEmptyRelayAndPoolSelectionsCannotOpenAnEmptyNomination() throws {
        for mode in [
            SelectedValidatorPresenterFixture.Mode.relayInitiated,
            .relayExisting,
            .poolInitiated,
            .poolExisting
        ] {
            let fixture = try SelectedValidatorPresenterFixture(mode, count: 0)
            fixture.presenter.proceed()
            XCTAssertTrue(fixture.router.confirmations.isEmpty)
        }
    }
}
