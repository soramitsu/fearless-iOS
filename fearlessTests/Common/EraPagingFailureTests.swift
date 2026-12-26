import BigInt
import SSFUtils
@testable import fearless
import XCTest

final class EraPagingFailureTests: XCTestCase {
    func testMissingConnectionReportsFailureWithoutCrashing() throws {
        let fixture = try EraPagingFixture()
        fixture.registry.hasConnection = false
        assertFailure(fixture)
        XCTAssertTrue(fixture.registry.engine.keys.isEmpty)
    }

    func testMissingRuntimeCannotPublishPartialSnapshot() throws {
        let fixture = try EraPagingFixture()
        fixture.registry.hasRuntime = false
        assertFailure(fixture)
        XCTAssertTrue(fixture.registry.engine.keys.isEmpty)
    }

    func testCoderFactoryFailureDoesNotStartStorageRequests() throws {
        let fixture = try EraPagingFixture()
        fixture.registry.runtime.factoryError = CommonError.internal
        assertFailure(fixture)
        XCTAssertTrue(fixture.registry.engine.keys.isEmpty)
    }

    func testOverviewRequestFailureCannotPublishPartialSnapshot() throws {
        try assertRequestFailure(.erasStakersOverview)
    }

    func testNominatorPageFailureCannotPublishPartialSnapshot() throws {
        try assertRequestFailure(.erasStakersPaged)
    }

    func testPreferencesRequestFailureCannotPublishPartialSnapshot() throws {
        try assertRequestFailure(.validatorPrefs)
    }

    func testNewFetchRecoversAfterPriorStorageFailure() throws {
        let fixture = try EraPagingFixture()
        fixture.registry.engine.failedPrefix = try StorageKeyFactory().key(from: .erasStakersOverview)
            .toHex(includePrefix: true)
        assertFailure(fixture)
        fixture.registry.engine.failedPrefix = nil
        let delivered = expectation(description: "recovered snapshot")
        var snapshot: EraStakersInfo?
        fixture.service.fetchEraStakersPaged(activeEra: 8, read: fixture.service.beginActiveEraRead()) { snapshot = $0; delivered.fulfill() }
        wait(for: [delivered], timeout: 2)
        XCTAssertEqual(snapshot?.activeEra, 8)
        XCTAssertTrue(try XCTUnwrap(snapshot).validators.isEmpty)
    }

    func testRemoteOverviewFailureCompletesPendingInfoRequest() throws {
        try assertPendingInfoFailure(.erasStakersOverview)
    }

    func testRemoteNominatorFailureCompletesPendingInfoRequest() throws {
        try assertPendingInfoFailure(.erasStakersPaged)
    }

    func testRemotePreferencesFailureCompletesPendingInfoRequest() throws {
        try assertPendingInfoFailure(.validatorPrefs)
    }

    func testOldEraRemoteFailurePreservesNewEraSnapshot() throws {
        let fixture = try EraPagingFixture()
        fixture.registry.engine.failedPrefix = try StorageKeyFactory().key(from: .erasStakersOverview)
            .toHex(includePrefix: true)
        fixture.service.syncQueue.sync {
            fixture.service.didReceiveActiveEra(8)
            fixture.service.didReceiveSnapshot(EraStakersInfo(activeEra: 8, validators: []))
        }
        assertFailure(fixture)
        let operation = fixture.service.fetchInfoOperation()
        let delivered = expectation(description: "new era snapshot remains available")
        operation.completionBlock = { delivered.fulfill() }
        fixture.manager.enqueue(operations: [operation], in: .transient)
        wait(for: [delivered], timeout: 2)
        XCTAssertEqual(try XCTUnwrap(operation.result).get().activeEra, 8)
    }

    func testSameEraRemoteFailurePreservesValidSnapshot() throws {
        let fixture = try EraPagingFixture()
        fixture.registry.engine.failedPrefix = try StorageKeyFactory().key(from: .erasStakersOverview)
            .toHex(includePrefix: true)
        fixture.service.syncQueue.sync {
            fixture.service.didReceiveActiveEra(7)
            fixture.service.didReceiveSnapshot(EraStakersInfo(activeEra: 7, validators: []))
        }
        assertFailure(fixture)
        let operation = fixture.service.fetchInfoOperation()
        let delivered = expectation(description: "same era snapshot remains available")
        operation.completionBlock = { delivered.fulfill() }
        fixture.manager.enqueue(operations: [operation], in: .transient)
        wait(for: [delivered], timeout: 2)
        let snapshot = try XCTUnwrap(operation.result).get()
        XCTAssertEqual(snapshot.activeEra, 7)
        XCTAssertTrue(snapshot.validators.isEmpty)
    }

    private func assertPendingInfoFailure(_ path: fearless.StorageCodingPath) throws {
        let fixture = try EraPagingFixture()
        fixture.registry.engine.failedPrefix = try StorageKeyFactory().key(from: path)
            .toHex(includePrefix: true)
        let operation = fixture.service.fetchInfoOperation()
        let failed = expectation(description: "paging failure reaches waiting caller")
        operation.completionBlock = { failed.fulfill() }
        fixture.manager.enqueue(operations: [operation], in: .transient)
        fixture.service.fetchEraStakersPaged(activeEra: 7, read: fixture.service.beginActiveEraRead()) { _ in
            XCTFail("Failed fetch must not publish a validator snapshot")
        }
        wait(for: [failed], timeout: 2)
        XCTAssertThrowsError(try XCTUnwrap(operation.result).get()) { error in
            guard case CommonError.internal = error else {
                return XCTFail("Expected original paging error, got \(error)")
            }
        }
    }

    private func assertRequestFailure(_ path: fearless.StorageCodingPath) throws {
        let fixture = try EraPagingFixture()
        fixture.registry.engine.failedPrefix = try StorageKeyFactory().key(from: path)
            .toHex(includePrefix: true)
        assertFailure(fixture)
    }

    private func assertFailure(_ fixture: EraPagingFixture) {
        let failed = expectation(description: "operation failure reported")
        fixture.logger.onError = { failed.fulfill() }
        fixture.service.fetchEraStakersPaged(activeEra: 7, read: fixture.service.beginActiveEraRead()) { _ in
            XCTFail("Failed fetch must not publish an incomplete validator snapshot")
        }
        wait(for: [failed], timeout: 2)
        XCTAssertFalse(fixture.logger.errors.isEmpty)
        fixture.logger.onError = nil
    }
}

private enum EraPagingBatchFailure: Error, Equatable {
    case injected
}

final class EraPagingBatchingTests: XCTestCase {
    func testValuePagesLimitConcurrencyAndRestoreInputOrder() throws {
        let engine = EraPagingEngine()
        let two = expectation(description: "two value pages started")
        let three = expectation(description: "third value page admitted")
        let four = expectation(description: "fourth value page admitted")
        let control = EraPagingValueControl(expectations: [2: two, 3: three, 4: four])
        engine.onValueRequest = control.receive
        defer { control.close() }
        let keys = batchKeys(193)
        let block = Data(repeating: 7, count: 32)
        let factory = AsyncStorageRequestDefault(valueQueryPageSize: 64, maximumConcurrentValueRequests: 2)
        let (box, done) = startQuery(factory, engine: engine, keys: keys, block: block)
        wait(for: [two], timeout: 2)
        XCTAssertEqual(control.requests.count, 2)
        try control.complete(startingWith: keys[64])
        wait(for: [three], timeout: 2)
        try control.complete(startingWith: keys[0])
        wait(for: [four], timeout: 2)
        try control.complete(startingWith: keys[192])
        try control.complete(startingWith: keys[128])
        wait(for: [done], timeout: 2)
        let updates = try XCTUnwrap(box.result).get()
        let returnedKeys = updates.flatMap { $0 }.flatMap { StorageUpdateData(update: $0).changes }.map(\.key)
        XCTAssertEqual(returnedKeys, keys)
        XCTAssertEqual(control.maximumActive, 2)
        XCTAssertEqual(control.requests.map { $0.keys.count }.sorted(), [1, 64, 64, 64])
        XCTAssertEqual(Set(control.requests.flatMap(\.keys)), Set(keys.map { $0.toHex(includePrefix: true) }))
        XCTAssertTrue(control.requests.allSatisfy { $0.block == block.toHex(includePrefix: true) })
    }

    func testDefaultValuePolicyKeepsThousandKeyPagesAndUnboundedAdmission() throws {
        let engine = EraPagingEngine()
        let three = expectation(description: "all default value pages started")
        let control = EraPagingValueControl(expectations: [3: three])
        engine.onValueRequest = control.receive
        defer { control.close() }
        let keys = batchKeys(2001)
        let (box, done) = startQuery(AsyncStorageRequestDefault(), engine: engine, keys: keys)
        wait(for: [three], timeout: 2)
        XCTAssertEqual(control.maximumActive, 3)
        XCTAssertEqual(control.requests.map { $0.keys.count }.sorted(), [1, 1000, 1000])
        control.finishAll(.success(()))
        wait(for: [done], timeout: 2)
        let updates = try XCTUnwrap(box.result).get()
        let returnedKeys = updates.flatMap { $0 }.flatMap { StorageUpdateData(update: $0).changes }.map(\.key)
        XCTAssertEqual(Set(returnedKeys), Set(keys))
        XCTAssertEqual(returnedKeys.count, keys.count)
        XCTAssertTrue(control.requests.allSatisfy { $0.block == nil })
    }

    func testLaterValuePageFailureStopsAdmissionAndDiscardsEarlierSuccess() throws {
        let engine = EraPagingEngine()
        let two = expectation(description: "initial pages started")
        let three = expectation(description: "page after initial success started")
        let control = EraPagingValueControl(expectations: [2: two, 3: three])
        engine.onValueRequest = control.receive
        defer { control.close() }
        let keys = batchKeys(257)
        let factory = AsyncStorageRequestDefault(valueQueryPageSize: 64, maximumConcurrentValueRequests: 2)
        let (box, done) = startQuery(factory, engine: engine, keys: keys)
        wait(for: [two], timeout: 2)
        try control.complete(startingWith: keys[0])
        wait(for: [three], timeout: 2)
        control.finishAll(.failure(EraPagingBatchFailure.injected))
        wait(for: [done], timeout: 2)
        XCTAssertThrowsError(try XCTUnwrap(box.result).get()) { error in
            XCTAssertEqual(error as? EraPagingBatchFailure, .injected)
        }
        XCTAssertEqual(control.requests.count, 3)
        XCTAssertEqual(control.maximumActive, 2)
    }

    func testNominatorValuesAcrossBatchesPreserveExactStakeAndRanking() throws {
        let fixture = try populatedBatchFixture(count: 65)
        let two = expectation(description: "nominator value pages started")
        let prefix = try StorageKeyFactory().key(from: fearless.StorageCodingPath.erasStakersPaged)
        let control = EraPagingValueControl(prefix: prefix.toHex(includePrefix: true), expectations: [2: two])
        fixture.registry.engine.onValueRequest = control.receive
        defer { control.close() }
        let box = EraPagingBatchResult<EraStakersInfo>()
        let done = expectation(description: "complete multi-batch snapshot")
        fixture.service.fetchEraStakersPaged(activeEra: 7, read: fixture.service.beginActiveEraRead()) { box.store(.success($0)); done.fulfill() }
        wait(for: [two], timeout: 2)
        control.finishAll(.success(()))
        wait(for: [done], timeout: 2)
        let info = try XCTUnwrap(box.result).get()
        XCTAssertEqual(info.activeEra, 7)
        XCTAssertEqual(info.validators.count, 1)
        let validator = try XCTUnwrap(info.validators.first)
        let base = try XCTUnwrap(BigUInt("123456789012345678901234567890"))
        let amounts = (0 ..< 65).map { base + BigUInt($0) }
        XCTAssertEqual(validator.accountId, Data(repeating: 1, count: 32))
        XCTAssertEqual(validator.exposure.own, 100)
        XCTAssertEqual(validator.exposure.total, amounts.reduce(BigUInt(100), +))
        XCTAssertEqual(validator.prefs.commission, 123_456_789)
        XCTAssertEqual(validator.exposure.others.map(\.value), amounts.reversed().map { $0 })
        XCTAssertEqual(
            Set(validator.exposure.others.map(\.who)),
            Set((0 ..< 65).map { Data(repeating: UInt8($0 + 2), count: 32) })
        )
        XCTAssertEqual(control.requests.map { $0.keys.count }.sorted(), [1, 64])
        XCTAssertEqual(control.maximumActive, 2)
    }

    func testLaterNominatorValueFailureReachesPendingInfoWithoutPublishingSnapshot() throws {
        let fixture = try populatedBatchFixture(count: 129)
        let two = expectation(description: "initial nominator pages started")
        let three = expectation(description: "later nominator page started")
        let prefix = try StorageKeyFactory().key(from: fearless.StorageCodingPath.erasStakersPaged)
        let control = EraPagingValueControl(prefix: prefix.toHex(includePrefix: true), expectations: [2: two, 3: three])
        fixture.registry.engine.onValueRequest = control.receive
        defer { control.close() }
        let published = EraPagingBatchResult<EraStakersInfo>()
        let operation = fixture.service.fetchInfoOperation()
        let failed = expectation(description: "original failure reaches pending caller")
        operation.completionBlock = { failed.fulfill() }
        fixture.manager.enqueue(operations: [operation], in: .transient)
        fixture.service.fetchEraStakersPaged(activeEra: 7, read: fixture.service.beginActiveEraRead()) { published.store(.success($0)) }
        wait(for: [two], timeout: 2)
        let first = try XCTUnwrap(control.requests.first?.keys.first)
        try control.complete(startingWith: Data(hexStringSSF: first))
        wait(for: [three], timeout: 2)
        control.finishAll(.failure(EraPagingBatchFailure.injected))
        wait(for: [failed], timeout: 2)
        XCTAssertThrowsError(try XCTUnwrap(operation.result).get()) { error in
            XCTAssertEqual(error as? EraPagingBatchFailure, .injected)
        }
        XCTAssertNil(published.result)
        XCTAssertEqual(control.requests.map { $0.keys.count }.sorted(), [1, 64, 64])
        XCTAssertEqual(control.maximumActive, 2)
    }

    private func batchKeys(_ count: Int) -> [Data] {
        (0 ..< count).map { Data([UInt8($0 >> 8), UInt8($0 & 255)]) }
    }

    private func startQuery(
        _ factory: AsyncStorageRequestDefault,
        engine: EraPagingEngine,
        keys: [Data],
        block: Data? = nil
    ) -> (EraPagingBatchResult<[[StorageUpdate]]>, XCTestExpectation) {
        let box = EraPagingBatchResult<[[StorageUpdate]]>()
        let done = expectation(description: "value query completes")
        Task {
            do {
                box.store(.success(try await factory.queryWorkersResult(for: keys, at: block, engine: engine)))
            } catch {
                box.store(.failure(error))
            }
            done.fulfill()
        }
        return (box, done)
    }

    private func populatedBatchFixture(count: Int) throws -> EraPagingFixture {
        let fixture = try EraPagingFixture()
        let validator = Data(repeating: 1, count: 32)
        let account = try StorageHasher.twox64Concat.hash(data: validator)
        let era = try StorageHasher.twox64Concat.hash(data: UInt32(7).scaleEncoded())
        let base = try XCTUnwrap(BigUInt("123456789012345678901234567890"))
        let amounts = (0 ..< count).map { base + BigUInt($0) }
        let overview = try StorageKeyFactory().key(from: fearless.StorageCodingPath.erasStakersOverview) + era + account
        try fixture.registry.engine.put(key: overview, value: [
            "total": String(amounts.reduce(BigUInt(100), +)), "own": "100",
            "nominatorCount": String(count), "pageCount": String(count)
        ])
        let prefs = try StorageKeyFactory().key(from: fearless.StorageCodingPath.validatorPrefs) + account
        try fixture.registry.engine.put(key: prefs, value: ["commission": "123456789", "blocked": false])
        let prefix = try StorageKeyFactory().key(from: fearless.StorageCodingPath.erasStakersPaged) + era + account
        for (index, amount) in amounts.enumerated() {
            let key = try prefix + StorageHasher.twox64Concat.hash(data: UInt32(index).scaleEncoded())
            try fixture.registry.engine.put(key: key, value: [
                "others": [["who": Data(repeating: UInt8(index + 2), count: 32).toHex(includePrefix: true),
                            "value": String(amount)]], "pageTotal": String(amount)
            ])
        }
        return fixture
    }
}

private final class EraPagingBatchResult<Value> {
    private let lock = NSLock()
    private var stored: Result<Value, Error>?
    var result: Result<Value, Error>? { lock.lock(); defer { lock.unlock() }; return stored }
    func store(_ result: Result<Value, Error>) { lock.lock(); stored = result; lock.unlock() }
}

private final class EraPagingValueControl {
    struct Request {
        let keys: [String]
        let block: String?
    }

    private let lock = NSLock()
    private let prefix: String?
    private let expectations: [Int: XCTestExpectation]
    private var observed: [Request] = []
    private var pending: [Int: (Result<Void, Error>) -> Void] = [:]
    private var peak = 0
    private var closed = false

    init(prefix: String? = nil, expectations: [Int: XCTestExpectation]) {
        self.prefix = prefix
        self.expectations = expectations
    }

    var requests: [Request] { lock.lock(); defer { lock.unlock() }; return observed }
    var maximumActive: Int { lock.lock(); defer { lock.unlock() }; return peak }

    func receive(_ keys: [String], block: String?, completion: @escaping (Result<Void, Error>) -> Void) {
        if let prefix, !keys.allSatisfy({ $0.hasPrefix(prefix) }) {
            completion(.success(()))
            return
        }
        lock.lock()
        if closed {
            lock.unlock()
            completion(.failure(EraPagingBatchFailure.injected))
            return
        }
        observed.append(Request(keys: keys, block: block))
        pending[observed.count - 1] = completion
        peak = max(peak, pending.count)
        let reached = expectations[observed.count]
        lock.unlock()
        reached?.fulfill()
    }

    func complete(startingWith key: Data) throws {
        lock.lock()
        let index = observed.firstIndex { $0.keys.first == key.toHex(includePrefix: true) }
        let callback = index.flatMap { pending.removeValue(forKey: $0) }
        lock.unlock()
        try XCTUnwrap(callback)(.success(()))
    }

    func finishAll(_ result: Result<Void, Error>) {
        lock.lock()
        let callbacks = Array(pending.values)
        pending.removeAll()
        lock.unlock()
        callbacks.forEach { $0(result) }
    }

    func close() {
        lock.lock()
        closed = true
        lock.unlock()
        finishAll(.failure(EraPagingBatchFailure.injected))
    }
}
