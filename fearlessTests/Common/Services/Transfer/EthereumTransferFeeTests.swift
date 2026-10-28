import XCTest
import Web3
import SSFModels
@testable import fearless

@MainActor
final class EthereumTransferFeeTests: EthereumTransferTestCase {
    func testLegacyNativeFeeMultipliesGasUnitsByWeiWithoutDecimalRescaling() async throws {
        let context = try fixture()
        let fee = try await context.service.estimateFee(for: EthereumTransferFixture.transfer())
        XCTAssertEqual(fee, 2_100_000)
        XCTAssertEqual(context.provider.requests.map(\.method), ["eth_gasPrice", "eth_estimateGas"])
    }

    func testNativeEstimateCarriesCapturedSenderRecipientAndExactValue() async throws {
        let context = try fixture()
        _ = try await context.service.estimateFee(for: EthereumTransferFixture.transfer(amount: 12345))
        let call = try context.call()
        XCTAssertEqual(call["from"] as? String, context.sender)
        XCTAssertEqual(call["to"] as? String, EthereumTransferFixture.receiver)
        XCTAssertEqual(call["value"] as? String, "0x3039")
    }

    func testBaseFeeNativeEstimateUsesPriorityFeeAndCompleteTransferContext() async throws {
        let context = try fixture()
        let fee = try await context.service.estimateFee(for: EthereumTransferFixture.transfer(), baseFeePerGas: 40)
        XCTAssertEqual(fee, 903_000)
        let call = try context.call()
        XCTAssertEqual(call["from"] as? String, context.sender)
        XCTAssertEqual(call["value"] as? String, "0x3039")
        XCTAssertEqual(call["to"] as? String, EthereumTransferFixture.receiver)
        XCTAssertFalse(context.provider.requests.contains { $0.method == "eth_gasPrice" })
    }

    func testErc20EstimateUsesContractAndAbiAmountWithZeroNativeValue() async throws {
        let context = try fixture()
        let fee = try await context.service.estimateFee(for: EthereumTransferFixture.transfer(.erc20))
        XCTAssertEqual(fee, 2_100_000)
        let call = try context.call()
        XCTAssertEqual(call["from"] as? String, context.sender)
        XCTAssertEqual(call["to"] as? String, EthereumTransferFixture.contract)
        XCTAssertEqual(call["value"] as? String, "0x0")
        XCTAssertEqual(call["data"] as? String, EthereumTransferFixture.abi(amount: 12345))
    }

    func testBep20EstimateUsesTheSameExactContractWireFormat() async throws {
        let context = try fixture()
        _ = try await context.service.estimateFee(for: EthereumTransferFixture.transfer(.bep20, amount: 987_654))
        let call = try context.call()
        XCTAssertEqual(call["to"] as? String, EthereumTransferFixture.contract)
        XCTAssertEqual(call["data"] as? String, EthereumTransferFixture.abi(amount: 987_654))
        XCTAssertEqual(call["value"] as? String, "0x0")
    }

    func testBaseFeeTokenEstimateUsesIndependentPriorityFeeAndContractCall() async throws {
        let context = try fixture()
        context.provider.reply("eth_estimateGas", with: .success("0xc350"))
        let fee = try await context.service.estimateFee(
            for: EthereumTransferFixture.transfer(.erc20),
            baseFeePerGas: 40
        )
        XCTAssertEqual(fee, 2_150_000)
        XCTAssertEqual(try context.call()["data"] as? String, EthereumTransferFixture.abi(amount: 12345))
    }

    func testTokenAmountAboveMachineIntegerRangeIsEncodedExactly() async throws {
        let context = try fixture()
        let amount = (BigUInt(1) << 160) + 9
        _ = try await context.service.estimateFee(for: EthereumTransferFixture.transfer(.erc20, amount: amount))
        XCTAssertEqual(try context.call()["data"] as? String, EthereumTransferFixture.abi(amount: amount))
    }

    func testFeeProductAboveMachineIntegerRangeRemainsExact() async throws {
        let context = try fixture()
        context.provider.reply("eth_gasPrice", with: .success("0x10000000000000000"))
        context.provider.reply("eth_estimateGas", with: .success("0x100000000"))
        let fee = try await context.service.estimateFee(for: EthereumTransferFixture.transfer())
        XCTAssertEqual(fee, BigUInt(1) << 96)
    }

    func testTokenRawAmountIsNotRescaledByItsSixDecimalMetadata() async throws {
        let context = try fixture()
        let asset = EthereumTransferFixture.asset(.erc20, precision: 6)
        let transfer = Transfer(
            chainAsset: ChainAsset(chain: EthereumTransferFixture.chain(), asset: asset),
            amount: 1_234_567, receiver: EthereumTransferFixture.receiver, tip: nil, appId: nil
        )
        _ = try await context.service.estimateFee(for: transfer)
        XCTAssertEqual(try context.call()["data"] as? String, EthereumTransferFixture.abi(amount: 1_234_567))
    }

    func testUnknownAssetRejectsFeeBeforeRpc() async throws {
        let context = try fixture()
        do {
            _ = try await context.service.estimateFee(for: EthereumTransferFixture.transfer(nil))
            XCTFail("Unknown asset must fail")
        } catch let TransferServiceError.cannotEstimateFee(reason) {
            XCTAssertEqual(reason, "unknown asset")
        }
        XCTAssertTrue(context.provider.requests.isEmpty)
    }

    func testInvalidReceiverFailsBeforeAnyFeeRpc() async throws {
        let context = try fixture()
        do {
            _ = try await context.service.estimateFee(for: EthereumTransferFixture.transfer(receiver: "0x1234"))
            XCTFail("Invalid address must fail")
        } catch is EthereumAddress.Error {
            XCTAssertTrue(context.provider.requests.isEmpty)
        }
    }

    func testGasPriceFailurePropagatesWithoutEstimatingGas() async throws {
        let context = try fixture()
        context.provider.reply("eth_gasPrice", with: .failure(EthereumTransferProbeError.rpc("price")))
        await expectRPCFailure(
            { _ = try await context.service.estimateFee(for: EthereumTransferFixture.transfer()) },
            message: "price"
        )
        XCTAssertEqual(context.provider.requests.map(\.method), ["eth_gasPrice"])
    }

    func testGasLimitFailurePropagatesFromRealNativeCall() async throws {
        let context = try fixture()
        context.provider.reply("eth_estimateGas", with: .failure(EthereumTransferProbeError.rpc("gas")))
        await expectRPCFailure(
            { _ = try await context.service.estimateFee(for: EthereumTransferFixture.transfer()) },
            message: "gas"
        )
    }

    func testTokenGasFailurePropagatesThroughAbiInvocation() async throws {
        let context = try fixture()
        context.provider.reply("eth_estimateGas", with: .failure(EthereumTransferProbeError.rpc("token gas")))
        await expectRPCFailure(
            { _ = try await context.service.estimateFee(for: EthereumTransferFixture.transfer(.erc20)) },
            message: "token gas"
        )
    }

    func testPriorityFeeFailureDoesNotEstimateGasOrReturnZero() async throws {
        let context = try fixture()
        context.provider.reply("eth_maxPriorityFeePerGas", with: .failure(EthereumTransferProbeError.rpc("priority")))
        await expectRPCFailure({
            _ = try await context.service.estimateFee(for: EthereumTransferFixture.transfer(), baseFeePerGas: 40)
        }, message: "priority")
        XCTAssertEqual(context.provider.requests.map(\.method), ["eth_maxPriorityFeePerGas"])
    }
}
