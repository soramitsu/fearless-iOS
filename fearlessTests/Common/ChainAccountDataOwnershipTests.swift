import BigInt
import XCTest
@testable import fearless

@MainActor
final class ChainAccountDataOwnershipTests: XCTestCase {
    func testSetupFetchesCurrentAssetAndAccount() throws {
        let fixture = ChainAccountDataFixture(); fixture.start()
        XCTAssertEqual(fixture.dependencies.assets.map(\.chainAssetId), [fixture.asset.chainAssetId])
        XCTAssertEqual(fixture.dependencies.account.requests.count, 1)
        XCTAssertEqual(
            fixture.dependencies.account.requests.first?.accountId,
            fixture.wallet.fetch(for: fixture.asset.chain.accountRequest())?.accountId
        )
        XCTAssertEqual(fixture.catalog.completions.count, 1)
    }

    func testCurrentInitialBalanceIsPublishedAndSubscribes() async {
        let fixture = ChainAccountDataFixture(); fixture.start()
        fixture.dependencies.account.complete(0, raw: 1234); await fixture.flush()
        XCTAssertEqual(fixture.output.infos.last?.info?.data.sendAvailable, 1234)
        XCTAssertEqual(fixture.adapter.listeners.count, 1)
    }

    func testPreviousWalletInitialBalanceCannotPublishAfterReplacement() async {
        let fixture = ChainAccountDataFixture(); fixture.start()
        fixture.select(AccountGenerator.generateMetaAccount())
        fixture.dependencies.account.complete(0); await fixture.flush()
        XCTAssertTrue(fixture.output.infos.isEmpty)
    }

    func testPreviousWalletInitialBalanceCannotCreateNewSubscription() async {
        let fixture = ChainAccountDataFixture(); fixture.start()
        fixture.select(AccountGenerator.generateMetaAccount())
        fixture.dependencies.account.complete(0); await fixture.flush()
        XCTAssertTrue(fixture.adapter.listeners.isEmpty)
    }

    func testCurrentReplacementBalanceStillPublishesAndSubscribesCorrectWallet() async throws {
        let fixture = ChainAccountDataFixture(); fixture.start()
        let wallet = AccountGenerator.generateMetaAccount(); fixture.select(wallet)
        fixture.dependencies.account.complete(1, raw: 4321); await fixture.flush()
        XCTAssertEqual(fixture.output.infos.last?.info?.data.sendAvailable, 4321)
        guard case let .chainAsset(boundWallet, asset) = try XCTUnwrap(fixture.adapter.latest).type else {
            return XCTFail("Expected asset listener")
        }
        XCTAssertEqual(boundWallet.metaId, wallet.metaId)
        XCTAssertEqual(asset.chainAssetId, fixture.asset.chainAssetId)
    }

    func testReplacingWalletUnsubscribesExactOldListener() async throws {
        let fixture = ChainAccountDataFixture(); fixture.start(); fixture.dependencies.account
            .complete(0); await fixture.flush()
        let old = try XCTUnwrap(fixture.adapter.latest)
        fixture.select(AccountGenerator.generateMetaAccount())
        XCTAssertTrue(fixture.adapter.unsubscribed.contains(ObjectIdentifier(old)))
    }

    func testOldListenerRetainsOriginalIdentityAfterWalletReplacement() async throws {
        let fixture = ChainAccountDataFixture(); fixture.start(); fixture.dependencies.account
            .complete(0); await fixture.flush()
        let old = try XCTUnwrap(fixture.adapter.latest)
        fixture.select(AccountGenerator.generateMetaAccount())
        guard case let .chainAsset(wallet, _) = old.type else { return XCTFail("Expected original asset scope") }
        XCTAssertEqual(wallet.metaId, fixture.wallet.metaId)
    }

    func testPreviousListenerCannotPublishAfterReplacement() async throws {
        let fixture = ChainAccountDataFixture(); fixture.start(); fixture.dependencies.account
            .complete(0); await fixture.flush()
        let old = try XCTUnwrap(fixture.adapter.latest)
        fixture.select(AccountGenerator.generateMetaAccount())
        old.handle(result: .failure(URLError(.timedOut))); await fixture.flush()
        XCTAssertTrue(fixture.output.balances.isEmpty)
    }

    func testCurrentListenerStillDeliversBalanceFailure() async throws {
        let fixture = ChainAccountDataFixture(); fixture.start(); fixture.dependencies.account
            .complete(0); await fixture.flush()
        try XCTUnwrap(fixture.adapter.latest).handle(result: .failure(URLError(.timedOut))); await fixture.flush()
        guard case let .failure(error)? = fixture.output.balances.last else { return XCTFail("Expected current error") }
        XCTAssertEqual((error as? URLError)?.code, .timedOut)
    }

    func testSameWalletRefreshInvalidatesOldInitialFetch() async {
        let fixture = ChainAccountDataFixture(); fixture.start()
        fixture.interactor.processChainsUpdated(event: ChainsUpdatedEvent(updatedChains: [fixture.asset.chain]))
        fixture.dependencies.account.complete(0); await fixture.flush()
        XCTAssertTrue(fixture.output.infos.isEmpty)
        fixture.dependencies.account.complete(1, raw: 2222); await fixture.flush()
        XCTAssertEqual(fixture.output.infos.last?.info?.data.sendAvailable, 2222)
    }

    func testReturningToFirstWalletDoesNotReviveEarlierInitialFetch() async {
        let fixture = ChainAccountDataFixture(); fixture.start()
        fixture.select(AccountGenerator.generateMetaAccount()); fixture.select(fixture.wallet)
        fixture.dependencies.account.complete(0); await fixture.flush()
        XCTAssertTrue(fixture.output.infos.isEmpty)
        fixture.dependencies.account.complete(2, raw: 3333); await fixture.flush()
        XCTAssertEqual(fixture.output.infos.last?.info?.data.sendAvailable, 3333)
    }

    func testOldMinimumSuccessIsDiscardedAfterWalletReplacement() async {
        let fixture = ChainAccountDataFixture(); fixture.start()
        fixture.select(AccountGenerator.generateMetaAccount())
        fixture.dependencies.minimum.completions[0](.success(777)); await fixture.flush()
        XCTAssertTrue(fixture.output.minimums.isEmpty)
    }

    func testOldMinimumFailureIsDiscardedAfterSameContextRefresh() async {
        let fixture = ChainAccountDataFixture(); fixture.start()
        fixture.interactor.processChainsUpdated(event: ChainsUpdatedEvent(updatedChains: [fixture.asset.chain]))
        fixture.dependencies.minimum.completions[0](.failure(URLError(.timedOut))); await fixture.flush()
        XCTAssertTrue(fixture.output.minimums.isEmpty)
    }

    func testCurrentMinimumSuccessStillPublishes() async throws {
        let fixture = ChainAccountDataFixture(); fixture.start()
        fixture.dependencies.minimum.completions[0](.success(555)); await fixture.flush()
        XCTAssertEqual(try fixture.output.minimums.last?.get(), 555)
    }

    func testCurrentMinimumFailureStillPublishes() async {
        let fixture = ChainAccountDataFixture(); fixture.start()
        fixture.dependencies.minimum.completions[0](.failure(URLError(.timedOut))); await fixture.flush()
        guard case let .failure(error)? = fixture.output.minimums.last
        else { return XCTFail("Expected current failure") }
        XCTAssertEqual((error as? URLError)?.code, .timedOut)
    }

    func testWalletContextIsPublishedBeforeSynchronousNewAccountData() {
        let fixture = ChainAccountDataFixture(); fixture.start()
        fixture.dependencies.account.synchronousValue = AccountInfo(ethBalance: 12)
        fixture.select(AccountGenerator.generateMetaAccount())
        XCTAssertEqual(Array(fixture.output.order.prefix(2)), ["wallet", "account"])
    }

    func testCurrentInitialBalanceDeliveredOnMainFromBackgroundFetcher() async {
        let fixture = ChainAccountDataFixture(); fixture.start()
        let done = expectation(description: "Initial balance delivered")
        fixture.output.onInfo = { XCTAssertTrue(Thread.isMainThread); done.fulfill() }
        let fetcher = fixture.dependencies.account
        DispatchQueue.global().async { fetcher.complete(0) }
        await fulfillment(of: [done], timeout: 1)
    }

    func testUnavailableDependenciesDoNotReusePreviousFetcher() {
        let fixture = ChainAccountDataFixture(); fixture.start()
        fixture.dependencies.available = false
        fixture.select(AccountGenerator.generateMetaAccount())
        XCTAssertEqual(fixture.dependencies.account.requests.count, 1)
        XCTAssertEqual(fixture.dependencies.assets.count, 2)
    }

    func testWalletContextInvalidatesOldDataBeforeCallingPresenter() {
        let fixture = ChainAccountDataFixture(); fixture.start()
        fixture.output.onWallet = {
            fixture.dependencies.account.complete(0)
            fixture.catalog.completions[0](.success([fixture.asset]))
        }
        fixture.select(AccountGenerator.generateMetaAccount())
        fixture.output.onWallet = nil
        XCTAssertTrue(fixture.output.infos.isEmpty)
        XCTAssertTrue(fixture.output.catalogs.isEmpty)
        XCTAssertTrue(fixture.adapter.listeners.isEmpty)
    }

    func testAssetContextInvalidatesOldDataBeforeCallingPresenter() {
        let fixture = ChainAccountDataFixture(); fixture.start()
        fixture.catalog.completions[0](.success([fixture.asset]))
        fixture.output.onAsset = {
            fixture.dependencies.account.complete(0)
            fixture.dependencies.minimum.completions[0](.success(999))
        }
        fixture.interactor.update(chain: fixture.asset.chain)
        fixture.output.onAsset = nil
        XCTAssertTrue(fixture.output.infos.isEmpty)
        XCTAssertTrue(fixture.output.minimums.isEmpty)
    }

    func testReentrantWalletReplacementCannotRestartSupersededRequest() {
        let fixture = ChainAccountDataFixture(); fixture.start()
        let newest = AccountGenerator.generateMetaAccount()
        fixture.output.onWallet = {
            fixture.output.onWallet = nil
            fixture.select(newest)
        }
        fixture.select(AccountGenerator.generateMetaAccount())
        XCTAssertEqual(fixture.dependencies.account.requests.count, 2)
        XCTAssertEqual(fixture.output.wallets.last?.metaId, newest.metaId)
        fixture.dependencies.account.complete(1)
        XCTAssertEqual(fixture.adapter.listeners.count, 1)
    }

    func testMissingLocksStopsOldSynchronousDeliveryAfterReentrantReplacement() {
        let fixture = ChainAccountDataFixture()
        fixture.output.onLockError = {
            fixture.output.onLockError = nil
            fixture.dependencies.available = false
            fixture.select(AccountGenerator.generateMetaAccount())
        }
        fixture.start()
        XCTAssertEqual(fixture.output.lockErrors.count, 1)
        XCTAssertTrue(fixture.output.frozenErrors.isEmpty)
        XCTAssertTrue(fixture.dependencies.minimum.completions.isEmpty)
        XCTAssertTrue(fixture.dependencies.account.requests.isEmpty)
    }

    func testReentrantAccountDeliveryDoesNotSubscribePreviousRequest() {
        let fixture = ChainAccountDataFixture(); fixture.start()
        fixture.output.onInfo = {
            fixture.output.onInfo = nil
            fixture.select(AccountGenerator.generateMetaAccount())
        }
        fixture.dependencies.account.complete(0)
        XCTAssertTrue(fixture.adapter.listeners.isEmpty)
        fixture.dependencies.account.complete(1)
        XCTAssertEqual(fixture.adapter.listeners.count, 1)
    }

    func testInteractorDeallocationUnsubscribesWithoutListenerRetainCycle() throws {
        var fixture: ChainAccountDataFixture? = ChainAccountDataFixture()
        fixture?.start(); fixture?.dependencies.account.complete(0)
        let adapter = try XCTUnwrap(fixture?.adapter)
        let listener = try XCTUnwrap(adapter.latest)
        weak var interactor = fixture?.interactor
        fixture = nil
        XCTAssertNil(interactor)
        XCTAssertTrue(adapter.unsubscribed.contains(ObjectIdentifier(listener)))
        listener.handle(result: .failure(URLError(.cancelled)))
    }

    func testForeignInitialBalanceAssetCannotBeRelabeledAsCurrentAsset() {
        let fixture = ChainAccountDataFixture(); fixture.start()
        let foreign = SendPresenterFixture.chainAsset(chainId: "foreign", symbol: "TOK", precision: 2)
        fixture.dependencies.account.requests[0].completion(foreign, AccountInfo(ethBalance: 999))
        XCTAssertTrue(fixture.output.infos.isEmpty)
        XCTAssertTrue(fixture.adapter.listeners.isEmpty)
        fixture.dependencies.account.complete(0, raw: 123)
        XCTAssertEqual(fixture.output.infos.last?.info?.data.sendAvailable, 123)
        XCTAssertEqual(fixture.adapter.listeners.count, 1)
    }
}
