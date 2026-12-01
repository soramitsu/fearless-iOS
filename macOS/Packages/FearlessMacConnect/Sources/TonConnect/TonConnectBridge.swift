import Foundation
import TweetNacl

struct TonChannel: Codable, Equatable, Sendable {
    let peer: Data
    let publicKey: Data
    private let secretKey: Data

    init(clientID: String) throws {
        guard let peer = Data(tonHex: clientID), peer.count == 32 else { throw TonConnectError.invalidLink }
        self.peer = peer
        (publicKey, secretKey) = try NaclBox.keyPair()
    }

    func validate() throws {
        guard peer.count == 32, try NaclBox.keyPair(fromSecretKey: secretKey).publicKey == publicKey else {
            throw TonConnectError.unavailableSession
        }
    }

    func box(_ message: Data) throws -> Data {
        let nonce = try NaclUtil.secureRandomData(count: 24)
        return try nonce + NaclBox.box(message: message, nonce: nonce, publicKey: peer, secretKey: secretKey)
    }

    func open(_ envelope: Data) -> Data? {
        struct Envelope: Decodable { let from: String; let message: String }
        guard let wire = try? JSONDecoder().decode(Envelope.self, from: envelope),
              wire.from.lowercased() == peer.tonHex, let bytes = Data(base64Encoded: wire.message),
              (40...65_576).contains(bytes.count) else { return nil }
        return try? NaclBox.open(message: Data(bytes.dropFirst(24)), nonce: Data(bytes.prefix(24)),
                                 publicKey: peer, secretKey: secretKey)
    }
}

struct TonBridgeEvent: Sendable {
    let id: String?
    let data: Data
}

/// SSE events can span chunks, consist of several data lines, or be heartbeats.
struct TonEventParser {
    private var line = Data()
    private var data = Data()
    private var id: String?
    private var name: String?

    mutating func append(_ byte: UInt8) throws -> TonBridgeEvent? {
        guard byte == 10 else {
            guard line.count < 100_000 else { throw TonConnectError.transport }
            line.append(byte)
            return nil
        }
        if line.last == 13 { line.removeLast() }
        defer { line.removeAll(keepingCapacity: true) }
        guard !line.isEmpty else {
            defer { data.removeAll(); id = nil; name = nil }
            guard !data.isEmpty, name == nil || name == "message" else { return nil }
            return TonBridgeEvent(id: id, data: Data(data.dropLast()))
        }
        guard line.first != 58, let text = String(data: line, encoding: .utf8) else { return nil }
        let fields = text.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
        var value = fields.count == 2 ? fields[1] : ""
        if value.first == " " { value.removeFirst() }
        switch fields[0] {
        case "data":
            guard data.count + value.utf8.count < 100_000 else { throw TonConnectError.transport }
            data.append(contentsOf: value.utf8)
            data.append(10)
        case "id":
            guard value.utf8.count <= 256, !value.contains("\u{0}") else { throw TonConnectError.transport }
            id = String(value)
        case "event": name = String(value)
        default: break
        }
        return nil
    }
}

protocol TonBridge: Sendable {
    func manifest(at url: URL) async throws -> Data
    func send(_ data: Data, channel: TonChannel, topic: String, traceID: UUID?) async throws
    func listen(channel: TonChannel, after cursor: String?,
                receive: @escaping @Sendable (Data, String?) async throws -> Void) async throws
}

final class TonHTTPBridge: NSObject, TonBridge, URLSessionTaskDelegate {
    // A relay included in the public TON Connect SDK wallet list, also used by the generic QR flow.
    private func endpoint(_ path: String, query: [URLQueryItem]) throws -> URL {
        var parts = URLComponents()
        parts.scheme = "https"
        parts.host = "bridge.tonapi.io"
        parts.path = "/bridge/" + path
        parts.queryItems = query
        guard let url = parts.url else { throw TonConnectError.transport }
        return url
    }

    private let configuration: URLSessionConfiguration
    private let wait: @Sendable (Duration) async throws -> Void

    init(configuration: URLSessionConfiguration = .ephemeral,
         wait: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }) {
        self.wait = wait
        let copy = configuration.copy() as? URLSessionConfiguration ?? .ephemeral
        copy.timeoutIntervalForRequest = 35
        copy.timeoutIntervalForResource = 600
        copy.urlCache = nil
        copy.httpCookieStorage = nil
        copy.urlCredentialStorage = nil
        self.configuration = copy
    }

    func manifest(at url: URL) async throws -> Data {
        do { return try await fetch(URLRequest(url: url), limit: 32_768) }
        catch is CancellationError { throw CancellationError() }
        catch { throw TonConnectError.unavailableManifest }
    }

    func send(_ data: Data, channel: TonChannel, topic: String, traceID: UUID?) async throws {
        var query = [URLQueryItem(name: "client_id", value: channel.publicKey.tonHex),
                     URLQueryItem(name: "to", value: channel.peer.tonHex),
                     URLQueryItem(name: "ttl", value: "300"), URLQueryItem(name: "topic", value: topic)]
        if let traceID { query.append(.init(name: "trace_id", value: traceID.uuidString.lowercased())) }
        var request = URLRequest(url: try endpoint("message", query: query))
        request.httpMethod = "POST"
        request.timeoutInterval = 12
        // Retry the same authenticated envelope, including nonce, event/request id and trace id.
        request.httpBody = try channel.box(data).base64EncodedData()
        request.setValue("text/plain", forHTTPHeaderField: "Content-Type")
        for attempt in 0...2 {
            try Task.checkCancellation()
            do {
                _ = try await fetch(request, limit: 8192)
                return
            } catch {
                guard attempt < 2, let delay = Self.retryDelay(for: error, attempt: attempt) else { throw error }
                try await wait(delay)
            }
        }
    }

    func listen(channel: TonChannel, after cursor: String?,
                receive: @escaping @Sendable (Data, String?) async throws -> Void) async throws {
        var query = [URLQueryItem(name: "client_id", value: channel.publicKey.tonHex)]
        if let cursor { query.append(.init(name: "last_event_id", value: cursor)) }
        var request = URLRequest(url: try endpoint("events", query: query))
        request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        let session = URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        let (bytes, response) = try await session.bytes(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw TonConnectError.transport }
        var parser = TonEventParser()
        for try await byte in bytes {
            try Task.checkCancellation()
            if let event = try parser.append(byte), let message = channel.open(event.data) {
                try await receive(message, event.id)
            }
        }
    }

    struct HTTPFailure: LocalizedError {
        let status: Int
        let retryAfter: String?

        var errorDescription: String? { "The TON Connect relay returned HTTP \(status)." }

        var requestedDelay: TimeInterval? {
            guard let retryAfter else { return nil }
            if let seconds = UInt64(retryAfter) { return TimeInterval(seconds) }
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.timeZone = TimeZone(secondsFromGMT: 0)
            formatter.dateFormat = "EEE',' dd MMM yyyy HH':'mm':'ss 'GMT'"
            return formatter.date(from: retryAfter).map { max(0, $0.timeIntervalSinceNow) }
        }
    }

    static func retryDelay(for error: any Error, attempt: Int) -> Duration? {
        if let failure = error as? HTTPFailure {
            guard [408, 429, 500, 502, 503, 504].contains(failure.status) else { return nil }
            let requested = failure.requestedDelay ?? 0
            // Leave longer server-directed cooldowns to the caller instead of retrying early.
            guard requested <= 15 else { return nil }
            // The public relay throttles rapid posts to the same recipient and may omit Retry-After.
            let fallback = failure.status == 429 ? 6 : 1
            return .seconds(max(requested, Double(fallback * (attempt + 1))))
        }
        if let error = error as? URLError, [.timedOut, .networkConnectionLost, .cannotConnectToHost].contains(error.code) {
            return .seconds(attempt + 1)
        }
        return nil
    }

    private func fetch(_ request: URLRequest, limit: Int) async throws -> Data {
        let session = URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        let (bytes, response) = try await session.bytes(for: request)
        guard let http = response as? HTTPURLResponse else { throw TonConnectError.transport }
        guard (200..<300).contains(http.statusCode) else {
            throw HTTPFailure(status: http.statusCode, retryAfter: http.value(forHTTPHeaderField: "Retry-After"))
        }
        guard response.expectedContentLength <= limit else { throw TonConnectError.transport }
        var data = Data()
        for try await byte in bytes {
            guard data.count < limit else { throw TonConnectError.transport }
            data.append(byte)
        }
        return data
    }

    func urlSession(_: URLSession, task _: URLSessionTask, willPerformHTTPRedirection _: HTTPURLResponse,
                    newRequest _: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}
