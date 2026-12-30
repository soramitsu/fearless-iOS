import BigInt
import XCTest
@testable import fearless

final class BalanceInteractorOwnershipTests: XCTestCase {
    func testCurrentListenerDeliversTheCurrentWalletBalance() throws {
        let fixture = BalanceInteractorFixture()
        try XCTUnwrap(fixture.adapter.latest).handle(result: .success(fixture.data.balances()))
        flush()
        XCTAssertEqual(fixture.output.balances.count, 1)
        XCTAssertNotNil(try fixture.output.balances.first?.get()[fixture.data.wallet.metaId])
    }

    func testReplacingWalletUnsubscribesTheExactPreviousListener() throws {
        let fixture = BalanceInteractorFixture()
        let old = try XCTUnwrap(fixture.adapter.latest)
        fixture.replace(.wallet(wallet: AccountGenerator.generateMetaAccount()))
        XCTAssertTrue(fixture.adapter.unsubscribed.contains(ObjectIdentifier(old)))
        XCTAssertFalse(fixture.adapter.latest === old)
    }

    func testLatePreviousWalletSubscriptionIsIgnored() throws {
        let fixture = BalanceInteractorFixture()
        let old = try XCTUnwrap(fixture.adapter.latest)
        fixture.replace(.wallet(wallet: AccountGenerator.generateMetaAccount()))
        old.handle(result: .success(fixture.data.balances()))
        flush()
        XCTAssertTrue(fixture.output.balances.isEmpty)
    }

    func testSameAssetRefreshInvalidatesPreviousListener() throws {
        let fixture = BalanceInteractorFixture()
        let old = try XCTUnwrap(fixture.adapter.latest)
        fixture.replace()
        old.handle(result: .success(fixture.data.balances()))
        flush()
        XCTAssertTrue(fixture.output.balances.isEmpty)
    }

    func testReturningToOriginalWalletDoesNotReviveItsEarlierListener() throws {
        let fixture = BalanceInteractorFixture()
        let old = try XCTUnwrap(fixture.adapter.latest)
        fixture.replace(.wallet(wallet: AccountGenerator.generateMetaAccount()))
        fixture.replace()
        old.handle(result: .success(fixture.data.balances()))
        flush()
        XCTAssertTrue(fixture.output.balances.isEmpty)
    }

    func testPreviousListenerTypeRemainsBoundToItsOriginalWallet() throws {
        let fixture = BalanceInteractorFixture()
        let old = try XCTUnwrap(fixture.adapter.latest)
        fixture.replace(.wallet(wallet: AccountGenerator.generateMetaAccount()))
        guard case let .chainAsset(wallet, asset) = old.type
        else { return XCTFail("Old listener changed scope") }
        XCTAssertEqual(wallet.metaId, fixture.data.wallet.metaId)
        XCTAssertEqual(asset, fixture.data.asset)
    }

    func testQueuedBalanceIsDiscardedAfterContextReplacement() throws {
        let fixture = BalanceInteractorFixture()
        let listener = try XCTUnwrap(fixture.adapter.latest)
        let balances = fixture.data.balances()
        DispatchQueue.main.async { listener.handle(result: .success(balances)) }
        fixture.replace(.wallet(wallet: AccountGenerator.generateMetaAccount()))
        flush()
        flush()
        XCTAssertTrue(fixture.output.balances.isEmpty)
    }

    func testBackgroundSubscriptionDeliversOnMainQueue() throws {
        let fixture = BalanceInteractorFixture()
        let listener = try XCTUnwrap(fixture.adapter.latest)
        let delivered = expectation(description: "Balance delivered on main")
        fixture.output.balanceOnMain = { onMain in
            XCTAssertTrue(onMain)
            delivered.fulfill()
        }
        let balances = fixture.data.balances()
        DispatchQueue.global().async { listener.handle(result: .success(balances)) }
        wait(for: [delivered], timeout: 1)
    }

    func testWeakAdapterDoesNotLoseTheCurrentListener() throws {
        let fixture = BalanceInteractorFixture()
        fixture.adapter.retainListeners = false
        fixture.adapter.listeners.removeAll()
        fixture.replace()
        try XCTUnwrap(fixture.adapter.latest).handle(result: .success(fixture.data.balances()))
        flush()
        XCTAssertEqual(fixture.output.balances.count, 1)
    }

    func testEveryPresentationModeUsesItsOwnAdapterEntryPoint() {
        let fixture = BalanceInteractorFixture()
        fixture.replace(.wallet(wallet: fixture.data.wallet))
        fixture.replace(.chainAssets(chainAssets: [fixture.data.asset], wallet: fixture.data.wallet))
        fixture.replace(.networkManagement(wallet: fixture.data.wallet))
        XCTAssertEqual(fixture.adapter.modes, ["asset", "wallet", "assets", "network"])
        XCTAssertEqual(fixture.provider.minimum.completions.count, 1)
    }

    func testOldMinimumSuccessIsIgnoredAfterAssetReplacement() {
        let fixture = BalanceInteractorFixture()
        fixture.replace(.wallet(wallet: fixture.data.wallet))
        fixture.provider.minimum.completions[0](.success(100))
        flush()
        XCTAssertTrue(fixture.output.minimums.isEmpty)
    }

    func testOldMinimumFailureIsIgnoredAfterSameAssetRefresh() {
        let fixture = BalanceInteractorFixture()
        fixture.replace()
        fixture.provider.minimum.completions[0](.failure(URLError(.timedOut)))
        flush()
        XCTAssertTrue(fixture.output.minimums.isEmpty)
    }

    func testQueuedMinimumIsDiscardedAfterReplacement() {
        let fixture = BalanceInteractorFixture()
        let completion = fixture.provider.minimum.completions[0]
        DispatchQueue.main.async { completion(.success(100)) }
        fixture.replace()
        flush()
        flush()
        XCTAssertTrue(fixture.output.minimums.isEmpty)
    }

    func testCurrentMinimumStillDelivers() throws {
        let fixture = BalanceInteractorFixture()
        fixture.provider.minimum.completions[0](.success(100))
        flush()
        XCTAssertEqual(try fixture.output.minimums.first?.get(), 100)
    }

    func testOldLocksSuccessIsIgnoredAfterAssetReplacement() throws {
        let fixture = BalanceInteractorFixture()
        fixture.replace(.wallet(wallet: fixture.data.wallet))
        try fixture.completeLocks(0)
        flush()
        XCTAssertTrue(fixture.output.locks.isEmpty)
    }

    func testOldLocksFailureIsIgnoredAfterSameAssetRefresh() throws {
        let fixture = BalanceInteractorFixture()
        fixture.replace()
        try fixture.completeLocks(0, result: .failure(URLError(.timedOut)))
        flush()
        XCTAssertTrue(fixture.output.locks.isEmpty)
    }

    func testQueuedLocksAreDiscardedAfterReplacement() throws {
        let fixture = BalanceInteractorFixture()
        try fixture.completeLocks(0)
        fixture.replace()
        flush()
        XCTAssertTrue(fixture.output.locks.isEmpty)
    }

    func testCurrentLocksStillDeliver() throws {
        let fixture = BalanceInteractorFixture()
        try fixture.completeLocks(0)
        flush()
        XCTAssertEqual(fixture.output.locks.count, 1)
        XCTAssertEqual(try fixture.output.locks.first?.get()?.count, 0)
    }

    func testUnavailableDependenciesKeepTheWalletSubscriptionWorking() throws {
        let fixture = BalanceInteractorFixture()
        fixture.provider.available = false
        fixture.replace()
        XCTAssertEqual(fixture.provider.minimum.completions.count, 1)
        try XCTUnwrap(fixture.adapter.latest).handle(result: .success(fixture.data.balances()))
        flush()
        XCTAssertEqual(fixture.output.balances.count, 1)
    }

    private func flush() {
        let drained = expectation(description: "Balance callback delivery")
        DispatchQueue.main.async { drained.fulfill() }
        wait(for: [drained], timeout: 1)
    }
}
