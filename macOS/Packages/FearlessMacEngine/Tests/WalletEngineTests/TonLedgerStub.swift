import Foundation
import TonSwift
import WalletCore
import XCTest
@testable import WalletEngine

/// A small TON ledger behind tonapi.io, and a stand-in for ti.soramitsu.io that answers from the same accounts.
final class TonLedgerStub {
    static let owner = "0:f101415a7505c377711719add32c5fc417aea031cf61dff699d23d335cda0861"
    static let recipient = account(0x12), usdt = TonVerifiedJettons.tether

    struct Account { var balance: UInt64 = 0; var status = "active"; var interfaces = ["wallet_v4r2"]; var needsMemo = false; var isScam = false }
    struct Jetton { var name, symbol: String; var decimals: Any = 6; var verification: String? = "whitelist"; var held: [String: String] = [:] }
    enum Outcome { case delivered, refusedBySender, refusedByRecipient, noNotice }

    struct State {
        var accounts: [String: Account] = [:]
        var jettons: [String: Jetton] = [:]
        /// Answers with these statuses first, by the start of the path.
        var refusals: [String: [Int]] = [:]
        var requests: [String] = []
        var sequence = 4
        var fee: UInt64 = 400_000
        var outcome = Outcome.delivered
        var quoted: [Data] = []
        var sent: [Data] = []
        /// Traces of sent messages are found only once they landed.
        var landed = true
        var events: [[String: Any]] = []
        var walletOverride: String?
        /// TI's service-info (the wallet profile of ton-indexer 71dff84) and what its other answers name as their network. Nil: 404.
        var indexer: [String: Any]?
        var indexerNetwork = "mainnet"
        var indexerBalance: String?
        var indexerIsComplete = false
        var tonapiIsDown = false
    }

    let state = Locked(State())
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let clock = Locked(Date())
    let store: EngineStore
    let session: URLSession
    let password = "Ton-Fixture-Only-2026"

    static func account(_ byte: UInt8) -> String { "0:" + String(repeating: String(format: "%02x", byte), count: 32) }
    /// The contract that holds a jetton for an account, as this ledger's master contracts compute it.
    static func holder(_ owner: String, _ master: String) -> String { "0:" + String((owner + master).utf8.sha256Hex) }
    static func friendly(_ raw: String, bounceable: Bool = false) -> String {
        (try? TonSwift.Address.parse(raw: raw).toString(testOnly: false, bounceable: bounceable)) ?? raw
    }

    static let serviceInfo: [String: Any] = [
        "schemaVersion": 1, "serviceId": "ti.soramitsu.io", "serviceName": "TI", "ecosystem": "ton", "chainId": "ton:mainnet", "network": "mainnet",
        "publicBaseUrl": "https://ti.soramitsu.io", "readOnly": true, "capabilities": [
            "account-balance", "account-balances", "account-assets", "account-state", "run-get-method", "run-get-methods", "account-jettons", "account-history"
        ], "endpoints": [String: String]()
    ]

    init() {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [EngineStubURLProtocol.self]
        session = URLSession(configuration: config)
        store = EngineStore(configuration: .init(storageDirectory: directory, keychainService: directory.lastPathComponent, urlSession: session),
                            clock: { [clock] in clock.value })
        state.mutate {
            $0.accounts[Self.owner] = Account(balance: 2_000_000_000)
            $0.accounts[Self.recipient] = Account(balance: 5)
            $0.jettons[Self.usdt] = Jetton(name: "Tether USD", symbol: "USD₮", held: [Self.owner: "12500000"])
        }
        EngineStubURLProtocol.install { [state] request in try Self.answer(request, state) }
    }

    func network(pauses: [Duration] = [.milliseconds(5), .milliseconds(10), .milliseconds(20)]) -> NetworkServices {
        var schedule = TrackingSchedule.impatient
        schedule.shortDeadline = 2
        schedule.tonPauses = pauses
        return NetworkServices(store: store, session: session, tracking: schedule)
    }

    func makeWallet() async throws -> WalletID {
        try await store.initialize(password: password)
        return try await store.addWallet(name: "Published vector", source: .mnemonic(
            words: Array(repeating: "abandon", count: 11) + ["about"], options: .standard
        )).id
    }

    func count(_ part: String) -> Int { state.value.requests.filter { $0.contains(part) }.count }

    /// What a signed or quoted message asks the wallet to do.
    struct Order { var bodyBits = 0, bodyRefs = 0; let to: String; let value: UInt64; let bounce: Bool; let comment: String?; let jetton: (units: String, recipient: String, response: String, forward: String)? }

    static func order(_ boc: Data) throws -> Order {
        let message = try Message.loadFrom(slice: TonTransferTransactionBuilder.parseBoundedBoc(boc, maximumBytes: 65536).beginParse())
        let body = try message.body.beginParse()
        _ = try body.loadBytes(64); try body.skip(32 * 3); _ = try body.loadUint(bits: 16)
        let inner = try MessageRelaxed.loadFrom(slice: body.loadRef().beginParse())
        guard case let .internalInfo(info) = inner.info else { throw URLError(.cannotParseResponse) }
        let slice = try inner.body.beginParse(), bits = slice.remainingBits, refs = slice.remainingRefs
        func text(_ slice: Slice) throws -> String? {
            guard slice.remainingBits >= 32 else { return nil }
            XCTAssertEqual(try slice.loadUint(bits: 32), 0)
            return try slice.loadSnakeString()
        }
        var jetton: (String, String, String, String)?
        var comment: String?
        if slice.remainingBits >= 32, try slice.preloadUint(bits: 32) == 0x0F8A_7EA5 {
            _ = try slice.loadUint(bits: 32); XCTAssertEqual(try slice.loadUint(bits: 64), 0)
            let units = try slice.loadCoins().rawValue.description
            let to: TonSwift.Address = try slice.loadType(), response: TonSwift.Address = try slice.loadType()
            XCTAssertEqual(try slice.loadBit(), 0)
            jetton = try (units, to.toRaw(), response.toRaw(), slice.loadCoins().rawValue.description)
            if try slice.loadBit() == 1 { comment = try text(slice.loadRef().beginParse()) }
        } else { comment = try text(slice) }
        return Order(bodyBits: bits, bodyRefs: refs, to: info.dest.toRaw(), value: UInt64(info.value.coins.rawValue), bounce: info.bounce, comment: comment, jetton: jetton)
    }

    // MARK: Answers

    private static func answer(_ request: URLRequest, _ state: Locked<State>) throws -> Any {
        let url = try XCTUnwrap(request.url), path = url.path, now = state.value
        let line = (url.host ?? "") + path + (url.query.map { "?" + $0 } ?? "")
        state.mutate { $0.requests.append(line) }
        func status(_ code: Int) -> EngineStubURLProtocol.Response { .init(status: code, body: ["error": "refused"]) }
        if url.host == "ti.soramitsu.io" { return indexed(path, now) ?? status(404) }
        guard url.host == "tonapi.io" else { throw URLError(.unsupportedURL) }
        if now.tonapiIsDown { throw URLError(.cannotConnectToHost) }
        if let key = now.refusals.keys.first(where: { path.hasPrefix($0) && now.refusals[$0]?.isEmpty == false }) {
            var code = 429
            state.mutate { code = $0.refusals[key]?.removeFirst() ?? 429 }
            return status(code)
        }
        let parts = path.split(separator: "/").map(String.init)
        switch (parts.dropFirst().first, parts.last) {
        case ("accounts", "jettons"):
            return try ["balances": now.jettons.compactMap { master, jetton in jetton.held[parts[2]].map { row(parts[2], master, jetton, $0, now) } }]
        case ("accounts", "events"): return ["events": page(now.events, url), "next_from": 0] as [String: Any]
        case let ("accounts", last?) where parts.count == 5:
            guard let jetton = now.jettons[last], let units = jetton.held[parts[2]] else { return status(404) }
            return row(parts[2], last, jetton, units, now)
        case ("accounts", _):
            let account = now.accounts[parts[2]] ?? Account(status: "nonexist", interfaces: [])
            return ["address": parts[2], "balance": account.balance, "status": account.status, "interfaces": account.interfaces,
                    "memo_required": account.needsMemo, "is_scam": account.isScam] as [String: Any]
        case ("wallet", "seqno"): return ["seqno": now.sequence]
        case ("blockchain", "get_wallet_address"):
            let owner = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "args" }?.value)
            let cell = try Builder().store(TonSwift.Address.parse(raw: now.walletOverride ?? holder(owner, parts[3]))).endCell(), bytes = try cell.toBoc()
            return ["success": true, "exit_code": 0, "stack": [["type": "cell", "cell": bytes.map { String(format: "%02x", $0) }.joined()]]] as [String: Any]
        case ("traces", "emulate"), ("blockchain", "message"):
            let boc = try XCTUnwrap(Data(base64Encoded: XCTUnwrap(EngineStubURLProtocol.body(request)["boc"] as? String)))
            if parts.last == "message" {
                state.mutate { $0.sent.append(boc) }
                return [String: String]()
            }
            XCTAssertEqual(url.query, "ignore_signature_check=true")
            state.mutate { $0.quoted.append(boc) }
            return try trace(boc, hash: String(repeating: "0", count: 64), emulated: true, now)
        case let ("traces", hash?):
            guard now.landed, let boc = now.sent.first(where: { (try? messageHash($0)) == hash }) else { return status(404) }
            return try trace(boc, hash: hash, emulated: false, now)
        default: return status(404)
        }
    }

    static func messageHash(_ boc: Data) throws -> String { try TonTransferTransactionBuilder.parseBoundedBoc(boc, maximumBytes: 65536).hash().tonHexString }

    private static func page(_ events: [[String: Any]], _ url: URL) -> [[String: Any]] {
        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func number(_ name: String) -> Int? { query.first { $0.name == name }?.value.flatMap(Int.init) }
        return Array(events.filter { ($0["lt"] as? Int ?? 0) < number("before_lt") ?? .max }.prefix(number("limit") ?? 0))
    }

    private static func row(_ owner: String, _ master: String, _ jetton: Jetton, _ units: String, _ now: State) -> [String: Any] {
        var token: [String: Any] = ["address": master, "name": jetton.name, "symbol": jetton.symbol, "decimals": jetton.decimals, "image": "https://example.com/a.png", "score": 0]
        token["verification"] = jetton.verification
        return ["balance": units, "wallet_address": ["address": holder(owner, master), "is_scam": false, "is_wallet": false] as [String: Any], "jetton": token]
    }

    private static func indexed(_ path: String, _ now: State) -> Any? {
        guard let info = now.indexer else { return nil }
        if path == "/api/indexer/v1/service-info" { return info }
        let parts = path.split(separator: "/").map(String.init)
        guard parts.count == 6, parts[3] == "accounts", parts[5] == "balance" else { return nil }
        let jettons = now.jettons.compactMap { master, jetton in
            jetton.held[parts[4]].map { ["master": friendly(master, bounceable: true), "wallet": friendly(holder(parts[4], master), bounceable: true),
                                         "balance": $0, "decimals": jetton.decimals, "symbol": jetton.symbol, "name": jetton.name] as [String: Any] }
        }
        return ["ton": ["balance": now.indexerBalance ?? String(now.accounts[parts[4]]?.balance ?? 0)], "jettons": jettons, "jettons_complete": now.indexerIsComplete,
                "confirmed": true, "updated_at": 1_798_700_000, "network": now.indexerNetwork] as [String: Any]
    }

    /// What the network does with a message, in the form of a TonAPI trace.
    private static func trace(_ boc: Data, hash: String, emulated: Bool, _ now: State) throws -> [String: Any] {
        let order = try order(boc)
        func message(_ from: String?, _ to: String, _ value: UInt64, op: String? = nil, body: [String: Any]? = nil, bounce: Bool = false, bounced: Bool = false) -> [String: Any] {
            var row: [String: Any] = ["hash": from == nil ? hash : String(repeating: "b", count: 64), "msg_type": from == nil ? "ext_in_msg" : "int_msg",
                                      "destination": ["address": to], "value": value, "bounce": bounce, "bounced": bounced, "fwd_fee": 100]
            if let from { row["source"] = ["address": from] }
            row["op_code"] = op
            row["decoded_body"] = body
            return row
        }
        func node(_ account: String, _ input: [String: Any], fees: UInt64, success: Bool = true, _ children: [[String: Any]] = []) -> [String: Any] {
            ["transaction": ["account": ["address": account], "hash": String(repeating: "c", count: 64), "utime": 1_798_700_000, "lt": 7, "success": success,
                             "aborted": !success, "destroyed": false, "total_fees": fees, "in_msg": input, "out_msgs": [[String: Any]]()] as [String: Any],
             "emulated": emulated, "children": children]
        }
        let first: [String: Any]
        if let jetton = order.jetton {
            let master = try XCTUnwrap(now.jettons.keys.first { holder(owner, $0) == order.to })
            let mine = order.to, theirs = holder(jetton.recipient, master)
            let ask = message(owner, mine, order.value, op: "0x0f8a7ea5", body: ["query_id": 0, "amount": jetton.units, "destination": jetton.recipient,
                                                                               "forward_payload": ["is_right": false]], bounce: order.bounce)
            if now.outcome == .refusedBySender {
                first = node(mine, ask, fees: 1000, success: false, [node(owner, message(mine, owner, order.value - 1100, op: "0xffffffff", bounced: true), fees: 50)])
            } else if now.outcome == .refusedByRecipient {
                let credit = message(mine, theirs, order.value - 1100, op: "0x178d4519", body: ["amount": jetton.units], bounce: true)
                first = node(mine, ask, fees: 1000, [node(theirs, credit, fees: 1000, success: false)])
            } else {
                let credit = message(mine, theirs, order.value - 1100, op: "0x178d4519", body: ["amount": jetton.units, "from": owner], bounce: true)
                let notice = node(jetton.recipient, message(theirs, jetton.recipient, 1, op: "0x7362d09c", body: ["amount": jetton.units, "sender": owner]), fees: 0)
                let rest = node(owner, message(theirs, owner, order.value - 2_000_000, op: "0xd53276db", body: ["query_id": 0]), fees: 60)
                first = node(mine, ask, fees: 1000, [node(theirs, credit, fees: 900, now.outcome == .noNotice ? [rest] : [notice, rest])])
            }
        } else {
            first = node(order.to, message(owner, order.to, order.value, op: order.comment == nil ? nil : "0x00000000",
                                           body: order.comment.map { ["text": $0] }, bounce: order.bounce), fees: 0)
        }
        return node(owner, message(nil, owner, 0, op: "0x614025a5", body: ["seqno": now.sequence]), fees: now.fee, [first])
    }
}

private extension Sequence where Element == UInt8 {
    var sha256Hex: String { Data(self).sha256().tonHexString }
}
