import Foundation
import os
import WalletCore

/// Which indexer to ask first. One that did not answer is asked last for a while, so that a
/// service that hangs does not cost its time limit again on each of a wallet's addresses.
/// One that asked for fewer requests is left alone until its pause is over.
final class BitcoinIndexerOrder: Sendable {
    static let rest: Duration = .seconds(120)
    /// For a service that names no time. On 2026-12-31 mempool.space gave about 21 answers, refused, and
    /// after being asked again soon it refused everything for minutes. So a read does not wait for it.
    static let pause = rest

    private struct State {
        var failed: ContinuousClock.Instant?
        var refused: ContinuousClock.Instant?
        var pause = BitcoinIndexerOrder.pause
    }

    private let states = OSAllocatedUnfairLock(initialState: [URL: State]())

    /// The services in their usual order, then those that asked for a pause, then those that failed.
    func endpoints(at now: ContinuousClock.Instant = .now) -> [URL] {
        let states = self.states.withLock { $0 }
        func isRecent(_ time: ContinuousClock.Instant?) -> Bool { time.map { $0.advanced(by: Self.rest) > now } ?? false }
        let all = BitcoinIndexerNetwork.mainnet.baseURLs
        let failed = all.filter { isRecent(states[$0]?.failed) }
        let limited = all.filter { !failed.contains($0) && isRecent(states[$0]?.refused) }
        return all.filter { !failed.contains($0) && !limited.contains($0) } + limited + failed
    }

    func failed(_ endpoint: URL, at now: ContinuousClock.Instant = .now) {
        states.withLock { $0[endpoint, default: State()].failed = now }
    }

    func answered(_ endpoint: URL) {
        states.withLock { $0[endpoint]?.failed = nil }
    }

    /// The service works and asks for fewer requests.
    func refused(_ endpoint: URL, pause: Duration?, at now: ContinuousClock.Instant = .now) {
        states.withLock { $0[endpoint] = State(refused: now, pause: pause ?? Self.pause) }
    }

    /// When a service that asked for a pause may be asked again. Nil if it may be asked now.
    func pausedUntil(_ endpoint: URL, at now: ContinuousClock.Instant = .now) -> ContinuousClock.Instant? {
        resumption(endpoint, pauses: 1, at: now)
    }

    /// When to repeat a request that failed. A service that refuses also drops what was already on its
    /// way, and may need longer than it said. So a failure soon after a refusal counts as part of it.
    func repeats(_ endpoint: URL, at now: ContinuousClock.Instant = .now) -> ContinuousClock.Instant? {
        resumption(endpoint, pauses: 1, at: now) ?? resumption(endpoint, pauses: 2, at: now)
    }

    private func resumption(_ endpoint: URL, pauses: Int, at now: ContinuousClock.Instant) -> ContinuousClock.Instant? {
        guard let state = states.withLock({ $0[endpoint] }), let refused = state.refused else { return nil }
        let time = refused.advanced(by: state.pause * pauses)
        return time > now ? time : nil
    }
}

/// Esplora requests use only public addresses, outpoints and signed transactions.
struct BitcoinIndexer: Sendable {
    let session: URLSession
    let order = BitcoinIndexerOrder()

    func address(_ address: String) async throws -> BitcoinEsploraAddress {
        try await json { try BitcoinIndexerRoutes.addressURL(address: address, baseURL: $0) }
    }

    func unspent(_ address: String) async throws -> [BitcoinEsploraUtxo] {
        try await json { try BitcoinIndexerRoutes.utxosURL(address: address, baseURL: $0) }
    }

    func transactions(_ address: String, after: String?, mempool: Bool) async throws -> [BitcoinEsploraTransaction] {
        try await json {
            if after == nil, !mempool {
                let all = try BitcoinIndexerRoutes.transactionsURL(address: address, baseURL: $0)
                return all.appending(path: "chain")
            }
            return try BitcoinIndexerRoutes.transactionsURL(
                address: address, baseURL: $0, lastSeenTxid: after, mempool: mempool
            )
        }
    }

    func transaction(_ txid: String, patience: Duration = Self.patience) async throws -> BitcoinEsploraTransaction? {
        do {
            let transaction: BitcoinEsploraTransaction = try await json(patience: patience) {
                try BitcoinIndexerRoutes.transactionURL(txid: txid, baseURL: $0)
            }
            guard try BitcoinIndexerRoutes.normalizeTxid(transaction.txid) == txid else {
                throw WalletError.network("Bitcoin indexer returned a different transaction.")
            }
            return transaction
        } catch HTTPFailure.notFound {
            return nil
        }
    }

    /// Nil when every indexer answered that it does not know the output.
    func outspend(_ outpoint: BitcoinOutpoint) async throws -> BitcoinEsploraOutspend? {
        do { return try await json { try BitcoinIndexerRoutes.outspendURL(txid: outpoint.txid, vout: outpoint.vout, baseURL: $0) } }
        catch HTTPFailure.notFound { return nil }
    }

    func tipHeight() async throws -> Int64 {
        try await get { baseURL in
            guard let url = URL(string: baseURL) else { throw BitcoinIndexerRouteError.invalidBaseURL }
            return url.appending(path: "blocks/tip/height")
        } decode: { data in
            let text = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            guard let height = Int64(text), (0 ... Int64(UInt32.max)).contains(height) else {
                throw WalletError.network("Bitcoin indexer reported an invalid chain height.")
            }
            return height
        }
    }

    func medianBlockTime(_ hash: String, height: Int64) async throws -> Int64 {
        struct Block: Decodable {
            let id: String
            let height: Int64
            let mediantime: Int64
        }
        let hash = try BitcoinIndexerRoutes.normalizeTxid(hash)
        let block: Block = try await json { baseURL in
            guard let url = URL(string: baseURL) else { throw BitcoinIndexerRouteError.invalidBaseURL }
            return url.appending(path: "block").appending(path: hash)
        }
        guard block.id == hash, block.height == height,
              block.mediantime > 0, block.mediantime <= Int64(UInt32.max) else {
            throw WalletError.network("Bitcoin indexer reported an invalid block.")
        }
        return block.mediantime
    }

    func feeRate() async throws -> Double {
        let estimates: [String: Double] = try await json { try BitcoinIndexerRoutes.feeEstimatesURL(baseURL: $0) }
        let valid = estimates.compactMap { entry -> (Int, Double)? in
            guard let blocks = Int(entry.key), blocks > 0, entry.value.isFinite, entry.value > 0 else { return nil }
            return (blocks, entry.value)
        }.sorted { $0.0 < $1.0 }
        guard let rate = (valid.first { $0.0 >= 2 } ?? valid.last)?.1,
              rate <= BitcoinUtxoSelector.maxFeeRateSatPerVbyte else {
            throw WalletError.network("Bitcoin fee estimates are unavailable.")
        }
        return min(max(rate, 1), 1_000)
    }

    /// Retrying sends only the same signed bytes, so both endpoints see one transaction ID.
    /// A lost reply or rejection at one endpoint leaves the outcome unknown. Only a clear
    /// refusal by every endpoint proves that none accepted the payment.
    func broadcast(_ hex: String, txid: String) async throws {
        let body = try BitcoinIndexerRoutes.normalizeBroadcastTransactionBody(hex)
        let endpoints = order.endpoints()
        var refusals: [String] = []
        for endpoint in endpoints {
            let url = try BitcoinIndexerRoutes.broadcastTransactionURL(baseURL: endpoint.absoluteString)
            var request = URLRequest(url: url, timeoutInterval: 12)
            request.httpMethod = "POST"
            request.setValue("text/plain", forHTTPHeaderField: "Content-Type")
            request.httpBody = Data(body.utf8)
            do {
                // A redirect would post the payment to a server nobody chose.
                let (bytes, response) = try await session.data(for: request, delegate: NoRedirect())
                let text = String(decoding: bytes.prefix(240), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
                guard let http = response as? HTTPURLResponse else { continue }
                if (200 ..< 300).contains(http.statusCode), text.lowercased() == txid { return }
                if SubmissionRefusal.bitcoin(status: http.statusCode, body: text) == .refused { refusals.append(text) }
            } catch {
                try Task.checkCancellation()
            }
        }
        // The user is waiting to hear what became of the payment, so this one look does not wait for a pause.
        if (try? await transaction(txid, patience: .zero)) != nil { return }
        if refusals.count == endpoints.count, let reason = refusals.first { throw WalletError.transferRejected(reason) }
        throw WalletError.network("Bitcoin submission status is unknown. Check Activity before sending again.")
    }

    private enum HTTPFailure: Error { case notFound, unavailable, limited(Duration?) }

    /// How long one read waits for a service that names the time of its pause. Without that, or if the
    /// pause is longer, the read fails at once and what was shown before stays.
    static let patience: Duration = .seconds(60)

    private func json<Value: Decodable>(patience: Duration = Self.patience, _ route: (String) throws -> URL) async throws -> Value {
        try await get(patience: patience, route) { try JSONDecoder().decode(Value.self, from: $0) }
    }

    private func get<Value>(patience: Duration = Self.patience, _ route: (String) throws -> URL, decode: (Data) throws -> Value) async throws -> Value {
        let limit = ContinuousClock.now.advanced(by: patience)
        while true {
            let endpoints = order.endpoints()
            var missing = 0
            var resumes: [ContinuousClock.Instant] = []
            for endpoint in endpoints {
                try Task.checkCancellation()
                if let time = order.pausedUntil(endpoint) {
                    resumes.append(time)
                    continue
                }
                let url = try route(endpoint.absoluteString)
                do {
                    let bytes = try await response(URLRequest(url: url, timeoutInterval: 7))
                    let value = try decode(bytes)
                    order.answered(endpoint)
                    return value
                } catch HTTPFailure.notFound {
                    missing += 1
                } catch {
                    try Task.checkCancellation()
                    if case let HTTPFailure.limited(pause) = error { order.refused(endpoint, pause: pause) }
                    if let time = order.repeats(endpoint) { resumes.append(time) } else { order.failed(endpoint) }
                }
            }
            if missing == endpoints.count { throw HTTPFailure.notFound }
            guard let time = resumes.min(), time < limit else { throw WalletError.network("Bitcoin indexers are unavailable.") }
            try await Task.sleep(until: time, clock: .continuous)
        }
    }

    private func response(_ request: URLRequest) async throws -> Data {
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw HTTPFailure.unavailable }
        guard http.statusCode != 404 else { throw HTTPFailure.notFound }
        guard http.statusCode != 429 else { throw HTTPFailure.limited(RateLimited.pause(asked: http)) }
        guard (200 ..< 300).contains(http.statusCode) else { throw HTTPFailure.unavailable }
        return data
    }
}
