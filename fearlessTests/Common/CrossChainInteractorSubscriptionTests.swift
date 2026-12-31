import BigInt
import XCTest
@testable import fearless

@MainActor
final class CrossChainInteractorSubscriptionTests: XCTestCase {
    private func ready() async throws -> CrossChainInteractorFixture {
        let fixture = try CrossChainInteractorFixture()
        await fixture.setup(self)
        fixture.interactor.didReceive(originChainAsset: fixture.form.origin)
        return fixture
    }

    private func drain() async {
        await withCheckedContinuation { continuation in
            DispatchQueue.main.async { continuation.resume() }
        }
    }

    private func deliver(
        _ handler: AccountInfoSubscriptionAdapterHandler,
        to fixture: CrossChainInteractorFixture,
        account: Data? = nil
    ) {
        handler.handleAccountInfo(
            result: .success(AccountInfo(ethBalance: 20)),
            accountId: account ?? fixture.form.accountId,
            chainAsset: fixture.form.origin
        )
    }

    func testRuntimeSetupDeliversOnMainThread() async throws {
        let fixture = try CrossChainInteractorFixture()
        await fixture.setup(self)
        XCTAssertTrue(fixture.output.setupWasOnMain)
    }

    func testCurrentSubscriptionStillDeliversBalance() async throws {
        let fixture = try await ready()
        deliver(try XCTUnwrap(fixture.subscriptions.latestHandler), to: fixture)
        await drain()
        XCTAssertEqual(fixture.output.balances.count, 1)
        XCTAssertEqual(try fixture.output.balances.first?.get()?.data.sendAvailable, BigUInt(20))
    }

    func testRemovedSameAssetSubscriptionCannotDeliverAfterRefresh() async throws {
        let fixture = try await ready()
        let old = try XCTUnwrap(fixture.subscriptions.latestHandler)
        fixture.interactor.didReceive(originChainAsset: fixture.form.origin)
        deliver(old, to: fixture)
        await drain()
        XCTAssertTrue(fixture.output.balances.isEmpty)
        deliver(try XCTUnwrap(fixture.subscriptions.latestHandler), to: fixture)
        await drain()
        XCTAssertEqual(fixture.output.balances.count, 1)
    }

    func testRestoredAssetDoesNotReviveAnOldSubscription() async throws {
        let fixture = try await ready()
        let old = try XCTUnwrap(fixture.subscriptions.latestHandler)
        fixture.interactor.didReceive(originChainAsset: nil)
        fixture.interactor.didReceive(originChainAsset: fixture.form.origin)
        deliver(old, to: fixture)
        await drain()
        XCTAssertTrue(fixture.output.balances.isEmpty)
    }

    func testSubscriptionRejectsAnotherWalletAccount() async throws {
        let fixture = try await ready()
        deliver(
            try XCTUnwrap(fixture.subscriptions.latestHandler), to: fixture,
            account: Data(repeating: 99, count: 32)
        )
        await drain()
        XCTAssertTrue(fixture.output.balances.isEmpty)
    }

    func testCurrentMinimumStillDelivers() async throws {
        let fixture = try await ready()
        try XCTUnwrap(fixture.minimum.completions.last)(.success(7))
        await drain()
        XCTAssertEqual(try fixture.output.minimums.map { try $0.get() }, [7])
    }

    func testRemovedMinimumCannotReplaceRefreshedAssetMinimum() async throws {
        let fixture = try await ready()
        let old = try XCTUnwrap(fixture.minimum.completions.last)
        fixture.interactor.didReceive(originChainAsset: fixture.form.origin)
        try XCTUnwrap(fixture.minimum.completions.last)(.success(20))
        old(.success(10))
        await drain()
        XCTAssertEqual(try fixture.output.minimums.map { try $0.get() }, [20])
    }

    func testAlreadyQueuedMinimumCannotReachClearedAsset() async throws {
        let fixture = try await ready()
        try XCTUnwrap(fixture.minimum.completions.last)(.success(7))
        fixture.interactor.didReceive(originChainAsset: nil)
        await drain()
        XCTAssertTrue(fixture.output.minimums.isEmpty)
    }

    func testClearingOriginReleasesItsSubscription() async throws {
        let fixture = try await ready()
        let resets = fixture.subscriptions.resetCount
        fixture.interactor.didReceive(originChainAsset: nil)
        XCTAssertGreaterThan(fixture.subscriptions.resetCount, resets)
    }
}
