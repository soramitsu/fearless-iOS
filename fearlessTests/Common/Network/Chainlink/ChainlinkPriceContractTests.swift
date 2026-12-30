import Foundation
import SSFModels
import Web3
import XCTest
@testable import fearless

final class ChainlinkPriceContractTests: XCTestCase {
    private var provider: EthereumBalanceProvider!

    override func setUp() {
        super.setUp()
        provider = EthereumBalanceProvider()
        provider.reply("eth_call", with: .success(ChainlinkPriceFixture.response()))
    }

    override func tearDown() {
        provider.close()
        provider = nil
        super.tearDown()
    }

    func testCallUsesLatestRoundDataOnExactContractAtLatestBlock() throws {
        _ = try ChainlinkPriceFixture.operation(provider: provider)
        let request = try XCTUnwrap(provider.requests.first)
        XCTAssertEqual(provider.requests.count, 1)
        XCTAssertEqual(request.method, "eth_call")
        XCTAssertEqual(request.params.count, 2)
        XCTAssertEqual(request.params.last as? String, "latest")
        let call = try XCTUnwrap(request.params.first as? [String: Any])
        XCTAssertEqual(call["to"] as? String, ChainlinkPriceFixture.contract)
        XCTAssertEqual(call["data"] as? String, "0xfeaf968c")
        XCTAssertEqual(call["value"] as? String, "0x0")
    }

    func testPriceUsesFeedPrecisionAndPreservesProviderMetadata() throws {
        let operation = try ChainlinkPriceFixture.operation(provider: provider)
        XCTAssertEqual(try ChainlinkPriceFixture.price(operation), PriceData(
            currencyId: "usd", priceId: ChainlinkPriceFixture.contract, price: "0.00012345",
            fiatDayChange: nil, coingeckoPriceId: "synthetic-price"
        ))
    }

    func testZeroPrecisionKeepsWholeAnswer() throws {
        let operation = try ChainlinkPriceFixture.operation(
            provider: provider, asset: ChainlinkPriceFixture.asset(precision: 0)
        )
        XCTAssertEqual(try ChainlinkPriceFixture.price(operation).price, "12345")
    }

    func testZeroAnswerRetainsExistingZeroPricePolicy() throws {
        provider.reply("eth_call", with: .success(ChainlinkPriceFixture.response(answer: "0")))
        XCTAssertEqual(try ChainlinkPriceFixture.price(ChainlinkPriceFixture.operation(provider: provider)).price, "0")
    }

    func testAbsentCoingeckoIdentifierStaysAbsent() throws {
        let operation = try ChainlinkPriceFixture.operation(
            provider: provider, asset: ChainlinkPriceFixture.asset(coingeckoId: nil)
        )
        XCTAssertNil(try ChainlinkPriceFixture.price(operation).coingeckoPriceId)
    }

    func testMissingFeedPrecisionProducesFailure() throws {
        let operation = try ChainlinkPriceFixture.operation(
            provider: provider, asset: ChainlinkPriceFixture.asset(precision: nil)
        )
        try ChainlinkPriceFixture.expectFailure(operation)
    }

    func testEmptyResponseProducesFailure() throws {
        provider.reply("eth_call", with: .success("0x"))
        try ChainlinkPriceFixture.expectFailure(ChainlinkPriceFixture.operation(provider: provider))
    }

    func testTruncatedResponseCannotPublishPartialPrice() throws {
        provider.reply("eth_call", with: .success("0x" + String(repeating: "0", count: 63) + "1"))
        try ChainlinkPriceFixture.expectFailure(ChainlinkPriceFixture.operation(provider: provider))
    }

    func testRpcFailurePreservesOriginalError() throws {
        provider.reply("eth_call", with: .failure(EthereumBalanceProbeError.rpc("controlled failure")))
        let operation = try ChainlinkPriceFixture.operation(provider: provider)
        operation.start()
        XCTAssertTrue(operation.isFinished)
        do {
            _ = try XCTUnwrap(operation.result).get()
            XCTFail("Expected controlled RPC failure")
        } catch {
            XCTAssertEqual(error as? EthereumBalanceProbeError, .rpc("controlled failure"))
        }
    }

    func testDelayedResponseCompletesStartedOperationWithPrice() throws {
        var reachedProvider = false
        provider.holdNext("eth_call") { reachedProvider = true }
        let operation = try ChainlinkPriceFixture.operation(provider: provider)
        XCTAssertTrue(reachedProvider)
        operation.start()
        XCTAssertTrue(operation.isExecuting)
        XCTAssertFalse(operation.isFinished)
        XCTAssertNil(operation.result)
        provider.releaseHeld(.success(ChainlinkPriceFixture.response()))
        XCTAssertTrue(operation.isFinished)
        XCTAssertFalse(operation.isExecuting)
        XCTAssertEqual(try XCTUnwrap(operation.result).get().price, "0.00012345")
    }

    func testMissingProviderReturnsNoOperationAndMakesNoRpc() {
        let operation = ChainlinkOperationFactoryImpl().priceCall(
            for: ChainlinkPriceFixture.asset(contract: nil), connection: Web3(provider: provider).eth
        )
        XCTAssertNil(operation)
        XCTAssertTrue(provider.requests.isEmpty)
    }

    func testMissingConnectionReturnsNoOperation() {
        XCTAssertNil(ChainlinkOperationFactoryImpl().priceCall(for: ChainlinkPriceFixture.asset(), connection: nil))
        XCTAssertTrue(provider.requests.isEmpty)
    }

    func testInvalidContractReturnsNoOperationWithoutRpc() {
        let operation = ChainlinkOperationFactoryImpl().priceCall(
            for: ChainlinkPriceFixture.asset(contract: "0x1234"), connection: Web3(provider: provider).eth
        )
        XCTAssertNil(operation)
        XCTAssertTrue(provider.requests.isEmpty)
    }
}
