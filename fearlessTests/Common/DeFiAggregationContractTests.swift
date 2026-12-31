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

    func testRefreshCancelledBeforeItStartsAsksNoProvider() async {
        let gate = DeFiResponseGate()
        let source = DeFiSourceProbe(responses: [.success([alpha])])
        let subject = aggregator([source])
        let cancelled = Task { await gate.wait(); return await subject.load() }
        cancelled.cancel(); await gate.release(); _ = await cancelled.value
        let calls = await source.calls; XCTAssertEqual(calls, 0)
    }

    func testSlowProviderDoesNotHideTheOthers() async {
        let gate = DeFiResponseGate()
        let slow = DeFiSourceProbe(feature: .polkamarkt, title: "Polkamarkt", responses: [.success([zeta])], gates: [gate])
        let fast = DeFiSourceProbe(responses: [.success([alpha])])
        let subject = aggregator([slow, fast])
        let updates = DeFiSnapshotRecorder()
        let shown = expectation(description: "the fast provider is shown")
        let load = Task {
            await subject.load { snapshot in
                await updates.append(snapshot)
                if snapshot.rows.contains(self.alpha) { shown.fulfill() }
            }
        }
        await fulfillment(of: [shown], timeout: 2)
        let partial = await updates.snapshots
        XCTAssertEqual(partial.first?.rows, [.loadingPositions])
        XCTAssertEqual(partial.last?.rows, [alpha, .loading("Polkamarkt")])
        await gate.release()
        let complete = await load.value
        XCTAssertEqual(complete.rows, [alpha, zeta])
    }

    func testProviderThatNeverAnswersBecomesARetryableFailure() async {
        let stuck = DeFiSourceProbe(
            feature: .staking, title: "Dead node", responses: [.success([zeta])], gates: [DeFiResponseGate()]
        )
        let ready = DeFiSourceProbe(responses: [.success([alpha]), .success([alpha])])
        let subject = DeFiPositionsAggregator(sourceTimeout: 0.2) { DeFiPositionProviders(sources: [stuck, ready]) }
        let snapshot = await subject.load()
        XCTAssertEqual(snapshot.rows.map(\.id), ["a", "status:staking:unavailable"])
        let retried = await subject.load()
        XCTAssertEqual(retried.rows.first, alpha)
        XCTAssertFalse(retried.hasPartialFailure)
    }

    func testRefreshKeepsTheLastPositionsOnScreenWhileItRuns() async {
        let subject = aggregator([DeFiSourceProbe(responses: [.success([alpha]), .success([zeta])])])
        _ = await subject.load()
        let updates = DeFiSnapshotRecorder()
        let refreshed = await subject.load { await updates.append($0) }
        let partial = await updates.snapshots
        XCTAssertEqual(partial.map(\.rows), [[alpha, .loading("Farming")]])
        XCTAssertEqual(refreshed.rows, [zeta])
    }

    func testProvidersAreRebuiltOnEveryRefresh() async {
        var connected = false
        let source = DeFiSourceProbe(responses: [.success([alpha])])
        let subject = DeFiPositionsAggregator {
            connected ? DeFiPositionProviders(sources: [source]) : DeFiPositionProviders(note: "offline")
        }
        let before = await subject.load(); connected = true; let after = await subject.load()
        XCTAssertEqual(before.note, "offline"); XCTAssertEqual(before.rows.map(\.kind), [.empty])
        XCTAssertNil(after.note); XCTAssertEqual(after.rows, [alpha])
    }

    func testSeveralFailuresShareOneRowThatNamesThem() async {
        let failing = [DeFiFeature.staking, .polkamarkt, .staking].enumerated().map { index, feature in
            DeFiSourceProbe(feature: feature, title: "Source \(index)", responses: [.failure(DeFiProbeError.offline)])
        }
        let snapshot = await aggregator(failing + [DeFiSourceProbe(responses: [.success([alpha])])]).load()
        XCTAssertEqual(snapshot.rows.count, 4)
        XCTAssertEqual(snapshot.displayRows.map(\.id), ["a", "status:unavailable"])
        XCTAssertEqual(snapshot.displayRows.last?.subtitle, "Staking and Polkamarkt. Tap to try again.")

        let single = await aggregator([failing[0]]).load()
        XCTAssertEqual(single.displayRows, single.rows)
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

private actor DeFiSnapshotRecorder {
    private(set) var snapshots: [DeFiPositionsSnapshot] = []
    func append(_ snapshot: DeFiPositionsSnapshot) { snapshots.append(snapshot) }
}
