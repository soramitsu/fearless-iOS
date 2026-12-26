import BigInt
import XCTest
@testable import fearless

final class DiscoveryRemoteContractTests: XCTestCase {
    func testSuccessfulScanRecordsCurrentBalancesAndFreshNetworkState() async throws {
        let fixture = try DiscoveryRemoteFixture(amount: 12345)
        let result = await fixture.scan()
        XCTAssertEqual(
            (result.accountInfosByChain[fixture.asset.chain]?[fixture.asset.chainAssetId] ?? nil)?.data.sendAvailable,
            12345
        )
        XCTAssertNotNil(fixture.state.lastAttempt); XCTAssertNotNil(fixture.state.lastSuccess)
        XCTAssertFalse(fixture.state.hasError); XCTAssertTrue(result.failedChainIds.isEmpty)
    }

    func testFailedScanDoesNotInventZeroBalance() async throws {
        let fixture = try DiscoveryRemoteFixture(failure: URLError(.notConnectedToInternet))
        let result = await fixture.scan()
        XCTAssertEqual(result.failedChainIds, [fixture.asset.chain.chainId])
        XCTAssertNil(result.accountInfosByChain[fixture.asset.chain])
        XCTAssertTrue(fixture.state.hasError); XCTAssertNil(fixture.state.lastSuccess)
    }

    func testFailureRetainsExactLastKnownValueAndStillReportsFailure() async throws {
        let fixture = try DiscoveryRemoteFixture(failure: URLError(.timedOut), cached: 789)
        let result = await fixture.scan()
        XCTAssertEqual(
            (result.accountInfosByChain[fixture.asset.chain]?[fixture.asset.chainAssetId] ?? nil)?.data.sendAvailable,
            789
        )
        XCTAssertEqual(result.failedChainIds, [fixture.asset.chain.chainId])
        XCTAssertTrue(fixture.state.hasError)
    }

    func testAuthoritativeZeroTakesPrecedenceOverCachedNonzero() async throws {
        let fixture = try DiscoveryRemoteFixture(cached: 789, amount: 0)
        let result = await fixture.scan()
        XCTAssertEqual(
            (result.accountInfosByChain[fixture.asset.chain]?[fixture.asset.chainAssetId] ?? nil)?.data.sendAvailable,
            0
        )
        XCTAssertFalse(fixture.state.hasError)
    }

    func testSuccessfulScanClearsPreviousFailureWithoutLosingSuccessHistory() async throws {
        let fixture = try DiscoveryRemoteFixture()
        NetworkScanStateStore.markFailure(
            for: fixture.asset.chain, walletId: fixture.wallet.metaId, userDefaults: fixture.defaults
        )
        _ = await fixture.scan()
        XCTAssertFalse(fixture.state.hasError); XCTAssertNotNil(fixture.state.lastSuccess)
    }

    func testFailureKeepsPreviousSuccessfulTimestamp() async throws {
        let fixture = try DiscoveryRemoteFixture(failure: URLError(.timedOut))
        NetworkScanStateStore.markSuccess(
            for: fixture.asset.chain, walletId: fixture.wallet.metaId, userDefaults: fixture.defaults
        )
        let previous = fixture.state.lastSuccess
        _ = await fixture.scan()
        XCTAssertEqual(fixture.state.lastSuccess, previous); XCTAssertTrue(fixture.state.hasError)
    }

    func testCancellationDoesNotBecomeANetworkOutageOrCachedSuccess() async throws {
        let entered = expectation(description: "remote scan entered")
        let fixture = try DiscoveryRemoteFixture(cached: 789, waitForCancellation: { entered.fulfill() })
        let scan = Task { await fixture.scan() }
        defer { scan.cancel() }
        await fulfillment(of: [entered], timeout: 2)
        scan.cancel()
        let result = await scan.value
        XCTAssertTrue(result.failedChainIds.isEmpty)
        XCTAssertTrue(result.accountInfosByChain.isEmpty)
        XCTAssertFalse(fixture.state.hasError)
    }

    func testScanStateRemainsScopedToTheRequestedWallet() async throws {
        let fixture = try DiscoveryRemoteFixture(failure: URLError(.timedOut))
        _ = await fixture.scan()
        let other = NetworkScanStateStore.state(
            for: fixture.asset.chain, walletId: "another-wallet", userDefaults: fixture.defaults
        )
        XCTAssertNil(other.lastAttempt); XCTAssertFalse(other.hasError)
    }

    func testDuplicateChainRowsProduceOnlyOneRemoteRequest() async throws {
        let fixture = try DiscoveryRemoteFixture()
        _ = await fixture.scan([fixture.asset.chain, fixture.asset.chain])
        XCTAssertEqual(fixture.remote.calls, [fixture.asset.chain.chainId])
    }

    func testEmptyChainListMakesNoRemoteRequests() async throws {
        let fixture = try DiscoveryRemoteFixture()
        let result = await fixture.scan([])
        XCTAssertTrue(fixture.remote.calls.isEmpty); XCTAssertTrue(result.accountInfosByChain.isEmpty)
        XCTAssertEqual(result.trigger, .pullToRefresh)
    }

    func testTestnetRequiresExplicitScanOptIn() async throws {
        let fixture = try DiscoveryRemoteFixture()
        let testnet = DiscoveryPipelineFixture.asset("remote-testnet", testnet: true)
        _ = await fixture.scan([testnet.chain])
        XCTAssertTrue(fixture.remote.calls.isEmpty)
        _ = await fixture.scan([testnet.chain], includeTestnets: true)
        XCTAssertEqual(fixture.remote.calls, [testnet.chain.chainId])
    }

    func testLargeRawBalanceRetainsAllUnsignedDigits() async throws {
        let amount = try XCTUnwrap(BigUInt("340282366920938463463374607431768211455"))
        let fixture = try DiscoveryRemoteFixture(amount: amount)
        let result = await fixture.scan()
        XCTAssertEqual(
            (result.accountInfosByChain[fixture.asset.chain]?[fixture.asset.chainAssetId] ?? nil)?.data.sendAvailable,
            amount
        )
    }
}
