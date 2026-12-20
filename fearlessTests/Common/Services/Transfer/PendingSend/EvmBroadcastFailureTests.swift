import BigInt
import Web3
import XCTest
@testable import fearless

/// Only a refusal that keeps the transaction out of every pool lets the wallet forget it.
final class EvmBroadcastFailureTests: XCTestCase {
    private func nodeError(_ message: String, code: Int = -32000) throws -> RPCResponse<EthereumData>.Error {
        let json = try JSONSerialization.data(withJSONObject: ["code": code, "message": message])
        return try JSONDecoder().decode(RPCResponse<EthereumData>.Error.self, from: json)
    }

    func testValidationRefusalsAreDefinite() throws {
        for message in [
            "insufficient funds for gas * price + value",
            "intrinsic gas too low",
            "exceeds block gas limit",
            "replacement transaction underpriced",
            "transaction underpriced",
            "max fee per gas less than block base fee",
            "max priority fee per gas higher than max fee per gas",
            "invalid sender",
            "nonce too high",
            "oversized data",
            "txpool is full",
            "execution reverted"
        ] {
            XCTAssertTrue(try EvmBroadcastFailure.isDefiniteRefusal(nodeError(message)), message)
        }
    }

    func testAnswersThatMayHideAnAcceptedTransactionAreInDoubt() throws {
        for message in ["already known", "nonce too low", "Known transaction: abc", "request timeout", "internal error"] {
            XCTAssertFalse(try EvmBroadcastFailure.isDefiniteRefusal(nodeError(message)), message)
        }
        XCTAssertFalse(EvmBroadcastFailure.isDefiniteRefusal(EthereumNodeError.timeout))
        XCTAssertFalse(EvmBroadcastFailure.isDefiniteRefusal(Web3Response<EthereumData>.Error.emptyResponse))
        XCTAssertFalse(EvmBroadcastFailure.isDefiniteRefusal(Web3Response<EthereumData>.Error.connectionFailed(nil)))
        XCTAssertFalse(EvmBroadcastFailure.isDefiniteRefusal(NSError(domain: NSURLErrorDomain, code: -1001)))
    }

    func testWrongNetworkAndCancellationNeverReachedTheNode() {
        XCTAssertTrue(EvmBroadcastFailure.isDefiniteRefusal(EthereumNodeError.wrongNetwork(expected: 1, reported: 2)))
        XCTAssertTrue(EvmBroadcastFailure.isDefiniteRefusal(EthereumNodeError.unreadableChainId))
        XCTAssertTrue(EvmBroadcastFailure.isDefiniteRefusal(CancellationError()))
    }
}
