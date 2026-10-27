import BigInt
@testable import fearless
import XCTest

final class ParachainStorageMappingTests: XCTestCase {
    func testTopDelegationsMapsRequestedAccountAndTokenAmounts() throws {
        let fixture = try ParachainOperationFixture()
        try fixture.storage.put(.topDelegations, key: fixture.key(fixture.first), value: [
            "delegations": [["owner": fixture.second.base64EncodedString(), "amount": "125"]]
        ])
        let values = try XCTUnwrap(fixture.execute(fixture.factory.collatorTopDelegations { [fixture.first] }))
        XCTAssertEqual(values[try fixture.address(fixture.first)]?.delegations.first?.owner, fixture.second)
        XCTAssertEqual(values[try fixture.address(fixture.first)]?.delegations.first?.amount, 125)
        XCTAssertEqual(fixture.storage.accountParameters, [fixture.first])
    }

    func testBottomDelegationsRemainSeparateFromTopDelegations() throws {
        let fixture = try ParachainOperationFixture()
        try fixture.storage.put(.bottomDelegations, key: fixture.key(fixture.second), value: ["delegations": []])
        let values = try XCTUnwrap(fixture.execute(fixture.factory.collatorBottomDelegations { [fixture.second] }))
        XCTAssertEqual(values.keys.sorted(), [try fixture.address(fixture.second)])
        XCTAssertEqual(values.values.first?.delegations, [])
        XCTAssertEqual(fixture.storage.requestedPaths, [.bottomDelegations])
    }

    func testAbsentDelegationStorageOmitsAccountInsteadOfFabricatingPosition() throws {
        let fixture = try ParachainOperationFixture()
        try fixture.storage.put(.topDelegations, key: fixture.key(fixture.first), value: nil)
        XCTAssertEqual(try fixture.execute(fixture.factory.collatorTopDelegations { [fixture.first] }), [:])
    }

    func testDelegatorStateKeepsTotalPendingDecreaseAndStatus() throws {
        let fixture = try ParachainOperationFixture()
        try fixture.storage.put(.delegatorState, key: fixture.key(fixture.first), value: [
            "id": fixture.first.base64EncodedString(), "delegations": [], "total": "900", "lessTotal": "125",
            "status": ["Leaving"]
        ])
        let value = try XCTUnwrap(
            fixture.execute(fixture.factory.delegatorState { [fixture.first] })?[fixture.address(fixture.first)]
        )
        XCTAssertEqual(value.id, fixture.first)
        XCTAssertEqual(value.total, 900)
        XCTAssertEqual(value.lessTotal, 125)
        XCTAssertEqual(value.status, .leaving)
    }

    func testScheduledRequestsKeepExecutableRoundAndActionAmount() throws {
        let fixture = try ParachainOperationFixture()
        try fixture.storage.put(.delegationScheduledRequests, key: fixture.key(fixture.first), value: [[
            "delegator": fixture.second.base64EncodedString(), "whenExecutable": "23", "action": ["Decrease", "100"]
        ]])
        let values = try XCTUnwrap(fixture.execute(fixture.factory.delegationScheduledRequests { [fixture.first] }))
        let request = try XCTUnwrap(values[try fixture.address(fixture.first)]?.first)
        XCTAssertEqual(request.delegator, fixture.second)
        XCTAssertEqual(request.whenExecutable, 23)
        XCTAssertEqual(request.action, .decrease(amount: 100))
    }

    func testCollatorMetadataMapsBondCapacityAndStatus() throws {
        let fixture = try ParachainOperationFixture()
        try fixture.storage.put(
            .candidateInfo, key: fixture.key(fixture.first), value: fixture.metadata(status: "Idle")
        )
        let result = try XCTUnwrap(fixture.execute(fixture.factory.collatorInfoOperation(accountId: fixture.first)))
        XCTAssertEqual(result.bond, 100)
        XCTAssertEqual(result.totalCounted, 250)
        XCTAssertEqual(result.topCapacity, .full)
        XCTAssertEqual(result.status, .idle)
        XCTAssertEqual(fixture.storage.accountParameters, [fixture.first])
    }

    func testMissingCollatorMetadataReturnsNil() throws {
        let fixture = try ParachainOperationFixture()
        XCTAssertNil(try fixture.execute(fixture.factory.collatorInfoOperation(accountId: fixture.first)))
    }

    func testSnapshotQueriesCurrentRoundAndRequestedCollator() throws {
        let fixture = try ParachainOperationFixture()
        try fixture.storage.put(.round, value: ["current": "23", "first": "100", "length": "20"])
        try fixture.storage.put(
            .atStake, key: fixture.key(fixture.first), value: ["bond": "100", "total": "250", "delegations": []]
        )
        let values = try XCTUnwrap(fixture.execute(fixture.factory.collatorAtStake(collatorAccountId: fixture.first)))
        XCTAssertEqual(values[try fixture.address(fixture.first)]?.total, 250)
        XCTAssertEqual(fixture.storage.roundParameter, 23)
        XCTAssertEqual(fixture.storage.snapshotAccount, fixture.first)
    }

    func testMissingCurrentRoundUsesGenesisSnapshotFallback() throws {
        let fixture = try ParachainOperationFixture()
        XCTAssertEqual(try fixture.execute(fixture.factory.collatorAtStake(collatorAccountId: fixture.first)), [:])
        XCTAssertEqual(fixture.storage.roundParameter, 0)
    }

    func testAccountClosureFailurePropagatesWithoutRequestingStorage() throws {
        let fixture = try ParachainOperationFixture()
        XCTAssertThrowsError(try fixture.execute(fixture.factory.collatorTopDelegations { throw fixture.error }))
        XCTAssertTrue(fixture.storage.requestedPaths.isEmpty)
    }

    func testStorageFailureIsNotReportedAsEmptyDelegations() throws {
        let fixture = try ParachainOperationFixture(); fixture.storage.failure = fixture.error
        XCTAssertThrowsError(try fixture.execute(fixture.factory.collatorBottomDelegations { [fixture.first] })) {
            XCTAssertEqual(($0 as NSError).domain, fixture.error.domain)
        }
    }

    func testInvalidAccountKeyFailsInsteadOfAssociatingDataWithWrongAccount() throws {
        let fixture = try ParachainOperationFixture()
        try fixture.storage.put(.topDelegations, key: Data([1]), value: ["delegations": []])
        XCTAssertThrowsError(try fixture.execute(fixture.factory.collatorTopDelegations { [fixture.first] }))
    }
}
