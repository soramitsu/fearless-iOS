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
}
