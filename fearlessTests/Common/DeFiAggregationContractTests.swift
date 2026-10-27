import XCTest
@testable import fearless

final class DeFiAggregationContractTests: XCTestCase {
    private let alpha = DeFiSourceProbe.row("a", title: "Alpha")
    private let zeta = DeFiSourceProbe.row("z", title: "Zeta")

    private func aggregator(_ sources: [DeFiPositionSourceLoading]) -> DeFiPositionsAggregator {
        DeFiPositionsAggregator(sources: sources, explicitlyUnavailableRows: [])
    }

    func testPositionsSortByTitleThenIdentity() async {
        let same = DeFiSourceProbe.row("b", title: "Alpha")
        let snapshot = await aggregator([DeFiSourceProbe(responses: [.success([zeta, same, alpha])])]).load()
        XCTAssertEqual(snapshot.rows.map(\.id), ["a", "b", "z"])
        XCTAssertTrue(snapshot.hasPositivePositions)
    }

    func testStatusesFollowSortedPositions() async {
        let first = DeFiSourceProbe.row("s1", title: "First", kind: .status)
        let last = DeFiSourceProbe.row("s2", title: "Last", kind: .status)
        let snapshot = await aggregator([DeFiSourceProbe(responses: [.success([last, zeta, first, alpha])])])
            .load()
        XCTAssertEqual(snapshot.rows.map(\.id), ["a", "z", "s1", "s2"])
        XCTAssertTrue(snapshot.hasPartialFailure)
    }

    func testProviderLoadingAndEmptyPlaceholdersDoNotBecomePositions() async {
        let rows = [
            DeFiSourceProbe.row("loading", kind: .loading),
            DeFiSourceProbe.row("empty", kind: .empty)
        ]
        let snapshot = await aggregator([DeFiSourceProbe(responses: [.success(rows)])]).load()
        XCTAssertEqual(snapshot.rows.map(\.kind), [.empty])
        XCTAssertFalse(snapshot.hasPositivePositions)
        XCTAssertFalse(snapshot.hasPartialFailure)
    }

    func testExplicitUnavailableRowSuppressesFalseEmptySuccess() async {
        let status = DeFiSourceProbe.row("unsupported", kind: .status)
        let snapshot = await DeFiPositionsAggregator(sources: [], explicitlyUnavailableRows: [status]).load()
        XCTAssertEqual(snapshot.rows, [status]); XCTAssertTrue(snapshot.hasPartialFailure)
        XCTAssertFalse(snapshot.hasPositivePositions)
    }

    func testFailureInOneSourceDoesNotSkipLaterSource() async {
        let snapshot = await aggregator([
            DeFiSourceProbe(responses: [.failure(DeFiProbeError.offline)]),
            DeFiSourceProbe(feature: .staking, title: "Stake", responses: [.success([alpha])])
        ]).load()
        XCTAssertEqual(snapshot.rows.first, alpha)
        XCTAssertEqual(snapshot.rows.last?.freshness, .unavailable)
        XCTAssertTrue(snapshot.hasPartialFailure)
    }

    func testSuccessfulEmptyRefreshClearsPreviouslyCachedPositions() async {
        let subject = aggregator([DeFiSourceProbe(responses: [
            .success([alpha]), .success([]), .failure(DeFiProbeError.offline)
        ])])
        _ = await subject.load(); let empty = await subject.load(); let failed = await subject.load()
        XCTAssertEqual(empty.rows.map(\.kind), [.empty])
        XCTAssertFalse(failed.hasPositivePositions)
        XCTAssertEqual(failed.rows.first?.freshness, .unavailable)
    }

    func testRecoveryReplacesCachedPositionsAndRemovesFailureStatus() async {
        let subject = aggregator([DeFiSourceProbe(responses: [
            .success([alpha]), .failure(DeFiProbeError.offline), .success([zeta])
        ])])
        _ = await subject.load(); _ = await subject.load(); let recovered = await subject.load()
        XCTAssertEqual(recovered.rows, [zeta]); XCTAssertFalse(recovered.hasPartialFailure)
    }

    func testCachesRemainIsolatedAcrossProviderFeatures() async {
        let farm = DeFiSourceProbe(responses: [.success([alpha]), .failure(DeFiProbeError.offline)])
        let stake = DeFiSourceProbe(
            feature: .staking,
            title: "Farm",
            responses: [.success([zeta]), .success([])]
        )
        let subject = aggregator([farm, stake]); _ = await subject.load(); let result = await subject.load()
        XCTAssertEqual(result.rows.filter { $0.kind == .position }, [alpha])
        XCTAssertEqual(result.rows.last?.feature, .farming)
    }

    func testStatusesAreNotCachedAsSuccessfulPositions() async {
        let status = DeFiSourceProbe.row("partial", kind: .status)
        let subject =
            aggregator([DeFiSourceProbe(responses: [.success([alpha, status]),
                                                    .failure(DeFiProbeError.offline)])])
        _ = await subject.load(); let failed = await subject.load()
        XCTAssertFalse(failed.rows.contains { $0.id == "partial" })
        XCTAssertEqual(failed.rows.filter { $0.kind == .status }.count, 1)
    }

    func testFailureStatusesRetainTheirProviderIdentity() async {
        let subject = aggregator(DeFiFeature.allCases.map {
            DeFiSourceProbe(
                feature: $0,
                title: String(describing: $0),
                responses: [.failure(DeFiProbeError.offline)]
            )
        })
        let result = await subject.load()
        XCTAssertEqual(Set(result.rows.compactMap(\.feature)), Set(DeFiFeature.allCases))
        XCTAssertEqual(Set(result.rows.map(\.id)).count, 5)
        XCTAssertTrue(result.rows.allSatisfy { $0.freshness == .unavailable })
    }

    func testOlderSuccessfulRefreshCannotReplaceNewerCachedPosition() async {
        let entered = expectation(description: "older source started"); let gate = DeFiResponseGate()
        let source = DeFiSourceProbe(
            responses: [.success([alpha]), .success([zeta]), .failure(DeFiProbeError.offline)],
            gates: [gate],
            callbacks: [{ entered.fulfill() }]
        )
        let subject = aggregator([source]); let old = Task { await subject.load() }
        await fulfillment(of: [entered], timeout: 2)
        let current = await subject.load(); XCTAssertEqual(current.rows, [zeta])
        await gate.release(); _ = await old.value
        let failed = await subject.load()
        XCTAssertEqual(failed.rows.filter { $0.kind == .position }, [zeta])
    }

    func testCancelledNoncooperativeRefreshDoesNotSeedTheCache() async {
        let entered = expectation(description: "source started"); let gate = DeFiResponseGate()
        let source = DeFiSourceProbe(
            responses: [.success([alpha]), .failure(DeFiProbeError.offline)],
            gates: [gate],
            callbacks: [{ entered.fulfill() }]
        )
        let subject = aggregator([source]); let cancelled = Task { await subject.load() }
        await fulfillment(of: [entered], timeout: 2); cancelled.cancel()
        await gate.release(); _ = await cancelled.value
        let failed = await subject.load()
        XCTAssertFalse(failed.hasPositivePositions)
        XCTAssertEqual(failed.rows.first?.freshness, .unavailable)
    }

    func testCancelledRefreshDoesNotStartSubsequentProviders() async {
        let entered = expectation(description: "first source started"); let gate = DeFiResponseGate()
        let first = DeFiSourceProbe(
            responses: [.success([alpha])],
            gates: [gate],
            callbacks: [{ entered.fulfill() }]
        )
        let next = DeFiSourceProbe(feature: .staking, title: "Stake", responses: [.success([zeta])])
        let subject = aggregator([first, next]); let cancelled = Task { await subject.load() }
        await fulfillment(of: [entered], timeout: 2); cancelled.cancel()
        await gate.release(); _ = await cancelled.value
        let calls = await next.calls; XCTAssertEqual(calls, 0)
    }

    func testPreCancelledInvocationCannotInvalidateActiveRefreshCache() async {
        let entered = expectation(description: "valid refresh started")
        let validGate = DeFiResponseGate()
        let cancelledGate = DeFiResponseGate()
        let source = DeFiSourceProbe(
            responses: [
                .success([alpha]),
                .failure(DeFiProbeError.offline),
                .failure(DeFiProbeError.offline)
            ],
            gates: [validGate], callbacks: [{ entered.fulfill() }]
        )
        let subject = aggregator([source])
        let valid = Task { await subject.load() }
        await fulfillment(of: [entered], timeout: 2)
        let cancelled = Task {
            await cancelledGate.wait()
            return await subject.load()
        }
        cancelled.cancel()
        await cancelledGate.release(); _ = await cancelled.value
        await validGate.release(); _ = await valid.value
        let failed = await subject.load()
        XCTAssertEqual(failed.rows.filter { $0.kind == .position }, [alpha])
    }
}
