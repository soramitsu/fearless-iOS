import SSFModels
import XCTest
@testable import fearless

final class PoolInfoModelContractTests: XCTestCase {
    func testReviewUsesPoolIdentityNameStateAndMemberCount() throws {
        let f = try PoolInfoFixture()
        let model = try f.model(pool: f.pool(id: "23", state: "Blocked", name: "Reviewed pool", members: "57"))
        XCTAssertEqual(model.indexTitle, "23")
        XCTAssertEqual(model.name, "Reviewed pool")
        XCTAssertEqual(model.state, "Blocked")
        XCTAssertEqual(model.membersCountTitle, "57")
    }

    func testStakedValueUsesChainAssetPrecision() throws {
        let f = try PoolInfoFixture()
        let model = try f.model()
        let amount = try XCTUnwrap(model.stakedAmountViewModel?.amount)
        XCTAssertTrue(amount.contains("123.45"), amount)
        XCTAssertTrue(amount.contains("POOL"), amount)
    }

    func testZeroPoolPointsRemainAVisibleZeroBalance() throws {
        let f = try PoolInfoFixture()
        let model = try f.model(pool: f.pool(points: "0"))
        XCTAssertTrue(try XCTUnwrap(model.stakedAmountViewModel?.amount).contains("0"))
    }

    func testCurrentAndPendingValidatorsBothContributeToDisplayedCount() throws {
        let f = try PoolInfoFixture()
        let validators = YourValidatorsModel(
            currentValidators: [SelectedValidatorInfo(address: "one")],
            pendingValidators: [SelectedValidatorInfo(address: "two")]
        )
        let model = try f.model(validators: validators)
        XCTAssertTrue(try XCTUnwrap(model.validatorsCountAttributedString?.string).hasPrefix("2"))
    }

    func testRoleAddressesUseTheSelectedChainFormat() throws {
        let f = try PoolInfoFixture()
        let model = try f.model()
        XCTAssertEqual(model.depositorName, try Data(repeating: 8, count: 32).toAddress(using: .substrate(42)))
        XCTAssertEqual(model.rootName, try Data(repeating: 1, count: 32).toAddress(using: .substrate(42)))
        XCTAssertEqual(model.nominatorName, try Data(repeating: 2, count: 32).toAddress(using: .substrate(42)))
        XCTAssertEqual(model.bouncerName, try Data(repeating: 3, count: 32).toAddress(using: .substrate(42)))
    }

    func testUnchangedRolesDoNotOfferAnEditToSave() throws {
        let f = try PoolInfoFixture()
        XCTAssertFalse(try f.model().rolesChanged)
    }

    func testEditedRolesAreComparedWithOnChainRoles() throws {
        let f = try PoolInfoFixture()
        var roles = try f.pool().info.roles
        roles.nominator = Data(repeating: 7, count: 32)
        XCTAssertTrue(try f.model(roles: roles).rolesChanged)
    }

    func testCurrentOnChainRootHasRoleEditingAuthority() throws {
        let f = try PoolInfoFixture()
        XCTAssertTrue(try f.model().userIsRoot)
    }

    func testDifferentWalletDoesNotGainRoleEditingAuthority() throws {
        let f = try PoolInfoFixture(account: Data(repeating: 9, count: 32))
        XCTAssertFalse(try f.model().userIsRoot)
    }

    func testWalletWithoutChainAccountAndPoolWithoutRootAreNotAnAuthorizedPair() throws {
        let f = try PoolInfoFixture(account: nil)
        let model = try f.model(pool: f.pool(root: nil))
        XCTAssertNil(model.rootName)
        XCTAssertFalse(model.userIsRoot)
    }

    func testProposedNewRootDoesNotGainAuthorityBeforeSubmission() throws {
        let f = try PoolInfoFixture(account: Data(repeating: 9, count: 32))
        var roles = try f.pool().info.roles
        roles.root = f.wallet.substrateAccountId
        let model = try f.model(roles: roles)
        XCTAssertTrue(model.rolesChanged)
        XCTAssertFalse(model.userIsRoot)
    }

    func testOpenPoolWithoutEraHasUndefinedStatus() throws {
        let f = try PoolInfoFixture()
        XCTAssertEqual(try PoolInfoFixture.status(f.factory.buildStatus(poolInfo: f.pool(), era: nil, nomination: nil)), "undefined")
    }

    func testOpenPoolWithoutNominationRequestsValidators() throws {
        let f = try PoolInfoFixture()
        XCTAssertEqual(try PoolInfoFixture.status(f.factory.buildStatus(poolInfo: f.pool(), era: 9, nomination: nil)), "validatorsNotSelected")
    }

    func testOpenPoolWithEmptyNominationStillRequestsValidators() throws {
        let f = try PoolInfoFixture()
        let nomination = try JSONDecoder().decode(Nomination.self, from: Data("{\"targets\":[],\"submittedIn\":\"5\"}".utf8))
        XCTAssertEqual(try PoolInfoFixture.status(f.factory.buildStatus(poolInfo: f.pool(), era: 9, nomination: nomination)), "validatorsNotSelected")
    }

    func testOpenNominatedPoolShowsCurrentActiveEra() throws {
        let f = try PoolInfoFixture()
        let status = try f.factory.buildStatus(poolInfo: f.pool(), era: 9, nomination: PoolMainModelFixture().nomination())
        XCTAssertEqual(PoolInfoFixture.status(status), "active:9")
    }

    func testBlockedPoolIsInactiveEvenWithNomination() throws {
        let f = try PoolInfoFixture()
        let status = try f.factory.buildStatus(
            poolInfo: f.pool(state: "Blocked"),
            era: 9,
            nomination: PoolMainModelFixture().nomination()
        )
        XCTAssertEqual(PoolInfoFixture.status(status), "inactive:9")
    }

    func testDestroyingPoolIsInactiveAtCurrentEra() throws {
        let f = try PoolInfoFixture()
        let status = try f.factory.buildStatus(poolInfo: f.pool(state: "Destroying"), era: 10, nomination: nil)
        XCTAssertEqual(PoolInfoFixture.status(status), "inactive:10")
    }

    func testNonOpenPoolWithoutEraDoesNotInventEraZero() throws {
        let f = try PoolInfoFixture()
        for state in ["Blocked", "Destroying"] {
            let status = try f.factory.buildStatus(poolInfo: f.pool(state: state), era: nil, nomination: nil)
            XCTAssertEqual(PoolInfoFixture.status(status), "undefined", state)
        }
    }
}
