import Foundation
import TonSwift
import WalletCore
import XCTest
@testable import WalletEngine

final class TonWalletTests: XCTestCase {
    private let raw = "0:f101415a7505c377711719add32c5fc417aea031cf61dff699d23d335cda0861"
    private let peer = "0:" + String(repeating: "12", count: 32)

    func testWalletPaymentsAreIsolatedByNetworkAndRequireDelivery() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [EngineStubURLProtocol.self]
        let services = WalletEngineFactory.makeLiveServices(configuration: .init(storageDirectory: dir,
            keychainService: dir.lastPathComponent, urlSession: URLSession(configuration: config)), tracking: .impatient)
        let password = "Disposable-Only-Ton-Wallet-2026"
        try await services.vault.initialize(password: password)
        let words = Array(repeating: "abandon", count: 11) + ["about"]
        let wallet = try await services.wallets.addWallet(name: "Example", source: .mnemonic(words: words, options: .standard))
        XCTAssertTrue(wallet.ecosystems.contains(.ton))
        let account = try await XCTUnwrap(services.tonAccounts).tonAccount(for: wallet.id)
        XCTAssertEqual(account.rawAddress, raw)
        let recipient = try TonSwift.Address.parse(raw: peer)
        let testAddress = recipient.toString(testOnly: true, bounceable: false)
        let main = TonNetwork.mainnet.chainID
        if case .wrongNetwork = await services.transfers.validateRecipient(testAddress, on: main) {} else { XCTFail() }
        if case .invalid = await services.transfers.validateRecipient(peer, on: main) {} else { XCTFail() }
        let sent = NSLock()
        var submitted = [String: String]()
        var fee: UInt64 = 500_000
        var estimatingMaximum = false
        let sender = raw, destination = peer
        EngineStubURLProtocol.install { request in
            let url = try XCTUnwrap(request.url)
            let host = try XCTUnwrap(url.host)
            guard ["tonapi.io", "testnet.tonapi.io"].contains(host) else { throw URLError(.badURL) }
            switch url.path {
            case "/v2/accounts/" + sender:
                return ["address": sender, "balance": host == "tonapi.io" ? 1_000_000_000 : 2_000_000_000,
                        "status": "active", "interfaces": ["wallet_v4r2"]] as [String: Any]
            case "/v2/accounts/" + destination:
                return ["address": destination, "balance": 0, "status": "nonexist"] as [String: Any]
            case "/v2/wallet/" + sender + "/seqno": return ["seqno": 4]
            case "/v2/blockchain/message":
                let body = try EngineStubURLProtocol.body(request)
                let boc = try XCTUnwrap(Data(base64Encoded: XCTUnwrap(body["boc"] as? String)))
                let signed = try TonTransferTransactionBuilder.inspectSignedMessage(boc)
                XCTAssertEqual(signed.walletAddress, sender)
                XCTAssertEqual(signed.recipientAddress, destination)
                XCTAssertEqual(signed.amountNanotons, "123456789")
                XCTAssertFalse(signed.bounce)
                XCTAssertEqual(signed.sequenceNumber, 4)
                sent.withLock {
                    XCTAssertNil(submitted[host])
                    submitted[host] = signed.messageHashHex
                }
                return [:] as [String: String]
            default:
                let simulation = url.path == "/v2/traces/emulate"
                let hash = sent.withLock { submitted[host] } ?? ""
                guard simulation || (!hash.isEmpty && url.path == "/v2/traces/" + hash) else { throw URLError(.badURL) }
                XCTAssertEqual(url.query, simulation ? "ignore_signature_check=true" : nil)
                let input = Self.message(from: nil, to: sender, hash: hash)
                var output = Self.message(from: sender, to: destination)
                if sent.withLock({ estimatingMaximum }) {
                    output["value"] = host == "tonapi.io" ? 500_000_000 : 1_000_000_000
                }
                let tx = Self.transaction(sender, input: input, fee: sent.withLock { fee })
                // TonAPI nests the delivered internal message on the recipient's transaction.
                var child = Self.transaction(destination, input: output)
                if host == "testnet.tonapi.io" {
                    child["success"] = false
                    child["aborted"] = true
                    child["compute_phase"] = ["skipped": true, "skip_reason": "cskip_no_state"] as [String: Any]
                    child["credit_phase"] = ["credit": output["value"] as Any]
                    child["end_status"] = "uninit"
                }
                return ["transaction": tx, "emulated": simulation, "children": [["transaction": child]]] as [String: Any]
            }
        }
        for network in TonNetwork.allCases {
            let id = network.chainID
            let receive = try await services.wallets.address(of: wallet.id, on: id)
            XCTAssertEqual(receive, account.displayAddress(on: network))
            let balances = await services.balances.balances(of: wallet.id, assets: [.native(id)])
            XCTAssertEqual(try balances[.native(id)]?.get().total.units, network == .testnet ? "2000000000" : "1000000000")
            var transfer = TransferRequest(walletID: wallet.id, assetID: .native(id),
                recipient: try TonSwift.Address.parse(raw: raw).toString(testOnly: network == .testnet, bounceable: true),
                amount: try XCTUnwrap(TokenAmount(units: "123456789", decimals: 9)))
            let selfSend = await services.transfers.prepare(transfer)
            XCTAssertTrue(selfSend.issues.contains(.recipientIsSender))
            transfer.recipient = recipient.toString(testOnly: network == .testnet, bounceable: false)
            var draft = transfer
            draft.amount = .zero(decimals: 9)
            sent.withLock { estimatingMaximum = true }
            let estimate = await services.transfers.prepare(draft)
            sent.withLock { estimatingMaximum = false }
            XCTAssertFalse(estimate.canSubmit)
            XCTAssertEqual(estimate.maxSendable?.units, network == .testnet ? "1999499900" : "999499900")
            let quote = await services.transfers.prepare(transfer)
            XCTAssertTrue(quote.canSubmit, "\(quote.issues)")
            XCTAssertEqual(quote.fee?.amount.units, "500100")
            sent.withLock { fee += 1 }
            do { _ = try await services.transfers.submit(transfer, approval: .password(password)); XCTFail("Changed fee") }
            catch WalletError.transferRejected {}
            sent.withLock { fee -= 1 }
            let stream = try await services.transfers.submit(transfer, approval: .password(password))
            var progress = [TransferProgress]()
            for try await update in stream { progress.append(update) }
            XCTAssertEqual(progress.first, .signed)
            XCTAssertEqual(progress.last, .finalized)
            // Nobody read yet that the first one went through.
            _ = await services.transfers.prepare(transfer)
            let hash = try XCTUnwrap(sent.withLock { submitted[network == .testnet ? "testnet.tonapi.io" : "tonapi.io"] })
            do { _ = try await services.transfers.submit(transfer, approval: .password(password)); XCTFail("Paid twice") }
            catch let WalletError.earlierTransfer(notice) {
                XCTAssertEqual(notice, .init(chainID: id, entries: [.init(hash: hash, state: .told(.reachedNetwork))]))
                await services.transfers.acknowledge(notice.receipts)
            }
            // The node still answers with the sequence number that the first one used.
            _ = await services.transfers.prepare(transfer)
            do { _ = try await services.transfers.submit(transfer, approval: .password(password)); XCTFail("Reused sequence") }
            catch WalletError.transferRejected {}
        }
        XCTAssertEqual(sent.withLock { submitted.count }, 2)
    }

    func testReadOnlyPublicTonAccountsOnBothNetworks() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["FEARLESS_LIVE_TON_READS"] == "1")
        // Public BIP39 test vector only. These requests never sign or submit a message.
        let session = URLSession(configuration: .ephemeral)
        defer { session.invalidateAndCancel() }
        for network in TonNetwork.allCases {
            let address = try TonSwift.Address.parse(raw: raw).toString(testOnly: network == .testnet, bounceable: false)
            let node = TonNode(network: network, session: session)
            let funds = try await node.funds(address)
            XCTAssertLessThanOrEqual(funds.transferable, funds.total)
            let chain = try Catalog.chain(network.chainID)
            let page = try await node.history(chain, wallet: WalletID(), address: address, after: nil, limit: 5)
            for item in page.rows.compactMap(\.item) {
                XCTAssertEqual(item.assetID.chainID, network.chainID)
                XCTAssertEqual(item.explorerURL?.host, network == .testnet ? "testnet.tonviewer.com" : "tonviewer.com")
            }
        }
    }

    func testHistoryPaginatesByLogicalTimeAndRejectsForeignRows() async throws {
        let sender = raw, destination = peer
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [EngineStubURLProtocol.self]
        let node = TonNode(network: .testnet, session: URLSession(configuration: config))
        let chain = try Catalog.chain(TonNetwork.testnet.chainID)
        let address = try TonSwift.Address.parse(raw: raw).toString(testOnly: true, bounceable: false)
        let wallet = WalletID()
        EngineStubURLProtocol.install { request in
            let url = try XCTUnwrap(request.url)
            XCTAssertEqual(url.host, "testnet.tonapi.io")
            XCTAssertEqual(url.path, "/v2/blockchain/accounts/" + sender + "/transactions")
            let input = Self.message(from: destination, to: sender)
            let older = Self.transaction(sender, input: input, lt: 2)
            if url.query == "limit=2&before_lt=3" { return ["transactions": [older]] }
            if url.query == "limit=2&before_lt=2" {
                return ["transactions": [Self.transaction(destination, input: input, lt: 1)]]
            }
            return ["transactions": [Self.transaction(sender, input: input, lt: 3), older]]
        }
        let first = try await node.history(chain, wallet: wallet, address: address, after: nil, limit: 1)
        XCTAssertTrue(first.hasMore)
        let item = try XCTUnwrap(first.rows.first?.item)
        XCTAssertEqual(item.direction, .incoming)
        XCTAssertEqual(item.amount.units, "123456789")
        XCTAssertEqual(item.explorerURL?.host, "testnet.tonviewer.com")
        XCTAssertTrue(try XCTUnwrap(item.counterparty).hasPrefix("0Q"))
        let second = try await node.history(chain, wallet: wallet, address: address, after: first.rows.first?.key, limit: 1)
        XCTAssertFalse(second.hasMore)
        XCTAssertEqual(second.rows.first?.key.block, 2)
        do {
            _ = try await node.history(chain, wallet: wallet, address: address, after: second.rows.first?.key, limit: 1)
            XCTFail("Accepted an unrelated account")
        } catch WalletError.network {}
    }

    // Independent @ton/core vectors: StateInit code 0x12, data 0x34 and body 0xcafe.
    private let sender = "0:374f6744d360dd0502563faeaab5a6f2e051c4649a4e4c6f316731e06b471a8a"
    private let withState = "03ff62427648fcd5ba90eaa1aab7ead3b2940a820c420c9dccbfc35140132881"
    private let withoutState = "88aa0e80de03675adeb3ae6ade4b2436f15ec99c9f806760714e7e93b393ad3a"
    private let normalized = "a8615b3a2dd0351ac707da64ff80cf0aef4a6454d22aa2d4d5f61b8038067f9e"

    private func normalizedTrace(deploy: Bool, changes: [String: Any] = [:]) throws -> Data {
        var input = Self.message(from: nil, to: sender, hash: normalized)
        input["value"] = 0
        input["fwd_fee"] = 0
        input["raw_body"] = "b5ee9c72410101010004000004cafe2a88d424"
        if deploy { input["init"] = ["boc": "b5ee9c7241010301000b000201340102000212000234dee9c597"] }
        input.merge(changes) { _, new in new }
        let wallet = Self.transaction(sender, input: input, fee: 500)
        let delivery = Self.transaction(peer, input: Self.message(from: sender, to: peer), lt: 2)
        return try JSONSerialization.data(withJSONObject: ["transaction": wallet, "children": [["transaction": delivery]]])
    }

    func testTestnetAcceptsNormalizedExternalMessagesWithAndWithoutDeployment() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [EngineStubURLProtocol.self]
        let node = TonNode(network: .testnet, session: URLSession(configuration: config))
        let recipient = try TonSwift.Address.parse(raw: peer).toString(testOnly: true, bounceable: false)
        for (deploy, hash) in [(true, withState), (false, withoutState)] {
            let data = try normalizedTrace(deploy: deploy)
            EngineStubURLProtocol.install { request in
                XCTAssertEqual(request.url?.absoluteString, "https://testnet.tonapi.io/v2/traces/" + hash)
                return data
            }
            let item = ActivityItem(id: hash, walletID: WalletID(), assetID: .native(TonNetwork.testnet.chainID),
                direction: .outgoing, counterparty: recipient, amount: try XCTUnwrap(TokenAmount(units: "123456789", decimals: 9)),
                fee: nil, timestamp: Date(), status: .pending, hash: hash, explorerURL: nil)
            let (status, fee) = try await node.trace(of: item, sender: sender)
            guard case .delivered = status else { return XCTFail("Missing delivery") }
            XCTAssertEqual(fee?.units, "600")
            var wrong = item
            wrong.hash = deploy ? withoutState : withState
            EngineStubURLProtocol.install { _ in data }
            do {
                _ = try await node.trace(of: wrong, sender: sender)
                XCTFail("A different submitted hash released the pending payment")
            } catch WalletError.network {}
        }
    }

    func testNormalizedTraceRequiresBothHashesExactWalletAndDeliveryOnTestnetOnly() throws {
        func check(_ changes: [String: Any] = [:], hash: String, network: TonNetwork = .testnet, value: UInt64 = 123456789) throws {
            let trace = try JSONDecoder().decode(TonNode.Trace.self, from: normalizedTrace(deploy: true, changes: changes))
            let node = TonNode(network: network, session: .shared)
            _ = try node.check(trace, sender: sender, recipient: peer, value: value, bounce: false, signedHash: hash)
        }
        XCTAssertNoThrow(try check(hash: normalized, network: .mainnet))
        XCTAssertThrowsError(try check(hash: withState, network: .mainnet))
        XCTAssertThrowsError(try check(hash: withoutState))
        XCTAssertThrowsError(try check(hash: withState, value: 1))
        let tooLarge = String(repeating: "00", count: TonTransferTransactionBuilder.maximumTonConnectBocBytes + 1)
        let invalid: [[String: Any]] = [
            ["hash": withoutState], ["destination": ["address": peer]], ["source": ["address": peer]], ["value": 1],
            ["raw_body": NSNull()], ["raw_body": "b5ee"], ["raw_body": "b5ee9c72410101010004000004cafe2a88d4240"],
            ["raw_body": tooLarge], ["init": ["boc": tooLarge]], ["init": ["boc": "b5ee9c72410101010004000004cafe2a88d424"]]
        ]
        for changes in invalid { XCTAssertThrowsError(try check(changes, hash: withState)) }
    }

    private static func message(from: String?, to: String, hash: String = String(repeating: "b", count: 64)) -> [String: Any] {
        var row: [String: Any] = ["hash": hash, "msg_type": from == nil ? "ext_in_msg" : "int_msg",
            "destination": ["address": to], "value": 123456789, "bounce": false, "bounced": false, "fwd_fee": 100]
        if let from { row["source"] = ["address": from] }
        return row
    }

    private static func transaction(_ address: String, input: [String: Any], lt: Int = 1, fee: UInt64 = 0) -> [String: Any] {
        ["account": ["address": address], "hash": String(repeating: String(lt), count: 64),
         "utime": 1700000000, "lt": lt, "success": true, "aborted": false, "destroyed": false,
         "total_fees": fee, "in_msg": input, "out_msgs": []]
    }
}
