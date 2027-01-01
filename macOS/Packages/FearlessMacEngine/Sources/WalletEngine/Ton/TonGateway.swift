import Foundation
import WalletCore

/// Every request to a TON service. Without a key TonAPI answers about ten requests in
/// a row and then refuses some for several seconds (HTTP 429 without Retry-After).
actor TonGateway {
    static let pauses: [Duration] = [.seconds(2), .seconds(4), .seconds(8)]
    static let maximumBytes = 4 * 1024 * 1024

    private var running: [String: Task<Data?, Error>] = [:]
    private var kept: [String: (data: Data, at: ContinuousClock.Instant)] = [:]
    /// Part of every key, so that nothing read before a payment landed answers after it.
    private var round = 0
    /// Whether TI proved to serve TON mainnet, and how long that answer is believed.
    private var indexer: (servesMainnet: Bool, expires: ContinuousClock.Instant)?

    /// Identical requests that overlap share one answer, and `maxAge` accepts an earlier one.
    /// Nil when the service says that it does not know the resource.
    func read(_ request: URLRequest, session: URLSession, pauses: [Duration], maxAge: Duration = .zero) async throws -> Data? {
        let key = [String(round), request.url?.absoluteString, request.httpBody?.base64EncodedString()].compactMap { $0 }.joined(separator: " ")
        kept = kept.filter { $0.value.at.advanced(by: .seconds(60)) > .now }
        if let old = kept[key], old.at.advanced(by: maxAge) > .now { return old.data }
        if let task = running[key] { return try await task.value }
        let task = Task { try await Self.load(request, session: session, pauses: pauses) }
        running[key] = task
        defer { running[key] = nil }
        let data = try await task.value
        if let data, request.httpBody == nil, data.count <= 65536 { kept[key] = (data, .now) }
        return data
    }

    /// A payment of this wallet landed: its balance and its next number are not what they were.
    func forget() { round += 1 }

    static func load(_ request: URLRequest, session: URLSession, pauses: [Duration], isWrite: Bool = false) async throws -> Data? {
        var waits = pauses[...]
        while true {
            let (bytes, response) = try await session.bytes(for: request, delegate: NoRedirect())
            guard let http = response as? HTTPURLResponse, response.url == request.url else {
                throw WalletError.network("The TON service sent an unexpected answer.")
            }
            let status = http.statusCode
            // A refused message was not accepted. After another failure it might have been, so it is not sent again.
            if status == 429 || (!isWrite && (502...504).contains(status)), let pause = waits.popFirst() {
                let asked = http.value(forHTTPHeaderField: "Retry-After").flatMap(Int.init) ?? 0
                try await Task.sleep(for: max(pause, .seconds(min(max(asked, 0), 15))))
                continue
            }
            if status == 404, !isWrite { return nil }
            guard status != 429 else { throw WalletError.network("The TON service is busy. Try again in a moment.") }
            guard (200..<300).contains(status) else { throw WalletError.network("TonAPI could not process the TON transaction.") }
            guard response.expectedContentLength <= maximumBytes else { throw WalletError.network("The TON service sent too much data.") }
            var data = Data()
            for try await byte in bytes {
                guard data.count < maximumBytes else { throw WalletError.network("The TON service sent too much data.") }
                data.append(byte)
            }
            return data
        }
    }

    /// Asks TI at most every ten minutes what it serves.
    func indexerServesMainnet(session: URLSession) async -> Bool {
        if let indexer, indexer.expires > .now { return indexer.servesMainnet }
        let info = try? await read(TonIndexer.request("service-info"), session: session, pauses: [])
        let serves = info.flatMap { try? JSONDecoder().decode(TonIndexer.ServiceInfo.self, from: $0) }?.servesMainnet == true
        indexer = (serves, .now.advanced(by: .seconds(600)))
        return serves
    }

    /// TI failed or answered for something else. Leave it alone for a while.
    func distrustIndexer() { indexer = (false, .now.advanced(by: .seconds(600))) }
}

/// TI (ti.soramitsu.io) is the TON service that Fearless intends to use. It is read only while its
/// service-info names TON mainnet, and every answer has to name mainnet again. Otherwise tonapi.io
/// is used. TI is read-only and does not run test transactions, so payments always go through tonapi.io.
enum TonIndexer {
    static let base = "https://ti.soramitsu.io"

    struct ServiceInfo: Decodable {
        let schemaVersion: Int
        let serviceId, ecosystem, chainId, network, publicBaseUrl: String
        let readOnly: Bool
        let capabilities: [String]

        var servesMainnet: Bool {
            schemaVersion == 1 && serviceId == "ti.soramitsu.io" && ecosystem == "ton" && chainId == "ton:mainnet" &&
                network == "mainnet" && publicBaseUrl == TonIndexer.base && readOnly && capabilities.contains("account-balance")
        }
    }

    struct Balance: Decodable {
        struct Native: Decodable { let balance: String }
        struct Jetton: Decodable {
            let master, wallet, balance: String
            let decimals: Int?
            let symbol, name: String?
        }
        let ton: Native
        let jettons: [Jetton]
        let network: String
        /// Absent or false while TI lists only the jettons that it indexes.
        let jettons_complete: Bool?
    }

    static func request(_ path: String) -> URLRequest {
        var request = URLRequest(url: URL(string: base + "/api/indexer/v1/" + path) ?? URL(fileURLWithPath: "/"),
                                 cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 8)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        return request
    }
}

extension TonNode {
    /// The account as TI reports it, or nil when TI cannot be used for it now.
    func indexed(_ raw: String) async -> TonIndexer.Balance? {
        guard network == .mainnet, await gateway.indexerServesMainnet(session: session) else { return nil }
        guard let data = try? await gateway.read(TonIndexer.request("accounts/" + raw + "/balance"), session: session, pauses: []),
              let answer = try? JSONDecoder().decode(TonIndexer.Balance.self, from: data), answer.network == "mainnet" else {
            await gateway.distrustIndexer()
            return nil
        }
        return answer
    }
}
