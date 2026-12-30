import XCTest
import Web3
@testable import fearless

@MainActor
final class EthereumTransferSubmitTests: EthereumTransferTestCase {
    func testNativeTypedSubmissionHasExactValueNonceChainGasAndSigner() async throws {
        let context = try fixture()
        let hash = try await context.service.submit(transfer: EthereumTransferFixture.transfer())
        XCTAssertEqual(hash, EthereumTransferFixture.hash)
        let transaction = try context.broadcast()
        XCTAssertTrue(transaction.typed)
        XCTAssertEqual(transaction.nonce, 7)
        XCTAssertEqual(transaction.gasLimit, 21000)
        XCTAssertEqual(transaction.value, 12345)
        XCTAssertEqual(try transaction.destination(), EthereumTransferFixture.receiver)
        XCTAssertEqual(try transaction.chainId(), 11_155_111)
        XCTAssertEqual(try transaction.signer(), context.sender)
        XCTAssertEqual(transaction.data, [])
        let nonce = try XCTUnwrap(context.provider.requests.first { $0.method == "eth_getTransactionCount" })
        XCTAssertEqual(nonce.params as? [String], [context.sender, "pending"])
        XCTAssertEqual(try context.call()["value"] as? String, "0x3039")
    }

    func testTypedSubmissionKeepsPriorityFeeDistinctFromGasPrice() async throws {
        let context = try fixture()
        _ = try await context.service.submit(transfer: EthereumTransferFixture.transfer())
        let transaction = try context.broadcast()
        XCTAssertEqual(try transaction.number(2), 3)
        XCTAssertEqual(try transaction.number(3), 100)
    }

    func testLegacyFallbackStillBindsSignatureToExactChain() async throws {
        let context = try fixture()
        context.provider.reply(
            "eth_maxPriorityFeePerGas",
            with: .failure(EthereumTransferProbeError.rpc("unsupported"))
        )
        _ = try await context.service.submit(transfer: EthereumTransferFixture.transfer(chainId: "137"))
        let transaction = try context.broadcast()
        XCTAssertFalse(transaction.typed)
        XCTAssertEqual(try transaction.chainId(), 137)
        XCTAssertEqual(try transaction.number(1), 100)
        XCTAssertEqual(try transaction.signer(), context.sender)
    }

    func testErc20SubmissionSignsContractDestinationAndRawTokenAmount() async throws {
        let context = try fixture()
        _ = try await context.service.submit(transfer: EthereumTransferFixture.transfer(.erc20, amount: 500_001))
        let transaction = try context.broadcast()
        XCTAssertEqual(try transaction.destination(), EthereumTransferFixture.contract)
        XCTAssertEqual(transaction.value, 0)
        XCTAssertEqual(transaction.data.map { EthereumData($0).hex() }, EthereumTransferFixture.abi(amount: 500_001))
        XCTAssertEqual(try transaction.signer(), context.sender)
    }

    func testBep20LegacySubmissionUsesContractAndOriginalChain() async throws {
        let context = try fixture()
        context.provider.reply(
            "eth_maxPriorityFeePerGas",
            with: .failure(EthereumTransferProbeError.rpc("unsupported"))
        )
        _ = try await context.service.submit(transfer: EthereumTransferFixture.transfer(
            .bep20,
            amount: 70,
            chainId: "56"
        ))
        let transaction = try context.broadcast()
        XCTAssertFalse(transaction.typed)
        XCTAssertEqual(try transaction.chainId(), 56)
        XCTAssertEqual(transaction.value, 0)
        XCTAssertEqual(transaction.data.map { EthereumData($0).hex() }, EthereumTransferFixture.abi(amount: 70))
    }

    func testTwoCapturedAccountsNeverSubstituteEachOthersSigner() async throws {
        let first = try fixture(scalar: 1)
        let second = try fixture(scalar: 2)
        _ = try await first.service.submit(transfer: EthereumTransferFixture.transfer())
        _ = try await second.service.submit(transfer: EthereumTransferFixture.transfer(.erc20))
        XCTAssertEqual(try first.broadcast().signer(), first.sender)
        XCTAssertEqual(try second.broadcast().signer(), second.sender)
        XCTAssertNotEqual(first.sender, second.sender)
        XCTAssertEqual(try second.call()["from"] as? String, second.sender)
    }

    func testUnknownAssetSubmissionFailsBeforeNonceOrBroadcast() async throws {
        let context = try fixture()
        do {
            _ = try await context.service.submit(transfer: EthereumTransferFixture.transfer(nil))
            XCTFail("Unknown asset must fail")
        } catch let TransferServiceError.transferFailed(reason) {
            XCTAssertEqual(reason, "unknown asset")
        }
        XCTAssertTrue(context.provider.requests.isEmpty)
    }

    func testInvalidChainIdCannotSubmitOrQueryNonce() async throws {
        let context = try fixture()
        do {
            _ = try await context.service.submit(transfer: EthereumTransferFixture.transfer(chainId: "invalid-chain"))
            XCTFail("Invalid chain must fail")
        } catch EthereumSignedTransaction.Error.chainIdNotSet {
            XCTAssertTrue(context.provider.requests.isEmpty)
        }
    }

    func testNonceFailureStopsBeforeSigningAndBroadcast() async throws {
        let context = try fixture()
        context.provider.reply("eth_getTransactionCount", with: .failure(EthereumTransferProbeError.rpc("nonce")))
        await expectRPCFailure(
            { _ = try await context.service.submit(transfer: EthereumTransferFixture.transfer()) },
            message: "nonce"
        )
        XCTAssertEqual(context.provider.requests.map(\.method), ["eth_getTransactionCount"])
    }

    func testBroadcastFailureIsReportedInDoubtWithTheSignedHashOnly() async throws {
        let context = try fixture()
        context.provider.reply("eth_sendRawTransaction", with: .failure(EthereumTransferProbeError.rpc("broadcast")))
        do {
            _ = try await context.service.submit(transfer: EthereumTransferFixture.transfer(.erc20))
            XCTFail("A broadcast without a hash must not succeed")
        } catch {
            // An unknown failure may hide an accepted transaction: the hash is the one signed, never one invented.
            XCTAssertEqual(error as? PendingSendError, .outcomeUnknown(hash: try context.broadcastHash()))
        }
        XCTAssertEqual(context.provider.requests.filter { $0.method == "eth_sendRawTransaction" }.count, 1)
    }

    func testCancellationDuringNonceReadCannotBroadcastWhenOldResponseReturns() async throws {
        let context = try fixture()
        let held = expectation(description: "nonce request held")
        context.provider.holdNext("eth_getTransactionCount") { held.fulfill() }
        let task = Task { try await context.service.submit(transfer: EthereumTransferFixture.transfer()) }
        await fulfillment(of: [held], timeout: 3)
        task.cancel()
        context.provider.releaseHeld(.success("0x7"))
        let result = await task.result
        XCTAssertTrue(context.provider.requests.allSatisfy { $0.method != "eth_sendRawTransaction" })
        switch result {
        case .success: XCTFail("Cancelled transfer must not succeed")
        case let .failure(error): XCTAssertTrue(error is CancellationError)
        }
    }
}
