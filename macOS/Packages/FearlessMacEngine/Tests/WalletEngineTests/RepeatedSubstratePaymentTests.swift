import Foundation
import IrohaCrypto
import SSFCrypto
import SSFUtils
import WalletCore
import XCTest
@testable import WalletEngine

/// Loses the answer to a SORA payment or Polkaswap swap, confirms again, and
/// counts what a loopback node received.
final class RepeatedSubstratePaymentTests: XCTestCase {
    private let directory = FileManager.default.temporaryDirectory.appendingPathComponent("repeat-sora-\(UUID().uuidString)")
    private let password = "Public-Test-Password-2026"
    private let snapshot = MetadataSnapshot.all.first { $0.genesis == ChainID.soraMainnet.rawValue }!
    private var server: CovM3RPCServer!
    private var session: URLSession!
    private var store: EngineStore!
    private var network: NetworkServices!
    private var wallet: Wallet!

    /// A finalized block with the account's nonce in its state.
    private struct Head {
        let height: Int
        let nonce: Int
        var hash: String { String(format: "0x%064x", height) }
    }

    private struct Node {
        /// What the finalized head is for one request after the other: the servers behind one address.
        var heads = [Head(height: 0x10, nonce: 7)]
        var turn = 0
        var next = 7
        var losesReply = false
        var sent: [String] = []
        /// Extrinsics by height.
        var blocks: [Int: String] = [:]
        var hashes: [String] { sent.compactMap { try? Data(hexStringSSF: $0).blake2b32().toHex(includePrefix: true) } }
    }

    override func tearDown() async throws {
        server?.stop()
        try await Task.sleep(for: .milliseconds(300))
        if FileManager.default.fileExists(atPath: directory.path) { try FileManager.default.removeItem(at: directory) }
    }

    private func start() async throws -> Locked<Node> {
        let node = Locked(Node()), snapshot = snapshot
        func account(_ nonce: Int) -> String {
            func little(_ value: Int, _ bytes: Int) -> String {
                (0 ..< bytes).map { String(format: "%02x", $0 < 8 ? (value >> (8 * $0)) & 0xFF : 0) }.joined()
            }
            return "0x" + [nonce, 1, 1, 0].map { little($0, 4) }.joined() + [1_000_000_000_000_000, 0, 0, 0].map { little($0, 16) }.joined()
        }
        server = try CovM3RPCServer(tls: true) { method, params, id in
            let reply = { (value: Any) in [CovM3RPCServer.result(id, value)] }
            switch method {
            case "chain_getBlockHash":
                let number = params.first as? Int ?? 0
                return reply(number == 0 ? "0x" + snapshot.genesis : Head(height: number, nonce: 0).hash)
            case "chain_getFinalizedHead":
                let head = node.value.heads[node.value.turn % node.value.heads.count]
                node.mutate { $0.turn += 1 }
                return reply(head.hash)
            case "chain_getHeader":
                let height = (params.first as? String).flatMap { Int($0.suffix(12), radix: 16) } ?? 0
                return reply(["number": "0x" + String(height, radix: 16)])
            case "state_getRuntimeVersion": return reply(["specVersion": snapshot.specVersion, "transactionVersion": snapshot.transactionVersion])
            case "state_getStorageHash": return reply(snapshot.codeHash)
            case "system_accountNextIndex": return reply(node.value.next)
            case "dexManager_listDEXIds": return reply([0])
            case "assets_getAssetInfo":
                guard let token = PolkaswapAsset.builtIns.first(where: { $0.id == params.first as? String }) else { return reply(NSNull()) }
                return reply(["asset_id": token.id, "symbol": token.symbol, "name": token.name, "precision": String(token.decimals)])
            case "liquidityProxy_quote": return reply(["amount": "199"])
            case "payment_queryInfo": return reply(["partialFee": "7"])
            case "assets_usableBalance": return reply(["balance": "100000"])
            case "author_submitAndWatchExtrinsic":
                node.mutate { $0.sent.append(params.first as? String ?? "") }
                return node.value.losesReply ? [.close] : [CovM3RPCServer.result(id, "watch-\(id)")]
            case "author_unwatchExtrinsic": return reply(true)
            case "chain_getBlock":
                let height = (params.first as? String).flatMap { Int($0.suffix(12), radix: 16) } ?? 0
                return reply(["block": ["header": ["parentHash": Head(height: height - 1, nonce: 0).hash],
                                        "extrinsics": node.value.blocks[height].map { [$0] } ?? []] as [String: Any]])
            case "state_getStorage":
                let key = params.first as? String ?? ""
                if key.hasPrefix("0x26aa394eea5630e07c48ae0c9558cef7b99d880ec681799c0cf30e8886371da9") {
                    let head = node.value.heads.first { $0.hash == params.last as? String }
                    return reply(account(head?.nonce ?? 0))
                }
                // One event: extrinsic 0 succeeded.
                return reply("0x04" + String(repeating: "00", count: 12))
            default: return [CovM3RPCServer.error(id, message: method)]
            }
        }
        let url = try await server.start()
        session = CovM3LoopbackTrust.session()
        open()
        let genesis = snapshot.genesis
        try await store.editPreferences {
            $0.custom[genesis] = [ChainNode(name: "Fixture", url: url, isCustom: true)]
            $0.selected[genesis] = url
        }
        try await store.initialize(password: password)
        wallet = try await store.addWallet(name: "Fixture", source: .seed(hex: String(repeating: "46", count: 32), ecosystem: .substrate,
                                                                          options: .init(substrateCryptoType: .ed25519)))
        return node
    }

    private func open() {
        store = EngineStore(configuration: .init(storageDirectory: directory, keychainService: directory.lastPathComponent, urlSession: session))
        network = NetworkServices(store: store, session: session, tracking: .impatient)
    }

    private func attempt(_ stream: () async throws -> AsyncThrowingStream<TransferProgress, Error>) async throws -> Stop? {
        do { for try await _ in try await stream() {}; return nil }
        catch {
            guard let stop = Stop(error) else { throw error }
            return stop
        }
    }

    @discardableResult
    private func send(_ units: String = "100") async throws -> Stop? {
        let request = try TransferRequest(walletID: wallet.id, assetID: .native(.soraMainnet),
                                          recipient: SS58AddressFactory().address(fromAccountId: Data(repeating: 1, count: 32), type: 69),
                                          amount: XCTUnwrap(TokenAmount(units: units, decimals: 18)))
        let review = await network.prepare(request)
        XCTAssertTrue(review.canSubmit, "\(review.issues)")
        return try await attempt { try await self.network.submit(request, approval: .password(self.password)) }
    }

    private func swap() async throws -> Stop? {
        let quote = try await network.quote(PolkaswapRequest(walletID: wallet.id, input: .val, output: .pswap,
                                                             amount: XCTUnwrap(TokenAmount(units: "100", decimals: 18)), slippageBps: 50))
        return try await attempt { try await self.network.submit(quote, approval: .password(self.password)) }
    }

    func testALostSwapReplyHoldsTheAccountForSwapsAndSends() async throws {
        let node = try await start()
        node.mutate { $0.losesReply = true }
        let sent = try await swap()
        XCTAssertNil(sent)
        let hash = try XCTUnwrap(node.value.hashes.first)
        // The node has it, so it would give the next payment the next nonce.
        node.mutate { $0.losesReply = false; $0.next = 8 }
        for _ in 0 ..< 2 {
            for stop in try await [swap(), send()] {
                XCTAssertEqual(stop?.reasons, [.mayStillLand])
                XCTAssertEqual(stop?.hashes, [hash])
            }
            open()
            try await store.unlock(.password(password))
        }
        XCTAssertEqual(node.value.sent.count, 1)

        node.mutate { $0.blocks[0x12] = $0.sent[0]; $0.heads = [Head(height: 0x20, nonce: 8)] }
        for told in try await [send(), swap()] {
            XCTAssertEqual(told?.reasons, [.reachedNetwork])
            XCTAssertEqual(told?.hashes, [hash])
        }
        XCTAssertEqual(node.value.sent.count, 1)
        let last = try await swap()
        await network.userSaw(try XCTUnwrap(last))
        let next = try await swap()
        XCTAssertNil(next)
        // Now the second swap holds a send, until its receipt was seen.
        let held = try await send()
        XCTAssertEqual(held?.hashes, [node.value.hashes[1]])
        await network.userSawReceipt(node.value.hashes[1], on: .soraMainnet)
        let third = try await send()
        XCTAssertNil(third)
        XCTAssertEqual(node.value.sent.count, 3)
    }

    /// Past the era with the nonce unused in the same finalized state, the payment can never land.
    func testAnExpiredPaymentIsForgottenOnlyWhenOneStateShowsBothHeightAndNonce() async throws {
        let node = try await start()
        node.mutate { $0.losesReply = true }
        try await send()
        node.mutate {
            $0.losesReply = false
            $0.next = 8
            // It landed. One server knows that, and the other one is behind.
            $0.blocks[0x12] = $0.sent[0]
            $0.heads = [Head(height: 0x10 + 64, nonce: 8), Head(height: 0x11, nonce: 7)]
        }
        for turn in 0 ..< 2 { // one server, then the other
            let stop = try await send(String(200 + turn))
            XCTAssertNotNil(stop)
        }
        XCTAssertEqual(node.value.sent.count, 1)

        // A payment that never landed.
        node.mutate { $0.blocks = [:]; $0.heads = [Head(height: 0x10 + 63, nonce: 7)] }
        try await forgetTheLastPayment()
        node.mutate { $0.losesReply = true; $0.next = 7; $0.heads = [Head(height: 0x10, nonce: 7)] }
        try await send("300")
        node.mutate { $0.losesReply = false; $0.heads = [Head(height: 0x10 + 63, nonce: 7)] }
        let early = try await send("301")
        XCTAssertEqual(early?.reasons, [.mayStillLand])
        node.mutate { $0.heads = [Head(height: 0x10 + 64, nonce: 7)] }
        let next = try await send("301")
        XCTAssertNil(next)
        XCTAssertEqual(node.value.sent.count, 3)
    }

    /// An account that fell below the existential deposit starts again at nonce zero.
    func testANonceThatSaysNothingIsToldAsUnverified() async throws {
        let node = try await start()
        for (index, head) in [Head(height: 0x90, nonce: 0), Head(height: 0x91, nonce: 6), Head(height: 0x92, nonce: 8)].enumerated() {
            node.mutate { $0.losesReply = true; $0.heads = [Head(height: 0x10, nonce: 7)] }
            try await send(String(100 + index))
            node.mutate { $0.losesReply = false; $0.heads = [head] }
            for _ in 0 ..< 2 {
                let stop = try await send("50")
                XCTAssertEqual(stop?.reasons, [.unverified])
                XCTAssertEqual(stop?.hashes, [node.value.hashes[index]])
            }
            XCTAssertEqual(node.value.sent.count, index + 1)
            let stop = try await send("50")
            await network.userSaw(try XCTUnwrap(stop))
        }
        let next = try await send("50")
        XCTAssertNil(next)
    }

    private func forgetTheLastPayment() async throws {
        for item in try await store.localActivity(wallet.id) { try await store.update(item, status: .failed) }
    }
}
