import Foundation
import XCTest
import SSFUtils
@testable import fearless

@MainActor
final class RemoteAccountContractTests: XCTestCase {
    func testCurrentRelaySubscriptionUsesRealEncodedAccountKeysAndPersistsAnUpdate() async throws {
        let fixture = try RemoteContractFixture(in: self)
        fixture.stashRepository.seed([try fixture.stash(fixture.account, controller: fixture.account)])
        fixture.makeAccount()
        try await fixture.startAccount(in: self)
        let expected = try [fearless.StorageCodingPath.nominators, .validatorPrefs, .payee].map { path in
            try RemoteContractMetadata.remote(path, account: fixture.account).toHex(includePrefix: true)
        }
        XCTAssertEqual(fixture.engine.requests.last?.keys, [expected])
        XCTAssertEqual(fixture.engine.requests.last?.method, RPCMethod.storageSubscribe)
        try await fixture.update(.nominators, value: "0x010203", in: self)
        XCTAssertEqual(fixture.repository.values, [ChainStorageItem(
            identifier: try fixture.local(.nominators), data: Data([1, 2, 3])
        )])
    }

    func testBaseAccountSubscriptionRoutesIndependentKeysWithoutWritingUnchangedKeys() async throws {
        let fixture = try RemoteContractFixture(in: self)
        fixture.stashRepository.seed([try fixture.stash(fixture.account, controller: fixture.account)])
        fixture.makeAccount(.base)
        try await fixture.startAccount(in: self)
        try await fixture.update(.validatorPrefs, value: "0x09", in: self)
        XCTAssertEqual(fixture.repository.values.first?.identifier, try fixture.local(.validatorPrefs))
        XCTAssertEqual(fixture.repository.values.first?.data, Data([9]))
        XCTAssertEqual(fixture.repository.writeCount, 1)
    }

    func testLegacyAccountSubscriptionEncodesHexKeysThroughTheLegacyRuntimeType() async throws {
        let fixture = try RemoteContractFixture(in: self, legacy: true)
        fixture.stashRepository.seed([try fixture.stash(fixture.account, controller: fixture.account)])
        fixture.makeAccount(.legacy)
        try await fixture.startAccount(in: self)
        XCTAssertEqual(
            fixture.engine.requests.last?.keys.first?.first,
            try RemoteContractMetadata.remote(.nominators, account: fixture.account).toHex(includePrefix: true)
        )
        try await fixture.update(.validatorPrefs, value: "0x02", in: self)
        XCTAssertEqual(fixture.repository.values.first?.data, Data([2]))
    }

    func testRemoteNullDeletesOnlyTheMatchingPersistedAccountRecord() async throws {
        let fixture = try RemoteContractFixture(in: self)
        fixture.stashRepository.seed([try fixture.stash(fixture.account, controller: fixture.account)])
        fixture.makeAccount()
        try await fixture.startAccount(in: self)
        let retained = ChainStorageItem(identifier: "unrelated-chain-key", data: Data([8]))
        let matching = ChainStorageItem(identifier: try fixture.local(.nominators), data: Data([1]))
        fixture.repository.seed([retained, matching])
        try await fixture.update(.nominators, value: nil, in: self)
        XCTAssertEqual(fixture.repository.values, [retained])
    }

    func testMalformedRemoteValueDoesNotDeleteAPreviouslyValidPersistedRecord() async throws {
        let fixture = try RemoteContractFixture(in: self)
        fixture.stashRepository.seed([try fixture.stash(fixture.account, controller: fixture.account)])
        fixture.makeAccount()
        try await fixture.startAccount(in: self)
        let cached = ChainStorageItem(identifier: try fixture.local(.nominators), data: Data([7]))
        fixture.repository.seed([cached])
        try await fixture.update(.nominators, value: "not-hex", in: self)
        XCTAssertEqual(fixture.repository.values, [cached])
    }

    func testUnrelatedAndMalformedKeysAreIgnoredWithoutCreatingStorageOperations() async throws {
        let fixture = try RemoteContractFixture(in: self)
        fixture.stashRepository.seed([try fixture.stash(fixture.account, controller: fixture.account)])
        fixture.makeAccount()
        try await fixture.startAccount(in: self)
        let count = fixture.queue.batches.count
        try fixture.engine.emit(
            [["0xff", "0x01"], ["not-hex", "0x01"], [nil, "0x01"], ["0x01"]],
            to: fixture.latestId()
        )
        XCTAssertEqual(fixture.queue.batches.count, count)
        XCTAssertTrue(fixture.repository.values.isEmpty)
    }

    func testMissingRuntimeLogsFailureWithoutAttemptingNetworkSubscription() throws {
        let fixture = try RemoteContractFixture(in: self)
        fixture.registry.hasRuntime = false
        fixture.stashRepository.seed([try fixture.stash(fixture.account, controller: fixture.account)])
        fixture.makeAccount()
        fixture.accountSubscription?.resolveKeysAndSubscribe()
        XCTAssertEqual(fixture.logger.errors.count, 1)
        XCTAssertTrue(fixture.engine.requests.isEmpty)
        XCTAssertTrue(fixture.queue.batches.isEmpty)
    }

    func testRuntimeFailureStopsTheGraphAndCanBeRetriedWithAWorkingCoder() async throws {
        let fixture = try RemoteContractFixture(in: self)
        fixture.runtime.failure = RemoteContractError.runtime
        fixture.stashRepository.seed([try fixture.stash(fixture.account, controller: fixture.account)])
        fixture.makeAccount()
        try await fixture.startAccount(in: self)
        XCTAssertTrue(fixture.engine.requests.isEmpty)
        XCTAssertFalse(fixture.logger.errors.isEmpty)
        fixture.runtime.failure = nil
        try await fixture.startAccount(in: self)
        XCTAssertEqual(fixture.engine.requests.count, 1)
    }

    func testMissingMetadataEntryDoesNotStartAPartialSubscription() async throws {
        let fixture = try RemoteContractFixture(in: self, omit: .validatorPrefs)
        fixture.stashRepository.seed([try fixture.stash(fixture.account, controller: fixture.account)])
        fixture.makeAccount()
        try await fixture.startAccount(in: self)
        XCTAssertTrue(fixture.engine.requests.isEmpty)
        XCTAssertFalse(fixture.logger.errors.isEmpty)
    }

    func testMissingConnectionAndThrownSubscribeErrorLeaveNoChildHandlers() async throws {
        let fixture = try RemoteContractFixture(in: self)
        fixture.registry.hasConnection = false
        fixture.stashRepository.seed([try fixture.stash(fixture.account, controller: fixture.account)])
        fixture.makeAccount()
        try await fixture.startAccount(in: self)
        XCTAssertTrue(fixture.childFactory.keys.isEmpty)
        fixture.registry.hasConnection = true
        fixture.engine.subscribeError = RemoteContractError.subscription
        try await fixture.startAccount(in: self)
        XCTAssertTrue(fixture.childFactory.keys.isEmpty)
        XCTAssertTrue(fixture.engine.activeIds.isEmpty)
        XCTAssertEqual(fixture.logger.errors.count, 2)
    }

    func testUnsubscribeCancelsTheOwnedIdentifierAndIgnoresAnAlreadyQueuedUpdate() async throws {
        let fixture = try RemoteContractFixture(in: self)
        fixture.stashRepository.seed([try fixture.stash(fixture.account, controller: fixture.account)])
        fixture.makeAccount()
        try await fixture.startAccount(in: self)
        let identifier = try fixture.latestId()
        fixture.accountSubscription?.unsubscribeRemote()
        let count = fixture.queue.batches.count
        let key = try RemoteContractMetadata.remote(.nominators, account: fixture.account)
            .toHex(includePrefix: true)
        try fixture.engine.emit([[key, "0x01"]], to: identifier)
        XCTAssertEqual(fixture.engine.cancellations, [identifier])
        XCTAssertEqual(fixture.queue.batches.count, count)
        XCTAssertTrue(fixture.repository.values.isEmpty)
        XCTAssertEqual(fixture.logger.warnings.count, 1)
    }

    func testUnsubscribeBeforeKeyEncodingCompletesPreventsALateRemoteSubscription() async throws {
        let fixture = try RemoteContractFixture(in: self)
        fixture.runtime.holdNext = true
        fixture.stashRepository.seed([try fixture.stash(fixture.account, controller: fixture.account)])
        fixture.makeAccount()
        fixture.accountSubscription?.resolveKeysAndSubscribe()
        let batch = try XCTUnwrap(fixture.queue.batches.last)
        fixture.accountSubscription?.unsubscribeRemote()
        fixture.runtime.releaseGates()
        await fulfillment(of: [batch.finished], timeout: 3)
        XCTAssertTrue(fixture.engine.activeIds.isEmpty)
        XCTAssertTrue(fixture.engine.requests.isEmpty)
    }

    func testRepeatedResolveReplacesAndCancelsThePreviousRemoteSubscription() async throws {
        let fixture = try RemoteContractFixture(in: self)
        fixture.stashRepository.seed([try fixture.stash(fixture.account, controller: fixture.account)])
        fixture.makeAccount()
        try await fixture.startAccount(in: self)
        let old = try fixture.latestId()
        try await fixture.startAccount(in: self)
        let current = try fixture.latestId()
        XCTAssertNotEqual(old, current)
        XCTAssertEqual(fixture.engine.activeIds, [current])
        XCTAssertEqual(fixture.engine.cancellations, [old])
    }

    func testUnsubscribeCancelsOnTheOriginalEngineAfterRegistryConnectionReplacement() async throws {
        let fixture = try RemoteContractFixture(in: self)
        fixture.stashRepository.seed([try fixture.stash(fixture.account, controller: fixture.account)])
        fixture.makeAccount()
        try await fixture.startAccount(in: self)
        let identifier = try fixture.latestId()
        let original = fixture.replaceConnection()
        fixture.accountSubscription?.unsubscribeRemote()
        XCTAssertEqual(original.cancellations, [identifier])
        XCTAssertTrue(fixture.engine.cancellations.isEmpty)
    }

    func testReleasedAccountOwnerCancelsRemoteSubscriptionAndQueuedCallbackCannotWrite() async throws {
        let fixture = try RemoteContractFixture(in: self)
        fixture.stashRepository.seed([try fixture.stash(fixture.account, controller: fixture.account)])
        fixture.makeAccount()
        try await fixture.startAccount(in: self)
        let identifier = try fixture.latestId()
        weak var owner = fixture.accountSubscription
        fixture.accountSubscription = nil
        XCTAssertNil(owner)
        XCTAssertEqual(fixture.engine.cancellations, [identifier])
        let key = try RemoteContractMetadata.remote(.nominators, account: fixture.account)
            .toHex(includePrefix: true)
        try fixture.engine.emit([[key, "0x01"]], to: identifier)
        XCTAssertTrue(fixture.repository.values.isEmpty)
    }

    func testStorageReadFailurePreservesCachedValueAndTheNextRemoteUpdateCanRecover() async throws {
        let fixture = try RemoteContractFixture(in: self)
        fixture.stashRepository.seed([try fixture.stash(fixture.account, controller: fixture.account)])
        fixture.makeAccount()
        try await fixture.startAccount(in: self)
        let cached = ChainStorageItem(identifier: try fixture.local(.nominators), data: Data([1]))
        fixture.repository.seed([cached])
        fixture.repository.readError = RemoteContractError.read
        try await fixture.update(.nominators, value: "0x02", in: self)
        XCTAssertEqual(fixture.repository.values, [cached])
        fixture.repository.readError = nil
        try await fixture.update(.nominators, value: "0x02", in: self)
        XCTAssertEqual(fixture.repository.values.first?.data, Data([2]))
    }

    func testStorageWriteFailureDoesNotAdvanceCacheAndAnIdenticalRemoteRetryIsPersisted() async throws {
        let fixture = try RemoteContractFixture(in: self)
        fixture.stashRepository.seed([try fixture.stash(fixture.account, controller: fixture.account)])
        fixture.makeAccount()
        try await fixture.startAccount(in: self)
        let cached = ChainStorageItem(identifier: try fixture.local(.nominators), data: Data([1]))
        fixture.repository.seed([cached])
        fixture.repository.writeError = RemoteContractError.write
        try await fixture.update(.nominators, value: "0x02", in: self)
        XCTAssertEqual(fixture.repository.values, [cached])
        XCTAssertEqual(fixture.repository.writeCount, 0)
        fixture.repository.writeError = nil
        try await fixture.update(.nominators, value: "0x02", in: self)
        XCTAssertEqual(fixture.repository.values.first?.data, Data([2]))
        XCTAssertEqual(fixture.repository.writeCount, 1)
    }

    func testOldAccountCallbackCannotWriteAfterReplacementReusesTheSameKeys() async throws {
        for version in [RemoteContractFixture.Version.base, .legacy, .current] {
            let fixture = try RemoteContractFixture(in: self, legacy: version == .legacy)
            fixture.stashRepository.seed([try fixture.stash(fixture.account, controller: fixture.account)])
            fixture.makeAccount(version)
            try await fixture.startAccount(in: self)
            let old = try fixture.latestId()
            try await fixture.startAccount(in: self)
            let current = try fixture.latestId()
            let batches = fixture.queue.batches.count
            try await fixture.update(.nominators, value: "0x09", in: self, id: old)
            XCTAssertEqual(fixture.queue.batches.count, batches)
            XCTAssertTrue(fixture.repository.values.isEmpty)
            try await fixture.update(.nominators, value: "0x01", in: self, id: current)
            XCTAssertEqual(fixture.repository.values.first?.data, Data([1]))
            XCTAssertEqual(fixture.engine.activeIds, [current])
            XCTAssertEqual(fixture.engine.cancellations, [old])
        }
    }

    func testOlderHeldAccountEncodingCannotReplaceTheNewerSubscription() async throws {
        for version in [RemoteContractFixture.Version.base, .legacy, .current] {
            let fixture = try RemoteContractFixture(in: self, legacy: version == .legacy)
            fixture.stashRepository.seed([try fixture.stash(fixture.account, controller: fixture.account)])
            fixture.makeAccount(version)
            fixture.runtime.holdNext = true
            fixture.accountSubscription?.resolveKeysAndSubscribe()
            let held = try XCTUnwrap(fixture.queue.batches.last)
            try await fixture.startAccount(in: self)
            let current = try fixture.latestId()
            fixture.runtime.releaseGates()
            await fulfillment(of: [held.finished], timeout: 3)
            XCTAssertEqual(fixture.engine.requests.count, 1)
            XCTAssertEqual(fixture.engine.activeIds, [current])
            try await fixture.update(.nominators, value: "0x02", in: self, id: current)
            XCTAssertEqual(fixture.repository.values.first?.data, Data([2]))
        }
    }
}
