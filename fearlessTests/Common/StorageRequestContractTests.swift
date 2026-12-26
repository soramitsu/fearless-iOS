import XCTest
import RobinHood
import SSFUtils
@testable import fearless

final class StorageRequestContractTests: XCTestCase {
    func testRawQueryRestoresRequestedOrderAfterReversedRemoteChanges() async throws {
        let f = try StorageContractFixture()
        let keys = [3, 1, 2].map { StorageContractFixture.key($0) }
        for (index, key) in keys.enumerated() { f.put(key, value: UInt32(index + 10)) }
        f.engine.reverseChanges = true
        let rows = try await run(f.raw(keys), f)
        XCTAssertEqual(rows.map(\.key), keys)
        XCTAssertEqual(rows.map { $0.value?.wrappedValue }, [10, 11, 12])
        XCTAssertEqual(rows.map(\.data), [10, 11, 12].map { StorageContractFixture.encoded($0) })
    }

    func testAbsentOptionalRawStoragePreservesRequestedKeyWithoutInventingValue() async throws {
        let f = try StorageContractFixture()
        let rows = try await run(f.raw([f.key]), f)
        XCTAssertEqual(rows.map(\.key), [f.key])
        XCTAssertNil(try XCTUnwrap(rows.first).data)
        XCTAssertNil(try XCTUnwrap(rows.first).value)
    }

    func testEmptyRawQuerySendsNoNetworkRequest() async throws {
        let f = try StorageContractFixture()
        let rows = try await run(f.raw([]), f)
        XCTAssertTrue(rows.isEmpty)
        XCTAssertTrue(f.engine.requests.isEmpty)
    }

    func testOneThousandRawKeysUseOneRequestAndPreserveEveryValue() async throws {
        let f = try StorageContractFixture()
        let keys = (0 ..< 1000).map { StorageContractFixture.key($0) }
        for (index, key) in keys.enumerated() { f.put(key, value: UInt32(index)) }
        let rows = try await run(f.raw(keys), f)
        XCTAssertEqual(rows.map(\.key), keys)
        XCTAssertEqual(rows.map { $0.value?.wrappedValue }, (0 ..< 1000).map { UInt32($0) })
        XCTAssertEqual(f.engine.requests.count, 1)
    }

    func testRawQuerySplitsOneThousandAndOneKeysWithoutDroppingLastAndPinsEveryPage() async throws {
        let f = try StorageContractFixture()
        let keys = (0 ..< 1001).map { StorageContractFixture.key($0) }
        for (index, key) in keys.enumerated() { f.put(key, value: UInt32(index)) }
        let rows = try await run(f.raw(keys, at: f.block), f)
        XCTAssertEqual(rows.map(\.key), keys)
        XCTAssertEqual(rows.last?.value?.wrappedValue, 1000)
        XCTAssertEqual(f.engine.requests.map { ($0.parameters[0] as? [String])?.count }, [1000, 1])
        XCTAssertTrue(f.engine.requests.allSatisfy { $0.parameters.last as? String == f.block.toHex(includePrefix: true) })
    }

    func testRawKeyFailurePreservesOriginalErrorAndDoesNotCallRemote() async throws {
        let f = try StorageContractFixture()
        let wrapper: CompoundOperationWrapper<[StorageResponse<StringCodable<UInt32>>]> = f.factory.queryItems(
            engine: f.engine, keys: { throw StorageContractError.keys }, factory: { f.coder }, storagePath: f.path, at: nil
        )
        await expect(wrapper, f, error: .keys)
        XCTAssertTrue(f.engine.requests.isEmpty)
    }

    func testRawTransportFailureIsNotReportedAsEmptySuccess() async throws {
        let f = try StorageContractFixture()
        f.engine.failureMethod = "state_queryStorageAt"
        await expect(f.raw([f.key]), f, error: .transport)
        XCTAssertEqual(f.engine.requests.count, 1)
    }

    func testRawCoderFailureRetainsItsErrorAfterRemoteCompletes() async throws {
        let f = try StorageContractFixture()
        f.put(f.key, value: 42)
        let wrapper: CompoundOperationWrapper<[StorageResponse<StringCodable<UInt32>>]> = f.factory.queryItems(
            engine: f.engine, keys: { [f.key] }, factory: { throw StorageContractError.coder }, storagePath: f.path, at: nil
        )
        await expect(wrapper, f, error: .coder)
        XCTAssertEqual(f.engine.requests.count, 1)
    }

    func testTruncatedRawScaleValueFailsInsteadOfReturningPartialRows() async throws {
        let f = try StorageContractFixture()
        f.engine.values[f.key.toHex(includePrefix: true)] = Data([0xff])
        do { _ = try await run(f.raw([f.key]), f); XCTFail("Truncated u32 must fail") }
        catch { XCTAssertFalse(f.engine.requests.isEmpty) }
    }

    func testChildValueUsesActualScaleDecoderAndPreservesBothKeysAndBytes() async throws {
        let f = try StorageContractFixture()
        let data = StorageContractFixture.encoded(4_294_967_295)
        f.engine.childValue = data.toHex(includePrefix: true)
        let row = try await run(f.childQuery(), f)
        XCTAssertEqual(row.storageKey, f.key)
        XCTAssertEqual(row.childKey, f.child)
        XCTAssertEqual(row.data, data)
        XCTAssertEqual(row.value?.wrappedValue, 4_294_967_295)
        XCTAssertEqual(f.engine.requests.first?.parameters as? [String], [f.child.toHex(includePrefix: true), f.key.toHex(includePrefix: true)])
    }

    func testMissingChildValueDoesNotRequireRuntimeCoderOrMapper() async throws {
        let f = try StorageContractFixture()
        let wrapper: CompoundOperationWrapper<ChildStorageResponse<StringCodable<UInt32>>> = f.factory.queryChildItem(
            engine: f.engine, storageKeyParam: { f.key }, childKeyParam: { f.child },
            factory: { throw StorageContractError.coder }, mapper: StorageContractMapper(fails: true), at: nil
        )
        let row = try await run(wrapper, f)
        XCTAssertEqual(row.childKey, f.child)
        XCTAssertEqual(row.storageKey, f.key)
        XCTAssertNil(row.data)
        XCTAssertNil(row.value)
    }

    func testChildQueryForHistoricalBlockForwardsTheExactBlockHash() async throws {
        let f = try StorageContractFixture()
        _ = try await run(f.childQuery(at: f.block), f)
        XCTAssertEqual(f.engine.requests.first?.parameters as? [String], [f.child, f.key, f.block].map { $0.toHex(includePrefix: true) })
    }

    func testChildStorageKeyFailureSendsNoRemoteRequest() async throws {
        let f = try StorageContractFixture()
        let wrapper: CompoundOperationWrapper<ChildStorageResponse<StringCodable<UInt32>>> = f.factory.queryChildItem(
            engine: f.engine, storageKeyParam: { throw StorageContractError.keys }, childKeyParam: { f.child },
            factory: { f.coder }, mapper: StorageContractMapper(), at: nil
        )
        await expect(wrapper, f, error: .keys)
        XCTAssertTrue(f.engine.requests.isEmpty)
    }

    func testChildParentKeyFailureSendsNoRemoteRequest() async throws {
        let f = try StorageContractFixture()
        let wrapper: CompoundOperationWrapper<ChildStorageResponse<StringCodable<UInt32>>> = f.factory.queryChildItem(
            engine: f.engine, storageKeyParam: { f.key }, childKeyParam: { throw StorageContractError.keys },
            factory: { f.coder }, mapper: StorageContractMapper(), at: nil
        )
        await expect(wrapper, f, error: .keys)
        XCTAssertTrue(f.engine.requests.isEmpty)
    }

    func testChildTransportFailurePreservesIdentity() async throws {
        let f = try StorageContractFixture()
        f.engine.failureMethod = "childstate_getStorage"
        await expect(f.childQuery(), f, error: .transport)
    }

    func testChildMapperFailureIsNotSwallowed() async throws {
        let f = try StorageContractFixture()
        f.engine.childValue = StorageContractFixture.encoded(42).toHex(includePrefix: true)
        await expect(f.childQuery(mapper: StorageContractMapper(fails: true)), f, error: .mapper)
    }

    func testChildResultUsesTheKeysSentEvenWhenSuppliersChangeAfterRequest() async throws {
        let f = try StorageContractFixture()
        var storageCalls = 0
        var childCalls = 0
        let wrapper: CompoundOperationWrapper<ChildStorageResponse<StringCodable<UInt32>>> = f.factory.queryChildItem(
            engine: f.engine,
            storageKeyParam: { storageCalls += 1; return storageCalls == 1 ? f.key : Data([0xee]) },
            childKeyParam: { childCalls += 1; return childCalls == 1 ? f.child : Data([0xdd]) },
            factory: { f.coder }, mapper: StorageContractMapper(), at: nil
        )
        let row = try await run(wrapper, f)
        XCTAssertEqual(row.storageKey, f.key)
        XCTAssertEqual(row.childKey, f.child)
        XCTAssertEqual(storageCalls, 1)
        XCTAssertEqual(childCalls, 1)
    }

    func testPrefixLookupQueriesValuesOfEveryDiscoveredKey() async throws {
        let f = try StorageContractFixture()
        let keys = (0 ..< 3).map { StorageContractFixture.key($0) }
        for (index, key) in keys.enumerated() { f.put(key, value: UInt32(index + 40)) }
        let rows = try await run(f.prefix([Data([0xa1])]), f)
        XCTAssertEqual(rows.map(\.key), keys)
        XCTAssertEqual(rows.map { $0.value?.wrappedValue }, [40, 41, 42])
        XCTAssertEqual(f.engine.requests.map(\.method), ["state_getKeysPaged", "state_queryStorageAt"])
    }

    func testDistinctPrefixesBothContributeTheirStoredValues() async throws {
        let f = try StorageContractFixture()
        let first = StorageContractFixture.key(0, prefix: 0xa1)
        let second = StorageContractFixture.key(0, prefix: 0xb2)
        f.put(first, value: 11); f.put(second, value: 22)
        let rows = try await run(f.prefix([Data([0xa1]), Data([0xb2])]), f)
        XCTAssertEqual(Set(rows.map(\.key)), Set([first, second]))
        XCTAssertEqual(Set(rows.compactMap { $0.value?.wrappedValue }), Set([UInt32(11), UInt32(22)]))
    }

    func testPrefixEnumerationContinuesBeyondTheRemotePageLimit() async throws {
        let f = try StorageContractFixture()
        let keys = (0 ..< 1001).map { StorageContractFixture.key($0) }
        for (index, key) in keys.enumerated() { f.put(key, value: UInt32(index)) }
        let rows = try await run(f.prefix([Data([0xa1])]), f)
        XCTAssertEqual(Set(rows.map(\.key)), Set(keys))
        XCTAssertEqual(rows.first { $0.key == keys.last }?.value?.wrappedValue, 1000)
    }

    func testHistoricalPrefixDiscoveryAndValueReadsUseTheSameBlock() async throws {
        let f = try StorageContractFixture()
        f.put(StorageContractFixture.key(0), value: 9)
        _ = try await run(f.prefix([Data([0xa1])], at: f.block), f)
        let request = try XCTUnwrap(f.engine.requests.first { $0.method == "state_getKeysPaged" })
        XCTAssertEqual(request.parameters.count, 4)
        XCTAssertEqual(request.parameters.last as? String, f.block.toHex(includePrefix: true))
        let query = try XCTUnwrap(f.engine.requests.first { $0.method == "state_queryStorageAt" })
        XCTAssertEqual(query.parameters.last as? String, f.block.toHex(includePrefix: true))
    }

    func testEmptyPrefixListProducesNoRemoteRequests() async throws {
        let f = try StorageContractFixture()
        let rows = try await run(f.prefix([]), f)
        XCTAssertTrue(rows.isEmpty)
        XCTAssertTrue(f.engine.requests.isEmpty)
    }

    func testPrefixDiscoveryFailurePreventsValueRequestAndRetainsError() async throws {
        let f = try StorageContractFixture()
        f.engine.failureMethod = "state_getKeysPaged"
        await expect(f.prefix([Data([0xa1])]), f, error: .transport)
        XCTAssertEqual(f.engine.requests.map(\.method), ["state_getKeysPaged"])
    }

    func testMalformedDiscoveredKeyFailsBeforeValueRequest() async throws {
        let f = try StorageContractFixture()
        f.engine.malformedPrefixKey = true
        do { _ = try await run(f.prefix([Data([0xa1])]), f); XCTFail("Invalid key must fail") }
        catch { XCTAssertEqual(f.engine.requests.map(\.method), ["state_getKeysPaged"]) }
    }

    func testPrefixCompletesOnInjectedTwoSlotOperationQueue() async throws {
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 2
        let f = try StorageContractFixture(operationQueue: queue)
        let key = StorageContractFixture.key(7)
        f.put(key, value: 57)
        let rows = try await runBounded(f.prefix([Data([0xa1])]), f, queue: queue)
        XCTAssertEqual(queue.maxConcurrentOperationCount, 2)
        XCTAssertEqual(rows.map(\.key), [key])
        XCTAssertEqual(rows.map { $0.value?.wrappedValue }, [57])
        XCTAssertEqual(f.engine.requests.map(\.method), ["state_getKeysPaged", "state_queryStorageAt"])
        XCTAssertEqual(f.engine.requests.first?.parameters.first as? String, "0xa1")
    }

    func testMorePrefixesThanInjectedQueueWidthCompleteAndKeepEveryPrefixInOrder() async throws {
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 2
        let f = try StorageContractFixture(operationQueue: queue)
        let prefixes: [UInt8] = [0xc3, 0xa1, 0xe5, 0xb2, 0xd4]
        let keys = prefixes.map { StorageContractFixture.key(4, prefix: $0) }
        for (index, key) in keys.enumerated() { f.put(key, value: UInt32(index + 70)) }
        f.engine.reverseChanges = true
        let rows = try await runBounded(f.prefix(prefixes.map { Data([$0]) }), f, queue: queue)
        XCTAssertGreaterThan(prefixes.count, queue.maxConcurrentOperationCount)
        XCTAssertEqual(rows.map(\.key), keys)
        XCTAssertEqual(rows.map { $0.value?.wrappedValue }, [70, 71, 72, 73, 74])
        let discovery = f.engine.requests.filter { $0.method == "state_getKeysPaged" }
        XCTAssertEqual(discovery.count, prefixes.count)
        XCTAssertEqual(Set(discovery.compactMap { $0.parameters.first as? String }), Set(["0xc3", "0xa1", "0xe5", "0xb2", "0xd4"]))
        let reads = f.engine.requests.filter { $0.method == "state_queryStorageAt" }
        XCTAssertEqual(reads.count, 1)
        XCTAssertEqual(reads.first?.parameters.first as? [String], keys.map { $0.toHex(includePrefix: true) })
    }

    func testHistoricalMultiPagePrefixCompletesOnInjectedTwoSlotQueue() async throws {
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 2
        let f = try StorageContractFixture(operationQueue: queue)
        let keys = (0 ..< 1001).map { StorageContractFixture.key($0) }
        for (index, key) in keys.enumerated() { f.put(key, value: UInt32(index)) }
        let rows = try await runBounded(f.prefix([Data([0xa1])], at: f.block), f, queue: queue)
        XCTAssertEqual(rows.map(\.key), keys)
        XCTAssertEqual(rows.map { $0.value?.wrappedValue }, (0 ..< 1001).map { UInt32($0) })
        let discovery = f.engine.requests.filter { $0.method == "state_getKeysPaged" }
        XCTAssertEqual(discovery.count, 2)
        let first = try XCTUnwrap(discovery.first)
        let last = try XCTUnwrap(discovery.last)
        XCTAssertEqual(first.parameters.count, 4)
        XCTAssertEqual(last.parameters.count, 4)
        if first.parameters.count == 4, last.parameters.count == 4 {
            XCTAssertTrue(first.parameters[2] is NSNull)
            XCTAssertEqual(last.parameters[2] as? String, keys[999].toHex(includePrefix: true))
        }
        XCTAssertTrue(discovery.allSatisfy { $0.parameters.first as? String == "0xa1" })
        XCTAssertTrue(discovery.allSatisfy { $0.parameters.last as? String == f.block.toHex(includePrefix: true) })
        let reads = f.engine.requests.filter { $0.method == "state_queryStorageAt" }
        XCTAssertEqual(reads.map { ($0.parameters.first as? [String])?.count }, [1000, 1])
        XCTAssertTrue(reads.allSatisfy { $0.parameters.last as? String == f.block.toHex(includePrefix: true) })
    }

    private func runBounded<Value>(
        _ wrapper: CompoundOperationWrapper<Value>, _ f: StorageContractFixture, queue: OperationQueue
    ) async throws -> Value {
        let done = XCTestExpectation(description: "Actual storage wrapper completes on bounded queue")
        wrapper.targetOperation.completionBlock = { done.fulfill() }
        f.manager.enqueue(operations: wrapper.allOperations, in: .transient)
        let completion = await XCTWaiter.fulfillment(of: [done], timeout: 5)
        let resultBeforeCleanup = wrapper.targetOperation.result
        // Cleanup reaches nested operations too; no unbounded waitUntilAllOperationsAreFinished.
        queue.operations.filter { !$0.isFinished }.forEach { $0.cancel() }
        let drained = XCTNSPredicateExpectation(
            predicate: NSPredicate { _, _ in queue.operationCount == 0 }, object: nil
        )
        let cleanup = await XCTWaiter.fulfillment(of: [drained], timeout: 2)
        XCTAssertEqual(cleanup, .completed, "Only this test's injected queue must drain after completion or cancellation")
        XCTAssertEqual(completion, .completed, "Prefix coordinator and RPC leaves must make progress at queue width two")
        return try XCTUnwrap(resultBeforeCleanup, "Completion must produce the actual storage result before cleanup").get()
    }

    private func run<Value>(_ wrapper: CompoundOperationWrapper<Value>, _ f: StorageContractFixture) async throws -> Value {
        let done = expectation(description: "Storage operation completes")
        wrapper.targetOperation.completionBlock = { done.fulfill() }
        f.manager.enqueue(operations: wrapper.allOperations, in: .transient)
        await fulfillment(of: [done], timeout: 5)
        return try XCTUnwrap(wrapper.targetOperation.result).get()
    }

    private func expect<Value>(_ wrapper: CompoundOperationWrapper<Value>, _ f: StorageContractFixture, error expected: StorageContractError) async {
        do { _ = try await run(wrapper, f); XCTFail("Expected \(expected)") }
        catch { XCTAssertEqual(error as? StorageContractError, expected) }
    }
}
