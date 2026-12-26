import Foundation
import WalletCore
import XCTest
@testable import WalletEngine

/// The engine's JSON-RPC socket against a loopback WebSocket server.
final class CovM3RPCSocketTests: XCTestCase {
    private var servers: [CovM3RPCServer] = []
    private let session = CovM3LoopbackTrust.session()

    override func tearDown() {
        servers.forEach { $0.stop() }
        servers.removeAll()
    }

    private func serve(tls: Bool = false, _ handler: @escaping CovM3RPCServer.Handler) async throws -> (CovM3RPCServer, RPCSocket) {
        let server = try CovM3RPCServer(tls: tls, handler: handler)
        servers.append(server)
        let url = try await server.start()
        return (server, RPCSocket(url: url, session: session))
    }

    private func networkMessage(_ error: Error) -> String? {
        if case let .network(message) = error as? WalletError { return message }
        return nil
    }

    func testRepliesAreMatchedByIdAndOtherFramesAreIgnored() async throws {
        let (server, socket) = try await serve { method, params, id in
            switch method {
            case "system_name":
                return [
                    .text("[1, 2, 3]"),
                    CovM3RPCServer.notification("nobody", "ignored"),
                    CovM3RPCServer.result(id + 1000, "not mine"),
                    CovM3RPCServer.result(id, "Fearless node")
                ]
            case "system_version":
                return [.binary(Data(#"{"jsonrpc":"2.0","id":\#(id),"result":{"major":1}}"#.utf8))]
            case "echo":
                return [CovM3RPCServer.result(id, params)]
            default:
                return []
            }
        }
        let name = try await socket.request("system_name", [], timeout: 5)
        XCTAssertEqual(name as? String, "Fearless node")
        let version = try await socket.request("system_version", [], timeout: 5)
        XCTAssertEqual((version as? [String: Any])?["major"] as? Int, 1, "binary frames are read too")
        let echoed = try await socket.request("echo", ["a", 2], timeout: 5) as? [Any]
        XCTAssertEqual(echoed?.first as? String, "a")
        XCTAssertEqual(echoed?.last as? Int, 2)
        XCTAssertEqual(server.methods, ["system_name", "system_version", "echo"])
        XCTAssertEqual(server.connectionCount, 1, "one connection carries every call")
        await socket.close()
    }

    func testErrorRepliesBecomeFaultsAndMalformedRepliesAreRefused() async throws {
        let long = String(repeating: "x", count: 300)
        let (_, socket) = try await serve { method, _, id in
            switch method {
            case "fault": return [CovM3RPCServer.error(id, message: long)]
            case "no_code": return [CovM3RPCServer.json(["id": id, "error": ["message": "missing code"]])]
            case "no_result": return [CovM3RPCServer.json(["id": id])]
            default: return []
            }
        }
        do { _ = try await socket.request("fault", [], timeout: 5); XCTFail("A fault was accepted") }
        catch { XCTAssertEqual((error as? RPCFault)?.message.count, 240, "fault messages are capped") }
        do { _ = try await socket.request("no_code", [], timeout: 5); XCTFail("A malformed error was accepted") }
        catch { XCTAssertEqual(networkMessage(error), "Malformed JSON-RPC reply.") }
        do { _ = try await socket.request("no_result", [], timeout: 5); XCTFail("A reply without a result was accepted") }
        catch { XCTAssertEqual(networkMessage(error), "Malformed JSON-RPC reply.") }
        await socket.close()
    }

    func testUnansweredCallsTimeOutAndCancelledCallsStop() async throws {
        let (_, socket) = try await serve { _, _, _ in [] }
        let clock = ContinuousClock(), start = clock.now
        do { _ = try await socket.request("silence", [], timeout: 0.2); XCTFail("No reply arrived") }
        catch { XCTAssertEqual(networkMessage(error), "RPC timed out.") }
        XCTAssertLessThan(start.duration(to: clock.now), .seconds(10))

        let call = Task { try await socket.request("silence", [], timeout: 30) }
        try await Task.sleep(for: .milliseconds(100))
        call.cancel()
        do { _ = try await call.value; XCTFail("A cancelled call returned") }
        catch { XCTAssertTrue(error is CancellationError) }
        await socket.close()
    }

    func testGenesisVerificationComparesTheBlockZeroHash() async throws {
        let genesis = ChainID(String(repeating: "ab", count: 32))
        var answer = "0x" + String(repeating: "AB", count: 32)
        let (_, socket) = try await serve { method, params, id in
            XCTAssertEqual(method, "chain_getBlockHash")
            XCTAssertEqual(params.first as? Int, 0)
            return [CovM3RPCServer.result(id, answer)]
        }
        try await socket.verifyGenesis(genesis)
        answer = "0x" + String(repeating: "cd", count: 32)
        do { try await socket.verifyGenesis(genesis); XCTFail("Another network was accepted") }
        catch { XCTAssertEqual(networkMessage(error), "Endpoint belongs to a different network.") }
        await socket.close()
    }

    func testWatchStreamsUpdatesAndUnwatchingEndsTheSubscription() async throws {
        let (server, socket) = try await serve { method, _, id in
            switch method {
            case "author_submitAndWatchExtrinsic":
                return [
                    CovM3RPCServer.result(id, "sub-1"),
                    CovM3RPCServer.notification("sub-1", "ready"),
                    CovM3RPCServer.notification("sub-1", ["inBlock": "0xaa"]),
                    CovM3RPCServer.notification("other", "ignored")
                ]
            case "author_unwatchExtrinsic": return [CovM3RPCServer.result(id, true)]
            default: return []
            }
        }
        let subscription = try await socket.watch("0x1234")
        var iterator = subscription.events.makeAsyncIterator()
        let first = try await iterator.next()
        XCTAssertEqual(first as? String, "ready")
        let second = try await iterator.next()
        XCTAssertEqual((second as? [String: Any])?["inBlock"] as? String, "0xaa")
        await subscription.cancel()
        let after = try await iterator.next()
        XCTAssertNil(after, "unwatching finishes the stream")
        XCTAssertEqual(server.params(of: "author_submitAndWatchExtrinsic").first?.first as? String, "0x1234")
        XCTAssertEqual(server.params(of: "author_unwatchExtrinsic").first?.first as? String, "sub-1")
        await subscription.cancel()
        XCTAssertEqual(server.params(of: "author_unwatchExtrinsic").count, 1, "a second cancel does nothing")
    }

    func testNumericSubscriptionsAndDroppedStreamsUnwatch() async throws {
        let (server, socket) = try await serve { method, _, id in
            switch method {
            case "author_submitAndWatchExtrinsic":
                return [CovM3RPCServer.result(id, 42), CovM3RPCServer.notification(42, ["finalized": "0xbb"])]
            case "author_unwatchExtrinsic": return [CovM3RPCServer.result(id, true)]
            default: return []
            }
        }
        var subscription: RPCSocket.Subscription? = try await socket.watch("0x99")
        var iterator: AsyncThrowingStream<Any, Error>.AsyncIterator? = subscription?.events.makeAsyncIterator()
        let update = try await iterator?.next()
        XCTAssertEqual((update as? [String: Any])?["finalized"] as? String, "0xbb")
        // Dropping the stream unwatches the subscription by its numeric id.
        iterator = nil
        subscription = nil
        let deadline = Date().addingTimeInterval(10)
        while server.params(of: "author_unwatchExtrinsic").isEmpty, Date() < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertEqual(server.params(of: "author_unwatchExtrinsic").first?.first as? Int, 42)
    }

    func testAnInvalidSubscriptionIdIsRefused() async throws {
        let (_, socket) = try await serve { _, _, id in [CovM3RPCServer.result(id, true)] }
        do { _ = try await socket.watch("0x00"); XCTFail("A boolean subscription id was accepted") }
        catch { XCTAssertEqual(networkMessage(error), "Invalid subscription response.") }
        await socket.close()
    }

    func testClosingFailsOutstandingCallsAndEndsStreams() async throws {
        let (_, socket) = try await serve { method, _, id in
            method == "author_submitAndWatchExtrinsic" ? [CovM3RPCServer.result(id, "s")] : []
        }
        let subscription = try await socket.watch("0x01")
        let call = Task { try await socket.request("silence", [], timeout: 30) }
        try await Task.sleep(for: .milliseconds(100))
        await socket.close()
        do { _ = try await call.value; XCTFail("A call outlived the connection") }
        catch { XCTAssertEqual(networkMessage(error), "The RPC connection closed.") }
        do {
            for try await _ in subscription.events {}
            XCTFail("The stream ended without an error")
        } catch { XCTAssertEqual(networkMessage(error), "The RPC connection closed.") }
    }

    func testTheServerHangingUpFailsTheCallAndANewCallReconnects() async throws {
        var hangUp = true
        let (server, socket) = try await serve { _, _, id in
            if hangUp { return [.close] }
            return [CovM3RPCServer.result(id, "back")]
        }
        do { _ = try await socket.request("first", [], timeout: 10); XCTFail("The call survived a hang-up") }
        catch { XCTAssertNotNil(networkMessage(error), "\(error)") }
        hangUp = false
        let again = try await socket.request("second", [], timeout: 10)
        XCTAssertEqual(again as? String, "back")
        XCTAssertEqual(server.connectionCount, 2, "a closed connection is replaced")
        await socket.close()
    }

    func testAnUnreachableEndpointFailsTheCall() async throws {
        let socket = RPCSocket(url: try XCTUnwrap(URL(string: "ws://127.0.0.1:9")), session: session)
        do { _ = try await socket.request("system_name", [], timeout: 10); XCTFail("Nothing listens on port 9") }
        catch { XCTAssertNotNil(networkMessage(error), "\(error)") }
        await socket.close()
    }

    func testSecureSocketsWorkOverTLS() async throws {
        let (_, socket) = try await serve(tls: true) { _, _, id in [CovM3RPCServer.result(id, "secure")] }
        let scheme = await socket.url.scheme
        XCTAssertEqual(scheme, "wss")
        let value = try await socket.request("system_name", [], timeout: 10)
        XCTAssertEqual(value as? String, "secure")
        await socket.close()
    }
}
