import Foundation
import SSFCrypto
import SSFModels
import WalletCore
import XCTest
@testable import WalletEngine

/// 1.0.1 review findings #4 and #6: one sender's nonce across sibling
/// wallets, and EVM balances read at one block.
final class Fix101EngineTransferTests: XCTestCase {
    private let directory = FileManager.default.temporaryDirectory.appendingPathComponent("fix101-\(UUID().uuidString)")
    private let password = "Published-Test-Password2026"
    /// The published BIP-39 test phrase (entropy 0x00…00).
    private let words = Array(repeating: "abandon", count: 11) + ["about"]
    private let recipient = "0x" + String(repeating: "35", count: 20)
    private let block = "0x" + String(repeating: "01", count: 32)
    private var servers: [CovM3RPCServer] = []

    override func tearDownWithError() throws {
        servers.forEach { $0.stop() }
        servers.removeAll()
        if FileManager.default.fileExists(atPath: directory.path) {
            try FileManager.default.removeItem(at: directory)
        }
    }

    private func stubbedNetwork() -> (EngineStore, NetworkServices) {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [EngineStubURLProtocol.self]
        let session = URLSession(configuration: configuration)
        let store = EngineStore(configuration: .init(storageDirectory: directory, keychainService: "fix101.\(UUID().uuidString)", urlSession: session))
        return (store, NetworkServices(store: store, session: session))
    }

    private func selectHTTPS(_ chain: ChainID, on network: NetworkServices) async throws {
        let nodes = await network.nodes(for: chain)
        try await network.selectNode(XCTUnwrap(nodes.first { $0.url.scheme == "https" }), for: chain)
    }

    private func waitUntil(
        _ description: String,
        timeout: TimeInterval = 60,
        _ condition: () -> Bool
    ) async throws {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() {
            guard Date() < deadline else {
                XCTFail("timed out waiting until \(description)")
                throw CancellationError()
            }
            try await Task.sleep(for: .milliseconds(10))
        }
    }

    /// The nonce of a signed legacy (EIP-155) transaction: the first item of its RLP list.
    private func legacyNonce(_ hex: String) throws -> Int {
        let raw = try Data(hexStringSSF: hex)
        let head = try XCTUnwrap(raw.first)
        XCTAssertGreaterThanOrEqual(head, 0xC0, "a legacy transaction is an RLP list")
        let start = raw.startIndex + (head > 0xF7 ? 1 + Int(head - 0xF7) : 1)
        let first = raw[start]
        if first < 0x80 {
            return Int(first)
        }
        let length = Int(first - 0x80)
        XCTAssertLessThanOrEqual(length, 8)
        return raw[(start + 1) ..< (start + 1 + length)].reduce(0) { $0 << 8 | Int($1) }
    }

    // MARK: #4 One sender, one transfer awaiting node acceptance

    /// A node that answers every BNB Smart Chain read at once but accepts a
    /// signed transaction only when the test calls `accept()`. Its pending
    /// nonce counts the transactions it accepted.
    private final class HeldNode: @unchecked Sendable {
        private let lock = NSLock()
        private var held: [(id: Int, raw: String)] = []
        private var accepted: [String] = []
        private(set) var signed: [String] = []

        var heldCount: Int {
            lock.withLock { held.count }
        }

        var signedTransactions: [String] {
            lock.withLock { signed }
        }

        func handle(_ method: String, _ params: [Any], _ id: Int, block: String) -> [CovM3RPCServer.Frame] {
            switch method {
            case "eth_chainId": return [CovM3RPCServer.result(id, "0x38")]
            case "eth_getBalance": return [CovM3RPCServer.result(id, "0xde0b6b3a7640000")]
            case "eth_estimateGas": return [CovM3RPCServer.result(id, "0x5208")]
            case "eth_gasPrice": return [CovM3RPCServer.result(id, "0x3b9aca00")]
            case "eth_getBlockByNumber": return [CovM3RPCServer.result(id, ["hash": block, "number": "0x20"])]
            case "eth_getTransactionCount":
                XCTAssertEqual(params.last as? String, "pending")
                let next = lock.withLock { accepted.count } + 1
                return [CovM3RPCServer.result(id, "0x" + String(next, radix: 16))]
            case "eth_sendRawTransaction":
                let raw = params.first as? String ?? ""
                lock.withLock {
                    held.append((id, raw))
                    signed.append(raw)
                }
                return []
            case "eth_getTransactionReceipt":
                return [CovM3RPCServer.result(id, [
                    "transactionHash": params.first as? String ?? "", "blockHash": block, "blockNumber": "0x20",
                    "status": "0x1", "gasUsed": "0x5208", "effectiveGasPrice": "0x3b9aca00"
                ])]
            default: return [CovM3RPCServer.error(id, message: "unexpected \(method)")]
            }
        }

        /// Accepts every held transaction and answers with its hash.
        func accept(on server: CovM3RPCServer) throws {
            let released = lock.withLock { () -> [(id: Int, raw: String)] in
                let released = held
                held.removeAll()
                accepted += released.map(\.raw)
                return released
            }
            for (id, raw) in released {
                let hash = try Data(hexStringSSF: raw).keccak256().toHex(includePrefix: true)
                server.push([CovM3RPCServer.result(id, hash)])
            }
        }
    }

    func testSiblingWalletsSharingOneEthereumSenderNeverSignTheSameNonce() async throws {
        let bsc = ChainID("eip155:56")
        let node = HeldNode()
        let block = self.block
        let server = try CovM3RPCServer(tls: true) { method, params, id in node.handle(method, params, id, block: block) }
        servers.append(server)
        let url = try await server.start()
        let session = CovM3LoopbackTrust.session()
        let store = EngineStore(configuration: .init(storageDirectory: directory, keychainService: "fix101.\(UUID().uuidString)", urlSession: session))
        let network = NetworkServices(store: store, session: session, tracking: .init(
            evmDeadline: 60, substrateDeadline: 60, firstDelay: 0.01, maximumDelay: 0.05
        ))
        try await store.editPreferences {
            $0.custom[bsc.rawValue] = [ChainNode(name: "Loopback", url: url, isCustom: true)]
            $0.selected[bsc.rawValue] = url
        }
        try await store.initialize(password: password)
        // L8: the same phrase under two Substrate paths is two wallets with one Ethereum account.
        let first = try await store.addWallet(
            name: "Polkadot path", source: .mnemonic(words: words, options: DerivationOptions(substrateDerivationPath: "//polkadot"))
        )
        let sibling = try await store.addWallet(
            name: "Kusama path", source: .mnemonic(words: words, options: DerivationOptions(substrateDerivationPath: "//kusama"))
        )
        XCTAssertEqual(first.account(for: .evm), sibling.account(for: .evm))
        XCTAssertNotEqual(first.account(for: .substrate), sibling.account(for: .substrate))
        let amount = try XCTUnwrap(TokenAmount(units: "100", decimals: 18))
        let requests = [first, sibling].map {
            TransferRequest(walletID: $0.id, assetID: .native(bsc), recipient: recipient, amount: amount)
        }
        // The first wallet's review last, so its approval starts right after it.
        for request in requests.reversed() {
            let prepared = await network.prepare(request)
            XCTAssertTrue(prepared.canSubmit, "\(prepared.issues)")
        }

        // The first wallet's transfer is signed and waits for the node to accept it.
        let firstStream = try await network.submit(requests[0], approval: .password(password))
        try await waitUntil("the first transfer reaches the node") { node.heldCount == 1 }
        var siblingStream: AsyncThrowingStream<TransferProgress, Error>?
        do {
            siblingStream = try await network.submit(requests[1], approval: .password(password))
            XCTFail("the sibling wallet signed while the shared sender's transfer awaited node acceptance")
        } catch {
            XCTAssertEqual(
                error as? WalletError,
                .transferRejected("Another transfer from this account is awaiting node acceptance on this network.")
            )
        }
        if siblingStream != nil {
            try await waitUntil("the sibling transfer reaches the node") { node.heldCount == 2 }
        }
        try node.accept(on: server)
        var stages: [TransferProgress] = []
        for try await stage in firstStream {
            stages.append(stage)
        }
        XCTAssertEqual(stages.last, .finalized)
        if let siblingStream {
            for try await _ in siblingStream {}
        } else {
            // Nobody has read yet that the first transfer went through, so the sibling stops once.
            _ = await network.prepare(requests[1])
            do {
                _ = try await network.submit(requests[1], approval: .password(password))
                XCTFail("The sibling paid before anybody knew of the first transfer")
            } catch let WalletError.earlierTransfer(notice) {
                XCTAssertEqual(notice.entries.map(\.state), [.told(.reachedNetwork)])
                await network.acknowledge(notice.receipts)
            }
            // Then it signs the next nonce
            // (reviewed again: a loaded host can outlast the 180-second review).
            let again = await network.prepare(requests[1])
            XCTAssertTrue(again.canSubmit, "\(again.issues)")
            let next = try await network.submit(requests[1], approval: .password(password))
            try await waitUntil("the sibling transfer reaches the node") { node.heldCount == 1 }
            try node.accept(on: server)
            var siblingStages: [TransferProgress] = []
            for try await stage in next {
                siblingStages.append(stage)
            }
            XCTAssertEqual(siblingStages.last, .finalized)
        }
        XCTAssertEqual(try node.signedTransactions.map(legacyNonce), [1, 2], "one nonce per signed transfer of the shared sender")
    }

    func testTheTransferSlotIsTheSenderAccountOnTheNetwork() async throws {
        let (store, network) = stubbedNetwork()
        try await store.initialize(password: password)
        let polkadot = try XCTUnwrap(Catalog.networks.first { $0.name == "Polkadot" }).id
        let kusama = try XCTUnwrap(Catalog.networks.first { $0.name == "Kusama" }).id
        let bsc = ChainID("eip155:56")
        // A Substrate key backup, then the phrase it came from: the phrase adds the EVM account.
        let key = try await store.addWallet(name: "Polkadot key", source: .seed(
            hex: "b43c67f1b354a8c17e73d8b483f349f3a3549a4ee730ef08fbbd577d4decf064",
            ecosystem: .substrate,
            options: DerivationOptions(substrateDerivationPath: "//polkadot")
        ))
        let phrase = try await store.addWallet(name: "Phrase", source: .mnemonic(
            words: words, options: DerivationOptions(substrateDerivationPath: "//polkadot///TREZOR")
        ))
        let other = try await store.addWallet(name: "Other path", source: .mnemonic(
            words: words, options: DerivationOptions(substrateDerivationPath: "//kusama")
        ))
        let amount = try XCTUnwrap(TokenAmount(units: "1", decimals: 10))
        func slot(_ wallet: Wallet, _ chain: ChainID) async throws -> String {
            try await network.transferSlot(TransferRequest(walletID: wallet.id, assetID: .native(chain), recipient: "", amount: amount))
        }
        let shared = try await slot(key, polkadot)
        let sharedAgain = try await slot(phrase, polkadot)
        let otherAccount = try await slot(other, polkadot)
        let otherNetwork = try await slot(key, kusama)
        let phraseEVM = try await slot(phrase, bsc)
        let otherEVM = try await slot(other, bsc)
        XCTAssertEqual(shared, sharedAgain, "two wallets with one Polkadot account share its slot")
        XCTAssertNotEqual(shared, otherAccount)
        XCTAssertNotEqual(shared, otherNetwork, "each network keeps its own nonce")
        XCTAssertEqual(phraseEVM, otherEVM, "two paths of one phrase share the Ethereum account's slot")
    }

    // MARK: #6 EVM balances of one refresh or preparation read one block

    private struct EVMReads {
        var heads = 0
        var blocks: [String: [String]] = [:]
    }

    /// Ethereum answers its head as 0x100; a token transfer landed after it,
    /// so a read at "latest" already shows lower ETH and token balances.
    private func installEthereum(_ reads: Locked<EVMReads>, headFails: Bool = false) {
        EngineStubURLProtocol.install { request in
            let body = try EngineStubURLProtocol.body(request)
            let method = try XCTUnwrap(body["method"] as? String)
            let params = body["params"] as? [Any] ?? []
            let bsc = request.url?.host?.contains("bsc") == true
            let result: Any
            switch method {
            case "eth_chainId": result = bsc ? "0x38" : "0x1"
            case "eth_blockNumber":
                reads.mutate { $0.heads += 1 }
                if headFails {
                    return EngineStubURLProtocol.Response(status: 400, body: ["id": 1, "error": ["code": -32000, "message": "head unavailable"]] as [String: Any])
                }
                result = "0x100"
            case "eth_getBalance", "eth_call":
                let at = params.last as? String ?? "?"
                if !bsc {
                    reads.mutate { $0.blocks[method, default: []].append(at) }
                }
                let atHead = at == "0x100"
                if method == "eth_getBalance" {
                    result = atHead || bsc ? "0x200000" : "0x100000"
                } else {
                    result = "0x" + String(repeating: "0", count: 63) + (atHead ? "7" : "0")
                }
            case "eth_estimateGas": result = "0xc350"
            case "eth_getTransactionCount":
                XCTAssertEqual(params.last as? String, "pending", "the nonce stays pending")
                result = "0x1"
            case "eth_getBlockByNumber":
                XCTAssertEqual(params.first as? String, "latest", "the base fee stays current")
                result = ["baseFeePerGas": "0xa"]
            case "eth_maxPriorityFeePerGas": result = "0x2"
            default: throw URLError(.unsupportedURL)
            }
            return ["id": 1, "jsonrpc": "2.0", "result": result] as [String: Any]
        }
    }

    func testOneRefreshReadsEveryBalanceOfAnEVMNetworkAtOneHeadBlock() async throws {
        let (store, network) = stubbedNetwork()
        let ethereum = ChainID("eip155:1"), bsc = ChainID("eip155:56")
        try await selectHTTPS(ethereum, on: network)
        try await selectHTTPS(bsc, on: network)
        let wallet = try await store.addWallet(
            name: "Watch", source: .watchOnly(substrateAddress: nil, evmAddress: "0x" + String(repeating: "11", count: 20))
        )
        let assets = try XCTUnwrap(Catalog.networks.first { $0.id == ethereum }).assets.map { AssetID(chainID: ethereum, key: $0.key) }
        XCTAssertEqual(assets.count, 3)
        let reads = Locked(EVMReads())
        installEthereum(reads)
        let results = await network.balances(of: wallet.id, assets: assets + [.native(bsc)])
        XCTAssertEqual(try results[.native(ethereum)]?.get().total.units, String(0x200000))
        for token in assets where !token.isNative {
            XCTAssertEqual(try results[token]?.get().total.units, "7", "\(token)")
        }
        XCTAssertEqual(try results[.native(bsc)]?.get().total.units, String(0x200000))
        XCTAssertEqual(reads.value.heads, 1, "one head per network and refresh")
        XCTAssertEqual(reads.value.blocks["eth_getBalance"], ["0x100"])
        XCTAssertEqual(reads.value.blocks["eth_call"], ["0x100", "0x100"])
    }

    func testAFailedHeadReadFailsOnlyThatNetworksBalances() async throws {
        let (store, network) = stubbedNetwork()
        let ethereum = ChainID("eip155:1"), bsc = ChainID("eip155:56")
        try await selectHTTPS(ethereum, on: network)
        try await selectHTTPS(bsc, on: network)
        let wallet = try await store.addWallet(
            name: "Watch", source: .watchOnly(substrateAddress: nil, evmAddress: "0x" + String(repeating: "11", count: 20))
        )
        let assets = try XCTUnwrap(Catalog.networks.first { $0.id == ethereum }).assets.map { AssetID(chainID: ethereum, key: $0.key) }
        let reads = Locked(EVMReads())
        installEthereum(reads, headFails: true)
        let results = await network.balances(of: wallet.id, assets: assets + [.native(bsc)])
        for asset in assets {
            XCTAssertThrowsError(try results[asset]?.get(), "\(asset)") { error in
                XCTAssertEqual(error as? WalletError, .network("head unavailable"))
            }
        }
        XCTAssertEqual(try results[.native(bsc)]?.get().total.units, String(0x200000))
        XCTAssertNil(reads.value.blocks["eth_getBalance"], "no balance is read at an unknown block")
    }

    func testATokenSendReadsTheTokenAndFeeBalancesAtOneHeadBlock() async throws {
        let (store, network) = stubbedNetwork()
        let ethereum = ChainID("eip155:1")
        try await selectHTTPS(ethereum, on: network)
        let wallet = try await store.addWallet(
            name: "Watch", source: .watchOnly(substrateAddress: nil, evmAddress: "0x" + String(repeating: "11", count: 20))
        )
        let token = AssetID(chainID: ethereum, key: "erc20:0xdAC17F958D2ee523a2206206994597C13D831ec7") // USDT
        let reads = Locked(EVMReads())
        installEthereum(reads)
        let amount = try XCTUnwrap(TokenAmount(units: "7", decimals: 6))
        let preparation = await network.prepare(TransferRequest(walletID: wallet.id, assetID: token, recipient: recipient, amount: amount))
        XCTAssertEqual(preparation.issues, [.watchOnlyWallet])
        XCTAssertEqual(preparation.maxSendable, amount)
        XCTAssertEqual(preparation.fee?.amount.units, "1375000")
        XCTAssertEqual(reads.value.heads, 1)
        XCTAssertEqual(reads.value.blocks["eth_call"], ["0x100"])
        XCTAssertEqual(reads.value.blocks["eth_getBalance"], ["0x100"])
    }
}
