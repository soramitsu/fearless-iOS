import Foundation
import XCTest
@testable import fearless

final class StakingLocksReadContractTests: LocksContractTestCase {
    func testStakingSeparatesFutureAndMaturedUnbondingsAtTheExactEraBoundary() async throws {
        let context = fixture()
        try await context.ledger(unlocking: [
            ["era": "9", "value": "300"], ["era": "10", "value": "400"],
            ["era": "11", "value": "500"], ["era": "12", "value": "600"]
        ])
        try await context.era()
        let result = try await context.service.fetchStakingLocks(for: LocksContractFixture.account)
        assertLocks(result, staked: try XCTUnwrap(Decimal(string: "123.45")), unstaking: 11, redeemable: 7)
        let requests = await context.storage.requests
        let ledger = try XCTUnwrap(requests.compactMap { $0 as? StakingLedgerRequest }.first)
        context.assertRequestAccount(ledger.accountId)
        XCTAssertEqual(requests.count, 2)
    }

    func testMissingStakingLedgerIsAnAuthoritativeEmptyPosition() async throws {
        let context = fixture()
        try await context.era()
        let result = try await context.service.fetchStakingLocks(for: LocksContractFixture.account)
        assertLocks(result, staked: 0)
    }

    func testMissingEraDoesNotInventMaturedOrFutureAmounts() async throws {
        let context = fixture()
        try await context.ledger(unlocking: [["era": "10", "value": "900"]])
        let result = try await context.service.fetchStakingLocks(for: LocksContractFixture.account)
        assertLocks(result, staked: try XCTUnwrap(Decimal(string: "123.45")))
    }

    func testZeroPrecisionKeepsWholeStakingUnits() async throws {
        let context = fixture(precision: 0)
        try await context.ledger(active: "19")
        try await context.era()
        let result = try await context.service.fetchStakingLocks(for: LocksContractFixture.account)
        assertLocks(result, staked: 19)
    }

    func testStakingAmountsKeepEighteenDecimalPrecision() async throws {
        let context = fixture(precision: 18)
        try await context.ledger(active: "1234567890123456789")
        let result = try await context.service.fetchStakingLocks(for: LocksContractFixture.account)
        assertLocks(result, staked: try XCTUnwrap(Decimal(string: "1.234567890123456789")))
    }

    func testUnsupportedChainRejectsStakingWithoutStorageRequests() async {
        let context = fixture(staking: false)
        do { _ = try await context.service.fetchStakingLocks(for: LocksContractFixture.account)
            XCTFail("Unsupported staking")
        } catch {
            guard case BalanceLocksFetchingError.stakingNotFound = error
            else { return XCTFail("Wrong error: \(error)") }
        }
        let requests = await context.storage.requests
        XCTAssertTrue(requests.isEmpty)
    }

    func testStakingLedgerFailurePropagates() async {
        let context = fixture()
        await context.storage.fail("Staking.Ledger")
        await expectStorageFailure {
            _ = try await context.service.fetchStakingLocks(for: LocksContractFixture.account)
        }
    }

    func testStakingEraFailurePropagates() async {
        let context = fixture()
        await context.storage.fail("Staking.CurrentEra")
        await expectStorageFailure {
            _ = try await context.service.fetchStakingLocks(for: LocksContractFixture.account)
        }
    }

    func testFreshReadDoesNotReusePreviousStakingBalance() async throws {
        let context = fixture()
        try await context.ledger(active: "100")
        let first = try await context.service.fetchStakingLocks(for: LocksContractFixture.account)
        try await context.ledger(active: "700")
        let second = try await context.service.fetchStakingLocks(for: LocksContractFixture.account)
        XCTAssertEqual(first.staked, 1)
        XCTAssertEqual(second.staked, 7)
    }
}
