import Foundation
import XCTest
@testable import fearless

final class GovernanceCrowdloanLocksTests: LocksContractTestCase {
    func testGovernanceSelectsItsOwnLockRegardlessOfOtherLockOrder() async throws {
        let context = fixture()
        try await context.storage.set("Balances.Locks", json: [
            LocksContractFixture.lock("staking ", amount: "99999"),
            LocksContractFixture.lock("pyconvot", amount: "1234"),
            LocksContractFixture.lock("vesting ", amount: "88888")
        ])
        let value = try await context.service.fetchGovernanceLocks(for: LocksContractFixture.account)
        XCTAssertEqual(value, Decimal(string: "12.34"))
        let requests = await context.storage.requests
        let request = try XCTUnwrap(requests.first as? BalancesLocksRequest)
        context.assertRequestAccount(request.accountId)
        XCTAssertEqual(requests.count, 1)
    }

    func testUnrelatedLocksDoNotBecomeGovernanceLocks() async throws {
        let context = fixture()
        try await context.storage.set(
            "Balances.Locks",
            json: [LocksContractFixture.lock("staking ", amount: "900")]
        )
        let value = try await context.service.fetchGovernanceLocks(for: LocksContractFixture.account)
        XCTAssertEqual(value, 0)
    }

    func testMissingGovernanceStorageIsAnAuthoritativeZero() async throws {
        let context = fixture()
        let value = try await context.service.fetchGovernanceLocks(for: LocksContractFixture.account)
        XCTAssertEqual(value, 0)
    }

    func testNonUtilityAssetDoesNotQueryGovernance() async {
        let context = fixture(utility: false)
        do { _ = try await context.service.fetchGovernanceLocks(for: LocksContractFixture.account)
            XCTFail("Not a utility asset")
        } catch {
            guard case BalanceLocksFetchingError.noDataFound = error
            else { return XCTFail("Wrong error: \(error)") }
        }
        let requests = await context.storage.requests
        XCTAssertTrue(requests.isEmpty)
    }

    func testGovernanceStorageFailureIsNotAnUnlockedBalance() async {
        let context = fixture()
        await context.storage.fail("Balances.Locks")
        await expectStorageFailure {
            _ = try await context.service.fetchGovernanceLocks(for: LocksContractFixture.account)
        }
    }

    func testCrowdloanAddsContributionsForTheRequestedAccountExactly() async throws {
        let context = fixture()
        let decode: (String) throws -> CrowdloanContribution = { amount in
            let data = try JSONSerialization.data(withJSONObject: ["balance": amount, "memo": []])
            return try JSONDecoder().decode(CrowdloanContribution.self, from: data)
        }
        await context.crowdloan
            .set(.success([.fundIndex(1): try decode("1234"), .trieIndex(2): try decode("5678")]))
        let value = try await context.service.fetchCrowdloanLocks(for: LocksContractFixture.account)
        XCTAssertEqual(value, Decimal(string: "69.12"))
        let accounts = await context.crowdloan.accounts
        XCTAssertEqual(accounts, [LocksContractFixture.account])
        let requests = await context.storage.requests
        XCTAssertTrue(requests.isEmpty)
    }

    func testNoCrowdloanContributionsMeansZero() async throws {
        let context = fixture()
        let value = try await context.service.fetchCrowdloanLocks(for: LocksContractFixture.account)
        XCTAssertEqual(value, 0)
    }

    func testNonUtilityAssetDoesNotRequestCrowdloanContributions() async {
        let context = fixture(utility: false)
        do { _ = try await context.service.fetchCrowdloanLocks(for: LocksContractFixture.account)
            XCTFail("Not a utility asset")
        } catch {
            guard case BalanceLocksFetchingError.noDataFound = error
            else { return XCTFail("Wrong error: \(error)") }
        }
        let accounts = await context.crowdloan.accounts
        XCTAssertTrue(accounts.isEmpty)
    }

    func testFailedCrowdloanReadIsNotAnAuthoritativeZero() async {
        let context = fixture()
        await context.crowdloan.set(.failure(LocksProbeError.contribution))
        do { _ = try await context.service.fetchCrowdloanLocks(for: LocksContractFixture.account)
            XCTFail("Missing contribution error")
        } catch { XCTAssertEqual(error as? LocksProbeError, .contribution) }
    }
}
