import Foundation
import XCTest
@testable import fearless

final class AssetLocksReadContractTests: LocksContractTestCase {
    func testLiquidAssetHasNoLockedFrozenOrBlockedBalance() async throws {
        let context = fixture(utility: false)
        try await context.accountInfo(status: "Liquid")
        let locked = try await context.service.fetchAssetLocks(
            for: LocksContractFixture.account,
            currencyId: LocksContractFixture.currency
        )
        let frozen = try await context.service.fetchAssetFrozen(
            for: LocksContractFixture.account,
            currencyId: LocksContractFixture.currency
        )
        let blocked = try await context.service.fetchAssetBlocked(
            for: LocksContractFixture.account,
            currencyId: LocksContractFixture.currency
        )
        XCTAssertEqual(locked, 0)
        XCTAssertEqual(frozen, 0)
        XCTAssertEqual(blocked, 0)
    }

    func testFrozenAssetLocksItsWholeBalanceUnderTheExactCurrencyAndAccount() async throws {
        let context = fixture(utility: false)
        try await context.accountInfo(status: "Frozen")
        let locked = try await context.service.fetchAssetLocks(
            for: LocksContractFixture.account,
            currencyId: LocksContractFixture.currency
        )
        let frozen = try await context.service.fetchAssetFrozen(
            for: LocksContractFixture.account,
            currencyId: LocksContractFixture.currency
        )
        let blocked = try await context.service.fetchAssetBlocked(
            for: LocksContractFixture.account,
            currencyId: LocksContractFixture.currency
        )
        XCTAssertEqual(locked, Decimal(string: "123.45"))
        XCTAssertEqual(frozen, locked)
        XCTAssertEqual(blocked, 0)
        let requests = await context.storage.requests
        XCTAssertEqual(requests.count, 3)
        for request in requests {
            let asset = try XCTUnwrap(request as? AssetsAccountRequest)
            XCTAssertEqual(asset.currencyId, LocksContractFixture.currency)
            context.assertRequestAccount(asset.accountId)
        }
    }

    func testBlockedAssetIsLockedAndBlockedButNotFrozen() async throws {
        let context = fixture(utility: false)
        try await context.accountInfo(status: "Blocked", amount: "789")
        let locked = try await context.service.fetchAssetLocks(
            for: LocksContractFixture.account,
            currencyId: LocksContractFixture.currency
        )
        let frozen = try await context.service.fetchAssetFrozen(
            for: LocksContractFixture.account,
            currencyId: LocksContractFixture.currency
        )
        let blocked = try await context.service.fetchAssetBlocked(
            for: LocksContractFixture.account,
            currencyId: LocksContractFixture.currency
        )
        XCTAssertEqual(locked, Decimal(string: "7.89"))
        XCTAssertEqual(frozen, 0)
        XCTAssertEqual(blocked, locked)
    }

    func testAbsentAssetAccountIsAuthoritativelyUnlocked() async throws {
        let context = fixture(utility: false)
        let locked = try await context.service.fetchAssetLocks(
            for: LocksContractFixture.account,
            currencyId: LocksContractFixture.currency
        )
        let frozen = try await context.service.fetchAssetFrozen(
            for: LocksContractFixture.account,
            currencyId: LocksContractFixture.currency
        )
        let blocked = try await context.service.fetchAssetBlocked(
            for: LocksContractFixture.account,
            currencyId: LocksContractFixture.currency
        )
        XCTAssertEqual(locked, 0)
        XCTAssertEqual(frozen, 0)
        XCTAssertEqual(blocked, 0)
    }

    func testMissingCurrencyDoesNotReadAnyAssetAccount() async throws {
        let context = fixture(utility: false)
        let locked = try await context.service.fetchAssetLocks(for: LocksContractFixture.account, currencyId: nil)
        let frozen = try await context.service.fetchAssetFrozen(for: LocksContractFixture.account, currencyId: nil)
        let blocked = try await context.service.fetchAssetBlocked(
            for: LocksContractFixture.account,
            currencyId: nil
        )
        XCTAssertEqual(locked, 0)
        XCTAssertEqual(frozen, 0)
        XCTAssertEqual(blocked, 0)
        let requests = await context.storage.requests
        XCTAssertTrue(requests.isEmpty)
    }

    func testFailedLockedBalanceReadRemainsAnError() async {
        let context = fixture()
        await context.storage.fail("Assets.Account")
        await expectStorageFailure {
            _ = try await context.service.fetchAssetLocks(
                for: LocksContractFixture.account,
                currencyId: LocksContractFixture.currency
            )
        }
    }

    func testFailedFrozenBalanceReadRemainsAnError() async {
        let context = fixture()
        await context.storage.fail("Assets.Account")
        await expectStorageFailure {
            _ = try await context.service.fetchAssetFrozen(
                for: LocksContractFixture.account,
                currencyId: LocksContractFixture.currency
            )
        }
    }

    func testFailedBlockedBalanceReadRemainsAnError() async {
        let context = fixture()
        await context.storage.fail("Assets.Account")
        await expectStorageFailure {
            _ = try await context.service.fetchAssetBlocked(
                for: LocksContractFixture.account,
                currencyId: LocksContractFixture.currency
            )
        }
    }

    func testMalformedAssetStatusDoesNotSilentlyUnlockTheAccount() async throws {
        let context = fixture()
        try await context.accountInfo(status: "UnknownRuntimeStatus")
        do {
            _ = try await context.service.fetchAssetLocks(
                for: LocksContractFixture.account,
                currencyId: LocksContractFixture.currency
            )
            XCTFail("Invalid runtime data must remain a failed read")
        } catch { XCTAssertTrue(error is DecodingError) }
    }
}
