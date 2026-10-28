@testable import fearless
import SSFUtils
import XCTest

final class ParachainScalarOperationTests: XCTestCase {
    func testRoundPreservesAllThreeRawBlockAndRoundValues() throws {
        let fixture = try ParachainOperationFixture()
        try fixture.storage.put(.round, value: ["current": "23", "first": "100", "length": "20"])
        let result = try XCTUnwrap(fixture.execute(fixture.factory.round()))
        XCTAssertEqual(result.current, 23); XCTAssertEqual(result.first, 100); XCTAssertEqual(result.length, 20)
    }

    func testCommissionIsReturnedWithoutChangingPerbillUnits() throws {
        let fixture = try ParachainOperationFixture()
        try fixture.storage.put(.collatorCommission, value: "200000000")
        XCTAssertEqual(try fixture.execute(fixture.factory.commission()), "200000000")
        XCTAssertEqual(fixture.storage.requestedPaths, [.collatorCommission])
    }

    func testStakedAmountKeepsIntegerPrecisionAboveDoubleRange() throws {
        let fixture = try ParachainOperationFixture()
        try fixture.storage.put(.staked, value: "900719925474099312345")
        XCTAssertEqual(try fixture.execute(fixture.factory.staked()), "900719925474099312345")
    }

    func testCurrentBlockIsFetchedFromSystemNumber() throws {
        let fixture = try ParachainOperationFixture()
        try fixture.storage.put(.currentBlock, value: "12345678")
        XCTAssertEqual(try fixture.execute(fixture.factory.currentBlock()), "12345678")
        XCTAssertEqual(fixture.storage.requestedPaths, [.currentBlock])
    }

    func testAbsentScalarStorageRemainsUnavailable() throws {
        let fixture = try ParachainOperationFixture()
        XCTAssertNil(try fixture.execute(fixture.factory.round()))
        XCTAssertNil(try fixture.execute(fixture.factory.commission()))
        XCTAssertNil(try fixture.execute(fixture.factory.staked()))
        XCTAssertNil(try fixture.execute(fixture.factory.currentBlock()))
    }

    func testScalarStorageFailuresPropagate() throws {
        let fixture = try ParachainOperationFixture(); fixture.storage.failure = fixture.error
        XCTAssertThrowsError(try fixture.execute(fixture.factory.round()))
        XCTAssertThrowsError(try fixture.execute(fixture.factory.commission()))
        XCTAssertThrowsError(try fixture.execute(fixture.factory.staked()))
        XCTAssertThrowsError(try fixture.execute(fixture.factory.currentBlock()))
    }

    func testRuntimeFailurePreventsStorageLookup() throws {
        let fixture = try ParachainOperationFixture(failingRuntime: true)
        XCTAssertThrowsError(try fixture.execute(fixture.factory.round()))
        XCTAssertTrue(fixture.storage.requestedPaths.isEmpty)
    }

    func testUnavailableRuntimeFailsAllPublicOperationWrappers() throws {
        let fixture = try ParachainOperationFixture(); fixture.registry.hasRuntime = false
        XCTAssertThrowsError(try fixture.execute(fixture.factory.round()))
        XCTAssertThrowsError(try fixture.execute(fixture.factory.commission()))
        XCTAssertThrowsError(try fixture.execute(fixture.factory.staked()))
        XCTAssertThrowsError(try fixture.execute(fixture.factory.currentBlock()))
        XCTAssertThrowsError(try fixture.execute(fixture.factory.collatorInfoOperation(accountId: fixture.first)))
        XCTAssertThrowsError(try fixture.execute(fixture.factory.collatorTopDelegations { [fixture.first] }))
        XCTAssertThrowsError(try fixture.execute(fixture.factory.collatorBottomDelegations { [fixture.first] }))
        XCTAssertThrowsError(try fixture.execute(fixture.factory.collatorAtStake(collatorAccountId: fixture.first)))
        XCTAssertThrowsError(try fixture.execute(fixture.factory.delegatorState { [fixture.first] }))
        XCTAssertThrowsError(try fixture.execute(fixture.factory.delegationScheduledRequests { [fixture.first] }))
        XCTAssertThrowsError(try fixture.execute(fixture.factory.candidateInfos(for: fixture.ids([fixture.first]))))
        XCTAssertThrowsError(try fixture.execute(fixture.factory.allElectedOperation()))
    }

    func testUnavailableConnectionFailsAllPublicOperationWrappers() throws {
        let fixture = try ParachainOperationFixture(); fixture.registry.hasConnection = false
        XCTAssertThrowsError(try fixture.execute(fixture.factory.round()))
        XCTAssertThrowsError(try fixture.execute(fixture.factory.commission()))
        XCTAssertThrowsError(try fixture.execute(fixture.factory.staked()))
        XCTAssertThrowsError(try fixture.execute(fixture.factory.currentBlock()))
        XCTAssertThrowsError(try fixture.execute(fixture.factory.collatorInfoOperation(accountId: fixture.first)))
        XCTAssertThrowsError(try fixture.execute(fixture.factory.collatorTopDelegations { [fixture.first] }))
        XCTAssertThrowsError(try fixture.execute(fixture.factory.collatorBottomDelegations { [fixture.first] }))
        XCTAssertThrowsError(try fixture.execute(fixture.factory.collatorAtStake(collatorAccountId: fixture.first)))
        XCTAssertThrowsError(try fixture.execute(fixture.factory.delegatorState { [fixture.first] }))
        XCTAssertThrowsError(try fixture.execute(fixture.factory.delegationScheduledRequests { [fixture.first] }))
        XCTAssertThrowsError(try fixture.execute(fixture.factory.candidateInfos(for: fixture.ids([fixture.first]))))
        XCTAssertThrowsError(try fixture.execute(fixture.factory.allElectedOperation()))
    }

    func testStorageKeyOperationUsesRequestedPath() throws {
        let fixture = try ParachainOperationFixture()
        let operation = fixture.factory.createStorageKeyOperation(from: .round)
        operation.start()
        XCTAssertEqual(try operation.extractNoCancellableResultData(), try StorageKeyFactory().key(from: .round))
    }
}
