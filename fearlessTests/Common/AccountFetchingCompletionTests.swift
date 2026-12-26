@testable import fearless
import SSFModels
import XCTest

final class AccountFetchingCompletionTests: XCTestCase {
    func testSingleRepositoryFailureCompletesWithUnavailableBalance() throws {
        let fixture = try AccountFetchingFixture()
        let asset = try XCTUnwrap(AccountFetchingFixture.assets(types: [.normal]).first)
        fixture.repository.failure = fixture.error
        let done = expectation(description: "failed fetch completes")
        fixture.service.fetch(for: asset, accountId: try fixture.account(for: asset)) { received, info in
            XCTAssertEqual(received, asset)
            XCTAssertNil(info)
            done.fulfill()
        }
        wait(for: [done], timeout: 1)
    }

    func testBulkRepositoryFailureStillCompletes() throws {
        let fixture = try AccountFetchingFixture()
        let assets = AccountFetchingFixture.assets(types: [.normal, .ormlAsset])
        fixture.repository.failure = fixture.error
        let done = expectation(description: "bulk failure completes")
        fixture.service.fetch(for: assets, wallet: fixture.wallet) { _ in done.fulfill() }
        wait(for: [done], timeout: 1)
    }

    func testUnknownAssetTypeCompletesInsteadOfLeavingCallerPending() throws {
        let fixture = try AccountFetchingFixture()
        let asset = try XCTUnwrap(AccountFetchingFixture.assets(types: [nil]).first)
        try fixture.put(asset, json: fixture.normal)
        let done = expectation(description: "unsupported type completes")
        fixture.service.fetch(for: asset, accountId: try fixture.account(for: asset)) { received, info in
            XCTAssertEqual(received, asset)
            XCTAssertNil(info)
            done.fulfill()
        }
        wait(for: [done], timeout: 1)
    }

    func testEmptyBulkFetchCompletesWithEmptyResult() throws {
        let fixture = try AccountFetchingFixture()
        let done = expectation(description: "empty batch completes")
        fixture.service.fetch(for: [], wallet: fixture.wallet) { result in
            XCTAssertTrue(result.isEmpty)
            done.fulfill()
        }
        wait(for: [done], timeout: 1)
    }

    func testEquilibriumSingleFetchCompletesExactlyOnceForRequestedAsset() throws {
        let fixture = try AccountFetchingFixture()
        let assets = AccountFetchingFixture.assets(types: [.equilibrium, .equilibrium])
        let requested = try XCTUnwrap(assets.first)
        try fixture.put(requested, json: fixture.equilibrium)
        let done = expectation(description: "requested balance")
        done.assertForOverFulfill = false
        var received: [(ChainAsset, AccountInfo?)] = []
        fixture.service.fetch(for: requested, accountId: try fixture.account(for: requested)) { asset, info in
            received.append((asset, info))
            if received.count == 1 {
                done.fulfill()
            }
        }
        wait(for: [done], timeout: 1)
        XCTAssertEqual(received.map { $0.0 }, [requested])
        XCTAssertEqual(received.first(where: { $0.0 == requested })?.1?.data.free, 1000)
    }
}
