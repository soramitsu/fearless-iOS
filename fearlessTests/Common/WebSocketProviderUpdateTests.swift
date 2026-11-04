import Foundation
import RobinHood
import XCTest
@testable import fearless

@MainActor
final class WebSocketProviderUpdateTests: XCTestCase {
    func testUnknownModelReturnsItsIdentityWithoutRuntimeLookup() async throws {
        let f = try WebSocketProviderFixture()
        f.make()
        await f.start(in: self)
        let before = f.runtime.fetchCount
        let value = try await f.value(in: self, id: "unrelated")
        XCTAssertEqual(value?.identifier, "unrelated")
        XCTAssertNil(value?.item)
        XCTAssertEqual(f.runtime.fetchCount, before)
    }

    func testWaitingOptionalStorageReturnsAnEmptyIdentifiedItem() async throws {
        let f = try WebSocketProviderFixture()
        f.make()
        await f.start(in: self)
        let value = try await f.value(in: self)
        XCTAssertEqual(value?.identifier, "current-block")
        XCTAssertNil(value?.item)
        XCTAssertEqual(f.trigger.notifications, 0)
    }

    func testFirstAbsentValueNotifiesAndRepeatedAbsenceDoesNot() async throws {
        let f = try WebSocketProviderFixture()
        f.make()
        await f.start(in: self)
        try f.engine.emit([["0xaabb", nil]])
        XCTAssertEqual(f.trigger.notifications, 1)
        try f.engine.emit([["0xaabb", nil]])
        XCTAssertEqual(f.trigger.notifications, 1)
        let value = try await f.value(in: self)
        XCTAssertNil(value?.item)
    }

    func testReceivedScaleValueDecodesThroughTheRuntime() async throws {
        let f = try WebSocketProviderFixture()
        f.make()
        await f.start(in: self)
        try f.engine.emit([["0xaabb", "0x07000000"]])
        let value = try await f.value(in: self)
        XCTAssertEqual(value?.item, "7")
        XCTAssertEqual(value?.identifier, "current-block")
    }

    func testIdenticalValuesDoNotTriggerRedundantSynchronization() async throws {
        let f = try WebSocketProviderFixture()
        f.make()
        await f.start(in: self)
        try f.engine.emit([["0xaabb", "0x07000000"]])
        try f.engine.emit([["0xaabb", "0x07000000"]])
        XCTAssertEqual(f.trigger.notifications, 1)
    }

    func testChangedValueReplacesTheDecodedResult() async throws {
        let f = try WebSocketProviderFixture()
        f.make()
        await f.start(in: self)
        try f.engine.emit([["0xaabb", "0x07000000"]])
        try f.engine.emit([["0xaabb", "0x08000000"]])
        let value = try await f.value(in: self)
        XCTAssertEqual(value?.item, "8")
        XCTAssertEqual(f.trigger.notifications, 2)
    }

    func testUnrelatedStorageKeyCannotOverwriteThePrimaryValue() async throws {
        let f = try WebSocketProviderFixture()
        f.make()
        await f.start(in: self)
        try f.engine.emit([["0xaabb", "0x07000000"]])
        try f.engine.emit([["0xccdd", "0x08000000"]])
        let value = try await f.value(in: self)
        XCTAssertEqual(value?.item, "7")
        XCTAssertEqual(f.trigger.notifications, 1)
    }

    func testFailureClearsValueAndIdenticalRecoveryTriggersAgain() async throws {
        let f = try WebSocketProviderFixture()
        f.make()
        await f.start(in: self)
        try f.engine.emit([["0xaabb", "0x07000000"]])
        f.engine.emitFailure()
        do {
            _ = try await f.value(in: self)
            XCTFail("Failed subscription must not return stale data")
        } catch {
            guard case RemoteContractError.subscription = error else { return XCTFail("Wrong error: \(error)") }
        }
        try f.engine.emit([["0xaabb", "0x07000000"]])
        let value = try await f.value(in: self)
        XCTAssertEqual(value?.item, "7")
        XCTAssertEqual(f.trigger.notifications, 3)
    }

    func testPageFetchReturnsOneItemWithTheConfiguredIdentity() async throws {
        let f = try WebSocketProviderFixture()
        f.make()
        await f.start(in: self)
        try f.engine.emit([["0xaabb", "0x09000000"]])
        let provider = try XCTUnwrap(f.source)
        let wrapper = provider.fetchOperation(page: 3)
        let done = expectation(description: "Page decode finished")
        wrapper.targetOperation.completionBlock = { done.fulfill() }
        f.queue.addOperations(wrapper.allOperations, waitUntilFinished: false)
        await fulfillment(of: [done], timeout: 3)
        let values = try wrapper.targetOperation.extractNoCancellableResultData()
        XCTAssertEqual(values, [ChainStorageDecodedItem(identifier: "current-block", item: "9")])
    }

    func testInvalidScaleBytesRemainADecodingFailure() async throws {
        let f = try WebSocketProviderFixture()
        f.make()
        await f.start(in: self)
        try f.engine.emit([["0xaabb", "0x01"]])
        do {
            _ = try await f.value(in: self)
            XCTFail("Truncated u32 must fail instead of becoming a balance")
        } catch {
            XCTAssertFalse(error is RemoteContractError)
        }
    }
}
