@testable import fearless
import XCTest

final class ParachainCandidateMergeTests: XCTestCase {
    func testRequestedCandidatesMergeIdentityAprAndPrecisionAdjustedStake() throws {
        let fixture = try prepared()
        let result = try XCTUnwrap(fixture.execute(fixture.factory.candidateInfos(for: fixture.ids([fixture.first]))))
        let candidate = try XCTUnwrap(result.first)
        XCTAssertEqual(result.count, 1)
        XCTAssertEqual(candidate.owner, fixture.first)
        XCTAssertEqual(candidate.address, try fixture.address(fixture.first))
        XCTAssertEqual(candidate.amount.decimalValue, Decimal(string: "2.5"))
        XCTAssertEqual(candidate.identity?.name, "Alice")
        XCTAssertEqual(candidate.subqueryData?.apr, 8.5)
        XCTAssertTrue(candidate.oversubscribed)
        XCTAssertTrue(candidate.hasIdentity)
        XCTAssertEqual(fixture.identities.requested, [fixture.first])
        XCTAssertEqual(fixture.rewards.requested, [fixture.first])
    }

    func testOptionalAprFailureDoesNotDiscardValidCandidateMetadata() throws {
        let fixture = try prepared(); fixture.rewards.failure = fixture.error
        let candidate = try XCTUnwrap(
            fixture.execute(fixture.factory.candidateInfos(for: fixture.ids([fixture.first])))?.first
        )
        XCTAssertEqual(candidate.owner, fixture.first)
        XCTAssertNil(candidate.subqueryData)
    }

    func testRequiredIdentityFailurePropagates() throws {
        let fixture = try prepared(); fixture.identities.failure = fixture.error
        XCTAssertThrowsError(try fixture.execute(fixture.factory.candidateInfos(for: fixture.ids([fixture.first]))))
    }

    func testRequiredMetadataFailurePropagates() throws {
        let fixture = try prepared(); fixture.storage.failure = fixture.error
        XCTAssertThrowsError(try fixture.execute(fixture.factory.candidateInfos(for: fixture.ids([fixture.first]))))
    }

    func testEmptyRequestedCandidateMetadataProducesEmptyList() throws {
        let fixture = try ParachainOperationFixture()
        XCTAssertEqual(try fixture.execute(fixture.factory.candidateInfos(for: fixture.ids([]))), [])
    }

    func testCandidateIdOperationFailureDoesNotBecomeAnEmptySuccess() throws {
        let fixture = try prepared()
        let operation = fixture.ids([])
        operation.targetOperation.cancel()
        XCTAssertThrowsError(try fixture.execute(fixture.factory.candidateInfos(for: operation)))
    }

    func testElectedCandidatesExcludePoolMembersOutsideSelectedSet() throws {
        let fixture = try elected()
        let candidates = try XCTUnwrap(fixture.execute(fixture.factory.allElectedOperation()))
        XCTAssertEqual(candidates.map(\.owner), [fixture.first])
        XCTAssertEqual(fixture.identities.requested, [fixture.first])
        XCTAssertEqual(fixture.rewards.requested, [fixture.first])
        XCTAssertEqual(candidates.first?.identity?.name, "Alice")
    }

    func testElectedAndRequestedCandidateAmountsUseConsistentTokenUnits() throws {
        let fixture = try elected()
        let elected = try XCTUnwrap(fixture.execute(fixture.factory.allElectedOperation())?.first)
        let requested = try XCTUnwrap(
            fixture.execute(fixture.factory.candidateInfos(for: fixture.ids([fixture.first])))?.first
        )
        XCTAssertEqual(elected.amount.decimalValue, Decimal(string: "2.5"))
        XCTAssertEqual(elected.amount, requested.amount)
    }

    func testElectedCandidatesIgnoreZeroAprButKeepMetadata() throws {
        let fixture = try elected()
        fixture.rewards.items = [ParachainOperationRewards.Item(collatorId: try fixture.address(fixture.first), apr: 0)]
        let candidate = try XCTUnwrap(fixture.execute(fixture.factory.allElectedOperation())?.first)
        XCTAssertNil(candidate.subqueryData)
        XCTAssertNotNil(candidate.metadata)
    }

    func testElectedCandidatesKeepNonzeroAprForMatchingAddress() throws {
        let fixture = try elected()
        XCTAssertEqual(try fixture.execute(fixture.factory.allElectedOperation())?.first?.subqueryData?.apr, 8.5)
    }

    func testEmptySelectedSetDoesNotReturnUnelectedPoolMembers() throws {
        let fixture = try elected()
        fixture.storage.entries[fearless.StorageCodingPath.selectedCandidates.itemName] = []
        XCTAssertEqual(try fixture.execute(fixture.factory.allElectedOperation()), [])
    }

    func testMissingCandidatePoolRemainsUnavailable() throws {
        let fixture = try ParachainOperationFixture()
        XCTAssertNil(try fixture.execute(fixture.factory.allElectedOperation()))
    }

    private func prepared() throws -> ParachainOperationFixture {
        let fixture = try ParachainOperationFixture()
        let address = try fixture.address(fixture.first)
        try fixture.storage.put(.candidateInfo, key: fixture.key(fixture.first), value: fixture.metadata())
        fixture.identities.identities[address] = AccountIdentity(name: "Alice", parentName: nil)
        fixture.rewards.items = [ParachainOperationRewards.Item(collatorId: address, apr: 8.5)]
        return fixture
    }

    private func elected() throws -> ParachainOperationFixture {
        let fixture = try prepared()
        try fixture.storage.put(.candidatePool, value: [
            ["owner": fixture.first.base64EncodedString(), "amount": "250"],
            ["owner": fixture.second.base64EncodedString(), "amount": "400"]
        ])
        try fixture.storage.put(.selectedCandidates, value: [fixture.first.base64EncodedString()])
        return fixture
    }
}
