import Foundation
import SSFUtils
import XCTest
@testable import fearless

@MainActor
final class RemotePoolContractTests: XCTestCase {
    func testPoolInitializerSubscribesToEncodedMembershipKeyAndPersistsChanges() async throws {
        let fixture = try RemoteContractFixture(in: self)
        try await fixture.startPool(in: self)
        let expected = try RemoteContractMetadata.remote(.stakingPoolMembers, account: fixture.account)
            .toHex(includePrefix: true)
        XCTAssertEqual(fixture.engine.requests.last?.keys, [[expected]])
        try await fixture.update(.stakingPoolMembers, value: "0x0102", in: self)
        XCTAssertEqual(fixture.repository.values, [ChainStorageItem(
            identifier: try fixture.local(.stakingPoolMembers), data: Data([1, 2])
        )])
    }

    func testPoolRuntimeFailureCanRecoverThroughPublicResubscribe() async throws {
        let fixture = try RemoteContractFixture(in: self)
        fixture.runtime.failure = RemoteContractError.runtime
        try await fixture.startPool(in: self)
        XCTAssertTrue(fixture.engine.requests.isEmpty)
        fixture.runtime.failure = nil
        try await fixture.performBatch(in: self) { fixture.poolSubscription?.subscribeRemote() }
        XCTAssertEqual(fixture.engine.requests.count, 1)
    }

    func testRepeatedPoolSubscribeCancelsPriorIdentifierInsteadOfLeakingIt() async throws {
        let fixture = try RemoteContractFixture(in: self)
        try await fixture.startPool(in: self)
        let old = try fixture.latestId()
        try await fixture.performBatch(in: self) { fixture.poolSubscription?.subscribeRemote() }
        XCTAssertEqual(fixture.engine.cancellations, [old])
        XCTAssertEqual(fixture.engine.activeIds, [try fixture.latestId()])
    }

    func testPoolFailureCallbackLogsAndOwnerReleaseCancelsItsIdentifier() async throws {
        let fixture = try RemoteContractFixture(in: self)
        try await fixture.startPool(in: self)
        let identifier = try fixture.latestId()
        fixture.engine.fail(identifier, unsubscribed: true)
        XCTAssertEqual(fixture.logger.errors.count, 1)
        weak var owner = fixture.poolSubscription
        fixture.poolSubscription = nil
        XCTAssertNil(owner)
        XCTAssertEqual(fixture.engine.cancellations, [identifier])
    }

    func testPoolReleaseAfterConnectionReplacementCancelsItsOriginalTransport() async throws {
        let fixture = try RemoteContractFixture(in: self)
        try await fixture.startPool(in: self)
        let identifier = try fixture.latestId()
        let original = fixture.replaceConnection()
        weak var owner = fixture.poolSubscription
        fixture.poolSubscription = nil
        XCTAssertNil(owner)
        XCTAssertEqual(original.cancellations, [identifier])
        XCTAssertTrue(fixture.engine.cancellations.isEmpty)
    }

    func testOldPoolCallbackCannotWriteAfterReplacementAndCurrentUpdatesStillPersist() async throws {
        let fixture = try RemoteContractFixture(in: self)
        try await fixture.startPool(in: self)
        let old = try fixture.latestId()
        try await fixture.performBatch(in: self) { fixture.poolSubscription?.subscribeRemote() }
        let current = try fixture.latestId()
        let batches = fixture.queue.batches.count
        try await fixture.update(.stakingPoolMembers, value: "0x09", in: self, id: old)
        XCTAssertEqual(fixture.queue.batches.count, batches)
        XCTAssertTrue(fixture.repository.values.isEmpty)
        try await fixture.update(.stakingPoolMembers, value: "0x02", in: self, id: current)
        XCTAssertEqual(fixture.repository.values.first?.data, Data([2]))
    }

    func testOlderHeldPoolEncodingCannotReplaceTheNewerSubscription() async throws {
        let fixture = try RemoteContractFixture(in: self)
        try await fixture.startPool(in: self)
        let old = try fixture.latestId()
        fixture.runtime.holdNext = true
        fixture.poolSubscription?.subscribeRemote()
        let held = try XCTUnwrap(fixture.queue.batches.last)
        try await fixture.performBatch(in: self) { fixture.poolSubscription?.subscribeRemote() }
        let current = try fixture.latestId()
        fixture.runtime.releaseGates()
        await fulfillment(of: [held.finished], timeout: 3)
        XCTAssertEqual(fixture.engine.requests.count, 2)
        XCTAssertEqual(fixture.engine.activeIds, [current])
        XCTAssertEqual(fixture.engine.cancellations, [old])
        try await fixture.update(.stakingPoolMembers, value: "0x03", in: self, id: current)
        XCTAssertEqual(fixture.repository.values.first?.data, Data([3]))
    }
}
