import CryptoKit
import Foundation
import WalletCore
import XCTest
@testable import WalletEngine

/// A small Solana ledger behind the app's nodes and the two listing services. Every
/// host answers from the same accounts, and each can be told to fail in its own way.
final class SolanaLedgerStub {
    static let main = "api.mainnet-beta.solana.com", public2 = "solana-rpc.publicnode.com"
    static let molt = "moltnode.ag", jupiter = "api.jup.ag"
    static let owner = "HAgk14JpMQLgt6rVgv7cBQFJWFto5Dqxi472uT3DKpqk"
    static let usdc = "EPjFWdd5AufqSSqeM2qN1xzybapC8G4wEGGkZwyTDt1v"

    struct Account {
        var program: String
        var data: Data
        var lamports: UInt64 = 2_039_280
        var executable = false
    }

    enum Fault {
        case down
        case status(Int, headers: [String: String])
        case error(Int, String)
    }

    struct Call: Equatable { let host, method: String }

    struct State {
        var accounts: [String: Account] = [:]
        /// Keyed by host, or by host and method ("host getTokenAccountsByOwner").
        var faults: [String: Fault] = [:]
        var calls: [Call] = []
        /// A host that gives so many answers, then refuses for a second, by host.
        var allowance: [String: Int] = [:]
        var given: [String: Int] = [:]
        var resumes: [String: Date] = [:]
        var refusals = 0
        /// How many accounts each getMultipleAccounts asked for.
        var reads: [(host: String, count: Int)] = []
        var slot = 1000
        /// Overrides the list a host gives, by host.
        var lists: [String: [(account: String, program: String)]] = [:]
        var blockhash = "3ARMH9zfVCnU2TKiphU4xcEyWdA45fc1sjKEtYMdf3gr"
        var epoch = 700
        var simulationError: Any = NSNull()
        var simulated: [Data] = []
        var sent: [Data] = []
        var rentRequests: [Int] = []
        var statusError: Any = NSNull()
        /// Newest first, by account.
        var history: [String: [(signature: String, slot: Int)]] = [:]
        var transactions: [String: [String: Any]] = [:]
    }

    let state = Locked(State())
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let clock = Locked(Date(timeIntervalSince1970: 1_798_700_000))
    let store: EngineStore
    let session: URLSession

    init() {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [EngineStubURLProtocol.self]
        session = URLSession(configuration: config)
        store = EngineStore(configuration: .init(storageDirectory: directory, keychainService: directory.lastPathComponent, urlSession: session),
                            clock: { [clock] in clock.value })
        state.mutate { $0.accounts[Self.owner] = Account(program: SolanaPrograms.system, data: Data(), lamports: 1_000_000_000) }
        addMint(Self.usdc, decimals: 6)
        addMint("Es9vMFrzaCERmJfrF4H2FYD4KCoNkY11McCe8BenwNYB", decimals: 6)
        EngineStubURLProtocol.install { [state] request in try Self.answer(request, state) }
    }

    func network() -> NetworkServices {
        NetworkServices(store: store, session: session, tracking: .init(evmDeadline: 2, substrateDeadline: 2, firstDelay: 0.01, maximumDelay: 0.03))
    }

    static func key(_ byte: UInt8) -> String { SolanaWire.base58(Data(repeating: byte, count: 32)) }

    static func record(_ kind: SolanaExtensions.Kind, _ value: Data = Data()) -> Data { record(kind.rawValue, value) }

    static func record(_ tag: UInt16, _ value: Data) -> Data {
        withUnsafeBytes(of: tag.littleEndian) { Data($0) } + withUnsafeBytes(of: UInt16(value.count).littleEndian) { Data($0) } + value
    }

    static func text(_ value: String) -> Data { withUnsafeBytes(of: UInt32(value.utf8.count).littleEndian) { Data($0) } + Data(value.utf8) }

    static func metadata(mint: String, name: String, symbol: String) -> Data {
        record(.tokenMetadata, Data(count: 32) + SolanaWire.decode(mint)! + text(name) + text(symbol) + text("https://example.invalid/token.json") + Data(count: 4))
    }

    static func fee(older: (UInt16, UInt64), newer: (UInt16, UInt64), epoch: UInt64) -> Data {
        func entry(_ epoch: UInt64, _ fee: (UInt16, UInt64)) -> Data {
            withUnsafeBytes(of: epoch.littleEndian) { Data($0) } + withUnsafeBytes(of: fee.1.littleEndian) { Data($0) } +
                withUnsafeBytes(of: fee.0.littleEndian) { Data($0) }
        }
        return record(.transferFeeConfig, Data(count: 72) + entry(0, older) + entry(epoch, newer))
    }

    static func mintData(decimals: UInt8, supply: UInt64 = 1_000_000_000_000, extensions: [Data] = []) -> Data {
        var data = Data(count: 82)
        data.replaceSubrange(36..<44, with: withUnsafeBytes(of: supply.littleEndian) { Data($0) })
        data[44] = decimals
        data[45] = 1
        guard !extensions.isEmpty else { return data }
        return data + Data(count: 83) + [1] + extensions.reduce(Data(), +)
    }

    static func accountData(mint: String, owner: String, units: UInt64, state: UInt8 = 1, extensions: [Data] = [], isNative: Bool = false) -> Data {
        var data = SolanaWire.decode(mint)! + SolanaWire.decode(owner)! + Data(count: 101)
        data.replaceSubrange(64..<72, with: withUnsafeBytes(of: units.littleEndian) { Data($0) })
        data[108] = state
        if isNative { data[109] = 1 }
        return extensions.isEmpty ? data : data + [2] + extensions.reduce(Data(), +)
    }

    func addMint(_ mint: String, decimals: UInt8, program: String = SolanaPrograms.token, supply: UInt64 = 1_000_000_000_000, extensions: [Data] = []) {
        state.mutate { $0.accounts[mint] = Account(program: program, data: Self.mintData(decimals: decimals, supply: supply, extensions: extensions)) }
    }

    @discardableResult
    func addTokens(_ mint: String, _ units: UInt64, at address: String? = nil, owner: String = SolanaLedgerStub.owner,
                   program: String = SolanaPrograms.token, state status: UInt8 = 1, extensions: [Data] = []) throws -> String {
        let account = try address ?? SolanaSwapPlan.associated(owner, mint: mint, token: program)
        state.mutate {
            $0.accounts[account] = Account(program: program, data: Self.accountData(mint: mint, owner: owner, units: units, state: status,
                                                                                    extensions: extensions, isNative: SolanaHolding.wrappedSOL.contains(mint)))
        }
        return account
    }

    func addName(_ mint: String, name: String, symbol: String) throws {
        func padded(_ value: String, _ count: Int) -> Data { Data(value.utf8) + Data(count: count - value.utf8.count) }
        func field(_ data: Data) -> Data { withUnsafeBytes(of: UInt32(data.count).littleEndian) { Data($0) } + data }
        let data = Data([4]) + Data(count: 32) + SolanaWire.decode(mint)! + field(padded(name, 32)) + field(padded(symbol, 10)) + field(Data(count: 200))
        let address = try SolanaMetadata.address(of: mint)
        state.mutate { $0.accounts[address] = Account(program: SolanaMetadata.program, data: data) }
    }

    func calls(_ host: String, _ method: String) -> Int { state.value.calls.filter { $0 == Call(host: host, method: method) }.count }

    func refuseEveryListing() {
        state.mutate {
            for host in [Self.main, Self.public2, Self.molt] { $0.faults[host + " getTokenAccountsByOwner"] = .status(403, headers: [:]) }
            $0.faults[Self.jupiter] = .down
        }
    }

    // swiftlint:disable:next cyclomatic_complexity function_body_length
    private static func answer(_ request: URLRequest, _ state: Locked<State>) throws -> Any {
        let url = try XCTUnwrap(request.url), host = try XCTUnwrap(url.host)
        let body = host == jupiter ? [:] : try EngineStubURLProtocol.body(request)
        let method = body["method"] as? String ?? "holdings"
        state.mutate { $0.calls.append(Call(host: host, method: method)) }
        var isRefused = false
        state.mutate {
            guard let allowance = $0.allowance[host] else { return }
            if ($0.resumes[host] ?? .distantPast) > Date() { isRefused = true } else if $0.given[host, default: 0] == allowance {
                ($0.given[host], $0.resumes[host], isRefused) = (0, Date().addingTimeInterval(1), true)
            } else { $0.given[host, default: 0] += 1 }
            if isRefused { $0.refusals += 1 }
        }
        if isRefused {
            return EngineStubURLProtocol.Response(status: 429, body: ["jsonrpc": "2.0", "error": ["code": -32005, "message": "Rate limit exceeded."]],
                                                  headers: ["Retry-After": "1"])
        }
        let now = state.value
        switch now.faults[host + " " + method] ?? now.faults[host] {
        case .down?: throw URLError(.cannotConnectToHost)
        case let .status(status, headers)?:
            return EngineStubURLProtocol.Response(status: status, body: ["error": ["code": -32602, "message": "Request blocked"]], headers: headers)
        case let .error(code, message)?: return ["jsonrpc": "2.0", "id": 1, "error": ["code": code, "message": message]] as [String: Any]
        case nil: break
        }
        func held(by owner: String, program: String? = nil, mint: String? = nil) -> [(account: String, program: String)] {
            if let list = now.lists[host] { return list.filter { program == nil || $0.program == program } }
            return now.accounts.filter { _, account in
                SolanaPrograms.isToken(account.program) && account.data.count >= 165 && (account.data.count == 165 || account.data[165] == 2) &&
                    SolanaWire.base58(account.data.subdata(in: 32..<64)) == owner && (program == nil || account.program == program) &&
                    (mint == nil || SolanaWire.base58(account.data.subdata(in: 0..<32)) == mint)
            }.map { ($0.key, $0.value.program) }.sorted { $0.0 < $1.0 }
        }
        if host == jupiter {
            var tokens: [String: [[String: Any]]] = [:]
            for (account, program) in held(by: url.lastPathComponent) { tokens["mint" + account] = [["account": account, "programId": program]] }
            return ["amount": "0", "tokens": tokens] as [String: Any]
        }
        let params = body["params"] as? [Any] ?? []
        func value(_ value: Any) -> [String: Any] { ["context": ["slot": now.slot], "value": value] }
        func row(_ key: String, _ slice: [String: Int]?) -> Any {
            guard let account = now.accounts[key] else { return NSNull() }
            let data = slice.map { account.data.dropFirst($0["offset"]!).prefix($0["length"]!) } ?? account.data[...]
            return ["owner": account.program, "executable": account.executable, "space": account.data.count, "lamports": account.lamports,
                    "data": [Data(data).base64EncodedString(), "base64"]] as [String: Any]
        }
        let slice = (params.last as? [String: Any])?["dataSlice"] as? [String: Int]
        let result: Any
        switch method {
        case "getGenesisHash": result = NetworkServices.solanaMainnetGenesis
        case "getAccountInfo": result = value(row(try XCTUnwrap(params.first as? String), slice))
        case "getMultipleAccounts":
            let keys = try XCTUnwrap(params.first as? [String])
            state.mutate { $0.reads.append((host, keys.count)) }
            XCTAssertLessThanOrEqual(keys.count, 100)
            // The answer of the real node on 2026-12-31.
            if host == public2, keys.count > 10 {
                return EngineStubURLProtocol.Response(status: 403, body: ["jsonrpc": "2.0", "id": 1, "error": [
                    "code": -32602, "message": "A maximum of 10 accounts is allowed. No limit on a dedicated node: https://www.allnodes.com/sol/host/full-node"
                ] as [String: Any]] as [String: Any])
            }
            result = value(keys.map { row($0, slice) })
        case "getTokenAccountsByOwner":
            let filter = try XCTUnwrap(params[1] as? [String: String])
            result = value(held(by: try XCTUnwrap(params.first as? String), program: filter["programId"], mint: filter["mint"]).map {
                ["pubkey": $0.account, "account": ["owner": $0.program]] as [String: Any]
            })
        case "getLatestBlockhash": result = value(["blockhash": now.blockhash, "lastValidBlockHeight": now.slot + 150] as [String: Any])
        case "getFeeForMessage": result = value(5000)
        case "getEpochInfo": result = ["blockHeight": now.slot, "absoluteSlot": now.slot + 1, "epoch": now.epoch]
        case "getMinimumBalanceForRentExemption":
            let size = try XCTUnwrap(params.first as? Int)
            state.mutate { $0.rentRequests.append(size) }
            result = (size + 128) * 6960
        case "simulateTransaction":
            let options = try XCTUnwrap(params.last as? [String: Any])
            XCTAssertEqual(options["sigVerify"] as? Bool, false)
            XCTAssertEqual(options["encoding"] as? String, "base64")
            state.mutate { $0.simulated.append(Data(base64Encoded: params.first as? String ?? "") ?? Data()) }
            result = value(["err": now.simulationError, "logs": []] as [String: Any])
        case "sendTransaction":
            let wire = try XCTUnwrap(Data(base64Encoded: XCTUnwrap(params.first as? String)))
            state.mutate { $0.sent.append(wire) }
            result = SolanaWire.base58(wire.subdata(in: 1..<65))
        case "getSignatureStatuses":
            result = value([["slot": now.slot, "confirmationStatus": "finalized", "err": now.statusError] as [String: Any]])
        case "getFirstAvailableBlock": result = 1
        case "getSignaturesForAddress":
            let all = now.history[try XCTUnwrap(params.first as? String)] ?? [], options = try XCTUnwrap(params.last as? [String: Any])
            let start = (options["before"] as? String).map { before in (all.firstIndex { $0.signature == before } ?? -1) + 1 } ?? 0
            result = all.dropFirst(start).prefix(options["limit"] as? Int ?? 1).map { ["signature": $0.signature, "slot": $0.slot] as [String: Any] }
        case "getTransaction": result = try XCTUnwrap(now.transactions[XCTUnwrap(params.first as? String)])
        default: throw URLError(.unsupportedURL)
        }
        return ["jsonrpc": "2.0", "id": 1, "result": result] as [String: Any]
    }
}
