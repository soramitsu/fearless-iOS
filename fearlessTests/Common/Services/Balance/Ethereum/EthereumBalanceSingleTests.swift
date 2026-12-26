import XCTest
import Web3
import SSFModels
@testable import fearless

@MainActor
final class EthereumBalanceSingleTests: EthereumBalanceTestCase {
    func testNativeBalanceUsesExactAddressAndLatestBlock() async throws {
        let context = fixture()
        let asset = EthereumBalanceFixture.asset()
        let result = try await context.service.fetch(for: asset, accountId: EthereumBalanceFixture.account)
        XCTAssertEqual(result.0, asset)
        XCTAssertEqual(result.1?.data.free, 42)
        XCTAssertEqual(result.1?.nonce, 0)
        XCTAssertEqual(result.1?.data.reserved, 0)
        XCTAssertEqual(result.1?.data.frozen, 0)
        XCTAssertEqual(context.registry.requests, ["1"])
        XCTAssertEqual(context.provider.requests.single?.method, "eth_getBalance")
        XCTAssertEqual(context.provider.requests.single?.params as? [String], [
            "0x" + String(repeating: "11", count: 20), "latest"
        ])
    }

    func testZeroIsAValidBalanceRatherThanMissingData() async throws {
        let context = fixture()
        context.provider.reply("eth_getBalance", with: .success("0x0"))
        let result = try await context.service.fetch(
            for: EthereumBalanceFixture.asset(), accountId: EthereumBalanceFixture.account
        )
        XCTAssertNotNil(result.1)
        XCTAssertEqual(result.1?.data.free, 0)
    }

    func testNativeUint256BalanceDoesNotTruncateToMachineInteger() async throws {
        let context = fixture()
        context.provider.reply("eth_getBalance", with: .success("0x" + String(repeating: "f", count: 64)))
        let result = try await context.service.fetch(
            for: EthereumBalanceFixture.asset(), accountId: EthereumBalanceFixture.account
        )
        XCTAssertEqual(result.1?.data.free, (BigUInt(1) << 256) - 1)
    }

    func testNativeRawBalanceIsIndependentOfDisplayPrecision() async throws {
        let context = fixture()
        context.provider.reply("eth_getBalance", with: .success("0x12d687"))
        let result = try await context.service.fetch(
            for: EthereumBalanceFixture.asset(precision: 6), accountId: EthereumBalanceFixture.account
        )
        XCTAssertEqual(result.1?.data.free, 1_234_567)
    }

    func testErc20CallsBalanceOfOnContractForExactAccount() async throws {
        let context = fixture()
        let result = try await context.service.fetch(
            for: EthereumBalanceFixture.asset(.erc20), accountId: EthereumBalanceFixture.account
        )
        XCTAssertEqual(result.1?.data.free, 42)
        let request = try XCTUnwrap(context.provider.requests.single)
        XCTAssertEqual(request.method, "eth_call")
        let call = try XCTUnwrap(request.params.first as? [String: Any])
        XCTAssertEqual(call["to"] as? String, EthereumBalanceFixture.contract)
        XCTAssertEqual(call["data"] as? String, EthereumBalanceFixture.balanceCall())
        XCTAssertEqual(request.params.last as? String, "latest")
    }

    func testBep20UsesItsRequestedChainAndAccount() async throws {
        let context = fixture()
        _ = try await context.service.fetch(
            for: EthereumBalanceFixture.asset(.bep20, chainId: "56"),
            accountId: EthereumBalanceFixture.replacement
        )
        XCTAssertEqual(context.registry.requests, ["56"])
        let call = try XCTUnwrap(context.provider.requests.single?.params.first as? [String: Any])
        XCTAssertEqual(call["data"] as? String, EthereumBalanceFixture.balanceCall(accountByte: "22"))
    }

    func testTokenBalanceAboveUInt64UsesRealAbiDecoding() async throws {
        let context = fixture()
        let expected = (BigUInt(1) << 200) + 31
        context.provider.reply("eth_call", with: .success(EthereumBalanceFixture.encodedToken(expected)))
        let result = try await context.service.fetch(
            for: EthereumBalanceFixture.asset(.erc20), accountId: EthereumBalanceFixture.account
        )
        XCTAssertEqual(result.1?.data.free, expected)
    }

    func testSixDecimalTokenPreservesRawUnits() async throws {
        let context = fixture()
        context.provider.reply("eth_call", with: .success(EthereumBalanceFixture.encodedToken(1_234_567)))
        let result = try await context.service.fetch(
            for: EthereumBalanceFixture.asset(.erc20, precision: 6), accountId: EthereumBalanceFixture.account
        )
        XCTAssertEqual(result.1?.data.free, 1_234_567)
    }

    func testUnsupportedAssetReturnsMissingWithoutRpcOrCache() async throws {
        let context = fixture()
        let result = try await context.service.fetch(
            for: EthereumBalanceFixture.asset(nil), accountId: EthereumBalanceFixture.account
        )
        XCTAssertNil(result.1)
        XCTAssertTrue(context.registry.requests.isEmpty)
        XCTAssertTrue(context.provider.requests.isEmpty)
        await context.operations.drain()
        XCTAssertTrue(context.repository.rows.isEmpty)
    }

    func testMalformedAccountCannotQueryOrCacheBalance() async throws {
        let context = fixture()
        do {
            _ = try await context.service.fetch(for: EthereumBalanceFixture.asset(), accountId: Data([1, 2, 3]))
            XCTFail("A non-20-byte Ethereum account must fail")
        } catch is EthereumAddress.Error {}
        XCTAssertTrue(context.provider.requests.isEmpty)
        await context.operations.drain()
        XCTAssertTrue(context.repository.rows.isEmpty)
    }

    func testUnavailableChainConnectionFailsWithoutUsingAnotherClient() async throws {
        let context = fixture()
        context.registry.set(nil, chain: "56")
        do {
            _ = try await context.service.fetch(
                for: EthereumBalanceFixture.asset(chainId: "56"), accountId: EthereumBalanceFixture.account
            )
            XCTFail("Missing connection must fail")
        } catch ChainRegistryError.connectionUnavailable {}
        XCTAssertEqual(context.registry.requests, ["56"])
        XCTAssertTrue(context.provider.requests.isEmpty)
    }

    func testNativeRpcFailurePropagatesAndDoesNotCacheZero() async {
        let context = fixture()
        context.provider.reply("eth_getBalance", with: .failure(EthereumBalanceProbeError.rpc("native unavailable")))
        await expectRPCFailure({
            _ = try await context.service.fetch(
                for: EthereumBalanceFixture.asset(), accountId: EthereumBalanceFixture.account
            )
        }, message: "native unavailable")
        await context.operations.drain()
        XCTAssertTrue(context.repository.rows.isEmpty)
    }

    func testTokenRpcFailurePropagatesThroughRealContractCall() async {
        let context = fixture()
        context.provider.reply("eth_call", with: .failure(EthereumBalanceProbeError.rpc("token unavailable")))
        await expectRPCFailure({
            _ = try await context.service.fetch(
                for: EthereumBalanceFixture.asset(.erc20), accountId: EthereumBalanceFixture.account
            )
        }, message: "token unavailable")
        await context.operations.drain()
        XCTAssertTrue(context.repository.rows.isEmpty)
    }
}

private extension Array {
    var single: Element? {
        count == 1 ? first : nil
    }
}
