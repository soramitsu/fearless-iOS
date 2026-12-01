import XCTest
@testable import fearless

@MainActor
final class CrowdloanListDisplayAndBalanceTests: XCTestCase {
    func testDisplayUpdatesUseLatestSnapshotAndFilterInvalidParachainIds() async throws {
        let fixture = try CrowdloanListReadFixture(display: true)
        await fixture.activate()
        let url = try XCTUnwrap(fixture.first.externalApi?.crowdloans?.url)
        let provider = try XCTUnwrap(fixture.json.providers[url])
        await provider.emit([.insert(newItem: [fixture.display("1", name: "Old")])])
        XCTAssertEqual(try XCTUnwrap(fixture.output.display.last).get()[1]?.name, "Old")
        await provider.emit([
            .update(newItem: [fixture.display("2", name: "Intermediate")]),
            .update(newItem: [fixture.display("3", name: "Current"), fixture.display("bad", name: "Invalid")])
        ])
        let result = try XCTUnwrap(fixture.output.display.last).get()
        XCTAssertEqual(Set(result.keys), [3])
        XCTAssertEqual(result[3]?.name, "Current")
        XCTAssertEqual(provider.options?.alwaysNotifyOnRefresh, true)
        XCTAssertEqual(provider.options?.waitsInProgressSyncOnAdd, false)
    }

    func testEmptyDisplaySnapshotClearsPreviouslyPublishedMetadata() async throws {
        let fixture = try CrowdloanListReadFixture(display: true)
        await fixture.activate()
        let provider = try XCTUnwrap(fixture.json.providers.values.first)
        await provider.emit([.insert(newItem: [fixture.display("1", name: "Old")])])
        await provider.emit([.update(newItem: [])])
        XCTAssertEqual(fixture.output.display.count, 2)
        XCTAssertTrue(try XCTUnwrap(fixture.output.display.last).get().isEmpty)
        await provider.emit([])
        XCTAssertEqual(fixture.output.display.count, 2)
    }

    func testDisplayProviderFailureIsForwardedAfterAValidSnapshot() async throws {
        let fixture = try CrowdloanListReadFixture(display: true)
        await fixture.activate()
        let provider = try XCTUnwrap(fixture.json.providers.values.first)
        await provider.emit([.insert(newItem: [fixture.display("1", name: "Control")])])
        XCTAssertEqual(try XCTUnwrap(fixture.output.display.last).get()[1]?.name, "Control")
        await provider.fail(fixture.error)
        assertCrowdloanListFailure(fixture.output.display.last, matching: fixture.error)
        XCTAssertEqual(fixture.output.display.count, 2)
    }

    /// Unexecuted regression hypothesis: provider construction errors currently disappear behind try?.
    func testDisplayProviderCreationFailureIsReportedToThePresenter() async throws {
        let fixture = try CrowdloanListReadFixture(display: true)
        fixture.json.error = fixture.error
        await fixture.activate()
        XCTAssertEqual(fixture.json.requests.count, 1)
        XCTAssertEqual(fixture.output.chains.count, 1)
        assertCrowdloanListFailure(fixture.output.display.last, matching: fixture.error)
    }

    /// Unexecuted regression hypothesis: deletion should remove stale cached metadata from the screen.
    func testDisplayDeletionClearsPreviouslyPublishedMetadata() async throws {
        let fixture = try CrowdloanListReadFixture(display: true)
        await fixture.activate()
        let provider = try XCTUnwrap(fixture.json.providers.values.first)
        await provider.emit([.insert(newItem: [fixture.display("1", name: "Old")])])
        XCTAssertEqual(try XCTUnwrap(fixture.output.display.last).get()[1]?.name, "Old")
        await provider.emit([.delete(deletedIdentifier: "display-snapshot")])
        XCTAssertEqual(fixture.output.display.count, 2)
        XCTAssertTrue(try XCTUnwrap(fixture.output.display.last).get().isEmpty)
    }

    func testRefreshReusesDisplayProviderAndRequestsFreshProjectsAndConstants() async throws {
        let fixture = try CrowdloanListReadFixture(display: true)
        await fixture.activate()
        let provider = try XCTUnwrap(fixture.json.providers.values.first)
        XCTAssertEqual(fixture.registry.runtime.coderRequests, 3)
        fixture.interactor.refresh()
        XCTAssertEqual(provider.refreshes, 1)
        XCTAssertEqual(fixture.json.requests.count, 1)
        XCTAssertEqual(fixture.registry.runtime.coderRequests, 6)
        XCTAssertEqual(fixture.factory.requests.count, 1)
        await fixture.run(self)
        XCTAssertTrue(try XCTUnwrap(fixture.output.projects.last).get().isEmpty)
    }

    func testAccountInfoSuccessAbsenceAndFailureAreForwardedForSelectedChain() async throws {
        let fixture = try CrowdloanListReadFixture()
        await fixture.activate()
        let asset = try XCTUnwrap(fixture.balances.assets.first?.first)
        let account = try XCTUnwrap(fixture.wallet.fetch(for: fixture.first.accountRequest())?.accountId)
        fixture.balances.handler?.handleAccountInfo(
            result: .success(AccountInfo(ethBalance: 19)),
            accountId: account,
            chainAsset: asset
        )
        XCTAssertEqual(try XCTUnwrap(fixture.output.balances.last).get()?.data.free, 19)
        fixture.balances.handler?.handleAccountInfo(result: .success(nil), accountId: account, chainAsset: asset)
        XCTAssertNil(try XCTUnwrap(fixture.output.balances.last).get())
        fixture.balances.handler?.handleAccountInfo(
            result: .failure(fixture.error),
            accountId: account,
            chainAsset: asset
        )
        assertCrowdloanListFailure(fixture.output.balances.last, matching: fixture.error)
        XCTAssertEqual(fixture.output.balances.count, 3)
    }

    func testLateBalanceFromPreviousChainCannotReplaceCurrentChainBalance() async throws {
        let fixture = try CrowdloanListReadFixture()
        await fixture.activate()
        let oldAsset = try XCTUnwrap(fixture.balances.assets.first?.first)
        let oldAccount = try XCTUnwrap(fixture.wallet.fetch(for: fixture.first.accountRequest())?.accountId)
        await fixture.activate(fixture.second)
        let currentAsset = try XCTUnwrap(fixture.balances.assets.last?.first)
        let currentAccount = try XCTUnwrap(fixture.wallet.fetch(for: fixture.second.accountRequest())?.accountId)
        fixture.balances.handler?.handleAccountInfo(
            result: .success(AccountInfo(ethBalance: 50)),
            accountId: currentAccount,
            chainAsset: currentAsset
        )
        fixture.balances.handler?.handleAccountInfo(
            result: .success(AccountInfo(ethBalance: 999)),
            accountId: oldAccount,
            chainAsset: oldAsset
        )
        XCTAssertEqual(fixture.output.balances.count, 1)
        XCTAssertEqual(try XCTUnwrap(fixture.output.balances.last).get()?.data.free, 50)
    }

    func testBlockProviderFailureStillRefreshesProjectsAndReportsTheOriginalError() async throws {
        let fixture = try CrowdloanListReadFixture()
        await fixture.activate()
        let provider = try XCTUnwrap(fixture.local.blocks[fixture.first.chainId])
        await provider.fail(fixture.error)
        assertCrowdloanListFailure(fixture.output.blocks.last, matching: fixture.error)
        XCTAssertEqual(fixture.factory.requests.count, 1)
        await fixture.run(self)
        XCTAssertTrue(try XCTUnwrap(fixture.output.projects.last).get().isEmpty)
        XCTAssertEqual(provider.options?.alwaysNotifyOnRefresh, false)
    }

    func testRuntimeCoderFailureReachesAllThreeConstantChannels() async throws {
        let fixture = try CrowdloanListReadFixture()
        await fixture.activate()
        await fixture.run(self, until: [.blockTime, .period, .offset])
        assertCrowdloanListFailure(fixture.output.blockTimes.last, matching: fixture.registry.runtime.failure)
        assertCrowdloanListFailure(fixture.output.periods.last, matching: fixture.registry.runtime.failure)
        assertCrowdloanListFailure(fixture.output.offsets.last, matching: fixture.registry.runtime.failure)
    }

    /// Unexecuted regression hypothesis: the missing-runtime branch omits the offset failure.
    func testMissingRuntimeTerminatesAllThreeConstantChannels() async throws {
        let fixture = try CrowdloanListReadFixture()
        fixture.registry.hasRuntime = false
        await fixture.activate()
        assertCrowdloanListFailure(
            fixture.output.blockTimes.last,
            matching: ChainRegistryError.runtimeMetadaUnavailable
        )
        assertCrowdloanListFailure(fixture.output.periods.last, matching: ChainRegistryError.runtimeMetadaUnavailable)
        assertCrowdloanListFailure(fixture.output.offsets.last, matching: ChainRegistryError.runtimeMetadaUnavailable)
    }

    func testDisplayBatchUsesItsLastDeletionOrReplacement() async throws {
        let fixture = try CrowdloanListReadFixture(display: true)
        await fixture.activate()
        let provider = try XCTUnwrap(fixture.json.providers.values.first)
        await provider.emit([
            .insert(newItem: [fixture.display("1", name: "Deleted")]),
            .delete(deletedIdentifier: "display-snapshot")
        ])
        XCTAssertEqual(fixture.output.display.count, 1)
        XCTAssertTrue(try XCTUnwrap(fixture.output.display.last).get().isEmpty)
        await provider.emit([
            .delete(deletedIdentifier: "display-snapshot"),
            .insert(newItem: [fixture.display("2", name: "Replacement")])
        ])
        XCTAssertEqual(fixture.output.display.count, 2)
        XCTAssertEqual(try XCTUnwrap(fixture.output.display.last).get()[2]?.name, "Replacement")
    }
}
