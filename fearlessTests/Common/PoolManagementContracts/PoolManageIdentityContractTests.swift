import Foundation
import XCTest
@testable import fearless

@MainActor
final class PoolManageIdentityContractTests: XCTestCase {
    func testPoolBeforePalletWaitsThenRequestsDistinctGoldenStashAndRewardAccounts() throws {
        let fixture = try PoolManageScreenFixture()
        fixture.presenter.didReceive(stakingPool: try fixture.pool())
        XCTAssertTrue(fixture.interactor.balanceAccounts.isEmpty)
        XCTAssertTrue(fixture.interactor.nominationAccounts.isEmpty)
        fixture.presenter.didReceive(palletIdResult: .success(PoolManageScreenFixture.pallet))
        let prefix = Array("modlpy/nopls".utf8)
        let suffix: [UInt8] = [17, 0, 0, 0] + Array(repeating: 0, count: 15)
        XCTAssertEqual(fixture.interactor.balanceAccounts, [Data(prefix + [1] + suffix)])
        XCTAssertEqual(fixture.interactor.nominationAccounts, [Data(prefix + [0] + suffix)])
    }

    func testPalletBeforePoolProducesTheSameAccountsWithoutPrematureFetch() throws {
        let fixture = try PoolManageScreenFixture()
        fixture.presenter.didReceive(palletIdResult: .success(PoolManageScreenFixture.pallet))
        XCTAssertTrue(fixture.interactor.balanceAccounts.isEmpty)
        fixture.presenter.didReceive(stakingPool: try fixture.pool())
        let prefix = Array("modlpy/nopls".utf8)
        let suffix: [UInt8] = [17, 0, 0, 0] + Array(repeating: 0, count: 15)
        XCTAssertEqual(fixture.interactor.balanceAccounts, [Data(prefix + [1] + suffix)])
        XCTAssertEqual(fixture.interactor.nominationAccounts, [Data(prefix + [0] + suffix)])
    }

    func testMalformedPoolIdentifierDoesNotProduceAnAccountFetch() throws {
        let fixture = try PoolManageScreenFixture()
        fixture.presenter.didReceive(palletIdResult: .success(PoolManageScreenFixture.pallet))
        fixture.presenter.didReceive(stakingPool: try fixture.pool(id: "not-an-integer"))
        XCTAssertTrue(fixture.interactor.balanceAccounts.isEmpty)
        XCTAssertTrue(fixture.interactor.nominationAccounts.isEmpty)
        XCTAssertEqual(fixture.root.poolInfoView.valueLabel.text, "Fixture pool")
    }

    func testPoolDisplayUsesNameThenIdentifierAndClearsMissingPool() throws {
        let fixture = try PoolManageScreenFixture()
        fixture.presenter.didReceive(stakingPool: try fixture.pool())
        XCTAssertEqual(fixture.root.poolInfoView.valueLabel.text, "Fixture pool")
        fixture.presenter.didReceive(stakingPool: try fixture.pool(name: ""))
        XCTAssertEqual(fixture.root.poolInfoView.valueLabel.text, "17")
        fixture.presenter.didReceive(stakingPool: nil)
        XCTAssertTrue(fixture.root.poolInfoView.valueLabel.text?.isEmpty ?? true)
    }

    func testNominatorCanSelectOnlyWhenThereAreNoExistingTargets() throws {
        let fixture = try PoolManageScreenFixture()
        fixture.presenter.didReceive(stakingPool: try fixture.pool())
        fixture.presenter.didReceive(nomination: nil)
        XCTAssertFalse(fixture.root.selectValidatorsView.isHidden)
        fixture.presenter.didReceive(nomination: try fixture.nomination(targets: [Data(repeating: 9, count: 32)]))
        XCTAssertTrue(fixture.root.selectValidatorsView.isHidden)
        fixture.presenter.didReceive(nomination: try fixture.nomination())
        XCTAssertFalse(fixture.root.selectValidatorsView.isHidden)
    }

    func testDifferentNominatorCannotEnableSelectionForEmptyTargets() throws {
        let fixture = try PoolManageScreenFixture()
        fixture.presenter.didReceive(stakingPool: try fixture.pool(nominator: Data(repeating: 9, count: 32)))
        fixture.presenter.didReceive(nomination: try fixture.nomination())
        XCTAssertTrue(fixture.root.selectValidatorsView.isHidden)
    }

    func testUnassignedNominatorRoleDoesNotEnableSelection() throws {
        let fixture = try PoolManageScreenFixture()
        fixture.presenter.didReceive(stakingPool: try fixture.pool(nominator: nil))
        fixture.presenter.didReceive(nomination: nil)
        XCTAssertTrue(fixture.root.selectValidatorsView.isHidden)
    }

    func testClearingPoolAlsoClearsThePreviousSelectValidatorsAlert() throws {
        let fixture = try PoolManageScreenFixture()
        fixture.presenter.didReceive(stakingPool: try fixture.pool())
        fixture.presenter.didReceive(nomination: nil)
        XCTAssertFalse(fixture.root.selectValidatorsView.isHidden)
        fixture.presenter.didReceive(stakingPool: nil)
        XCTAssertTrue(fixture.root.selectValidatorsView.isHidden)
    }
}
