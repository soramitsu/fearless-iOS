import XCTest
import Web3
@testable import fearless

@MainActor
final class EthereumTransferSubscriptionTests: EthereumTransferTestCase {
    func testCurrentHeadDeliversExactBasePlusPriorityFee() async throws {
        let context = try fixture()
        let listener = EthereumTransferListener()
        let delivered = expectation(description: "current quote")
        listener.onEvent = { delivered.fulfill() }
        context.service.subscribeForFee(transfer: EthereumTransferFixture.transfer(), listener: listener)
        XCTAssertEqual(context.provider.subscriptions.first?.method, "eth_subscribe")
        XCTAssertEqual(context.provider.subscriptions.first?.params as? [String], ["newHeads"])
        context.provider.emit(.success(EthereumTransferFixture.head()))
        await fulfillment(of: [delivered], timeout: 3)
        XCTAssertEqual(listener.fees, [903_000])
        XCTAssertTrue(listener.errors.isEmpty)
    }

    func testHeadWithoutBaseFeeReportsAnErrorWithoutInventedQuote() throws {
        let context = try fixture()
        let listener = EthereumTransferListener()
        context.service.subscribeForFee(transfer: EthereumTransferFixture.transfer(), listener: listener)
        context.provider.emit(.success(EthereumTransferFixture.head(baseFee: nil)))
        XCTAssertEqual(listener.errors.count, 1)
        XCTAssertTrue(listener.fees.isEmpty)
        XCTAssertTrue(context.provider.requests.isEmpty)
    }

    func testSubscriptionErrorReachesTheCurrentListener() throws {
        let context = try fixture()
        let listener = EthereumTransferListener()
        context.service.subscribeForFee(transfer: EthereumTransferFixture.transfer(), listener: listener)
        context.provider.emit(.failure(EthereumTransferProbeError.rpc("subscription")))
        XCTAssertEqual(listener.errors.first as? EthereumTransferProbeError, .rpc("subscription"))
        XCTAssertTrue(listener.fees.isEmpty)
    }

    func testNewHeadEstimateFailureReachesListener() async throws {
        let context = try fixture()
        context.provider.reply("eth_estimateGas", with: .failure(EthereumTransferProbeError.rpc("head estimate")))
        let listener = EthereumTransferListener()
        let delivered = expectation(description: "failed current quote")
        listener.onEvent = { delivered.fulfill() }
        context.service.subscribeForFee(transfer: EthereumTransferFixture.transfer(), listener: listener)
        context.provider.emit(.success(EthereumTransferFixture.head()))
        await fulfillment(of: [delivered], timeout: 3)
        XCTAssertEqual(listener.errors.first as? EthereumTransferProbeError, .rpc("head estimate"))
        XCTAssertTrue(listener.fees.isEmpty)
    }

    func testHttpProviderFallsBackToOneCurrentFeeEstimate() async throws {
        let context = try fixture(httpOnly: true)
        let listener = EthereumTransferListener()
        let delivered = expectation(description: "HTTP quote")
        listener.onEvent = { delivered.fulfill() }
        context.service.subscribeForFee(transfer: EthereumTransferFixture.transfer(.erc20), listener: listener)
        await fulfillment(of: [delivered], timeout: 3)
        XCTAssertEqual(listener.fees, [2_100_000])
        XCTAssertTrue(listener.errors.isEmpty)
    }

    func testReplacingSubscriptionCancelsOldIdAndDeliversNewTokenQuote() async throws {
        let context = try fixture()
        let old = EthereumTransferListener()
        let current = EthereumTransferListener()
        let delivered = expectation(description: "replacement quote")
        current.onEvent = { delivered.fulfill() }
        context.service.subscribeForFee(transfer: EthereumTransferFixture.transfer(), listener: old)
        context.service.subscribeForFee(
            transfer: EthereumTransferFixture.transfer(.erc20, amount: 77),
            listener: current
        )
        XCTAssertEqual(context.provider.unsubscribed, ["subscription-1"])
        context.provider.emit(.success(EthereumTransferFixture.head()), id: "subscription-2")
        await fulfillment(of: [delivered], timeout: 3)
        XCTAssertEqual(current.fees, [903_000])
        XCTAssertTrue(old.fees.isEmpty)
        XCTAssertEqual(try context.call()["data"] as? String, EthereumTransferFixture.abi(amount: 77))
    }

    func testUnsubscribeIsIdempotentForTheCompletedSubscription() throws {
        let context = try fixture()
        let listener = EthereumTransferListener()
        context.service.subscribeForFee(transfer: EthereumTransferFixture.transfer(), listener: listener)
        context.service.unsubscribe()
        context.service.unsubscribe()
        XCTAssertEqual(context.provider.unsubscribed, ["subscription-1"])
    }

    func testLateSubscriptionAcknowledgementAfterUnsubscribeIsCancelled() throws {
        let context = try fixture()
        context.provider.holdAcknowledgement = true
        let listener = EthereumTransferListener()
        context.service.subscribeForFee(transfer: EthereumTransferFixture.transfer(), listener: listener)
        context.service.unsubscribe()
        context.provider.acknowledge()
        XCTAssertEqual(context.provider.unsubscribed, ["subscription-1"])
    }

    func testCancelledHeldQuoteCannotPublishAfterUnsubscribe() async throws {
        let context = try fixture()
        let listener = EthereumTransferListener()
        let held = expectation(description: "estimate continuation installed")
        let stale = expectation(description: "cancelled quote")
        stale.isInverted = true
        listener.onEvent = { stale.fulfill() }
        context.provider.holdNext("eth_estimateGas") { held.fulfill() }
        context.service.subscribeForFee(transfer: EthereumTransferFixture.transfer(), listener: listener)
        context.provider.emit(.success(EthereumTransferFixture.head()))
        await fulfillment(of: [held], timeout: 3)
        context.service.unsubscribe()
        context.provider.releaseHeld(.success("0x5208"))
        await fulfillment(of: [stale], timeout: 1)
        XCTAssertTrue(listener.fees.isEmpty)
        XCTAssertTrue(listener.errors.isEmpty)
    }

    func testServiceDeinitUnsubscribesItsOwnedStream() throws {
        let context = try fixture()
        var service: EthereumTransferService? = EthereumTransferService(
            ws: Web3(provider: context.provider).eth, privateKey: context.key, senderAddress: context.sender
        )
        let listener = EthereumTransferListener()
        service?.subscribeForFee(transfer: EthereumTransferFixture.transfer(), listener: listener)
        weak var weakService = service
        service = nil
        XCTAssertNil(weakService)
        XCTAssertEqual(context.provider.unsubscribed, ["subscription-1"])
    }
}
