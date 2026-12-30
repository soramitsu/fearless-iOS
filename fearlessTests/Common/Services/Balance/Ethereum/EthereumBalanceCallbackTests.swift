import XCTest
import Web3
import SSFModels
@testable import fearless

@MainActor
final class EthereumBalanceCallbackTests: EthereumBalanceTestCase {
    func testNativeCallbackReturnsExactAssetAndRawBalanceOnce() async {
        let context = fixture()
        let asset = EthereumBalanceFixture.asset()
        let done = expectation(description: "native callback")
        context.service.fetch(for: asset, accountId: EthereumBalanceFixture.account) { returned, balance in
            XCTAssertEqual(returned, asset)
            XCTAssertEqual(balance?.data.free, 42)
            done.fulfill()
        }
        await fulfillment(of: [done], timeout: 3)
    }

    func testTokenCallbackExecutesActualAbiDecode() async {
        let context = fixture()
        let asset = EthereumBalanceFixture.asset(.erc20)
        context.provider.reply("eth_call", with: .success(EthereumBalanceFixture.encodedToken(901)))
        let done = expectation(description: "token callback")
        context.service.fetch(for: asset, accountId: EthereumBalanceFixture.account) { returned, balance in
            XCTAssertEqual(returned, asset)
            XCTAssertEqual(balance?.data.free, 901)
            done.fulfill()
        }
        await fulfillment(of: [done], timeout: 3)
    }

    func testFailedSingleCallbackRetainsRequestedAssetAndReportsMissing() async {
        let context = fixture()
        let asset = EthereumBalanceFixture.asset()
        context.provider.reply("eth_getBalance", with: .failure(EthereumBalanceProbeError.rpc("callback")))
        let done = expectation(description: "error callback")
        context.service.fetch(for: asset, accountId: EthereumBalanceFixture.account) { returned, balance in
            XCTAssertEqual(returned, asset)
            XCTAssertNil(balance)
            done.fulfill()
        }
        await fulfillment(of: [done], timeout: 3)
        await context.operations.drain()
        XCTAssertTrue(context.repository.rows.isEmpty)
    }

    func testBatchCallbackReturnsEverySuccessfulAsset() async {
        let context = fixture()
        let first = EthereumBalanceFixture.asset()
        let second = EthereumBalanceFixture.asset(.erc20)
        let done = expectation(description: "batch callback")
        context.service.fetch(for: [first, second], wallet: EthereumBalanceFixture.wallet()) { result in
            XCTAssertEqual(Set(result.keys), [first, second])
            XCTAssertEqual(result[first]??.data.free, 42)
            XCTAssertEqual(result[second]??.data.free, 42)
            done.fulfill()
        }
        await fulfillment(of: [done], timeout: 3)
    }

    func testBatchCallbackReportsEmptyOnRpcFailureWithoutCachingZero() async {
        let context = fixture()
        context.provider.reply("eth_getBalance", with: .failure(EthereumBalanceProbeError.rpc("batch callback")))
        let done = expectation(description: "failed batch callback")
        context.service
            .fetch(for: [EthereumBalanceFixture.asset()], wallet: EthereumBalanceFixture.wallet()) { result in
                XCTAssertTrue(result.isEmpty)
                done.fulfill()
            }
        await fulfillment(of: [done], timeout: 3)
        await context.operations.drain()
        XCTAssertTrue(context.repository.rows.isEmpty)
    }
}
