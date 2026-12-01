import BigInt
import XCTest
@testable import fearless

@MainActor
final class CrowdloanListReadFlowTests: XCTestCase {
    func testMissingConnectionFailsAllReadChannelsWithoutCreatingAnOperation() async throws {
        let fixture = try CrowdloanListReadFixture()
        fixture.registry.hasConnection = false
        await fixture.activate()
        try await fixture.block()
        assertCrowdloanListFailure(fixture.output.projects.last, matching: ChainRegistryError.connectionUnavailable)
        assertCrowdloanListFailure(
            fixture.output.contributions.last,
            matching: ChainRegistryError.connectionUnavailable
        )
        assertCrowdloanListFailure(fixture.output.leases.last, matching: ChainRegistryError.connectionUnavailable)
        XCTAssertTrue(fixture.factory.requests.isEmpty)
    }

    func testMissingRuntimeFailsAllReadChannelsWithoutCreatingAnOperation() async throws {
        let fixture = try CrowdloanListReadFixture()
        fixture.registry.hasRuntime = false
        await fixture.activate()
        try await fixture.block()
        assertCrowdloanListFailure(fixture.output.projects.last, matching: ChainRegistryError.runtimeMetadaUnavailable)
        assertCrowdloanListFailure(
            fixture.output.contributions.last,
            matching: ChainRegistryError.runtimeMetadaUnavailable
        )
        assertCrowdloanListFailure(fixture.output.leases.last, matching: ChainRegistryError.runtimeMetadaUnavailable)
        XCTAssertTrue(fixture.factory.requests.isEmpty)
    }

    func testEmptyProjectsClearRelatedResultsWithoutQueryingContributionsOrLeases() async throws {
        let fixture = try CrowdloanListReadFixture()
        await fixture.activate()
        try await fixture.block()
        await fixture.run(self)
        XCTAssertTrue(try XCTUnwrap(fixture.output.projects.last).get().isEmpty)
        XCTAssertTrue(try XCTUnwrap(fixture.output.contributions.last).get().isEmpty)
        XCTAssertTrue(try XCTUnwrap(fixture.output.leases.last).get().isEmpty)
        XCTAssertTrue(fixture.factory.requestedContributions.isEmpty)
        XCTAssertTrue(fixture.factory.requestedLeases.isEmpty)
        XCTAssertTrue(fixture.output.deliveredOnMain)
    }

    func testProjectsPreserveOrderAndCombineTypedContributionAndLeaseResults() async throws {
        let fixture = try CrowdloanListReadFixture()
        let projects = try [fixture.fund(2002, index: 9), fixture.fund(2001, index: 8, useFundIndex: true)]
        fixture.factory.projects = .success(projects)
        fixture.factory.contributions = try [
            .trieIndex(9): .success(fixture.contribution(125)),
            .fundIndex(8): .success(nil)
        ]
        fixture.factory.leases = .success([
            ParachainLeaseInfo(paraId: 2002, fundAccountId: Data(repeating: 4, count: 32), leasedAmount: 700),
            ParachainLeaseInfo(paraId: 2001, fundAccountId: Data(repeating: 5, count: 32), leasedAmount: nil)
        ])
        await fixture.activate()
        try await fixture.block()
        await fixture.run(self)
        XCTAssertEqual(try XCTUnwrap(fixture.output.projects.last).get().map(\.paraId), [2002, 2001])
        XCTAssertEqual(fixture.factory.requestedLeases, [[2002, 2001]])
        XCTAssertEqual(fixture.factory.requestedContributions.map { $0.1 }, [.trieIndex(9), .fundIndex(8)])
        XCTAssertEqual(
            fixture.factory.requestedContributions.map { $0.0 },
            [Data(repeating: 1, count: 32), Data(repeating: 1, count: 32)]
        )
        let contributions = try XCTUnwrap(fixture.output.contributions.last).get()
        XCTAssertEqual(Set(contributions.keys), [.trieIndex(9)])
        XCTAssertEqual(contributions[.trieIndex(9)]?.balance, 125)
        let leases = try XCTUnwrap(fixture.output.leases.last).get()
        XCTAssertEqual(Set(leases.keys), [2001, 2002])
        XCTAssertEqual(leases[2002]?.leasedAmount, 700)
        XCTAssertEqual(leases[2001]?.fundAccountId, Data(repeating: 5, count: 32))
        XCTAssertTrue(fixture.output.deliveredOnMain)
    }

    func testUnavailableCrowdloanStorageMapsToThreeEmptySuccessfulResults() async throws {
        let fixture = try CrowdloanListReadFixture()
        fixture.factory.projects = .failure(StorageKeyEncodingOperationError.invalidStoragePath)
        await fixture.activate()
        try await fixture.block()
        await fixture.run(self)
        XCTAssertTrue(try XCTUnwrap(fixture.output.projects.last).get().isEmpty)
        XCTAssertTrue(try XCTUnwrap(fixture.output.contributions.last).get().isEmpty)
        XCTAssertTrue(try XCTUnwrap(fixture.output.leases.last).get().isEmpty)
        XCTAssertTrue(fixture.factory.requestedLeases.isEmpty)
    }

    func testProjectFailureIsForwardedAndALaterBlockCanRetry() async throws {
        let fixture = try CrowdloanListReadFixture()
        fixture.factory.projects = .failure(fixture.error)
        await fixture.activate()
        try await fixture.block()
        await fixture.run(self)
        assertCrowdloanListFailure(fixture.output.projects.last, matching: fixture.error)
        assertCrowdloanListFailure(fixture.output.contributions.last, matching: fixture.error)
        assertCrowdloanListFailure(fixture.output.leases.last, matching: fixture.error)
        fixture.factory.projects = .success([])
        try await fixture.block(11)
        await fixture.run(self)
        XCTAssertEqual(fixture.factory.requests.count, 2)
        XCTAssertTrue(try XCTUnwrap(fixture.output.projects.last).get().isEmpty)
    }

    func testPendingProjectFetchIsSharedAcrossBlockChangesAndRefresh() async throws {
        let fixture = try CrowdloanListReadFixture()
        await fixture.activate()
        try await fixture.block(10)
        try await fixture.block(11)
        fixture.interactor.refresh()
        XCTAssertEqual(fixture.factory.requests.count, 1)
        XCTAssertEqual(try fixture.output.blocks.map { try $0.get() }, [10, 11])
        await fixture.run(self)
        try await fixture.block(12)
        await fixture.run(self)
        XCTAssertEqual(fixture.factory.requests.count, 2)
    }

    func testContributionStorageAbsenceDoesNotDiscardProjectsOrLeaseData() async throws {
        let fixture = try CrowdloanListReadFixture()
        fixture.factory.projects = try .success([fixture.fund(2000, index: 7)])
        fixture.factory.contributions[.trieIndex(7)] = .failure(StorageKeyEncodingOperationError.invalidStoragePath)
        fixture.factory.leases = .success([ParachainLeaseInfo(paraId: 2000, fundAccountId: Data(), leasedAmount: 99)])
        await fixture.activate()
        try await fixture.block()
        await fixture.run(self)
        XCTAssertEqual(try XCTUnwrap(fixture.output.projects.last).get().map(\.paraId), [2000])
        XCTAssertTrue(try XCTUnwrap(fixture.output.contributions.last).get().isEmpty)
        XCTAssertEqual(try XCTUnwrap(fixture.output.leases.last).get()[2000]?.leasedAmount, 99)
    }

    func testContributionFailureDoesNotBecomeAnEmptySuccessOrHideProjects() async throws {
        let fixture = try CrowdloanListReadFixture()
        fixture.factory.projects = try .success([fixture.fund(2000, index: 7)])
        fixture.factory.contributions[.trieIndex(7)] = .failure(fixture.error)
        await fixture.activate()
        try await fixture.block()
        await fixture.run(self)
        assertCrowdloanListFailure(fixture.output.contributions.last, matching: fixture.error)
        XCTAssertEqual(try XCTUnwrap(fixture.output.projects.last).get().map(\.paraId), [2000])
        XCTAssertTrue(try XCTUnwrap(fixture.output.leases.last).get().isEmpty)
    }

    func testLeaseStorageAbsenceDoesNotDiscardContributions() async throws {
        let fixture = try CrowdloanListReadFixture()
        fixture.factory.projects = try .success([fixture.fund(2000, index: 7)])
        fixture.factory.contributions[.trieIndex(7)] = try .success(fixture.contribution(25))
        fixture.factory.leases = .failure(StorageKeyEncodingOperationError.invalidStoragePath)
        await fixture.activate()
        try await fixture.block()
        await fixture.run(self)
        XCTAssertTrue(try XCTUnwrap(fixture.output.leases.last).get().isEmpty)
        XCTAssertEqual(try XCTUnwrap(fixture.output.contributions.last).get()[.trieIndex(7)]?.balance, 25)
    }

    func testLeaseFailureIsForwardedIndependentlyOfContributionSuccess() async throws {
        let fixture = try CrowdloanListReadFixture()
        fixture.factory.projects = try .success([fixture.fund(2000, index: 7)])
        fixture.factory.leases = .failure(fixture.error)
        await fixture.activate()
        try await fixture.block()
        await fixture.run(self)
        assertCrowdloanListFailure(fixture.output.leases.last, matching: fixture.error)
        XCTAssertTrue(try XCTUnwrap(fixture.output.contributions.last).get().isEmpty)
        XCTAssertEqual(fixture.output.projects.count, 1)
    }

    func testChangingChainUsesItsSpecificAccountForContributionRequests() async throws {
        let fixture = try CrowdloanListReadFixture()
        fixture.factory.projects = try .success([fixture.fund(2000, index: 7)])
        await fixture.activate()
        try await fixture.block()
        await fixture.run(self)
        await fixture.activate(fixture.second)
        try await fixture.block(11, chain: fixture.second)
        await fixture.run(self)
        XCTAssertEqual(
            fixture.factory.requestedContributions.map { $0.0 },
            [Data(repeating: 1, count: 32), Data(repeating: 2, count: 32)]
        )
        XCTAssertEqual(fixture.registry.requestedConnections, [fixture.first.chainId, fixture.second.chainId])
        XCTAssertEqual(try XCTUnwrap(fixture.output.chains.last).get().chainId, fixture.second.chainId)
    }
}
