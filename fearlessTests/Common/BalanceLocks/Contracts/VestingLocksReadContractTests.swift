import Foundation
import XCTest
@testable import fearless

final class VestingLocksReadContractTests: LocksContractTestCase {
    func testNativeVestingUsesItsOwnLockAndPrecision() async throws {
        let context = fixture()
        try await context.storage.set("Balances.Locks", json: [
            LocksContractFixture.lock("pyconvot", amount: "9000"),
            LocksContractFixture.lock("vesting ", amount: "1234")
        ])
        let result = try await context.service.fetchVestingLocks(
            for: LocksContractFixture.account,
            currencyId: nil
        )
        XCTAssertEqual(result, Decimal(string: "12.34"))
        let requests = await context.storage.requests
        XCTAssertEqual(requests.count, 1)
        let request = try XCTUnwrap(requests.first as? BalancesLocksRequest)
        context.assertRequestAccount(request.accountId)
    }

    func testNativeVestingRecognizesCapitalizedRuntimeLockId() async throws {
        let context = fixture()
        try await context.storage.set(
            "Balances.Locks",
            json: [LocksContractFixture.lock("VESTING ", amount: "250")]
        )
        let result = try await context.service.fetchVestingLocks(
            for: LocksContractFixture.account,
            currencyId: nil
        )
        XCTAssertEqual(result, Decimal(string: "2.5"))
    }

    func testUnrelatedNativeLocksDoNotBecomeVesting() async throws {
        let context = fixture()
        try await context.storage.set(
            "Balances.Locks",
            json: [LocksContractFixture.lock("staking ", amount: "999")]
        )
        let result = try await context.service.fetchVestingLocks(
            for: LocksContractFixture.account,
            currencyId: nil
        )
        XCTAssertEqual(result, 0)
    }

    func testTokenVestingUsesTheRequestedCurrencyAndAccount() async throws {
        let context = fixture(utility: false)
        try await context.storage.set(
            "Tokens.Locks",
            json: [LocksContractFixture.lock("vesting ", amount: "700", token: true)]
        )
        let result = try await context.service.fetchVestingLocks(
            for: LocksContractFixture.account,
            currencyId: LocksContractFixture.currency
        )
        XCTAssertEqual(result, 7)
        let requests = await context.storage.requests
        let request = try XCTUnwrap(requests.compactMap { $0 as? TokensLocksRequest }.first)
        XCTAssertEqual(request.currencyId, LocksContractFixture.currency)
        context.assertRequestAccount(request.accountId)
    }

    func testTokenVestingDoesNotAddTheUnrelatedNativeAssetVestingBalance() async throws {
        let context = fixture(utility: false)
        try await context.storage.set(
            "Balances.Locks",
            json: [LocksContractFixture.lock("vesting ", amount: "900")]
        )
        try await context.storage.set(
            "Tokens.Locks",
            json: [LocksContractFixture.lock("vesting ", amount: "300", token: true)]
        )
        let result = try await context.service.fetchVestingLocks(
            for: LocksContractFixture.account,
            currencyId: LocksContractFixture.currency
        )
        XCTAssertEqual(
            result,
            3,
            "Native coins and token77 are distinct units and must not be added in token77's lock display"
        )
    }

    func testNoVestingRowsMeansZero() async throws {
        let context = fixture()
        let result = try await context.service.fetchVestingLocks(
            for: LocksContractFixture.account,
            currencyId: nil
        )
        XCTAssertEqual(result, 0)
    }

    func testTotalLocksRetainsKnownVestingWhenStakingIsUnsupported() async throws {
        let context = fixture(staking: false)
        try await context.storage.set("Balances.Locks", json: [
            LocksContractFixture.lock("vesting ", amount: "300")
        ])
        let result = try await context.service.fetchTotalLocks(for: LocksContractFixture.account, currencyId: nil)
        XCTAssertEqual(result, 3)
        XCTAssertTrue(context.pools.requests.isEmpty)
        let accounts = await context.crowdloan.accounts
        XCTAssertEqual(accounts, [LocksContractFixture.account])
    }

    func testTokenVestingReadsOnlyTheRequestedTokenStorage() async throws {
        let context = fixture(utility: false)
        try await context.storage.set(
            "Tokens.Locks",
            json: [LocksContractFixture.lock("vesting ", amount: "300", token: true)]
        )
        await context.storage.fail("Balances.Locks")
        let result = try await context.service.fetchVestingLocks(
            for: LocksContractFixture.account,
            currencyId: LocksContractFixture.currency
        )
        XCTAssertEqual(result, 3)
        let requests = await context.storage.requests
        XCTAssertEqual(requests.count, 1)
        let request = try XCTUnwrap(requests.first as? TokensLocksRequest)
        XCTAssertEqual(request.currencyId, LocksContractFixture.currency)
        context.assertRequestAccount(request.accountId)
    }
}
