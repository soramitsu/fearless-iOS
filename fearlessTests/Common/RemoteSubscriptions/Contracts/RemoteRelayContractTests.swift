import Foundation
import RobinHood
import SSFUtils
import XCTest
@testable import fearless

@MainActor
final class RemoteRelayContractTests: XCTestCase {
    func testLocalStashSnapshotBuildsControllerAndStashKeysForAnUnrelatedSelectedAccount() async throws {
        let fixture = try RemoteContractFixture(in: self)
        let stash = Data(repeating: 2, count: 32)
        let controller = Data(repeating: 3, count: 32)
        fixture.stashRepository.seed([try fixture.stash(stash, controller: controller)])
        fixture.makeAccount(staking: .relaychain)
        try await fixture.startAccount(in: self)
        let requests: [(fearless.StorageCodingPath, Data)] = [
            (.controller, stash), (.account, stash), (.stakingLedger, controller), (.account, controller),
            (.nominators, stash), (.validatorPrefs, stash), (.payee, stash)
        ]
        XCTAssertEqual(fixture.engine.requests.last?.keys, [try requests.map {
            try RemoteContractMetadata.remote($0.0, account: $0.1).toHex(includePrefix: true)
        }])
        try await fixture.update(.stakingLedger, value: "0x03", in: self, account: controller)
        let expectedKey = try fixture.local(.stakingLedger, account: controller)
        XCTAssertEqual(fixture.repository.values.first?.identifier, expectedKey)
    }

    func testSelectedStashSkipsRedundantOwnBalanceAndControllerSubscriptions() async throws {
        let fixture = try RemoteContractFixture(in: self)
        let controller = Data(repeating: 3, count: 32)
        fixture.stashRepository.seed([try fixture.stash(fixture.account, controller: controller)])
        fixture.makeAccount(.base, staking: .relaychain)
        try await fixture.startAccount(in: self)
        XCTAssertEqual(fixture.childFactory.keys.count, 5)
        let keys = try XCTUnwrap(fixture.engine.requests.last?.keys.first)
        XCTAssertFalse(keys.contains(try RemoteContractMetadata.remote(.account, account: fixture.account)
                .toHex(includePrefix: true)))
        XCTAssertTrue(keys.contains(try RemoteContractMetadata.remote(.stakingLedger, account: controller)
                .toHex(includePrefix: true)))
    }

    func testLegacySelectedControllerSkipsItsOwnLedgerAndBalanceKeys() async throws {
        let fixture = try RemoteContractFixture(in: self, legacy: true)
        let stash = Data(repeating: 2, count: 32)
        fixture.stashRepository.seed([try fixture.stash(stash, controller: fixture.account)])
        fixture.makeAccount(.legacy, staking: .relaychain)
        try await fixture.startAccount(in: self)
        XCTAssertEqual(fixture.childFactory.keys.count, 5)
        let keys = try XCTUnwrap(fixture.engine.requests.last?.keys.first)
        XCTAssertFalse(keys.contains(try RemoteContractMetadata.remote(.stakingLedger, account: fixture.account)
                .toHex(includePrefix: true)))
        try await fixture.update(.payee, value: "0x04", in: self, account: stash)
        XCTAssertEqual(fixture.repository.values.first?.data, Data([4]))
    }

    func testLocalStashReplacementCancelsOldSubscriptionAndPersistsOnlyNewStashUpdates() async throws {
        let fixture = try RemoteContractFixture(in: self)
        let first = try fixture.stash(fixture.account, controller: fixture.account)
        fixture.stashRepository.seed([first])
        fixture.makeAccount(staking: .relaychain)
        try await fixture.startAccount(in: self)
        let old = try fixture.latestId()
        let replacement = Data(repeating: 4, count: 32)
        let item = try fixture.stash(replacement, controller: fixture.account)
        try await fixture.performBatch(in: self) { fixture.observable.emit([.update(newItem: item)]) }
        XCTAssertEqual(fixture.engine.cancellations, [old])
        XCTAssertEqual(fixture.engine.activeIds, [try fixture.latestId()])
        try await fixture.update(.nominators, value: "0x05", in: self, account: replacement)
        let expectedKey = try fixture.local(.nominators, account: replacement)
        XCTAssertEqual(fixture.repository.values.first?.identifier, expectedKey)
    }

    func testLocalStashDeletionCancelsRemoteWorkWithoutSubscribingAgain() async throws {
        let fixture = try RemoteContractFixture(in: self)
        let item = try fixture.stash(fixture.account, controller: fixture.account)
        fixture.stashRepository.seed([item])
        fixture.makeAccount(staking: .relaychain)
        try await fixture.startAccount(in: self)
        let cancelled = expectation(description: "Local deletion cancelled its remote subscription")
        fixture.engine.onCancel = { cancelled.fulfill() }
        fixture.observable.emit([.delete(deletedIdentifier: item.identifier)])
        await fulfillment(of: [cancelled], timeout: 3)
        fixture.engine.onCancel = nil
        XCTAssertTrue(fixture.engine.activeIds.isEmpty)
        XCTAssertEqual(fixture.engine.requests.count, 1)
    }

    func testMalformedLocalStashAddressLogsFailureWithoutRemoteRegistration() async throws {
        let fixture = try RemoteContractFixture(in: self)
        fixture.stashRepository.seed([StashItem(stash: "invalid-address", controller: "invalid-address")])
        fixture.makeAccount(staking: .relaychain)
        let handled = expectation(description: "Real provider delivered invalid stash to the subscription")
        fixture.logger.onError = { handled.fulfill() }
        fixture.accountSubscription?.resolveKeysAndSubscribe()
        await fulfillment(of: [handled], timeout: 3)
        XCTAssertTrue(fixture.engine.requests.isEmpty)
    }

    func testLocalRepositoryFailureLogsAndASecondPublicResolveCanRecover() async throws {
        let fixture = try RemoteContractFixture(in: self)
        fixture.stashRepository.readError = RemoteContractError.read
        fixture.makeAccount(staking: .relaychain)
        let handled = expectation(description: "Real streamable provider delivered its repository failure")
        fixture.logger.onError = { handled.fulfill() }
        fixture.accountSubscription?.resolveKeysAndSubscribe()
        await fulfillment(of: [handled], timeout: 3)
        fixture.logger.onError = nil
        XCTAssertTrue(fixture.engine.requests.isEmpty)
        fixture.stashRepository.readError = nil
        fixture.stashRepository.seed([try fixture.stash(fixture.account, controller: fixture.account)])
        try await fixture.startAccount(in: self)
        XCTAssertEqual(fixture.engine.requests.count, 1)
        XCTAssertEqual(fixture.childFactory.keys.count, 3)
    }
}
