import BigInt
import CryptoKit
import Foundation
import SSFCrypto
import TonSwift
@testable import WalletCore
import XCTest
@testable import WalletEngine

/// Loses the answer to a payment, confirms again, and counts what was signed
/// and put on the network. Each fake network keeps every write it received.
final class RepeatedPaymentTests: XCTestCase {
    private let directory = FileManager.default.temporaryDirectory.appendingPathComponent("repeat-\(UUID().uuidString)")
    private let password = "Public-Test-Password-2026"
    private let words = Array(repeating: "abandon", count: 11) + ["about"]
    private let elapsed = Locked<TimeInterval>(0)
    /// Never invalidated, since a payment is followed after its test ended.
    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [EngineStubURLProtocol.self]
        return URLSession(configuration: configuration)
    }()
    private(set) var store: EngineStore!
    private(set) var network: NetworkServices!
    private var wallet: Wallet!

    override func setUp() { open() }

    override func tearDown() async throws {
        try await Task.sleep(for: .milliseconds(300))
        try removeStorage(directory)
    }

    /// The app as it is after a launch: only its files remain.
    private func open() {
        store = EngineStore(configuration: .init(storageDirectory: directory, keychainService: directory.lastPathComponent, urlSession: Self.session),
                            clock: { [elapsed] in Date().addingTimeInterval(elapsed.value) })
        network = NetworkServices(store: store, session: Self.session, tracking: .impatient)
    }

    private func restart() async throws {
        open()
        try await store.unlock(.password(password))
    }

    private func makeWallet() async throws {
        try await store.initialize(password: password)
        wallet = try await store.addWallet(name: "First", source: .mnemonic(words: words, options: .standard))
    }

    private func request(_ chain: ChainID, to recipient: String, _ units: String, _ decimals: Int, from id: WalletID? = nil) throws -> TransferRequest {
        try TransferRequest(walletID: id ?? wallet.id, assetID: .native(chain), recipient: recipient,
                            amount: XCTUnwrap(TokenAmount(units: units, decimals: decimals)))
    }

    /// Reviews and confirms on the send sheet. Returns the notice that stopped it, or nil once it was signed.
    @discardableResult
    private func send(_ request: TransferRequest, file: StaticString = #filePath, line: UInt = #line) async throws -> Stop? {
        let review = await network.prepare(request)
        XCTAssertTrue(review.canSubmit, "\(review.issues)", file: file, line: line)
        return try await attempt {
            for try await _ in try await self.network.submit(request, approval: .password(self.password)) {}
        }
    }

    /// The notice that stops the payment.
    private func stopped(_ request: TransferRequest) async throws -> Stop {
        let stop = try await send(request)
        return try XCTUnwrap(stop)
    }

    private func attempt(_ body: () async throws -> Void) async throws -> Stop? {
        do { try await body(); return nil }
        catch {
            guard let stop = Stop(error) else { throw error }
            return stop
        }
    }

    private func pendingRows(_ id: WalletID? = nil) async throws -> [ActivityItem] {
        try await store.localActivity(id ?? wallet.id).filter { $0.status == .pending }
    }

    // MARK: Ethereum

    private struct Ethereum {
        var latest = 1
        var pending = 1
        var sent: [String] = []
        /// The node takes the bytes, but its answer never arrives.
        var losesReply = false
        /// The bytes are lost before any node keeps them.
        var losesBytes = false
        var refusal: String?
        /// Hash to receipt status, with the block that holds it.
        var receipts: [String: String] = [:]
        var finalized = 0x20
        var hiddenReceipts = 0
        var receiptReads = 0
        var held: [String: Any]?

        static func hash(_ raw: String) throws -> String { try Data(hexStringSSF: raw).keccak256().toHex(includePrefix: true) }
        var hashes: [String] { sent.compactMap { try? Self.hash($0) } }
        // The fields of a short type 2 transaction on chain 1 with a priority fee below 128 wei.
        var nonces: [Int] { sent.compactMap { try? Data(hexStringSSF: $0) }.map { Int($0[4]) } }
        var feeCaps: [BigUInt] { sent.compactMap { try? Data(hexStringSSF: $0) }.map { BigUInt($0[7..<(7 + Int($0[6]) - 0x80)]) } }
    }

    private let ethereum = ChainID("eip155:1")
    private let payee = "0x" + String(repeating: "35", count: 20)
    private let other = "0x" + String(repeating: "53", count: 20)
    private let ethereumBlock = "0x" + String(repeating: "01", count: 32)

    private func startEthereum() -> Locked<Ethereum> {
        let node = Locked(Ethereum()), block = ethereumBlock
        EngineStubURLProtocol.install { request in
            guard request.httpMethod == "POST" else { return ["items": []] as [String: [String]] }
            let body = try EngineStubURLProtocol.body(request), params = body["params"] as? [Any] ?? []
            let result: Any
            switch body["method"] as? String {
            case "eth_chainId": result = "0x1"
            case "eth_blockNumber": result = "0x30"
            case "eth_getBalance": result = "0x1000000000000"
            case "eth_getCode": result = "0x6000"
            case "eth_estimateGas": result = "0xc350"
            case "eth_maxPriorityFeePerGas": result = "0x64"
            case "eth_getTransactionCount":
                result = "0x" + String(params.last as? String == "latest" ? node.value.latest : node.value.pending, radix: 16)
            case "eth_getBlockByNumber":
                let finalized = params.first as? String == "finalized"
                result = ["baseFeePerGas": "0x3e8", "number": "0x" + String(finalized ? node.value.finalized : 0x20, radix: 16), "hash": block]
            case "eth_getTransactionByHash":
                let held = node.value.held
                result = held?["hash"] as? String == params.first as? String ? held as Any : NSNull()
            case "eth_getTransactionReceipt":
                let hash = try XCTUnwrap(params.first as? String)
                node.mutate { $0.receiptReads += 1; $0.hiddenReceipts -= 1 }
                guard node.value.hiddenReceipts < 0, let status = node.value.receipts[hash] else { result = NSNull(); break }
                result = ["transactionHash": hash, "blockHash": block, "blockNumber": "0x20", "status": status]
            case "eth_sendRawTransaction":
                let raw = try XCTUnwrap(params.first as? String)
                node.mutate {
                    $0.sent.append(raw)
                    if $0.refusal == nil, !$0.losesBytes { $0.pending += 1 }
                }
                if let refusal = node.value.refusal {
                    return ["id": 1, "jsonrpc": "2.0", "error": ["code": -32000, "message": refusal] as [String: Any]]
                }
                if node.value.losesReply { throw URLError(.networkConnectionLost) }
                result = try Ethereum.hash(raw)
            default: throw URLError(.unsupportedURL)
            }
            return ["id": 1, "jsonrpc": "2.0", "result": result] as [String: Any]
        }
        return node
    }

    /// The answer is lost. Another wallet with the same account, another amount
    /// and a new launch all meet the same hold, until the first one is told and seen.
    func testALostEthereumReplyHoldsTheAccountUntilItsOutcomeWasSeen() async throws {
        let node = startEthereum()
        try await makeWallet()
        let sibling = try await store.addWallet(name: "Second", source: .mnemonic(
            words: words, options: DerivationOptions(substrateDerivationPath: "//kusama")
        ))
        let first = try request(ethereum, to: payee, "100", 18)
        node.mutate { $0.losesReply = true }
        let sent = try await send(first)
        XCTAssertNil(sent)
        let hash = try XCTUnwrap(node.value.hashes.first)
        let again = try [first, request(ethereum, to: other, "7", 18), request(ethereum, to: payee, "100", 18, from: sibling.id)]
        for next in again {
            let stop = try await send(next)
            XCTAssertEqual(stop?.reasons, [.mayStillLand])
            XCTAssertEqual(stop?.hashes, [hash])
            XCTAssertTrue(stop?.text.contains(hash) == true)
        }
        try await restart()
        for next in again {
            let stop = try await send(next)
            XCTAssertEqual(stop?.reasons, [.mayStillLand])
        }
        XCTAssertEqual(node.value.sent.count, 1)

        // It landed. The first message is lost with a closed window, so it is given again.
        node.mutate { $0.latest = 2; $0.receipts[hash] = "0x1"; $0.losesReply = false }
        for _ in 0 ..< 2 {
            let stop = try await send(first)
            XCTAssertEqual(stop?.reasons, [.reachedNetwork])
            XCTAssertEqual(stop?.hashes, [hash])
        }
        XCTAssertEqual(node.value.sent.count, 1)
        let told = try await send(again[2])
        await network.userSaw(try XCTUnwrap(told))
        let next = try await send(first)
        XCTAssertNil(next)
        XCTAssertEqual(node.value.nonces, [1, 2])
    }

    /// Once the first receipt was seen, the next payment needs neither a block nor finality.
    func testASeenReceiptNeverSlowsTheNextPayment() async throws {
        let node = startEthereum()
        try await makeWallet()
        let first = try request(ethereum, to: payee, "100", 18)
        for sent in 1 ... 3 {
            let stop = try await send(first)
            XCTAssertNil(stop)
            XCTAssertEqual(node.value.sent.count, sent)
            await network.userSawReceipt(try XCTUnwrap(node.value.hashes.last), on: ethereum)
        }
        XCTAssertEqual(node.value.nonces, [1, 2, 3])
        // A receipt that nobody saw stops the next one.
        try await send(first)
        let stop = try await send(first)
        XCTAssertEqual(stop?.reasons, [.mayStillLand])
        XCTAssertEqual(node.value.sent.count, 4)
    }

    /// One server of a public endpoint has the new nonce before the next one has the receipt.
    func testAUsedNonceWithoutAReceiptIsNoProof() async throws {
        let node = startEthereum()
        try await makeWallet()
        let first = try request(ethereum, to: payee, "100", 18)
        node.mutate { $0.losesReply = true }
        try await send(first)
        let hash = try XCTUnwrap(node.value.hashes.first)
        node.mutate { $0.latest = 2; $0.receiptReads = 0; $0.losesReply = false; $0.finalized = 0x1f }
        let unverified = try await send(first)
        XCTAssertEqual(unverified?.reasons, [.unverified])
        XCTAssertEqual(unverified?.hashes, [hash])
        XCTAssertEqual(node.value.receiptReads, 4)
        XCTAssertEqual(node.value.sent.count, 1)
        // The receipt turns up before the message was seen, and on the second read.
        node.mutate { $0.receipts[hash] = "0x1"; $0.hiddenReceipts = 1 }
        let landed = try await send(first)
        XCTAssertEqual(landed?.reasons, [.reachedNetwork])
        XCTAssertEqual(node.value.sent.count, 1)

        // Without a receipt for good, the seen message ends the hold.
        node.mutate { $0.receipts = [:] }
        try await restart()
        let last = try await send(first)
        XCTAssertEqual(last?.reasons, [.unverified])
        await network.userSaw(try XCTUnwrap(last))
        let next = try await send(first)
        XCTAssertNil(next)
        XCTAssertEqual(node.value.nonces, [1, 2])
    }

    func testAnEthereumPaymentThatNoNodeKeptIsReplacedAtItsNonce() async throws {
        let node = startEthereum()
        try await makeWallet()
        let first = try request(ethereum, to: payee, "100", 18)
        node.mutate { $0.losesReply = true; $0.losesBytes = true }
        try await send(first)
        let told = try await send(first)
        XCTAssertEqual(told?.reasons, [.replaceable])
        XCTAssertEqual(node.value.sent.count, 1)
        await network.userSaw(try XCTUnwrap(told))
        // The same payment at the same price is the same transaction. Refusing the copy says nothing about the first one.
        let hash = node.value.hashes[0]
        node.mutate { $0.refusal = "insufficient funds for gas * price + value"; $0.losesReply = false }
        let copied = try await send(first)
        XCTAssertNil(copied)
        XCTAssertEqual(node.value.hashes, [hash, hash])
        let toldAgain = try await send(first)
        XCTAssertEqual(toldAgain?.reasons, [.replaceable])
        await network.userSaw(try XCTUnwrap(toldAgain))
        // A server that has it after all already counts it, but the next one still takes its place.
        node.mutate { $0.refusal = nil; $0.losesBytes = false; $0.pending = 2; $0.sent.removeLast() }
        elapsed.mutate { $0 += 700 }
        node.mutate { $0.held = ["hash": hash, "maxFeePerGas": "0x2710", "maxPriorityFeePerGas": "0x64"] }
        // A node that refuses the second one, for example because of its price, leaves the first one as it was.
        node.mutate { $0.refusal = "replacement transaction underpriced" }
        let refused = try await send(first)
        XCTAssertNil(refused)
        node.mutate { $0.refusal = nil }
        let replaced = try await send(request(ethereum, to: other, "7", 18))
        XCTAssertNil(replaced)
        XCTAssertEqual(node.value.nonces, [1, 1, 1], "only one of them can land")
        XCTAssertEqual(node.value.feeCaps.dropFirst(), [11251, 11251], "a node takes a replacement only at a higher price")
        // The first one lands instead of the second. Then the second can never land, and the first is told.
        node.mutate { $0.latest = 2; $0.receipts[hash] = "0x1" }
        let landed = try await send(first)
        XCTAssertEqual(landed?.reasons, [.reachedNetwork])
        XCTAssertEqual(landed?.hashes, [hash])
        XCTAssertEqual(node.value.sent.count, 3)
    }

    /// The nonce is used, and nobody can tell which of two payments used it. The user reads both hashes.
    func testAnUnverifiedReplacementIsToldWithThePaymentWhosePlaceItTook() async throws {
        let node = startEthereum()
        try await makeWallet()
        let first = try request(ethereum, to: payee, "100", 18)
        node.mutate { $0.losesReply = true; $0.losesBytes = true }
        try await send(first)
        let told = try await send(first)
        XCTAssertEqual(told?.reasons, [.replaceable])
        await network.userSaw(try XCTUnwrap(told))
        try await send(request(ethereum, to: other, "7", 18))
        XCTAssertEqual(node.value.nonces, [1, 1])
        node.mutate { $0.latest = 2; $0.pending = 2; $0.losesReply = false; $0.losesBytes = false }
        for _ in 0 ..< 2 {
            let stop = try await send(first)
            XCTAssertEqual(stop?.hashes, node.value.hashes)
            XCTAssertEqual(stop?.reasons, [.unverified, .unverified])
        }
        let last = try await send(first)
        await network.userSaw(try XCTUnwrap(last))
        let next = try await send(first)
        XCTAssertNil(next)
        XCTAssertEqual(node.value.nonces, [1, 1, 2])
    }

    /// Two wallets of one account confirmed the same payment at the same nonce and price: one transaction, two records.
    func testOneMessageEndsTheHoldOfATransactionThatTwoWalletsRecorded() async throws {
        let node = startEthereum()
        try await makeWallet()
        let sibling = try await store.addWallet(name: "Second", source: .mnemonic(
            words: words, options: DerivationOptions(substrateDerivationPath: "//kusama")
        ))
        let first = try request(ethereum, to: payee, "100", 18), same = try request(ethereum, to: payee, "100", 18, from: sibling.id)
        node.mutate { $0.losesReply = true; $0.losesBytes = true }
        try await send(first)
        let told = try await send(same)
        await network.userSaw(try XCTUnwrap(told))
        try await send(same)
        XCTAssertEqual(Set(node.value.hashes).count, 1)
        XCTAssertEqual(node.value.sent.count, 2)
        node.mutate { $0.latest = 2; $0.pending = 2; $0.losesReply = false; $0.losesBytes = false }
        let stop = try await send(first)
        XCTAssertEqual(stop?.reasons, [.unverified])
        await network.userSaw(try XCTUnwrap(stop))
        let next = try await send(first)
        XCTAssertNil(next, "it was told once")
        XCTAssertEqual(node.value.nonces, [1, 1, 2])
    }

    func testOnlyAFinalRevertReleasesAnEthereumPaymentSilently() async throws {
        let node = startEthereum()
        try await makeWallet()
        let first = try request(ethereum, to: payee, "100", 18)
        node.mutate { $0.losesReply = true }
        try await send(first)
        let hash = try XCTUnwrap(node.value.hashes.first)
        node.mutate { $0.latest = 2; $0.receipts[hash] = "0x0"; $0.finalized = 0x1f; $0.losesReply = false }
        let held = try await send(first)
        XCTAssertEqual(held?.reasons, [.mayStillLand], "the block can still be replaced")
        node.mutate { $0.finalized = 0x20 }
        let next = try await send(first)
        XCTAssertNil(next)
        XCTAssertEqual(node.value.nonces, [1, 2])
    }

    func testANodesAnswerReleasesOnlyBytesItClearlyRefused() async throws {
        let node = startEthereum()
        try await makeWallet()
        let first = try request(ethereum, to: payee, "100", 18)
        for (index, refusal) in ["insufficient funds for gas * price + value", "intrinsic gas too low"].enumerated() {
            node.mutate { $0.refusal = refusal }
            let stop = try await send(first)
            XCTAssertNil(stop, "nothing moved, so the next payment goes")
            XCTAssertEqual(node.value.sent.count, index + 1)
        }
        for refusal in ["nonce too low", "internal error", "rate limit exceeded", "request timed out"] {
            node.mutate { $0.refusal = refusal }
            let count = node.value.sent.count
            try await send(request(ethereum, to: payee, String(count), 18))
            XCTAssertEqual(node.value.sent.count, count + 1)
            node.mutate { $0.pending += 1 }
            let stop = try await send(first)
            XCTAssertEqual(stop?.reasons, [.mayStillLand], refusal)
            XCTAssertEqual(node.value.sent.count, count + 1)
            // Settle it for the next refusal: it lands and is seen.
            node.mutate { $0.latest += 1; $0.receipts[$0.hashes.last!] = "0x1" }
            let landed = try await send(first)
            await network.userSaw(try XCTUnwrap(landed))
        }
    }

    func testAnEthereumWebsiteAndTheSendSheetShareOneHold() async throws {
        let node = startEthereum()
        try await makeWallet()
        let address = try await store.address(of: wallet.id, on: ethereum)
        let contract = other, id = wallet.id
        func website(broadcast: Bool = true) async throws -> Stop? {
            let review = try await network.prepare(fields: ["from": address, "to": contract, "data": "0x095ea7b3"],
                                                   chainID: ethereum, address: address, walletID: id)
            return try await attempt {
                _ = try await self.network.execute(review, walletID: id, approval: .password(self.password), broadcast: broadcast, validate: {})
            }
        }
        node.mutate { $0.losesReply = true }
        do { _ = try await website(); XCTFail("The reply was lost") } catch { XCTAssertNil(Stop(error)) }
        XCTAssertEqual(node.value.sent.count, 1)
        let hash = node.value.hashes[0]
        try await restart()
        for broadcast in [true, false] {
            let stop = try await website(broadcast: broadcast)
            XCTAssertEqual(stop?.reasons, [.mayStillLand], "a website can submit bytes that were only signed")
        }
        let sheet = try await send(request(ethereum, to: payee, "100", 18))
        XCTAssertEqual(sheet?.hashes, [hash])
        XCTAssertEqual(node.value.sent.count, 1)

        node.mutate { $0.latest = 2; $0.receipts[hash] = "0x1"; $0.losesReply = false }
        let told = try await website()
        XCTAssertEqual(told?.reasons, [.reachedNetwork])
        await network.userSaw(try XCTUnwrap(told))
        let next = try await website()
        XCTAssertNil(next)
        XCTAssertEqual(node.value.nonces, [1, 2])
        // The website's transaction now stops the send sheet.
        let stop = try await send(request(ethereum, to: payee, "100", 18))
        XCTAssertEqual(stop?.hashes, [node.value.hashes[1]])
        XCTAssertEqual(node.value.sent.count, 2)
    }

    // MARK: Solana

    private struct Solana {
        var height = ["api.mainnet-beta.solana.com": 100, "solana-rpc.publicnode.com": 100]
        /// Hosts whose status answer comes from a state older than their height.
        var staleStatus = Set<String>()
        var unreachable = Set<String>()
        var firstAvailable = 1
        var status: [String: String] = [:]
        var failed = false
        var blockhash = "3ARMH9zfVCnU2TKiphU4xcEyWdA45fc1sjKEtYMdf3gr"
        var validBlockhash = true
        var losesReply = false
        var sent: [String] = []
        var signatures: [String] {
            sent.compactMap { Data(base64Encoded: $0) }.map { SolanaWire.base58($0.dropFirst().prefix(64)) }
        }
    }

    private let solanaPayee = "4wBqpZM9xaSheZzJSMawUKKwhdpChKbZ5eu5ky4Vigw"

    private func startSolana() -> Locked<Solana> {
        let node = Locked(Solana())
        EngineStubURLProtocol.install { request in
            let host = try XCTUnwrap(request.url?.host), state = node.value
            guard !state.unreachable.contains(host) else { throw URLError(.cannotConnectToHost) }
            let body = try EngineStubURLProtocol.body(request), params = body["params"] as? [Any] ?? []
            let height = state.height[host] ?? 100
            let result: Any
            switch body["method"] as? String {
            case "getGenesisHash": result = NetworkServices.solanaMainnetGenesis
            case "getAccountInfo":
                result = ["context": ["slot": height], "value": ["owner": SolanaPrograms.system, "executable": false, "space": 0,
                                                                  "lamports": 5_000_000_000] as [String: Any]] as [String: Any]
            case "getMinimumBalanceForRentExemption": result = 890_880
            case "getFeeForMessage": result = ["context": ["slot": height], "value": 5000] as [String: Any]
            case "simulateTransaction": result = ["context": ["slot": height], "value": ["err": NSNull(), "logs": [String]()] as [String: Any]] as [String: Any]
            case "isBlockhashValid": result = ["context": ["slot": height], "value": state.validBlockhash] as [String: Any]
            case "getLatestBlockhash":
                result = ["context": ["slot": height], "value": ["blockhash": state.blockhash, "lastValidBlockHeight": height + 150] as [String: Any]]
            case "getEpochInfo": result = ["blockHeight": height, "absoluteSlot": height + 1]
            case "getFirstAvailableBlock": result = state.firstAvailable
            case "getSignatureStatuses":
                let signature = try XCTUnwrap((params.first as? [String])?.first)
                let status: Any = state.status[signature].map {
                    ["slot": height, "confirmationStatus": $0, "err": state.failed ? ["InstructionError": [0, "Custom"]] as Any : NSNull()] as [String: Any]
                } ?? NSNull()
                result = ["context": ["slot": height + (state.staleStatus.contains(host) ? -40 : 1)], "value": [status]] as [String: Any]
            case "sendTransaction":
                node.mutate { $0.sent.append(params[0] as? String ?? "") }
                if state.losesReply { throw URLError(.networkConnectionLost) }
                result = node.value.signatures.last ?? ""
            default: throw URLError(.unsupportedURL)
            }
            return ["id": 1, "jsonrpc": "2.0", "result": result] as [String: Any]
        }
        return node
    }

    private func advance(_ node: Locked<Solana>, to height: Int) {
        node.mutate { state in for host in state.height.keys { state.height[host] = height } }
    }

    func testALostSolanaReplyHoldsTheAccountUntilTwoHostsProveThatItExpired() async throws {
        let node = startSolana()
        try await makeWallet()
        let first = try request(.solanaMainnet, to: solanaPayee, "1000000000", 9)
        let different = try request(.solanaMainnet, to: solanaPayee, "1500000000", 9)
        node.mutate { $0.losesReply = true }
        try await send(first)
        node.mutate { $0.losesReply = false; $0.blockhash = SolanaWire.base58(Data(repeating: 77, count: 32)) }
        try await restart()
        for next in [first, different] {
            let stop = try await send(next)
            XCTAssertEqual(stop?.reasons, [.mayStillLand])
            XCTAssertEqual(stop?.hashes, node.value.signatures)
        }
        // One host is past the last block for the payment, the other one still takes it.
        node.mutate { $0.height["api.mainnet-beta.solana.com"] = 251 }
        let half = try await send(first)
        XCTAssertEqual(half?.reasons, [.mayStillLand])
        XCTAssertEqual(node.value.sent.count, 1)
        advance(node, to: 251)
        let next = try await send(first)
        XCTAssertNil(next)
        XCTAssertEqual(node.value.sent.count, 2)
    }

    func testAMissingSolanaSignatureIsNoProofFromOneHostAnOldStateOrLostHistory() async throws {
        let node = startSolana()
        try await makeWallet()
        let first = try request(.solanaMainnet, to: solanaPayee, "1000000000", 9)
        let spare = "solana-rpc.publicnode.com"
        let cases: [(String, (inout Solana) -> Void)] = [
            ("one host cannot be reached", { $0.unreachable = [spare] }),
            ("one status is older than its height", { $0.staleStatus = [spare] }),
            ("both lost the history", { $0.firstAvailable = 180 })
        ]
        for (index, (name, change)) in cases.enumerated() {
            advance(node, to: 100)
            node.mutate { $0.unreachable = []; $0.staleStatus = []; $0.firstAvailable = 1; $0.losesReply = true }
            try await send(first)
            XCTAssertEqual(node.value.sent.count, index + 1)
            advance(node, to: 251)
            node.mutate { change(&$0); $0.losesReply = false }
            await network.reconcileAfterUnlock()
            var stop = try await send(first)
            if stop?.reasons == [.mayStillLand] {
                // Too early to give up on the second host.
                elapsed.mutate { $0 += 3700 }
                stop = try await send(first)
            }
            XCTAssertEqual(stop?.reasons, [.unverified], name)
            XCTAssertEqual(node.value.sent.count, index + 1, name)
            await network.userSaw(try XCTUnwrap(stop))
        }
        node.mutate { $0.unreachable = [] }
        let next = try await send(first)
        XCTAssertNil(next)
    }

    /// A host that stays on a fork never confirms and never forgets.
    func testASolanaPaymentThatStaysInProcessingIsToldAfterADay() async throws {
        let node = startSolana()
        try await makeWallet()
        let first = try request(.solanaMainnet, to: solanaPayee, "1000000000", 9)
        node.mutate { $0.losesReply = true }
        try await send(first)
        node.mutate { $0.losesReply = false; $0.status[$0.signatures[0]] = "processed" }
        elapsed.mutate { $0 = 86300 }
        let early = try await send(first)
        XCTAssertEqual(early?.reasons, [.mayStillLand])
        elapsed.mutate { $0 = 86401 }
        let stop = try await send(first)
        XCTAssertEqual(stop?.reasons, [.unverified])
        XCTAssertEqual(node.value.sent.count, 1)
        await network.userSaw(try XCTUnwrap(stop))
        let next = try await send(first)
        XCTAssertNil(next)
    }

    func testASolanaWebsiteAndTheSendSheetShareOneHold() async throws {
        let node = startSolana()
        try await makeWallet()
        let address = try await store.address(of: wallet.id, on: .solanaMainnet), id = wallet.id
        let recipient = solanaPayee
        func website(_ lamports: UInt64, send: Bool = true) async throws -> Stop? {
            let message = try SolanaWire.transferMessage(sender: address, recipient: recipient, lamports: lamports, blockhash: node.value.blockhash)
            let payload = SolanaDAppPayload.transaction(base64: (Data([1]) + Data(repeating: 0, count: 64) + message).base64EncodedString())
            let review = try network.review(payload, address: address)
            return try await attempt {
                try await self.solanaWebsite(payload, address: address, walletID: id, review: review, send: send)
            }
        }
        node.mutate { $0.losesReply = true }
        do { _ = try await website(1_000_000_000); XCTFail("The reply was lost") } catch { XCTAssertNil(Stop(error)) }
        XCTAssertEqual(node.value.sent.count, 1)
        let signature = node.value.signatures[0]
        try await restart()
        let shown = try await pendingRows()
        XCTAssertEqual(shown.map(\.hash), [signature], "the payment is in Activity")
        for send in [true, false] {
            let stop = try await website(1_000_000_000, send: send)
            XCTAssertEqual(stop?.reasons, [.mayStillLand])
        }
        let sheet = try await send(request(.solanaMainnet, to: solanaPayee, "5", 9).with(units: "1000000000"))
        XCTAssertEqual(sheet?.hashes, [signature])
        XCTAssertEqual(node.value.sent.count, 1)
        node.mutate { $0.status[signature] = "confirmed"; $0.losesReply = false }
        let told = try await website(1_000_000_000)
        XCTAssertEqual(told?.reasons, [.reachedNetwork])
        await network.userSaw(try XCTUnwrap(told))
        node.mutate { $0.blockhash = SolanaWire.base58(Data(repeating: 78, count: 32)) }
        let next = try await website(1_000_000_000)
        XCTAssertNil(next)
        XCTAssertEqual(node.value.sent.count, 2)
    }

    /// The website chose the blockhash. Without a bound for it, no height proves that it expired.
    func testAWebsitePaymentWithAnUnknownBlockhashNeverCountsAsExpired() async throws {
        let node = startSolana()
        try await makeWallet()
        let address = try await store.address(of: wallet.id, on: .solanaMainnet)
        let message = try SolanaWire.transferMessage(sender: address, recipient: solanaPayee, lamports: 1_000_000_000, blockhash: node.value.blockhash)
        let payload = SolanaDAppPayload.transaction(base64: (Data([1]) + Data(repeating: 0, count: 64) + message).base64EncodedString())
        node.mutate { $0.validBlockhash = false; $0.losesReply = true }
        try? await solanaWebsite(payload, address: address, walletID: wallet.id, review: network.review(payload, address: address), send: true)
        advance(node, to: 400)
        node.mutate { $0.losesReply = false }
        await network.reconcileAfterUnlock()
        let first = try request(.solanaMainnet, to: solanaPayee, "1000000000", 9)
        let early = try await send(first)
        XCTAssertEqual(early?.reasons, [.mayStillLand])
        elapsed.mutate { $0 += 3700 }
        let stop = try await send(first)
        XCTAssertEqual(stop?.reasons, [.unverified])
        XCTAssertEqual(node.value.sent.count, 1)
    }

    // MARK: TON

    private struct Ton {
        var seqno = 4
        var sent: [String] = []
        var losesReply = false
        /// What the account did with a message, by hash.
        var traces: [String: [String: Any]] = [:]
        var hashes: [String] {
            sent.compactMap { Data(base64Encoded: $0) }.compactMap { try? TonTransferTransactionBuilder.inspectSignedMessage($0).messageHashHex }
        }
        var sequences: [UInt64] {
            sent.compactMap { Data(base64Encoded: $0) }.compactMap { try? TonTransferTransactionBuilder.inspectSignedMessage($0).sequenceNumber }
        }
    }

    private let tonPayee = "0:" + String(repeating: "12", count: 32)

    private static func tonMessage(from: String?, to: String, hash: String = String(repeating: "b", count: 64)) -> [String: Any] {
        var row: [String: Any] = ["hash": hash, "msg_type": from == nil ? "ext_in_msg" : "int_msg", "destination": ["address": to],
                                  "value": 123_456_789, "bounce": false, "bounced": false, "fwd_fee": 100]
        if let from { row["source"] = ["address": from] }
        return row
    }

    private static func tonTransaction(_ address: String, input: [String: Any], success: Bool = true) -> [String: Any] {
        ["account": ["address": address], "hash": String(repeating: "1", count: 64), "utime": 1_700_000_000, "lt": 1,
         "success": success, "aborted": !success, "destroyed": false, "total_fees": 500_000, "in_msg": input, "out_msgs": []]
    }

    private func startTon(_ sender: String) -> Locked<Ton> {
        let node = Locked(Ton()), payee = tonPayee
        EngineStubURLProtocol.install { request in
            let url = try XCTUnwrap(request.url)
            guard url.host == "tonapi.io" else { throw URLError(.badURL) }
            let sent = ["transaction": Self.tonTransaction(sender, input: Self.tonMessage(from: nil, to: sender)), "emulated": true,
                        "children": [["transaction": Self.tonTransaction(payee, input: Self.tonMessage(from: sender, to: payee))]]] as [String: Any]
            switch url.path {
            case "/v2/accounts/" + sender:
                return ["address": sender, "balance": 9_000_000_000, "status": "active", "interfaces": ["wallet_v4r2"]] as [String: Any]
            case "/v2/accounts/" + payee: return ["address": payee, "balance": 0, "status": "active"] as [String: Any]
            case "/v2/wallet/" + sender + "/seqno": return ["seqno": node.value.seqno]
            case "/v2/traces/emulate": return sent
            case "/v2/events/emulate":
                return ["is_scam": false, "in_progress": false, "actions": [["status": "ok", "simple_preview": ["description": "Transfer", "value": "0.1 TON"]]]] as [String: Any]
            case "/v2/blockchain/message":
                let boc = try XCTUnwrap(EngineStubURLProtocol.body(request)["boc"] as? String)
                node.mutate { $0.sent.append(boc) }
                if node.value.losesReply { throw URLError(.networkConnectionLost) }
                return [:] as [String: String]
            default:
                guard let trace = node.value.traces[url.lastPathComponent] else {
                    return EngineStubURLProtocol.Response(status: 404, body: ["error": "entity not found"])
                }
                return trace
            }
        }
        return node
    }

    private func land(_ hash: String, on node: Locked<Ton>, sender: String, success: Bool = true) {
        let input = Self.tonMessage(from: nil, to: sender, hash: hash)
        node.mutate {
            $0.traces[hash] = ["transaction": Self.tonTransaction(sender, input: input, success: success), "emulated": false,
                               "children": success ? [["transaction": Self.tonTransaction(tonPayee, input: Self.tonMessage(from: sender, to: tonPayee))]] : []]
        }
    }

    func testALostTonReplyHoldsTheAccountAndIsToldOnceItsTimeIsOver() async throws {
        try await makeWallet()
        let chain = TonNetwork.mainnet.chainID
        let sender = try await store.tonAccount(for: wallet.id).rawAddress
        let node = startTon(sender)
        let payee = try TonSwift.Address.parse(raw: tonPayee).toString(testOnly: false, bounceable: false)
        let first = try request(chain, to: payee, "123456789", 9)
        node.mutate { $0.losesReply = true }
        try await send(first)
        let hash = try XCTUnwrap(node.value.hashes.first)
        node.mutate { $0.losesReply = false }
        try await restart()
        let held = try await send(first)
        XCTAssertEqual(held?.reasons, [.mayStillLand])
        XCTAssertEqual(held?.hashes, [hash])

        // Expired and not found: a server that lags can still miss a payment that landed.
        elapsed.mutate { $0 += 365 }
        for _ in 0 ..< 2 {
            let stop = try await send(first)
            XCTAssertEqual(stop?.reasons, [.unverified])
            XCTAssertEqual(node.value.sent.count, 1)
        }
        // It did land.
        land(hash, on: node, sender: sender)
        node.mutate { $0.seqno = 5 }
        let stop = try await send(first)
        XCTAssertEqual(stop?.reasons, [.reachedNetwork])
        await network.userSaw(try XCTUnwrap(stop))
        let next = try await send(first)
        XCTAssertNil(next)
        XCTAssertEqual(node.value.sequences, [4, 5])
    }

    func testAUsedTonSequenceWithoutATraceIsToldOnce() async throws {
        try await makeWallet()
        let sender = try await store.tonAccount(for: wallet.id).rawAddress
        let node = startTon(sender)
        let payee = try TonSwift.Address.parse(raw: tonPayee).toString(testOnly: false, bounceable: false)
        let first = try request(TonNetwork.mainnet.chainID, to: payee, "123456789", 9)
        node.mutate { $0.losesReply = true }
        try await send(first)
        node.mutate { $0.losesReply = false; $0.seqno = 5 }
        let stop = try await send(first)
        XCTAssertEqual(stop?.reasons, [.unverified])
        XCTAssertEqual(node.value.sent.count, 1)
        await network.userSaw(try XCTUnwrap(stop))
        let next = try await send(first)
        XCTAssertNil(next)
        XCTAssertEqual(node.value.sequences, [4, 5])
    }

    /// The wallet's own transaction failed. Until it expires, the network can
    /// run the same message again, and an index can show that second run late.
    func testAFailedTonWalletTransactionStillHolds() async throws {
        try await makeWallet()
        let sender = try await store.tonAccount(for: wallet.id).rawAddress
        let node = startTon(sender)
        let payee = try TonSwift.Address.parse(raw: tonPayee).toString(testOnly: false, bounceable: false)
        let first = try request(TonNetwork.mainnet.chainID, to: payee, "123456789", 9)
        node.mutate { $0.losesReply = true }
        try await send(first)
        land(node.value.hashes[0], on: node, sender: sender, success: false)
        node.mutate { $0.losesReply = false }
        await network.reconcileAfterUnlock()
        let stop = try await send(first)
        XCTAssertEqual(stop?.reasons, [.mayStillLand])
        XCTAssertEqual(node.value.sent.count, 1)
        node.mutate { $0.seqno = 5 }
        let used = try await send(first)
        XCTAssertEqual(used?.reasons, [.unverified])
        await network.userSaw(try XCTUnwrap(used))
        let next = try await send(first)
        XCTAssertNil(next)
        XCTAssertEqual(node.value.sequences, [4, 5])
    }

    func testATonWebsiteAndTheSendSheetShareOneHold() async throws {
        try await makeWallet()
        let account = try await store.tonAccount(for: wallet.id), id: WalletID = wallet.id
        let sender = account.rawAddress
        let node = startTon(sender)
        let payee = try TonSwift.Address.parse(raw: tonPayee).toString(testOnly: false, bounceable: false)
        func website(_ request: String) async throws -> Stop? {
            let body: [String: Any] = ["network": "-239", "valid_until": 4_000_000_000, "messages": [["address": payee, "amount": "123456789"]]]
            let review = try await tonWebsite.reviewTonTransaction(
                walletID: id, address: sender, network: .mainnet, requestID: request,
                parameters: String(decoding: JSONSerialization.data(withJSONObject: body), as: UTF8.self)
            )
            return try await attempt {
                _ = try await self.tonWebsite.sendTonTransaction(walletID: id, review: review, approval: .password(self.password))
            }
        }
        node.mutate { $0.losesReply = true }
        do { _ = try await website("a/0"); XCTFail("The reply was lost") } catch { XCTAssertNil(Stop(error)) }
        XCTAssertEqual(node.value.sent.count, 1)
        let hash = node.value.hashes[0]
        node.mutate { $0.losesReply = false }
        try await restart()
        let shown = try await pendingRows()
        XCTAssertEqual(shown.map(\.hash), [hash], "the payment is in Activity")
        let again = try await website("a/1")
        XCTAssertEqual(again?.reasons, [.mayStillLand])
        let sheet = try await send(request(TonNetwork.mainnet.chainID, to: payee, "123456789", 9))
        XCTAssertEqual(sheet?.hashes, [hash])
        // It landed, so the sequence number alone no longer stops a second one.
        land(hash, on: node, sender: sender)
        node.mutate { $0.seqno = 5 }
        let told = try await website("a/2")
        XCTAssertEqual(told?.reasons, [.reachedNetwork])
        XCTAssertEqual(node.value.sent.count, 1)
        await network.userSaw(try XCTUnwrap(told))
        let next = try await website("a/3")
        XCTAssertNil(next)
        XCTAssertEqual(node.value.sequences, [4, 5])
    }

    // MARK: Bitcoin

    private struct Bitcoin {
        var sent: [String] = []
        /// Every submission, also of the same bytes.
        var posts = 0
        /// The indexers list whatever was sent.
        var keepsSent = false
        var losesReply = false
        var refusals: [Int: String] = [:]
        /// Transactions an indexer lists, with their confirmation.
        var listed: [String: Bool] = [:]
        /// Who spends the first coin, and whether that is confirmed.
        var rival: Bool?
        var unknownOutputs = false
        var coins = [100_000, 60_000]
        /// Coins that the wallet no longer has.
        var spentElsewhere = Set<Int>()
        func spends(_ index: Int) -> [Int] {
            // Every coin has its own transaction ID, 11...11 or 12...12.
            coins.indices.filter { index < sent.count && sent[index].contains(String(repeating: "1\($0 + 1)", count: 32)) }
        }
    }

    private let bitcoinPayee = "bc1qslk39wvggqa0vl8nd6jckaz54dw3vk45c5w60m"

    private func startBitcoin() -> Locked<Bitcoin> {
        let node = Locked(Bitcoin()), own = "bc1qcr8te4kr609gcawutmrza0j4xv80jy8z306fyu", payer = bitcoinPayee
        let block = String(repeating: "bb", count: 32)
        let confirmed: [String: Any] = ["confirmed": true, "block_hash": block, "block_height": 800_000, "block_time": 1_700_000_000]
        EngineStubURLProtocol.install { request in
            let url = try XCTUnwrap(request.url), path = url.path, state = node.value
            let parts = path.split(separator: "/").map(String.init)
            func answer(_ status: Int, _ body: Any) -> EngineStubURLProtocol.Response { .init(status: status, body: body) }
            func coin(_ index: Int) -> String { String(repeating: "1\(index + 1)", count: 32) }
            // A payment of the test before can still ask its own network.
            if request.httpMethod == "POST", !path.hasSuffix("/tx") { return answer(404, Data()) }
            if request.httpMethod == "POST" {
                var bytes = request.httpBody ?? Data()
                if bytes.isEmpty, let stream = request.httpBodyStream {
                    stream.open()
                    var buffer = [UInt8](repeating: 0, count: 8192)
                    while case let count = stream.read(&buffer, maxLength: buffer.count), count > 0 { bytes += buffer.prefix(count) }
                    stream.close()
                }
                let hex = String(decoding: bytes, as: UTF8.self)
                node.mutate { $0.posts += 1; if $0.sent.last != hex { $0.sent.append(hex) } }
                if let (status, text) = state.refusals.first { return answer(status, Data(text.utf8)) }
                if state.losesReply { throw URLError(.networkConnectionLost) }
                return answer(200, Data(String(repeating: "aa", count: 32).utf8))
            }
            if path.hasSuffix("/blocks/tip/height") { return answer(200, Data("900000".utf8)) }
            if path.hasSuffix("/fee-estimates") { return ["1": 2, "2": 2] }
            if path.hasSuffix("/block/" + block) { return ["id": block, "height": 800_000, "mediantime": 1_699_999_000] as [String: Any] }
            if parts.count >= 3, parts[1] == "address" {
                let active = parts[2] == own
                let stats = ["tx_count": active ? 2 : 0, "funded_txo_count": active ? 2 : 0, "funded_txo_sum": active ? 160_000 : 0,
                             "spent_txo_count": 0, "spent_txo_sum": 0]
                switch parts.dropFirst(3).joined(separator: "/") {
                case "": return ["address": parts[2], "chain_stats": stats, "mempool_stats": stats.mapValues { _ in 0 }] as [String: Any]
                case "utxo":
                    return active ? state.coins.enumerated().filter { !state.spentElsewhere.contains($0.offset) }.map { ["txid": coin($0), "vout": 1, "value": $1, "status": confirmed] as [String: Any] } : [[String: Any]]()
                default: return [[String: Any]]()
                }
            }
            if parts.count == 5, parts[3] == "outspend" {
                if state.unknownOutputs { return answer(404, Data()) }
                guard parts[2] == coin(0), let rival = state.rival else { return ["spent": false] }
                let status: [String: Any] = rival ? confirmed : ["confirmed": false]
                return ["spent": true, "txid": String(repeating: "cc", count: 32), "status": status] as [String: Any]
            }
            if parts.count == 3, parts[1] == "tx" {
                for index in state.coins.indices where parts[2] == coin(index) {
                    return ["txid": parts[2], "status": confirmed, "fee": 1000,
                            "vin": [["is_coinbase": false, "prevout": ["scriptpubkey_address": payer, "value": 200_000] as [String: Any]] as [String: Any]],
                            "vout": [["scriptpubkey_address": payer, "value": 1], ["scriptpubkey_address": own, "value": state.coins[index]]]] as [String: Any]
                }
                if let isConfirmed = state.listed[parts[2]] ?? (state.keepsSent ? false : nil) {
                    return ["txid": parts[2], "status": isConfirmed ? confirmed : ["confirmed": false] as [String: Any], "fee": 282] as [String: Any]
                }
            }
            return answer(404, Data())
        }
        return node
    }

    func testALostBitcoinReplyHoldsTheWholeAccountUntilARivalSpendIsConfirmed() async throws {
        let node = startBitcoin()
        try await makeWallet()
        let first = try request(Catalog.bitcoinID, to: bitcoinPayee, "50000", 8)
        let different = try request(Catalog.bitcoinID, to: bitcoinPayee, "20000", 8)
        node.mutate { $0.losesReply = true }
        try await send(first)
        XCTAssertEqual(node.value.sent.count, 1)
        try await restart()
        for next in [first, different] {
            let stop = try await send(next)
            XCTAssertEqual(stop?.reasons, [.mayStillLand], "a second coin does not make a second payment safe")
        }
        // Indexers that know nothing prove nothing, and neither does an unconfirmed rival.
        node.mutate { $0.unknownOutputs = true }
        let unknown = try await send(different)
        XCTAssertEqual(unknown?.reasons, [.mayStillLand])
        node.mutate { $0.unknownOutputs = false; $0.rival = false }
        let unconfirmed = try await send(different)
        XCTAssertEqual(unconfirmed?.reasons, [.mayStillLand])
        XCTAssertEqual(node.value.sent.count, 1)
        node.mutate { $0.rival = true; $0.losesReply = false }
        let next = try await send(different)
        XCTAssertNil(next)
        XCTAssertEqual(node.value.sent.count, 2)
    }

    func testABitcoinPaymentWithoutATraceIsReplacedWithOneOfItsCoins() async throws {
        let node = startBitcoin()
        try await makeWallet()
        // The first payment needs only the large coin; so would the second one use only it by size.
        node.mutate { $0.losesReply = true; $0.coins = [60_000, 100_000] }
        try await send(request(Catalog.bitcoinID, to: bitcoinPayee, "50000", 8))
        XCTAssertEqual(node.value.spends(0), [1])
        node.mutate { $0.coins = [200_000, 100_000]; $0.losesReply = false; $0.refusals = [503: ""] }
        elapsed.mutate { $0 += 700 }
        let second = try request(Catalog.bitcoinID, to: bitcoinPayee, "20000", 8)
        let told = try await send(second)
        XCTAssertEqual(told?.reasons, [.replaceable])
        XCTAssertEqual(node.value.sent.count, 1)
        await network.userSaw(try XCTUnwrap(told))
        // A node that has the first one after all refuses the second. The first one holds again.
        node.mutate { $0.refusals = [400: "sendrawtransaction RPC error: {\"code\":-26,\"message\":\"insufficient fee, rejecting replacement\"}"] }
        let refused = try await send(second)
        XCTAssertNil(refused)
        XCTAssertEqual(node.value.spends(1), [1], "both spend one coin, so only one of them can confirm")
        let hash = try XCTUnwrap(told?.hashes.first)
        node.mutate { $0.refusals = [:]; $0.listed[hash] = false }
        let landed = try await send(request(Catalog.bitcoinID, to: bitcoinPayee, "30000", 8))
        XCTAssertEqual(landed?.reasons, [.reachedNetwork])
        XCTAssertEqual(landed?.hashes, [hash])
        node.mutate { $0.listed = [:] }
        let next = try await send(request(Catalog.bitcoinID, to: bitcoinPayee, "30000", 8))
        XCTAssertNil(next)
        XCTAssertEqual(node.value.sent.count, 3)
        XCTAssertEqual(node.value.spends(2), [1])
    }

    /// The second payment takes the place of the first and spends another coin as well. A third one
    /// that shares only that other coin with the second would not exclude the first.
    func testABitcoinPaymentExcludesEveryEarlierOneThatCanStillLand() async throws {
        let node = startBitcoin()
        try await makeWallet()
        node.mutate { $0.losesReply = true; $0.coins = [60_000, 100_000] }
        try await send(request(Catalog.bitcoinID, to: bitcoinPayee, "50000", 8))
        XCTAssertEqual(node.value.spends(0), [1])
        // The indexers answer, but take nothing back.
        node.mutate { $0.coins = [200_000, 100_000] }
        elapsed.mutate { $0 += 700 }
        let second = try request(Catalog.bitcoinID, to: bitcoinPayee, "250000", 8), third = try request(Catalog.bitcoinID, to: bitcoinPayee, "20000", 8)
        try await network.userSaw(stopped(second))
        try await send(second)
        XCTAssertEqual(node.value.spends(node.value.sent.count - 1), [0, 1])
        elapsed.mutate { $0 += 700 }
        try await restart()
        let told = try await send(third)
        XCTAssertEqual(told?.reasons, [.replaceable])
        await network.userSaw(try XCTUnwrap(told))
        node.mutate { $0.losesReply = false }
        let before = node.value.sent.count
        let next = try await send(third)
        XCTAssertNil(next)
        XCTAssertEqual(node.value.sent.count, before + 1)
        XCTAssertEqual(node.value.spends(before).contains(1), true, "the first payment and this one could both confirm")
    }

    /// As above, but the wallet no longer has the coin of the first one. No payment can exclude it then.
    func testABitcoinPaymentThatCannotExcludeTheFirstOneIsToldBeforeTheNext() async throws {
        let node = startBitcoin()
        try await makeWallet()
        node.mutate { $0.losesReply = true; $0.coins = [60_000, 100_000] }
        try await send(request(Catalog.bitcoinID, to: bitcoinPayee, "50000", 8))
        node.mutate { $0.coins = [200_000, 100_000] }
        elapsed.mutate { $0 += 700 }
        let second = try request(Catalog.bitcoinID, to: bitcoinPayee, "250000", 8), third = try request(Catalog.bitcoinID, to: bitcoinPayee, "20000", 8)
        let first = try await stopped(second)
        await network.userSaw(first)
        try await send(second)
        elapsed.mutate { $0 += 700 }
        let told = try await stopped(third)
        XCTAssertEqual(told.reasons, [.replaceable])
        await network.userSaw(told)
        node.mutate { $0.spentElsewhere = [1]; $0.unknownOutputs = true; $0.losesReply = false; $0.refusals = [503: ""] }
        let before = node.value.sent.count
        let early = try await send(third)
        XCTAssertEqual(early?.reasons, [.mayStillLand])
        elapsed.mutate { $0 += 3600 }
        let last = try await stopped(third)
        XCTAssertEqual(last.reasons, [.unverified, .unverified])
        XCTAssertEqual(last.hashes, first.hashes + told.hashes)
        XCTAssertEqual(node.value.sent.count, before)
        await network.userSaw(last)
        node.mutate { $0.refusals = [:] }
        let next = try await send(third)
        XCTAssertNil(next)
        XCTAssertEqual(node.value.sent.count, before + 1)
    }

    func testABitcoinPaymentThatEveryIndexerRefusedIsForgotten() async throws {
        let node = startBitcoin()
        try await makeWallet()
        let first = try request(Catalog.bitcoinID, to: bitcoinPayee, "50000", 8)
        node.mutate { $0.refusals = [400: "sendrawtransaction RPC error: {\"code\":-26,\"message\":\"min relay fee not met\"}"] }
        try await send(first)
        let rows = try await store.localActivity(wallet.id)
        XCTAssertEqual(rows.map(\.status), [.failed])
        node.mutate { $0.refusals = [:] }
        let next = try await send(request(Catalog.bitcoinID, to: bitcoinPayee, "40000", 8))
        XCTAssertNil(next)
        XCTAssertEqual(node.value.sent.count, 2)
    }

    /// The coins of the earlier payment are gone, so no other payment can exclude it.
    func testABitcoinPaymentWhoseCoinsAreGoneIsToldAsUnverified() async throws {
        let node = startBitcoin()
        try await makeWallet()
        node.mutate { $0.losesReply = true }
        try await send(request(Catalog.bitcoinID, to: bitcoinPayee, "50000", 8))
        node.mutate { $0.losesReply = false; $0.refusals = [503: ""] }
        elapsed.mutate { $0 += 700 }
        let second = try request(Catalog.bitcoinID, to: bitcoinPayee, "20000", 8)
        let told = try await send(second)
        XCTAssertEqual(told?.reasons, [.replaceable])
        await network.userSaw(try XCTUnwrap(told))
        node.mutate { $0.refusals = [:]; $0.spentElsewhere = [0]; $0.unknownOutputs = true }
        try await restart()
        let early = try await send(second)
        XCTAssertEqual(early?.reasons, [.mayStillLand])
        elapsed.mutate { $0 += 3000 }
        let last = try await send(second)
        XCTAssertEqual(last?.reasons, [.unverified])
        XCTAssertEqual(last?.hashes, told?.hashes)
        XCTAssertEqual(node.value.sent.count, 1)
        await network.userSaw(try XCTUnwrap(last))
        // The user may pay again now, so the app must not put the first one on the network once more.
        let posts = node.value.posts
        try await restart()
        await network.reconcileAfterUnlock()
        XCTAssertEqual(node.value.posts, posts)
        let next = try await send(second)
        XCTAssertNil(next)
        XCTAssertEqual(node.value.sent.count, 2)
    }

    /// A wallet with one coin. The payment that lost its answer keeps that coin, yet the next one must reach the message about it.
    func testABitcoinWalletWithOneCoinIsNeverLockedOut() async throws {
        let node = startBitcoin()
        try await makeWallet()
        node.mutate { $0.coins = [100_000]; $0.losesReply = true }
        let first = try request(Catalog.bitcoinID, to: bitcoinPayee, "50000", 8), second = try request(Catalog.bitcoinID, to: bitcoinPayee, "20000", 8)
        try await send(first)
        node.mutate { $0.losesReply = false; $0.refusals = [503: ""] }
        let held = try await send(second)
        XCTAssertEqual(held?.reasons, [.mayStillLand])
        elapsed.mutate { $0 += 700 }
        let told = try await send(second)
        XCTAssertEqual(told?.reasons, [.replaceable])
        await network.userSaw(try XCTUnwrap(told))
        node.mutate { $0.refusals = [:] }
        let next = try await send(second)
        XCTAssertNil(next)
        XCTAssertEqual(node.value.sent.count, 2)
        XCTAssertEqual(node.value.spends(1), [0])
    }

    /// The user saw it as sent, but no miner took it and every pool dropped it.
    /// Its coin must not stay reserved for good, and nothing replaces it without a word.
    func testASentBitcoinPaymentThatTheNetworkForgotIsToldBeforeItIsReplaced() async throws {
        let node = startBitcoin()
        try await makeWallet()
        node.mutate { $0.coins = [100_000]; $0.keepsSent = true }
        let first = try request(Catalog.bitcoinID, to: bitcoinPayee, "50000", 8), second = try request(Catalog.bitcoinID, to: bitcoinPayee, "20000", 8)
        try await send(first)
        let rows = try await pendingRows(), hash = try XCTUnwrap(rows.first?.hash)
        await network.userSawReceipt(hash, on: Catalog.bitcoinID)
        node.mutate { $0.keepsSent = false; $0.refusals = [400: "sendrawtransaction RPC error: {\"code\":-26,\"message\":\"min relay fee not met\"}"] }
        elapsed.mutate { $0 += 13 * 86400 }
        try await restart()
        await network.reconcileAfterUnlock()
        let waiting = try await store.heldTransfers(on: Catalog.bitcoinID, sender: store.address(of: wallet.id, on: Catalog.bitcoinID))
        XCTAssertEqual(waiting.count, 0)
        elapsed.mutate { $0 += 2 * 86400 }
        try await restart()
        await network.reconcileAfterUnlock()
        let told = try await send(second)
        XCTAssertEqual(told?.reasons, [.replaceable])
        XCTAssertEqual(told?.hashes, [hash])
        XCTAssertEqual(node.value.sent.count, 1)
        await network.userSaw(try XCTUnwrap(told))
        node.mutate { $0.refusals = [:] }
        let next = try await send(second)
        XCTAssertNil(next)
        XCTAssertEqual(node.value.spends(1), [0])
    }

    // MARK: Taira

    private let tairaPayee = "testuﾛ1Pn4Z3ﾁeｸZzXmﾆWdhﾌyｾﾓTﾐTﾆaUﾚSﾙ1ｶﾛｹCｷe8ｳﾋ154C93"

    private struct Taira {
        var sent = 0
        var losesReply = false
        var outcome: (kind: String, origin: String)?
        var lastHash = ""
        var key = "recorded"
        var quantity = "9"
    }

    private func startTaira(sender: String) -> Locked<Taira> {
        let xor = "6TEAJqbb8oEPmLncoNiMRbLEK6tw"
        let node = Locked(Taira())
        EngineStubURLProtocol.install { request in
            let url = try XCTUnwrap(request.url)
            XCTAssertFalse(url.path.contains("mcp"))
            switch url.path.components(separatedBy: "/v1/").last {
            case "accounts/capabilities":
                return ["network_id": "hash:4978D0BD15FC32B834672B27BBD8A03653B1DF060A1EEE7E9374D29AF3886D91#6774",
                        "network_prefix": IrohaConnectNetwork.taira.addressPrefix] as [String: Any]
            case "assets/definitions/" + xor: return ["id": xor, "alias": "xor#universal", "spec": ["scale": 9]] as [String: Any]
            case "node/capabilities":
                return ["data_model_version": 4, "signed_transaction_schema_hash_hex": "7ab5ff9c572efb316deac478f19209c5"] as [String: Any]
            case "parameters":
                let terms = ["fee_asset_id": xor, "base_fee": "0", "per_byte_fee": "0", "per_gas_unit_fee": "0.00005", "per_instruction_fee": "0.001"]
                return ["custom": ["root_fees_v1": ["id": "root_fees_v1", "payload": terms] as [String: Any]]]
            case "accounts/" + sender: return ["account_id": sender, "controller": ["status": node.value.key]] as [String: Any]
            case "pipeline/transactions":
                node.mutate { $0.sent += 1 }
                if node.value.losesReply { throw URLError(.networkConnectionLost) }
                return EngineStubURLProtocol.Response(status: 500, body: [String: String]())
            case "pipeline/transactions/status":
                let hash = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "hash" }?.value ?? ""
                node.mutate { $0.lastHash = hash }
                guard let outcome = node.value.outcome else { return EngineStubURLProtocol.Response(status: 404, body: [String: String]()) }
                return ["hash": hash, "resolved_from": outcome.origin, "scope": "global",
                        "status": ["kind": outcome.kind, "block_height": 5] as [String: Any]] as [String: Any]
            default:
                guard url.lastPathComponent == "assets" else { throw URLError(.unsupportedURL) }
                return EngineStubURLProtocol.Response(status: 200, body: [
                    "items": [["account_id": sender, "asset": xor, "scope": "global", "quantity": node.value.quantity]], "next_cursor": NSNull()
                ] as [String: Any], headers: ["Content-Type": "application/json", "X-Iroha-Route-Lane-Id": "0",
                                              "X-Iroha-Route-Dataspace-Id": "0", "X-Iroha-Routed-By": "local"])
            }
        }
        return node
    }

    /// On data model 5 the first transaction of an account also writes its key, and the node refuses a lower fee limit.
    func testAFirstTairaPaymentPaysForTheKeyItWrites() async throws {
        try XCTSkipUnless(IrohaConnectNetwork.taira.dataModelVersion == 5, "An address of data model 4 holds its key, so nothing is written")
        try await makeWallet()
        let chain = IrohaConnectNetwork.taira.chainID
        let node = try await startTaira(sender: store.address(of: wallet.id, on: chain))
        let payment = try request(chain, to: tairaPayee, "500000000", 9)
        let fee = try XCTUnwrap(TokenAmount(units: "17150000", decimals: 9))
        node.mutate { $0.key = "absent"; $0.quantity = "0.51" }
        let short = await network.prepare(payment)
        XCTAssertEqual(short.fee?.amount, fee)
        XCTAssertEqual(short.maxSendable?.units, "492850000")
        XCTAssertEqual(short.issues, [.insufficientBalanceForFee(fee: fee)])
        node.mutate { $0.quantity = "0.51715" }
        let first = await network.prepare(payment)
        XCTAssertTrue(first.canSubmit)
        XCTAssertEqual(first.fee?.amount, fee)
        try await send(payment)
        XCTAssertEqual(node.value.sent, 1)
        node.mutate { $0.key = "recorded" }
        let next = await network.prepare(payment)
        XCTAssertEqual(next.fee?.amount.units, "10000000")
    }

    func testALostTairaReplyHoldsTheAccountUntilTheLedgerAnswers() async throws {
        try await makeWallet()
        let chain = IrohaConnectNetwork.taira.chainID
        let sender = try await store.address(of: wallet.id, on: chain)
        let node = startTaira(sender: sender)
        let first = try request(chain, to: tairaPayee, "500000000", 9), different = try request(chain, to: tairaPayee, "400000000", 9)
        node.mutate { $0.losesReply = true }
        try await send(first)
        node.mutate { $0.losesReply = false }
        try await restart()
        for next in [first, different] {
            let stop = try await send(next)
            XCTAssertEqual(stop?.reasons, [.mayStillLand])
            XCTAssertEqual(stop?.hashes, [node.value.lastHash])
        }
        // The account has another address on data model 5. A payment recorded under it still counts,
        // and one of another key does not.
        let files = EngineFiles(directory: directory)
        let spellings = try (await store.nexusPublicKey(of: wallet.id), Data(repeating: 0x11, count: 32))
        for (key, holds) in [(spellings.0, true), (spellings.1, false)] {
            let otherForm = try IrohaAddressCodec.encode(publicKeyHex: key.map { String(format: "%02x", $0) }.joined(),
                                                       chainDiscriminant: IrohaConnectNetwork.taira.addressPrefix, dataModel: .committed)
            XCTAssertNotEqual(otherForm, sender)
            var records = try await store.localTransfers()
            records[0].slot?.sender = otherForm
            try files.write(records, "activity.json")
            let held = try await store.heldTransfers(on: chain, sender: sender)
            XCTAssertEqual(held.count, holds ? 1 : 0)
            // Recorded by a wallet that is deleted now: Activity lists it exactly when it stops this one.
            let signer = records[0].item.walletID
            records[0].item.walletID = WalletID()
            try files.write(records, "activity.json")
            let listed = try await store.localActivity(wallet.id)
            XCTAssertEqual(listed.count, holds ? 1 : 0)
            records[0].item.walletID = signer
            try files.write(records, "activity.json")
            guard holds else { continue }
            let stop = try await send(different)
            XCTAssertEqual(stop?.reasons, [.mayStillLand])
        }
        var records = try await store.localTransfers()
        records[0].slot?.sender = sender
        try files.write(records, "activity.json")
        node.mutate { $0.outcome = ("Expired", "cache") }
        let cached = try await send(different)
        XCTAssertEqual(cached?.reasons, [.mayStillLand], "a cache is not the ledger")
        // Its time is over, but the ledger does not know it: that is a missing answer.
        elapsed.mutate { $0 += 180 }
        node.mutate { $0.outcome = nil }
        let stop = try await send(different)
        XCTAssertEqual(stop?.reasons, [.unverified])
        XCTAssertEqual(node.value.sent, 1)
        node.mutate { $0.outcome = ("Rejected", "state") }
        let next = try await send(different)
        XCTAssertNil(next)
        XCTAssertEqual(node.value.sent, 2)
    }
}

private extension TransferRequest {
    func with(units: String) throws -> TransferRequest {
        var request = self
        request.amount = try XCTUnwrap(TokenAmount(units: units, decimals: amount.decimals))
        return request
    }
}
