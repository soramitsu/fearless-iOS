import Foundation
import WalletCore
import XCTest
@testable import WalletEngine

/// Node selection, secure sockets, watch refusals and RPC failure handling.
final class CovM3NetworkTests: XCTestCase {
    private let directory = FileManager.default.temporaryDirectory.appendingPathComponent("covm3-\(UUID().uuidString)")
    private var servers: [CovM3RPCServer] = []
    private let polkadot = Catalog.networks.first { $0.name == "Polkadot" }!

    override func tearDownWithError() throws {
        servers.forEach { $0.stop() }
        servers.removeAll()
        if FileManager.default.fileExists(atPath: directory.path) {
            try FileManager.default.removeItem(at: directory)
        }
    }

    /// A store and network over a session that reaches only the loopback server.
    private func loopbackNetwork() -> (EngineStore, NetworkServices) {
        let session = CovM3LoopbackTrust.session()
        let store = EngineStore(configuration: .init(storageDirectory: directory, keychainService: "covm3.\(UUID().uuidString)", urlSession: session))
        return (store, NetworkServices(store: store, session: session))
    }

    /// A store and network whose HTTP requests are answered by the stub.
    private func stubbedNetwork() -> (EngineStore, NetworkServices) {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [EngineStubURLProtocol.self]
        let session = URLSession(configuration: configuration)
        let store = EngineStore(configuration: .init(storageDirectory: directory, keychainService: "covm3.\(UUID().uuidString)", urlSession: session))
        return (store, NetworkServices(store: store, session: session))
    }

    private func serve(_ handler: @escaping CovM3RPCServer.Handler) async throws -> (CovM3RPCServer, URL) {
        let server = try CovM3RPCServer(tls: true, handler: handler)
        servers.append(server)
        return (server, try await server.start())
    }

    /// Adds a node without probing it and selects it.
    private func force(_ url: URL, on chain: ChainID, in store: EngineStore) async throws -> ChainNode {
        let node = ChainNode(name: "Loopback", url: url, isCustom: true)
        try await store.editPreferences {
            $0.custom[chain.rawValue] = [node]
            $0.selected[chain.rawValue] = url
        }
        return node
    }

    private func message(_ error: Error) -> String? {
        switch error {
        case let wallet as WalletError:
            switch wallet {
            case let .network(text), let .transferRejected(text): return text
            default: return nil
            }
        case let unsent as SubmissionNotSent:
            return message(unsent.reason)
        default: return nil
        }
    }

    func testSecureNodesCarryReadsProbesAndWatches() async throws {
        let genesis = "0x" + polkadot.id.rawValue
        let (server, url) = try await serve { method, params, id in
            switch method {
            case "chain_getBlockHash": return [CovM3RPCServer.result(id, genesis)]
            case "system_health": return [CovM3RPCServer.result(id, ["peers": 3])]
            case "author_submitAndWatchExtrinsic":
                return [CovM3RPCServer.result(id, "w1"), CovM3RPCServer.notification("w1", "ready")]
            case "author_unwatchExtrinsic": return [CovM3RPCServer.result(id, true)]
            default: return [CovM3RPCServer.error(id, message: "unknown \(method) \(params.count)")]
            }
        }
        let (_, network) = loopbackNetwork()
        let node = try await network.addCustomNode(name: "Loopback", url: url, for: polkadot.id)
        XCTAssertTrue(node.isCustom)
        XCTAssertEqual(server.connectionCount, 1, "a candidate is probed on its own connection")
        let again = try await network.addCustomNode(name: "Renamed", url: url, for: polkadot.id)
        XCTAssertEqual(again, node, "adding the same endpoint returns the saved node")
        XCTAssertEqual(server.connectionCount, 2, "every candidate check uses its own connection")

        let ghost = ChainNode(name: "Ghost", url: try XCTUnwrap(URL(string: "wss://ghost.invalid")), isCustom: true)
        await network.selectNode(ghost, for: polkadot.id)
        let ignored = await network.selectedNode(for: polkadot.id)
        XCTAssertNil(ignored, "a node that is not listed cannot be selected")
        await network.selectNode(node, for: polkadot.id)
        let selected = await network.selectedNode(for: polkadot.id)
        XCTAssertEqual(selected, node)

        let first = try await network.rpc(polkadot.id, "system_health") as? [String: Any]
        let second = try await network.rpc(polkadot.id, "system_health") as? [String: Any]
        XCTAssertEqual(first?["peers"] as? Int, 3)
        XCTAssertEqual(second?["peers"] as? Int, 3)
        XCTAssertEqual(server.connectionCount, 3, "the check and both reads share one socket")

        let subscription = try await network.watch(polkadot.id, extrinsic: "0xfeed")
        var updates = subscription.events.makeAsyncIterator()
        let update = try await updates.next()
        XCTAssertEqual(update as? String, "ready")
        XCTAssertEqual(server.connectionCount, 4, "a watch gets a dedicated socket")
        XCTAssertEqual(server.params(of: "author_submitAndWatchExtrinsic").first?.first as? String, "0xfeed")
        await subscription.cancel()

        await network.removeCustomNode(node, for: polkadot.id)
        let cleared = await network.selectedNode(for: polkadot.id)
        XCTAssertNil(cleared)
    }

    func testACandidateOnAnotherNetworkIsRefused() async throws {
        let (_, url) = try await serve { _, _, id in [CovM3RPCServer.result(id, "0x" + String(repeating: "00", count: 32))] }
        let (_, network) = loopbackNetwork()
        do { _ = try await network.addCustomNode(name: "Wrong", url: url, for: polkadot.id); XCTFail("Accepted another network") }
        catch { XCTAssertEqual(message(error), "Endpoint belongs to a different network.") }
        let nodes = await network.nodes(for: polkadot.id)
        XCTAssertFalse(nodes.contains { $0.url == url })
    }

    func testWatchingNeedsAWebSocketOnTheRightNetworkAndReportsRefusals() async throws {
        let (store, network) = loopbackNetwork()
        let https = try XCTUnwrap(polkadot.nodes.first { $0.url.scheme == "https" })
        await network.selectNode(https, for: polkadot.id)
        do { _ = try await network.watch(polkadot.id, extrinsic: "0x01"); XCTFail("Watched over HTTPS") }
        catch {
            XCTAssertTrue(error is SubmissionNotSent, "nothing was sent")
            XCTAssertEqual(message(error), "Select a secure WebSocket node to submit on this network.")
        }

        var genesis = "0x" + String(repeating: "00", count: 32)
        var submit: (Int) -> [CovM3RPCServer.Frame] = { [CovM3RPCServer.result($0, "never")] }
        let (_, url) = try await serve { method, _, id in
            switch method {
            case "chain_getBlockHash": return [CovM3RPCServer.result(id, genesis)]
            case "author_submitAndWatchExtrinsic": return submit(id)
            default: return [CovM3RPCServer.result(id, true)]
            }
        }
        _ = try await force(url, on: polkadot.id, in: store)
        do { _ = try await network.watch(polkadot.id, extrinsic: "0x01"); XCTFail("Watched on another network") }
        catch {
            XCTAssertTrue(error is SubmissionNotSent)
            XCTAssertEqual(message(error), "No responding WebSocket endpoint.")
        }

        genesis = "0x" + polkadot.id.rawValue
        // The pool's answers, as Substrate nodes write them. A used nonce can be this payment's own.
        func refusal(_ code: Int, _ reason: String) -> (Int) -> [CovM3RPCServer.Frame] {
            { [CovM3RPCServer.json(["jsonrpc": "2.0", "id": $0,
                                    "error": ["code": code, "message": "Invalid Transaction", "data": reason] as [String: Any]] as [String: Any])] }
        }
        submit = refusal(1010, "Inability to pay some fees")
        do { _ = try await network.watch(polkadot.id, extrinsic: "0x01"); XCTFail("A refused extrinsic was watched") }
        catch { XCTAssertEqual(error as? WalletError, .transferRejected("Invalid Transaction: Inability to pay some fees")) }
        for answer in [refusal(1010, "Transaction is outdated"), refusal(1013, "Already imported"), refusal(-32000, "Internal error")] {
            submit = answer
            do { _ = try await network.watch(polkadot.id, extrinsic: "0x01"); XCTFail("A refused extrinsic was watched") }
            catch {
                guard case .network = error as? WalletError else { return XCTFail("\(error) is no proof that nothing was sent") }
            }
        }

        submit = { [CovM3RPCServer.result($0, true)] }
        do { _ = try await network.watch(polkadot.id, extrinsic: "0x01"); XCTFail("A broken subscription was watched") }
        catch {
            XCTAssertFalse(error is SubmissionNotSent, "the node may have the extrinsic")
            XCTAssertEqual(message(error), "Submission status unknown. Check activity before retrying.")
        }
    }

    func testMalformedHTTPRepliesAreRefused() async throws {
        let (_, network) = stubbedNetwork()
        let chain = ChainID("eip155:1")
        let listed = await network.nodes(for: chain)
        let https = try XCTUnwrap(listed.first { $0.url.scheme == "https" })
        await network.selectNode(https, for: chain)

        EngineStubURLProtocol.install { _ in ["jsonrpc": "2.0", "id": 2, "result": "0x1"] }
        do { _ = try await network.rpc(chain, "eth_blockNumber"); XCTFail("A reply for another call was accepted") }
        catch { XCTAssertEqual(message(error), "RPC at \(https.url.host ?? "") failed.") }

        EngineStubURLProtocol.install { _ in EngineStubURLProtocol.Response(status: 503, body: ["jsonrpc": "2.0", "id": 1, "result": "0x1"]) }
        do { _ = try await network.rpc(chain, "eth_blockNumber"); XCTFail("A server error was accepted") }
        catch { XCTAssertEqual(message(error), "RPC at \(https.url.host ?? "") failed.") }

        EngineStubURLProtocol.install { request in
            let body = try EngineStubURLProtocol.body(request)
            return body["method"] as? String == "eth_chainId" ? ["id": 1, "result": "0x1"] : ["id": 1, "result": "0x2a"]
        }
        let height = try await network.rpc(chain, "eth_blockNumber")
        XCTAssertEqual(height as? String, "0x2a")
    }

    func testAWriteThatFailsAfterSendingIsUnknown() async throws {
        let (_, network) = stubbedNetwork()
        let chain = ChainID("eip155:1")
        let listed = await network.nodes(for: chain)
        let https = try XCTUnwrap(listed.first { $0.url.scheme == "https" })
        await network.selectNode(https, for: chain)
        EngineStubURLProtocol.install { request in
            let body = try EngineStubURLProtocol.body(request)
            guard body["method"] as? String == "eth_chainId" else { throw URLError(.networkConnectionLost) }
            return ["id": 1, "result": "0x1"]
        }
        do { _ = try await network.rpc(chain, "eth_sendRawTransaction", ["0x00"], write: true); XCTFail("A lost write succeeded") }
        catch {
            XCTAssertFalse(error is SubmissionNotSent, "the node may have received it")
            XCTAssertEqual(message(error), "Submission status unknown. Check activity before retrying.")
        }
    }

    func testMetadataIsReadOverHTTPSFirst() async throws {
        let (_, network) = stubbedNetwork()
        var hosts: [String] = []
        EngineStubURLProtocol.install { request in
            hosts.append(request.url?.scheme ?? "")
            let body = try EngineStubURLProtocol.body(request)
            switch body["method"] as? String {
            case "chain_getBlockHash": return ["id": 1, "result": "0x" + self.polkadot.id.rawValue]
            case "state_getMetadata": return ["id": 1, "result": "0x1234"]
            default: throw URLError(.unsupportedURL)
            }
        }
        XCTAssertEqual(polkadot.nodes.first?.url.scheme, "wss", "the catalog lists a WebSocket first")
        let metadata = try await network.rpc(polkadot.id, "state_getMetadata", [])
        XCTAssertEqual(metadata as? String, "0x1234")
        XCTAssertEqual(hosts, ["https", "https"], "the HTTPS node is probed and read, no socket is opened")
    }

    func testEveryFailingNodeIsTriedBeforeGivingUp() async throws {
        let (store, network) = stubbedNetwork()
        let sepolia = try XCTUnwrap(Catalog.networks.first { $0.name == "Sepolia" })
        let spare = ChainNode(name: "Spare", url: try XCTUnwrap(URL(string: "https://spare.covm3.invalid/rpc")), isCustom: true)
        try await store.editPreferences { $0.custom[sepolia.id.rawValue] = [spare] }
        var tried: [String] = []
        EngineStubURLProtocol.install { request in
            tried.append(request.url?.host ?? "")
            throw URLError(.cannotConnectToHost)
        }
        do { _ = try await network.rpc(sepolia.id, "eth_blockNumber"); XCTFail("Every node is down") }
        catch { XCTAssertEqual(message(error), "No responding node for Sepolia.") }
        XCTAssertEqual(Set(tried).count, 2, "the catalog node and the custom node were both tried")
        XCTAssertTrue(tried.contains("spare.covm3.invalid"))
    }
}
