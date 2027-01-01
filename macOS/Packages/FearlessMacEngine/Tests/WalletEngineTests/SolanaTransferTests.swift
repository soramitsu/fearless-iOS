import CryptoKit
import Foundation
import WalletCore
import XCTest
@testable import WalletEngine

final class SolanaTransferTests: XCTestCase {
    private struct NodeState {
        var genesis = "5eykt4UsFv8P8NJdTREpY1vzqKqZKvdpKuc147dw2N9d"
        var fee: UInt64 = 5000
        var replyLost = false
        var finalized = true
        var height = 100
        var firstAvailableSlot = 1
        var inventorySlot: Any? = 100
        var balanceSlot: Any? = 100
        var indexFault: Int?
        var balanceFault: Int?
        var indexHosts: [String] = []
        var balanceHosts: [String] = []
        var requestedSlots: [Int?] = []
        var signature: String?
        var blockhash = "3ARMH9zfVCnU2TKiphU4xcEyWdA45fc1sjKEtYMdf3gr"
        var feeMessage: Data?
        var senderOwner = String(repeating: "1", count: 32)
        var recipientOwner: String?
        var executable = false
        var tokenState: UInt8 = 1
        var hasDestination = false
        var extraAccounts: [String] = []
        var missingAssociated = false
        var frozen: Set<String> = []
        var invalidOwner: String?
        var wrongMint = false
        var submissions = 0
        var calls: [String] = []
        var simulationError: Any = NSNull()
        var simulationLogs: [String] = []
    }

    private let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private let password = "Solana-Fixture-Only-2026"
    private let recipient = "4wBqpZM9xaSheZzJSMawUKKwhdpChKbZ5eu5ky4Vigw"
    private let node = Locked(NodeState())
    private var store: EngineStore!
    private var network: NetworkServices!

    override func setUp() {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.protocolClasses = [EngineStubURLProtocol.self]
        let session = URLSession(configuration: cfg)
        store = EngineStore(configuration: .init(storageDirectory: directory, keychainService: directory.lastPathComponent, urlSession: session))
        network = NetworkServices(store: store, session: session, tracking: .init(
            evmDeadline: 2, substrateDeadline: 2, firstDelay: 0.01, maximumDelay: 0.03
        ))
        EngineStubURLProtocol.install { [node] request in
            let body = try EngineStubURLProtocol.body(request)
            let method = try XCTUnwrap(body["method"] as? String)
            let params = try XCTUnwrap(body["params"] as? [Any])
            node.mutate { $0.calls.append(method) }
            let result: Any
            switch method {
            case "getGenesisHash": result = node.value.genesis
            case "getAccountInfo":
                let value: Any
                if params.first as? String == "HAgk14JpMQLgt6rVgv7cBQFJWFto5Dqxi472uT3DKpqk" {
                    value = ["owner": node.value.senderOwner, "executable": false, "space": 0, "lamports": 1_000_000_000] as [String: Any]
                } else if let owner = node.value.recipientOwner {
                    value = ["owner": owner, "executable": node.value.executable, "space": 0, "lamports": 890_880] as [String: Any]
                } else {
                    value = NSNull()
                }
                result = ["context": ["slot": node.value.height], "value": value] as [String: Any]
            case "getTokenAccountsByOwner":
                XCTAssertEqual(params.first as? String, "HAgk14JpMQLgt6rVgv7cBQFJWFto5Dqxi472uT3DKpqk")
                let host = try XCTUnwrap(request.url?.host)
                // Only payments ask for one mint. The other services list every token of the wallet.
                guard (params[1] as? [String: String])?["mint"] != nil else {
                    return EngineStubURLProtocol.Response(status: 403, body: ["error": "No list"])
                }
                node.mutate { $0.indexHosts.append(host) }
                if host == "api.mainnet-beta.solana.com", let code = node.value.indexFault {
                    return ["id": 1, "jsonrpc": "2.0", "error": ["code": code, "message": "Lookup failed"] as [String: Any]]
                }
                let rows = node.value.extraAccounts.map {
                    ["pubkey": $0, "account": ["owner": SolanaPrograms.token]] as [String: Any]
                }
                var inventory: [String: Any] = ["value": rows]
                if let slot = node.value.inventorySlot { inventory["context"] = ["slot": slot] }
                result = inventory
            case "getMultipleAccounts":
                let host = try XCTUnwrap(request.url?.host)
                let options = try XCTUnwrap(params.last as? [String: Any])
                node.mutate {
                    $0.balanceHosts.append(host)
                    $0.requestedSlots.append(options["minContextSlot"] as? Int)
                }
                if host == "api.mainnet-beta.solana.com", let code = node.value.balanceFault {
                    return ["id": 1, "jsonrpc": "2.0", "error": ["code": code, "message": "Read failed"] as [String: Any]]
                }
                let keys = try XCTUnwrap(params.first as? [String])
                let sender = "HAgk14JpMQLgt6rVgv7cBQFJWFto5Dqxi472uT3DKpqk"
                let includesRecipient = keys.count == 4 + node.value.extraAccounts.count
                let rows: [Any] = try keys.enumerated().map { index, key in
                    if index == 1 && node.value.missingAssociated { return NSNull() }
                    if includesRecipient, index == 3, let owner = node.value.recipientOwner {
                        return ["owner": owner, "space": 0, "executable": false, "data": ["", "base64"]] as [String: Any]
                    }
                    if includesRecipient, index == 3 || (index == 2 && !node.value.hasDestination) { return NSNull() }
                    var data = Data(repeating: 0, count: index == 0 ? 82 : 165)
                    if index == 0 {
                        data[44] = 6
                        data[45] = 1
                    } else {
                        data.replaceSubrange(0..<32, with: try XCTUnwrap(SolanaWire.decode(node.value.wrongMint ? sender : keys[0])))
                        let owner = (includesRecipient && index == 2) ? keys[3] : sender
                        let actual = node.value.invalidOwner == key ? keys[0] : owner
                        data.replaceSubrange(32..<64, with: try XCTUnwrap(SolanaWire.decode(actual)))
                        data.replaceSubrange(64..<68, with: [0, 202, 154, 59])
                        data[108] = node.value.frozen.contains(key) ? 2 : node.value.tokenState
                    }
                    return ["owner": SolanaPrograms.token, "space": data.count, "executable": false,
                            "data": [data.base64EncodedString(), "base64"]] as [String: Any]
                }
                var balances: [String: Any] = ["value": rows]
                if let slot = node.value.balanceSlot { balances["context"] = ["slot": slot] }
                result = balances
            case "getLatestBlockhash":
                result = ["context": ["slot": node.value.height], "value": ["blockhash": node.value.blockhash, "lastValidBlockHeight": node.value.height + 150] as [String: Any]]
            case "getEpochInfo": result = ["blockHeight": node.value.height, "absoluteSlot": node.value.height + 1]
            case "getFirstAvailableBlock": result = node.value.firstAvailableSlot
            case "getFeeForMessage":
                let base64 = try XCTUnwrap(params.first as? String)
                let msg = try XCTUnwrap(Data(base64Encoded: base64))
                node.mutate { $0.feeMessage = msg }
                result = ["context": ["slot": node.value.height], "value": node.value.fee] as [String: Any]
            case "getMinimumBalanceForRentExemption": result = 890_880
            case "simulateTransaction":
                // The unsigned form of the quoted payment.
                let wire = try XCTUnwrap(Data(base64Encoded: XCTUnwrap(params.first as? String)))
                XCTAssertEqual(wire.prefix(65), Data([1]) + Data(count: 64))
                XCTAssertEqual(Data(wire.dropFirst(65)), node.value.feeMessage)
                result = ["context": ["slot": node.value.height], "value": ["err": node.value.simulationError, "logs": node.value.simulationLogs] as [String: Any]] as [String: Any]
            case "sendTransaction":
                let base64 = try XCTUnwrap(params.first as? String)
                let wire = try XCTUnwrap(Data(base64Encoded: base64))
                let options = try XCTUnwrap(params.last as? [String: Any])
                XCTAssertEqual(options["skipPreflight"] as? Bool, false)
                XCTAssertEqual(options["encoding"] as? String, "base64")
                XCTAssertEqual(options["preflightCommitment"] as? String, "confirmed")
                XCTAssertEqual(wire.first, 1)
                let sig = Data(wire.dropFirst().prefix(64))
                let message = Data(wire.dropFirst(65))
                XCTAssertEqual(message, node.value.feeMessage)
                let payer = try Curve25519.Signing.PublicKey(rawRepresentation: message.dropFirst(4).prefix(32))
                XCTAssertTrue(payer.isValidSignature(sig, for: message))
                let hash = SolanaWire.base58(sig)
                node.mutate { $0.signature = hash; $0.submissions += 1 }
                if node.value.replyLost {
                    throw URLError(.networkConnectionLost)
                }
                result = hash
            case "getSignatureStatuses":
                XCTAssertEqual(params.first as? [String], node.value.signature.map { [$0] })
                XCTAssertEqual((params.last as? [String: Bool])?["searchTransactionHistory"], true)
                let status: Any = node.value.finalized
                    ? ["slot": 110, "confirmationStatus": "finalized", "err": NSNull()] as [String: Any] : NSNull()
                result = ["context": ["slot": node.value.height + 1], "value": [status]] as [String: Any]
            default: throw URLError(.unsupportedURL)
            }
            return ["id": 1, "jsonrpc": "2.0", "result": result] as [String: Any]
        }
    }

    override func tearDownWithError() throws {
        try removeStorage(directory)
    }

    private func readTokenBalance() async throws {
        let assets = await Catalog().assets()
        let usdc = try XCTUnwrap(assets.first { $0.chainID == .solanaMainnet && $0.symbol == "USDC" })
        let funds = try await network.solanaTokenFunds(usdc.id, owner: "HAgk14JpMQLgt6rVgv7cBQFJWFto5Dqxi472uT3DKpqk")
        XCTAssertEqual(funds.total, 1_000_000_000)
    }

    private func expectUnavailableBalance(file: StaticString = #filePath, line: UInt = #line) async {
        do {
            try await readTokenBalance()
            XCTFail("Unexpected success reading an unverifiable token balance", file: file, line: line)
        } catch WalletError.network {
            XCTAssertEqual(node.value.submissions, 0, file: file, line: line)
        } catch {
            XCTFail("Expected a network error, received \(error)", file: file, line: line)
        }
    }

    func testDiscoveryForwardsInventorySlotAndAcceptsNewerBalance() async throws {
        node.mutate {
            $0.inventorySlot = 481_049_210
            $0.balanceSlot = 481_049_211
        }
        try await readTokenBalance()
        XCTAssertEqual(node.value.requestedSlots, [481_049_210])
    }

    /// A malformed list is never used. Only the associated account is read then, and
    /// its absence does not say that the wallet holds none of the token.
    func testDiscoveryIgnoresAListWithAMissingOrMalformedSlot() async throws {
        let listed = SolanaWire.base58(Data(repeating: 10, count: 32))
        for slot: Any? in [nil, NSNull(), false, -1, 3.25, "100"] {
            node.mutate {
                $0.inventorySlot = slot
                $0.extraAccounts = [listed]
                $0.missingAssociated = true
            }
            await expectUnavailableBalance()
            node.mutate { $0.missingAssociated = false }
            try await readTokenBalance()
        }
    }

    func testDiscoveryRejectsStaleMalformedOrMissingBalanceContext() async {
        for slot: Any? in [99, nil, NSNull(), true, -1, 100.25, "100"] {
            node.mutate { $0.balanceSlot = slot }
            await expectUnavailableBalance()
        }
        XCTAssertEqual(node.value.requestedSlots, Array(repeating: 100, count: 7))
    }

    func testDiscoveryRetriesUnavailableIndexButRespectsSelectedEndpoint() async throws {
        let nodes = await network.nodes(for: .solanaMainnet)
        let first = try XCTUnwrap(nodes.first)
        for code in [-32010, -32601] {
            node.mutate {
                $0.indexHosts = []
                $0.indexFault = code
            }
            try await readTokenBalance()
            XCTAssertEqual(node.value.indexHosts, ["api.mainnet-beta.solana.com", "solana-rpc.publicnode.com"])
        }
        await network.selectNode(first, for: .solanaMainnet)
        node.mutate { $0.indexHosts = []; $0.balanceHosts = [] }
        // The associated account can still be read from the selected node.
        try await readTokenBalance()
        node.mutate { $0.missingAssociated = true }
        await expectUnavailableBalance()
        XCTAssertEqual(Set(node.value.indexHosts), ["api.mainnet-beta.solana.com"])
        XCTAssertEqual(Set(node.value.balanceHosts), ["api.mainnet-beta.solana.com"])
    }

    func testDiscoveryRetriesMinimumSlotErrorWithTheSameLowerBound() async throws {
        node.mutate { $0.balanceFault = -32016 }
        try await readTokenBalance()
        XCTAssertEqual(node.value.balanceHosts, ["api.mainnet-beta.solana.com", "solana-rpc.publicnode.com"])
        XCTAssertEqual(node.value.requestedSlots, [100, 100])
    }

    func testDiscoveryDoesNotBypassPinnedNodeOnMinimumSlotError() async throws {
        let nodes = await network.nodes(for: .solanaMainnet)
        let first = try XCTUnwrap(nodes.first)
        await network.selectNode(first, for: .solanaMainnet)
        node.mutate { $0.balanceFault = -32016 }
        await expectUnavailableBalance()
        XCTAssertEqual(node.value.balanceHosts, ["api.mainnet-beta.solana.com"])
        XCTAssertEqual(node.value.requestedSlots, [100])
    }

    func testARefusedListNeverReadsAsZero() async throws {
        node.mutate { $0.indexFault = -32602; $0.missingAssociated = true }
        await expectUnavailableBalance()
        node.mutate { $0.missingAssociated = false }
        try await readTokenBalance()
    }

    private func request() async throws -> TransferRequest {
        try await store.initialize(password: password)
        let wallet = try await store.addWallet(name: "Published vector", source: .mnemonic(
            words: Array(repeating: "abandon", count: 11) + ["about"], options: .standard
        ))
        return try TransferRequest(
            walletID: wallet.id,
            assetID: .native(.solanaMainnet),
            recipient: recipient,
            amount: XCTUnwrap(TokenAmount(units: "123456789", decimals: 9))
        )
    }

    func testCheckedSPLPaymentCreatesAccountAndSignsExactQuote() async throws {
        var req = try await request()
        let assets = await Catalog().assets()
        let token = try XCTUnwrap(assets.first { $0.chainID == .solanaMainnet && $0.symbol == "USDC" })
        guard case let .spl(mint) = token.kind else { return XCTFail("Missing SPL metadata") }
        req.assetID = token.id
        req.amount = try XCTUnwrap(TokenAmount(units: "12345678", decimals: 6))
        let key = Curve25519.Signing.PrivateKey()
        req.recipient = SolanaWire.base58(key.publicKey.rawRepresentation)
        let prep = await network.prepare(req)
        XCTAssertTrue(prep.canSubmit, "\(prep.issues)")
        XCTAssertEqual(prep.maxSendable?.units, "1000000000")
        XCTAssertEqual(prep.fee?.accountDeposit?.units, "890880")
        XCTAssertEqual(prep.fee?.amount.units, "895880")
        let message = try XCTUnwrap(node.value.feeMessage)
        XCTAssertEqual(Array(message.prefix(4)), [1, 0, 5, 8])
        XCTAssertEqual(SolanaWire.base58(message.subdata(in: 100..<132)), mint)
        XCTAssertEqual(Array(message.suffix(10)), [12, 78, 97, 188, 0, 0, 0, 0, 0, 6])
        var stages: [TransferProgress] = []
        for try await stage in try await network.submit(req, approval: .password(password)) { stages.append(stage) }
        XCTAssertEqual(stages.last, .finalized)
        XCTAssertEqual(node.value.submissions, 1)
    }

    private func splitRequest() async throws -> TransferRequest {
        var req = try await request()
        let assets = await Catalog().assets()
        req.assetID = try XCTUnwrap(assets.first { $0.chainID == .solanaMainnet && $0.symbol == "USDC" }?.id)
        req.amount = try XCTUnwrap(TokenAmount(units: "1250000000", decimals: 6))
        req.recipient = SolanaWire.base58(Curve25519.Signing.PrivateKey().publicKey.rawRepresentation)
        return req
    }

    func testSplitPaymentUsesTwoSpendableSourcesAndOneRentDeposit() async throws {
        let req = try await splitRequest()
        let sources = (10...12).map { SolanaWire.base58(Data(repeating: $0, count: 32)) }
        node.mutate {
            $0.missingAssociated = true
            $0.extraAccounts = sources
            $0.frozen = [sources[1]]
        }
        let preparation = await network.prepare(req)
        XCTAssertTrue(preparation.canSubmit, "\(preparation.issues)")
        XCTAssertEqual(preparation.maxSendable?.units, "2000000000")
        XCTAssertEqual(preparation.fee?.accountDeposit?.units, "890880")
        let approved = try XCTUnwrap(node.value.feeMessage)
        let wire = Data([1]) + Data(repeating: 0, count: 64) + approved
        let compiled = try SolanaCompiledTransaction(base64: wire.base64EncodedString())
        XCTAssertEqual(compiled.instructions.count, 3)
        XCTAssertEqual(compiled.instructions[0].data, Data([1]))
        XCTAssertEqual(Array(compiled.keys[1...2]), [sources[0], sources[2]].sorted())
        XCTAssertEqual(compiled.instructions[1].accounts, [1, 4, 3, 0])
        XCTAssertEqual(compiled.instructions[2].accounts, [2, 4, 3, 0])
        XCTAssertEqual(compiled.instructions.suffix(2).map {
            $0.data[1...8].reversed().reduce(UInt64(0)) { ($0 << 8) | UInt64($1) }
        }, [1_000_000_000, 250_000_000])
        node.mutate {
            $0.blockhash = SolanaWire.base58(Data(repeating: 13, count: 32))
            $0.extraAccounts.reverse()
        }
        var stages: [TransferProgress] = []
        for try await stage in try await network.submit(req, approval: .password(password)) { stages.append(stage) }
        XCTAssertEqual(stages.last, .finalized)
        XCTAssertEqual(node.value.submissions, 1)
        let current = try XCTUnwrap(node.value.feeMessage)
        XCTAssertNotEqual(approved, current)
        XCTAssertTrue(SolanaWire.samePayment(approved, current))
    }

    func testReviewRefusesChangedSecondarySourceOrUnverifiedBalance() async throws {
        let req = try await splitRequest()
        let initial = SolanaWire.base58(Data(repeating: 11, count: 32))
        let replacement = SolanaWire.base58(Data(repeating: 12, count: 32))
        node.mutate { $0.extraAccounts = [initial]; $0.hasDestination = true }
        let reviewed = await network.prepare(req)
        XCTAssertTrue(reviewed.canSubmit, "\(reviewed.issues)")
        XCTAssertNil(reviewed.fee?.accountDeposit)
        node.mutate { $0.extraAccounts = [replacement] }
        do {
            _ = try await network.submit(req, approval: .password(password))
            XCTFail("Changed source accepted")
        } catch {}
        node.mutate { $0.extraAccounts = [initial, initial] }
        let duplicates = await network.prepare(req)
        XCTAssertFalse(duplicates.canSubmit)
        node.mutate { $0.extraAccounts = [initial]; $0.invalidOwner = initial }
        let wrongOwner = await network.prepare(req)
        XCTAssertFalse(wrongOwner.canSubmit)
        XCTAssertEqual(node.value.submissions, 0)
    }

    func testMaxSendableBoundsOnePaymentAndRejectsAlteredWireRoles() async throws {
        let req = try await splitRequest()
        let accounts = (10...26).map { SolanaWire.base58(Data(repeating: $0, count: 32)) }
        node.mutate { $0.extraAccounts = accounts; $0.hasDestination = true }
        let reviewed = await network.prepare(req)
        XCTAssertEqual(reviewed.maxSendable?.units, "16000000000")
        let secret = Curve25519.Signing.PrivateKey()
        let keys = try SolanaTokenPayment(
            asset: req.assetID, sender: SolanaWire.base58(secret.publicKey.rawRepresentation), recipient: req.recipient
        )
        let plan = try SolanaTokenPlan(
            holdings: accounts.map { .init(address: $0, units: 100) }, associated: nil, amount: 1600
        )
        for create in [true, false] {
            var message = try keys.message(amount: 1600, blockhash: node.value.blockhash, create: create, plan: plan)
            let wire = try SolanaWire.transaction(message: message, signature: secret.signature(for: message))
            XCTAssertLessThanOrEqual(wire.count, 1232)
            message[message.count - 15] = 1 // reuse the first source in the last instruction
            let signature = try secret.signature(for: message)
            XCTAssertThrowsError(try SolanaWire.transaction(message: message, signature: signature))
        }
    }

    func testSPLRefusesFundedOffCurveRecipientBeforeQuotingRent() async throws {
        var req = try await request()
        let assets = await Catalog().assets()
        req.assetID = try XCTUnwrap(assets.first { $0.chainID == .solanaMainnet && $0.symbol == "USDC" }?.id)
        req.amount = try XCTUnwrap(TokenAmount(units: "10", decimals: 6))
        req.recipient = try SolanaTokenPayment(asset: req.assetID, sender: recipient, recipient: recipient).destination
        node.mutate { $0.recipientOwner = SolanaPrograms.system }
        let result = await network.prepare(req)
        XCTAssertFalse(result.canSubmit)
        XCTAssertFalse(node.value.calls.contains("getMinimumBalanceForRentExemption"))
        XCTAssertEqual(node.value.submissions, 0)
    }

    func testSPLDepositChangeFrozenAndWrongMintPreventPayment() async throws {
        var req = try await request()
        let assets = await Catalog().assets()
        req.assetID = try XCTUnwrap(assets.first { $0.chainID == .solanaMainnet && $0.symbol == "USDT" }?.id)
        req.amount = try XCTUnwrap(TokenAmount(units: "10", decimals: 6))
        req.recipient = SolanaWire.base58(Curve25519.Signing.PrivateKey().publicKey.rawRepresentation)
        node.mutate { $0.hasDestination = true }
        let prepared = await network.prepare(req)
        XCTAssertTrue(prepared.canSubmit, "\(prepared.issues)")
        XCTAssertEqual(prepared.fee?.amount.units, "5000")
        XCTAssertNil(prepared.fee?.accountDeposit)
        node.mutate { $0.hasDestination = false }
        do {
            _ = try await network.submit(req, approval: .password(password))
            XCTFail("A new deposit was not approved")
        } catch {}
        node.mutate { $0.tokenState = 2 }
        let frozen = await network.prepare(req)
        XCTAssertFalse(frozen.canSubmit)
        node.mutate { $0.tokenState = 1; $0.wrongMint = true }
        let invalid = await network.prepare(req)
        XCTAssertFalse(invalid.canSubmit)
        XCTAssertEqual(node.value.submissions, 0)
    }

    func testFundedTransferQuotesExactLamportsRequiresApprovalAndReachesFinality() async throws {
        let req = try await request()
        var draft = req
        draft.recipient = ""
        draft.amount = try XCTUnwrap(TokenAmount(units: "0", decimals: 9))
        let empty = await network.prepare(draft)
        XCTAssertFalse(empty.canSubmit)
        XCTAssertEqual(empty.maxSendable?.units, "999995000")
        let prepared = await network.prepare(req)
        XCTAssertTrue(prepared.canSubmit, "\(prepared.issues)")
        XCTAssertEqual(prepared.fee?.amount.units, "5000")
        do {
            _ = try await network.submit(req, approval: .password("incorrect"))
            XCTFail("Signed without approval")
        } catch { XCTAssertEqual(error as? WalletError, .wrongPassword) }
        XCTAssertEqual(node.value.submissions, 0)
        var stages: [TransferProgress] = []
        for try await stage in try await network.submit(req, approval: .password(password)) {
            stages.append(stage)
        }
        XCTAssertEqual(stages.first, .signed)
        XCTAssertEqual(stages.last, .finalized)
        XCTAssertEqual(node.value.submissions, 1)
        let rows = try await store.localActivity(req.walletID)
        XCTAssertEqual(rows.first?.hash, node.value.signature)
        XCTAssertEqual(rows.first?.status, .success)
        XCTAssertEqual(rows.first?.amount.units, "123456789")
        XCTAssertEqual(rows.first?.fee?.units, "5000")
    }

    func testAFailedTestRunStopsThePaymentBeforeItIsSigned() async throws {
        let req = try await request()
        node.mutate {
            $0.simulationError = ["InstructionError": [0, ["Custom": 1]]] as [String: Any]
            $0.simulationLogs = ["Program 11111111111111111111111111111111 invoke [1]", "Program log: Error: insufficient funds"]
        }
        let refused = await network.prepare(req)
        XCTAssertEqual(refused.issues, [.refused("A test run of this transfer failed, so nothing was sent. Error: insufficient funds")])
        XCTAssertFalse(refused.canSubmit)
        node.mutate { $0.simulationError = NSNull() }
        let ready = await network.prepare(req)
        XCTAssertTrue(ready.canSubmit, "\(ready.issues)")
        // It is run again right before signing.
        node.mutate { $0.simulationError = "AccountNotFound"; $0.simulationLogs = [] }
        do {
            _ = try await network.submit(req, approval: .password(password))
            XCTFail("Signed a payment that a test run refused")
        } catch { XCTAssertEqual(error as? WalletError, .unknown("A test run of this transfer failed, so nothing was sent. Check the recipient and the amount.")) }
        XCTAssertEqual(node.value.submissions, 0)
    }

    func testProgramOwnedSenderShowsItsBalanceButCannotSpendIt() async throws {
        let req = try await request()
        node.mutate { $0.senderOwner = "TokenkegQfeZyiNwAJbNbGKPFXCWuBvf9Ss623VQ5DA" }
        let result = await network.balances(of: req.walletID, assets: [req.assetID])
        let balance = try XCTUnwrap(result[req.assetID]).get()
        XCTAssertEqual(balance.total.units, "1000000000")
        XCTAssertEqual(balance.transferable.units, "0")
        let prepared = await network.prepare(req)
        XCTAssertFalse(prepared.canSubmit)
        XCTAssertEqual(prepared.maxSendable?.units, "0")
        do {
            _ = try await network.submit(req, approval: .password(password))
            XCTFail("Submitted from a program-owned account")
        } catch { guard case WalletError.transferRejected = error else { return XCTFail("\(error)") } }
        XCTAssertNil(node.value.signature)
        XCTAssertEqual(node.value.submissions, 0)
    }

    func testPayingTokenAccountOrExecutableProgramIsBlockedBeforeSigning() async throws {
        let req = try await request()
        for owner in ["TokenkegQfeZyiNwAJbNbGKPFXCWuBvf9Ss623VQ5DA", "TokenzQdBNbLqP5VEhdkAS6EPFLC1PHnBqCXEpPxuEb"] {
            node.mutate { $0.recipientOwner = owner }
            let rejected = await network.prepare(req)
            XCTAssertFalse(rejected.canSubmit)
        }
        node.mutate { $0.recipientOwner = String(repeating: "1", count: 32); $0.executable = true }
        let executable = await network.prepare(req)
        XCTAssertFalse(executable.canSubmit)
        XCTAssertEqual(node.value.submissions, 0)
    }

    func testFeeIncreaseAndWrongClusterStopSubmission() async throws {
        let req = try await request()
        let prepared = await network.prepare(req)
        XCTAssertTrue(prepared.canSubmit, "\(prepared.issues)")
        node.mutate { $0.fee += 1 }
        do {
            _ = try await network.submit(req, approval: .password(password))
            XCTFail("Signed at a higher fee")
        } catch { guard case WalletError.transferRejected = error else { return XCTFail("\(error)") } }
        XCTAssertEqual(node.value.submissions, 0)

        node.mutate { $0.genesis = "EtWTRABZaYq6iMfeYKouRu166VU2xqa1" }
        // Use a cold RPC client so no earlier identity probe is cached.
        let cfg = URLSessionConfiguration.ephemeral
        cfg.protocolClasses = [EngineStubURLProtocol.self]
        let fresh = NetworkServices(store: store, session: URLSession(configuration: cfg))
        let snapshot = node.value.calls.count
        let rejected = await fresh.prepare(req)
        XCTAssertFalse(rejected.canSubmit)
        XCTAssertEqual(Set(node.value.calls.dropFirst(snapshot)), ["getGenesisHash"])
    }

    func testLostSubmissionReplyRemainsPendingAndReconcilesTheLocalSignature() async throws {
        let req = try await request()
        node.mutate { $0.replyLost = true; $0.finalized = false }
        let prepared = await network.prepare(req)
        XCTAssertTrue(prepared.canSubmit, "\(prepared.issues)")
        var stages: [TransferProgress] = []
        for try await stage in try await network.submit(req, approval: .password(password)) {
            stages.append(stage)
        }
        guard case .outcomeUnknown? = stages.last else { return XCTFail("\(stages)") }
        let pending = try await store.localActivity(req.walletID)
        XCTAssertEqual(pending.map(\.status), [.pending])
        XCTAssertEqual(pending.first?.hash, node.value.signature)
        // A new blockhash changes the wire signature, but the previous identical transfer may have landed.
        node.mutate { $0.blockhash = SolanaWire.base58(Data(repeating: 77, count: 32)) }
        _ = await network.prepare(req)
        do {
            let retry = try await network.submit(req, approval: .password(password))
            for try await _ in retry {}
            XCTFail("The same transfer was submitted again while its outcome was unknown")
        } catch {
            let hash = try XCTUnwrap(node.value.signature)
            XCTAssertEqual(error as? WalletError, .earlierTransfer(.init(chainID: .solanaMainnet, entries: [.init(hash: hash, state: .mayStillLand)])))
        }
        XCTAssertEqual(node.value.submissions, 1)
        node.mutate { $0.finalized = true }
        await network.reconcileAfterUnlock()
        let reconciled = try await store.localActivity(req.walletID)
        XCTAssertEqual(reconciled.map(\.status), [.success])
        XCTAssertEqual(node.value.submissions, 1)
    }

    func testDeletingAndRestoringSignerPreservesPendingPaymentAndPreventsDuplicate() async throws {
        var req = try await request()
        let originalID = req.walletID
        node.mutate { $0.replyLost = true; $0.finalized = false }
        _ = await network.prepare(req)
        let stream = try await network.submit(req, approval: .password(password))
        for try await _ in stream {}
        try await store.deleteWallet(originalID)

        let other = try await store.addWallet(name: "Other signer", source: .seed(
            hex: String(repeating: "01", count: 32), ecosystem: .solana, options: .standard
        ))
        let unrelated = try await store.localActivity(other.id)
        XCTAssertTrue(unrelated.isEmpty)
        let restored = try await store.addWallet(name: "Restored signer", source: .mnemonic(
            words: Array(repeating: "abandon", count: 11) + ["about"], options: .standard
        ))
        XCTAssertNotEqual(restored.id, originalID)
        let awaiting = try await store.localActivity(restored.id)
        XCTAssertEqual(awaiting.map(\.status), [.pending])
        XCTAssertEqual(awaiting.first?.hash, node.value.signature)

        req.walletID = restored.id
        node.mutate { $0.blockhash = SolanaWire.base58(Data(repeating: 88, count: 32)) }
        _ = await network.prepare(req)
        do {
            let retry = try await network.submit(req, approval: .password(password))
            for try await _ in retry {}
            XCTFail("The restored wallet repeated its pending payment")
        } catch {
            let hash = try XCTUnwrap(node.value.signature)
            XCTAssertEqual(error as? WalletError, .earlierTransfer(.init(chainID: .solanaMainnet, entries: [.init(hash: hash, state: .mayStillLand)])))
        }
        XCTAssertEqual(node.value.submissions, 1)
        node.mutate { $0.finalized = true }
        await network.reconcileAfterUnlock()
        let finalized = try await store.localActivity(restored.id)
        XCTAssertEqual(finalized.map(\.status), [.success])
    }

    func testExpiredUnseenTransferRequiresAvailableHistoryBeforeRetry() async throws {
        let req = try await request()
        node.mutate { $0.replyLost = true; $0.finalized = false }
        _ = await network.prepare(req)
        let stream = try await network.submit(req, approval: .password(password))
        for try await _ in stream {}
        node.mutate { $0.height = 251; $0.firstAvailableSlot = 105 }
        await network.reconcileAfterUnlock()
        let unresolved = try await store.localActivity(req.walletID)
        XCTAssertEqual(unresolved.map(\.status), [.pending])

        node.mutate { $0.firstAvailableSlot = 99 }
        await network.reconcileAfterUnlock()
        let expired = try await store.localActivity(req.walletID)
        XCTAssertEqual(expired.map(\.status), [.failed])
        node.mutate {
            $0.replyLost = false
            $0.finalized = true
            $0.blockhash = SolanaWire.base58(Data(repeating: 77, count: 32))
        }
        _ = await network.prepare(req)
        let retry = try await network.submit(req, approval: .password(password))
        var stages: [TransferProgress] = []
        for try await stage in retry { stages.append(stage) }
        XCTAssertEqual(stages.last, .finalized)
        XCTAssertEqual(node.value.submissions, 2)
    }
}
