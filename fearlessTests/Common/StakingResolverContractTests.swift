import Foundation
import RobinHood
import SSFUtils
import XCTest
@testable import fearless

@MainActor
final class StakingResolverContractTests: XCTestCase {
    func testControllerMappingUsesInitialAccountAsStash() async throws {
        let f = try ResolverContractFixture(in: self)
        let controller = Data(repeating: 2, count: 32)
        let actual = try await f.process(controller: controller, ledger: nil, in: self)
        XCTAssertEqual(actual, try f.remote.stash(f.remote.account, controller: controller))
    }

    func testLedgerMappingUsesInitialAccountAsController() async throws {
        let f = try ResolverContractFixture(in: self)
        let stash = Data(repeating: 3, count: 32)
        let actual = try await f.process(controller: nil, ledger: f.ledger(stash: stash), in: self)
        XCTAssertEqual(actual, try f.remote.stash(stash, controller: f.remote.account))
    }

    func testExplicitControllerWinsWhenBothRolesArePresent() async throws {
        let f = try ResolverContractFixture(in: self)
        let controller = Data(repeating: 2, count: 32)
        let actual = try await f.process(controller: controller, ledger: f.ledger(stash: Data(repeating: 3, count: 32)), in: self)
        XCTAssertEqual(actual, try f.remote.stash(f.remote.account, controller: controller))
    }

    func testMissingRolesProduceNoStashRecord() async throws {
        let f = try ResolverContractFixture(in: self)
        let actual = try await f.process(controller: nil, ledger: nil, in: self)
        XCTAssertNil(actual)
    }

    func testReadFailureCanBeRetriedAfterRepositoryRecovers() async throws {
        let f = try ResolverContractFixture(in: self)
        let item = StashItem(stash: "stash", controller: "controller")
        f.remote.stashRepository.readError = RemoteContractError.read
        do { try await f.save(item, in: self); XCTFail("Read failure must propagate") }
        catch { XCTAssertEqual(error as? RemoteContractError, .read) }
        XCTAssertTrue(f.remote.stashRepository.values.isEmpty)
        f.remote.stashRepository.readError = nil
        try await f.save(item, in: self)
        XCTAssertEqual(f.remote.stashRepository.values, [item])
    }

    func testWriteFailureCanBeRetriedAfterRepositoryRecovers() async throws {
        let f = try ResolverContractFixture(in: self)
        let item = StashItem(stash: "stash", controller: "controller")
        f.remote.stashRepository.writeError = RemoteContractError.write
        do { try await f.save(item, in: self); XCTFail("Write failure must propagate") }
        catch { XCTAssertEqual(error as? RemoteContractError, .write) }
        XCTAssertTrue(f.remote.stashRepository.values.isEmpty)
        f.remote.stashRepository.writeError = nil
        try await f.save(item, in: self)
        XCTAssertEqual(f.remote.stashRepository.values, [item])
    }

    func testFailedReplacementSubscriptionPreservesPriorHandle() throws {
        let f = try ResolverContractFixture(in: self)
        let original = try f.subscribe()
        f.remote.engine.subscribeError = RemoteContractError.subscription
        try XCTUnwrap(f.resolver).subscribe(with: f.controllerKeys, ledgerKeys: f.ledgerKeys)
        XCTAssertEqual(f.remote.engine.activeIds, [original])
        XCTAssertTrue(f.remote.engine.cancellations.isEmpty)
        f.resolver?.unsubscribe()
        XCTAssertEqual(f.remote.engine.cancellations, [original])
        XCTAssertEqual(f.remote.logger.errors.count, 1)
    }

    func testDecodingFailurePreservesTheUnderlyingError() async throws {
        let f = try ResolverContractFixture(in: self)
        do {
            _ = try await f.process(controller: nil, ledger: nil, error: RemoteContractError.runtime, in: self)
            XCTFail("Decoding failure cannot become missing data")
        } catch { XCTAssertEqual(error as? RemoteContractError, .runtime) }
    }

    func testFirstResolvedRecordIsStored() async throws {
        let f = try ResolverContractFixture(in: self)
        let item = StashItem(stash: "stash-a", controller: "controller-a")
        try await f.save(item, in: self)
        XCTAssertEqual(f.remote.stashRepository.values, [item])
    }

    func testEqualRecordDoesNotBecomeDuplicated() async throws {
        let f = try ResolverContractFixture(in: self)
        let item = StashItem(stash: "stash-a", controller: "controller-a")
        f.remote.stashRepository.seed([item])
        try await f.save(item, in: self)
        XCTAssertEqual(f.remote.stashRepository.values, [item])
    }

    func testChangedControllerReplacesTheSameStashRecord() async throws {
        let f = try ResolverContractFixture(in: self)
        f.remote.stashRepository.seed([StashItem(stash: "stash-a", controller: "old")])
        let item = StashItem(stash: "stash-a", controller: "new")
        try await f.save(item, in: self)
        XCTAssertEqual(f.remote.stashRepository.values, [item])
    }

    func testChangedStashRemovesThePreviousRecord() async throws {
        let f = try ResolverContractFixture(in: self)
        f.remote.stashRepository.seed([StashItem(stash: "old-stash", controller: "controller")])
        let item = StashItem(stash: "new-stash", controller: "controller")
        try await f.save(item, in: self)
        XCTAssertEqual(f.remote.stashRepository.values, [item])
    }

    func testAbsentMappingRemovesThePreviouslyResolvedRecord() async throws {
        let f = try ResolverContractFixture(in: self)
        f.remote.stashRepository.seed([StashItem(stash: "stash", controller: "controller")])
        try await f.save(nil, in: self)
        XCTAssertTrue(f.remote.stashRepository.values.isEmpty)
    }

    func testAbsentMappingWithEmptyRepositoryRemainsEmpty() async throws {
        let f = try ResolverContractFixture(in: self)
        try await f.save(nil, in: self)
        XCTAssertTrue(f.remote.stashRepository.values.isEmpty)
    }

    func testRepositoryReadFailureDoesNotReplaceExistingRecord() async throws {
        let f = try ResolverContractFixture(in: self)
        let old = StashItem(stash: "old", controller: "controller")
        f.remote.stashRepository.seed([old]); f.remote.stashRepository.readError = RemoteContractError.read
        do { try await f.save(nil, in: self); XCTFail("Read failure must propagate") }
        catch { XCTAssertEqual(error as? RemoteContractError, .read) }
        XCTAssertEqual(f.remote.stashRepository.values, [old])
        XCTAssertEqual(f.remote.stashRepository.writeCount, 0)
    }

    func testRepositoryWriteFailureDoesNotRemoveExistingRecord() async throws {
        let f = try ResolverContractFixture(in: self)
        let old = StashItem(stash: "old", controller: "controller")
        f.remote.stashRepository.seed([old]); f.remote.stashRepository.writeError = RemoteContractError.write
        do { try await f.save(nil, in: self); XCTFail("Write failure must propagate") }
        catch { XCTAssertEqual(error as? RemoteContractError, .write) }
        XCTAssertEqual(f.remote.stashRepository.values, [old])
    }

    func testProcessingFailureCannotDeleteExistingRecord() async throws {
        let f = try ResolverContractFixture(in: self)
        let old = StashItem(stash: "old", controller: "controller")
        f.remote.stashRepository.seed([old])
        do { try await f.save(nil, error: RemoteContractError.runtime, in: self); XCTFail("Processing failure must propagate") }
        catch { XCTAssertEqual(error as? RemoteContractError, .runtime) }
        XCTAssertEqual(f.remote.stashRepository.values, [old])
        XCTAssertEqual(f.remote.stashRepository.writeCount, 0)
    }

    func testSubscriptionSendsBothExactRemoteKeysInOrder() throws {
        let f = try ResolverContractFixture(in: self)
        let id = try f.subscribe()
        let request = try XCTUnwrap(f.remote.engine.requests.last)
        XCTAssertEqual(request.identifier, id)
        XCTAssertEqual(request.method, RPCMethod.storageSubscribe)
        XCTAssertEqual(request.keys, [["0x1112", "0x2122"]])
        XCTAssertEqual(f.remote.childFactory.keys.map { $0.local }, ["resolver.controller", "resolver.ledger"])
    }

    func testMissingConnectionDoesNotCreateChildSubscriptions() throws {
        let f = try ResolverContractFixture(in: self)
        f.remote.registry.hasConnection = false
        try XCTUnwrap(f.resolver).subscribe(with: f.controllerKeys, ledgerKeys: f.ledgerKeys)
        XCTAssertTrue(f.remote.childFactory.keys.isEmpty)
        XCTAssertTrue(f.remote.engine.requests.isEmpty)
        XCTAssertEqual(f.remote.logger.errors.count, 1)
    }

    func testSubscriptionFailureIsLoggedWithoutAnActiveHandle() throws {
        let f = try ResolverContractFixture(in: self)
        f.remote.engine.subscribeError = RemoteContractError.subscription
        try XCTUnwrap(f.resolver).subscribe(with: f.controllerKeys, ledgerKeys: f.ledgerKeys)
        f.resolver?.unsubscribe()
        XCTAssertTrue(f.remote.engine.activeIds.isEmpty)
        XCTAssertTrue(f.remote.engine.cancellations.isEmpty)
        XCTAssertEqual(f.remote.logger.errors.count, 1)
    }

    func testUnsubscribeCancelsOnceAndIsIdempotent() throws {
        let f = try ResolverContractFixture(in: self)
        let id = try f.subscribe()
        f.resolver?.unsubscribe(); f.resolver?.unsubscribe()
        XCTAssertEqual(f.remote.engine.cancellations, [id])
        XCTAssertTrue(f.remote.engine.activeIds.isEmpty)
    }

    func testDeinitializationCancelsTheOwnedSubscription() throws {
        let f = try ResolverContractFixture(in: self)
        let id = try f.subscribe()
        weak var weakResolver = f.resolver
        f.resolver = nil
        XCTAssertNil(weakResolver)
        XCTAssertEqual(f.remote.engine.cancellations, [id])
    }

    func testUnsubscribeUsesTheConnectionThatCreatedTheHandle() throws {
        let f = try ResolverContractFixture(in: self)
        let id = try f.subscribe()
        let original = f.remote.replaceConnection()
        f.resolver?.unsubscribe()
        XCTAssertEqual(original.cancellations, [id])
        XCTAssertTrue(f.remote.engine.cancellations.isEmpty)
    }

    func testMissingRegistryConnectionStillReleasesTheOwnedHandle() throws {
        let f = try ResolverContractFixture(in: self)
        let id = try f.subscribe()
        f.remote.registry.hasConnection = false
        f.resolver?.unsubscribe()
        XCTAssertEqual(f.remote.engine.cancellations, [id])
    }

    func testReplacingSubscriptionReleasesThePreviousHandle() throws {
        let f = try ResolverContractFixture(in: self)
        let old = try f.subscribe()
        let current = try f.subscribe()
        XCTAssertNotEqual(old, current)
        XCTAssertEqual(f.remote.engine.cancellations, [old])
        XCTAssertEqual(f.remote.engine.activeIds, [current])
    }

    func testLateUpdateAfterUnsubscribeCannotMutateStoredMapping() async throws {
        let f = try ResolverContractFixture(in: self)
        let id = try f.subscribe()
        let item = StashItem(stash: "stable", controller: "stable-controller")
        f.remote.stashRepository.seed([item]); f.resolver?.unsubscribe()
        try await f.update([["0x1112", "0x0102"]], id: id, in: self)
        XCTAssertEqual(f.remote.stashRepository.values, [item])
        XCTAssertTrue(try XCTUnwrap(f.resolver).received.isEmpty)
    }

    func testRetiredSubscriptionUpdateCannotFeedTheReplacement() async throws {
        let f = try ResolverContractFixture(in: self)
        let old = try f.subscribe(); _ = try f.subscribe()
        let item = StashItem(stash: "stable", controller: "stable-controller")
        f.remote.stashRepository.seed([item])
        try await f.update([["0x1112", "0x0102"]], id: old, in: self)
        XCTAssertEqual(f.remote.stashRepository.values, [item])
        XCTAssertTrue(try XCTUnwrap(f.resolver).received.isEmpty)
    }

    func testOldConnectionCannotPublishUnderAReusedSubscriptionId() throws {
        let f = try ResolverContractFixture(in: self)
        let oldId = try f.subscribe()
        let oldConnection = f.remote.replaceConnection()
        XCTAssertEqual(try f.subscribe(), oldId)
        let batches = f.remote.queue.batches.count
        try oldConnection.emit([["0x1112", "0x0102"]], to: oldId)
        XCTAssertTrue(try XCTUnwrap(f.resolver).received.isEmpty)
        XCTAssertEqual(f.remote.queue.batches.count, batches)
    }

    func testQueuedMappingUpdateCannotWriteAfterReplacement() async throws {
        let f = try ResolverContractFixture(in: self)
        let old = try f.subscribe()
        let item = StashItem(stash: "stable", controller: "stable-controller")
        f.remote.stashRepository.seed([item])
        f.remote.queue.isSuspended = true
        defer { f.remote.queue.isSuspended = false }
        try f.remote.engine.emit([["0x1112", "0x0102"]], to: old)
        let pending = try XCTUnwrap(f.remote.queue.batches.last)
        let current = try f.subscribe()
        f.remote.queue.isSuspended = false
        await fulfillment(of: [pending.finished], timeout: 3)
        XCTAssertEqual(f.remote.stashRepository.values, [item])
        XCTAssertEqual(f.remote.stashRepository.writeCount, 0)

        let newController = Data(repeating: 5, count: 32)
        try XCTUnwrap(f.resolver).decoded = .success(.init(controller: newController, ledger: nil))
        try await f.update([["0x1112", "0x0304"]], id: current, in: self)
        XCTAssertEqual(f.remote.stashRepository.values, [try f.remote.stash(f.remote.account, controller: newController)])
        XCTAssertEqual(f.remote.stashRepository.writeCount, 1)
    }

    func testSubscriptionErrorIsReportedWithoutInventingAMapping() throws {
        let f = try ResolverContractFixture(in: self)
        let id = try f.subscribe()
        f.remote.engine.fail(id, unsubscribed: false)
        XCTAssertEqual(f.remote.logger.errors.count, 1)
        XCTAssertTrue(f.remote.stashRepository.values.isEmpty)
    }

    func testRealUpdatePipelineStoresTheDecodedControllerPair() async throws {
        let f = try ResolverContractFixture(in: self)
        let controller = Data(repeating: 2, count: 32)
        try XCTUnwrap(f.resolver).decoded = .success(.init(controller: controller, ledger: nil))
        let id = try f.subscribe()
        try await f.update([["0x1112", "0x0102"]], id: id, in: self)
        XCTAssertEqual(f.remote.stashRepository.values, [try f.remote.stash(f.remote.account, controller: controller)])
        let update = try XCTUnwrap(f.resolver?.received.last)
        XCTAssertEqual(update.blockHash, Data([0xaa, 0xbb]))
        XCTAssertEqual(update.changes.map { $0.key }, [f.controllerKeys.remote])
    }

    func testUpdateDecodingFailureKeepsTheExistingMapping() async throws {
        let f = try ResolverContractFixture(in: self)
        let item = StashItem(stash: "stable", controller: "stable-controller")
        f.remote.stashRepository.seed([item])
        try XCTUnwrap(f.resolver).decoded = .failure(RemoteContractError.runtime)
        let id = try f.subscribe()
        try await f.update([["0x2122", "0x0102"]], id: id, in: self)
        XCTAssertEqual(f.remote.stashRepository.values, [item])
        XCTAssertEqual(f.remote.stashRepository.writeCount, 0)
    }
}
