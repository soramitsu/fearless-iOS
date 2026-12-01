import Foundation
import XCTest
@testable import fearless

@MainActor
final class DeprecatedAccountControllerTests: XCTestCase {
    func testDifferentControllerReturnsSelectedWalletChainAndEncodedAddress() async throws {
        let fixture = try DeprecatedAccountFixture(in: self)
        let controller = DeprecatedAccountFixture.account(2)
        try fixture.controller(controller)
        let result = try await fixture.result()
        guard case let .controller(issue) = result else { return XCTFail("Expected controller migration warning") }
        XCTAssertEqual(issue.wallet.metaId, fixture.wallet.metaId)
        XCTAssertEqual(issue.chainAsset.chain.chainId, fixture.chain.chainId)
        XCTAssertEqual(issue.chainAsset.asset.id, "0")
        XCTAssertEqual(issue.address, try fixture.address(controller))
        XCTAssertEqual(fixture.storage.accountParameters, [DeprecatedAccountFixture.account(1)])
    }

    func testAbsentBondedAndLedgerRecordsDoNotInventAMigrationWarning() async throws {
        let fixture = try DeprecatedAccountFixture(in: self)
        let result = try await fixture.result()
        XCTAssertNil(result)
        XCTAssertEqual(fixture.storage.requestedPaths.map(\.itemName), ["Bonded", "Ledger"])
    }

    func testExplicitNullControllerDoesNotProduceAMigrationWarning() async throws {
        let fixture = try DeprecatedAccountFixture(in: self)
        try fixture.controller(nil)
        let result = try await fixture.result()
        XCTAssertNil(result)
    }

    func testControllerEqualToSelectedAccountIsAlreadyMigrated() async throws {
        let fixture = try DeprecatedAccountFixture(in: self)
        try fixture.controller(DeprecatedAccountFixture.account(1))
        let result = try await fixture.result()
        XCTAssertNil(result)
    }

    func testWalletWithoutASubstrateAccountDoesNotQueryStorage() async throws {
        let fixture = try DeprecatedAccountFixture(in: self)
        let result = try await fixture.result(wallet: DeprecatedAccountFixture.wallet(1, hasAccount: false))
        XCTAssertNil(result)
        XCTAssertTrue(fixture.storage.requestedPaths.isEmpty)
    }

    func testMissingConnectionCannotProduceAControllerWarning() async throws {
        let fixture = try DeprecatedAccountFixture(in: self)
        fixture.registry.hasConnection = false
        let result = try await fixture.result()
        XCTAssertNil(result)
        XCTAssertTrue(fixture.storage.requestedPaths.isEmpty)
    }

    func testLedgerOwnedBySelectedAccountDoesNotPromptToImportItself() async throws {
        let fixture = try DeprecatedAccountFixture(in: self)
        try fixture.ledger(DeprecatedAccountFixture.account(1))
        let result = try await fixture.result()
        XCTAssertNil(result)
        XCTAssertEqual(fixture.wallets.fetchAllCount, 0)
    }

    func testControllerMigrationTakesPriorityOverMissingForeignStash() async throws {
        let fixture = try DeprecatedAccountFixture(in: self)
        let controller = DeprecatedAccountFixture.account(2)
        try fixture.controller(controller)
        try fixture.ledger(DeprecatedAccountFixture.account(3))
        let result = try await fixture.result()
        guard case let .controller(issue) = result else { return XCTFail("Controller action must take priority") }
        XCTAssertEqual(issue.wallet.metaId, fixture.wallet.metaId)
        XCTAssertEqual(issue.address, try fixture.address(controller))
        XCTAssertEqual(fixture.wallets.fetchAllCount, 1)
    }

    func testFailedStorageReadsCannotTurnUnverifiedDataIntoAMigrationWarning() async throws {
        let fixture = try DeprecatedAccountFixture(in: self)
        try fixture.controller(DeprecatedAccountFixture.account(2))
        fixture.storage.failure = DeprecatedAccountFailure.storage
        let issue = try? await fixture.result()
        XCTAssertNil(issue)
        XCTAssertEqual(fixture.storage.requestedPaths.map(\.itemName), ["Bonded", "Ledger"])
        XCTAssertEqual(fixture.wallets.fetchAllCount, 0)
    }
}
