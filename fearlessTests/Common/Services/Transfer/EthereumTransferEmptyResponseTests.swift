import Foundation
import XCTest
import Web3
@testable import fearless

final class EthereumTransferEmptyResponseTests: EthereumTransferTestCase {
    func testNativeEmptyWireResponseCompletesInDoubt() async throws {
        let context = try fixture()
        let service = emptyResponseService(context)
        await assertEmptyResponse(inDoubt: context) {
            _ = try await service.submit(transfer: EthereumTransferFixture.transfer())
        }
        XCTAssertEqual(context.provider.requests.filter { $0.method == "eth_sendRawTransaction" }.count, 1)
    }

    func testTokenEmptyWireResponseCompletesInDoubt() async throws {
        let context = try fixture()
        let service = emptyResponseService(context)
        await assertEmptyResponse(inDoubt: context) {
            _ = try await service.submit(transfer: EthereumTransferFixture.transfer(.erc20))
        }
        XCTAssertEqual(context.provider.requests.filter { $0.method == "eth_sendRawTransaction" }.count, 1)
    }

    func testWalletConnectEmptyWireResponseCompletesInDoubt() async throws {
        let context = try fixture()
        let service = emptyResponseService(context)
        await assertEmptyResponse(inDoubt: context) {
            _ = try await service.send(quote: context.reviewedQuote(for: context.transaction(), chain: EthereumTransferFixture.chain()))
        }
        XCTAssertEqual(context.provider.requests.filter { $0.method == "eth_sendRawTransaction" }.count, 1)
    }

    func testEmptyWireResponseBecomesExplicitWeb3Error() throws {
        let data = Data(#"{"jsonrpc":"2.0","id":1,"result":null}"#.utf8)
        let decoded = try JSONDecoder().decode(RPCResponse<EthereumData>.self, from: data)
        XCTAssertNil(decoded.result)
        XCTAssertNil(decoded.error)
        let response = Web3Response(rpcResponse: decoded)
        XCTAssertNil(response.result)
        guard case Web3Response<EthereumData>.Error.emptyResponse = try XCTUnwrap(response.error) else {
            return XCTFail("The pinned Web3 response must convert empty wire data to an explicit error")
        }
    }

    private func emptyResponseService(_ context: EthereumTransferFixture) -> EthereumTransferService {
        let provider = EthereumTransferEmptyResponseProvider(probe: context.provider)
        return EthereumTransferService(
            ws: Web3(provider: provider).eth, privateKey: context.key, senderAddress: context.sender
        )
    }

    /// A broadcast answered with no hash may still have reached the pool, so it ends in doubt with the signed hash.
    private func assertEmptyResponse(
        inDoubt context: EthereumTransferFixture? = nil,
        _ operation: @escaping () async throws -> Void
    ) async {
        let completed = expectation(description: "empty response completes")
        var receivedError: Error?
        let task = Task {
            do {
                try await operation()
            } catch {
                receivedError = error
            }
            completed.fulfill()
        }
        defer { task.cancel() }
        await fulfillment(of: [completed], timeout: 3)
        // Do not await task.value after a timeout: the negative control must fail within its bound.
        if let context {
            XCTAssertEqual(receivedError as? PendingSendError, .outcomeUnknown(hash: (try? context.broadcastHash()) ?? ""))
            return
        }
        guard let receivedError, case Web3Response<EthereumData>.Error.emptyResponse = receivedError else {
            return XCTFail("Expected the explicit empty-response error before the timeout")
        }
    }
}
