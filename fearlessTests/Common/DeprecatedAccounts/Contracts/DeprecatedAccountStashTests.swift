import Foundation
import XCTest
@testable import fearless

@MainActor
final class DeprecatedAccountStashTests: XCTestCase {
    func testUnknownForeignStashReturnsItsAddressForTheImportPrompt() async throws {
        let fixture = try DeprecatedAccountFixture(in: self)
        let stash = DeprecatedAccountFixture.account(2)
        try fixture.ledger(stash)
        let result = try await fixture.result()
        guard case let .stash(address) = result else { return XCTFail("Expected missing stash warning") }
        XCTAssertEqual(address, try fixture.address(stash))
        XCTAssertEqual(fixture.wallets.fetchAllCount, 1)
    }

    func testSavedStashWalletBecomesTheControllerMigrationTarget() async throws {
        let fixture = try DeprecatedAccountFixture(in: self)
        let stashWallet = DeprecatedAccountFixture.wallet(2)
        try fixture.wallets.replace([stashWallet])
        try fixture.ledger(DeprecatedAccountFixture.account(2))
        let result = try await fixture.result()
        guard case let .controller(issue) = result else { return XCTFail("Expected action for already saved stash") }
        XCTAssertEqual(issue.wallet.metaId, stashWallet.metaId)
        XCTAssertEqual(issue.chainAsset.chain.chainId, fixture.chain.chainId)
        XCTAssertEqual(issue.address, try fixture.address(DeprecatedAccountFixture.account(2)))
    }

    func testUnrelatedSavedWalletIsNotSelectedForTheForeignStash() async throws {
        let fixture = try DeprecatedAccountFixture(in: self)
        try fixture.wallets.replace([DeprecatedAccountFixture.wallet(3)])
        let stash = DeprecatedAccountFixture.account(2)
        try fixture.ledger(stash)
        let result = try await fixture.result()
        guard case let .stash(address) = result else { return XCTFail("Unrelated wallet must not hide missing stash") }
        XCTAssertEqual(address, try fixture.address(stash))
    }

    func testAddingTheStashWalletChangesTheNextScanToAMigrationAction() async throws {
        let fixture = try DeprecatedAccountFixture(in: self)
        let wallet = DeprecatedAccountFixture.wallet(2)
        try fixture.ledger(DeprecatedAccountFixture.account(2))
        let before = try await fixture.result()
        guard case .stash = before else { return XCTFail("Expected import before wallet is saved") }
        try fixture.wallets.replace([wallet])
        let after = try await fixture.result()
        guard case let .controller(issue) = after else { return XCTFail("Next scan must use updated repository") }
        XCTAssertEqual(issue.wallet.metaId, wallet.metaId)
        XCTAssertEqual(fixture.wallets.fetchAllCount, 2)
    }

    func testNullLedgerDoesNotReadTheWalletRepository() async throws {
        let fixture = try DeprecatedAccountFixture(in: self)
        try fixture.ledger(nil)
        let result = try await fixture.result()
        XCTAssertNil(result)
        XCTAssertEqual(fixture.wallets.fetchAllCount, 0)
    }

    func testStashItemsReturnThePersistedPairsWithoutDroppingEntries() async throws {
        let fixture = try DeprecatedAccountFixture(in: self)
        let first = StashItem(stash: "synthetic-stash-one", controller: "synthetic-controller-one")
        let second = StashItem(stash: "synthetic-stash-two", controller: "synthetic-controller-two")
        try fixture.stashes.replace([first, second])
        let items = try await fixture.subject.checkStashItems()
        XCTAssertEqual(items.sorted { $0.stash < $1.stash }, [first, second])
        XCTAssertEqual(fixture.stashes.fetchAllCount, 1)
        XCTAssertTrue(fixture.registry.requestedRuntimeChains.isEmpty)
    }

    func testStashItemReadsObserveRemovalOnTheNextCall() async throws {
        let fixture = try DeprecatedAccountFixture(in: self)
        try fixture.stashes.replace([StashItem(stash: "synthetic-stash", controller: "synthetic-controller")])
        let before = try await fixture.subject.checkStashItems()
        XCTAssertEqual(before.count, 1)
        try fixture.stashes.replace([])
        let after = try await fixture.subject.checkStashItems()
        XCTAssertTrue(after.isEmpty)
        XCTAssertEqual(fixture.stashes.fetchAllCount, 2)
    }

    func testStashRepositoryFailurePreservesItsErrorInsteadOfReturningAnEmptyList() async throws {
        let fixture = try DeprecatedAccountFixture(in: self)
        fixture.stashes.failure = DeprecatedAccountFailure.repository
        do {
            _ = try await fixture.subject.checkStashItems()
            XCTFail("Repository failure must not appear to be an empty stash list")
        } catch {
            XCTAssertEqual(error as? DeprecatedAccountFailure, .repository)
        }
    }

    func testFailedWalletLookupDoesNotTellTheUserTheirStashWalletIsMissing() async throws {
        let fixture = try DeprecatedAccountFixture(in: self)
        try fixture.wallets.replace([DeprecatedAccountFixture.wallet(2)])
        try fixture.ledger(DeprecatedAccountFixture.account(2))
        fixture.wallets.failure = DeprecatedAccountFailure.repository
        let issue = try? await fixture.result()
        XCTAssertNil(issue, "An unreadable wallet repository is not evidence that the user must import their stash")
        XCTAssertEqual(fixture.wallets.fetchAllCount, 1)
        XCTAssertEqual(fixture.storage.requestedPaths.map(\.itemName), ["Bonded", "Ledger"])
    }

    func testFailedWalletLookupPreservesTheOriginalRepositoryError() async throws {
        let fixture = try DeprecatedAccountFixture(in: self)
        try fixture.ledger(DeprecatedAccountFixture.account(2))
        fixture.wallets.failure = DeprecatedAccountFailure.repository
        do {
            _ = try await fixture.result()
            XCTFail("A repository failure must not become a missing stash warning")
        } catch {
            XCTAssertEqual(error as? DeprecatedAccountFailure, .repository)
        }
        XCTAssertEqual(fixture.wallets.fetchAllCount, 1)
    }
}
