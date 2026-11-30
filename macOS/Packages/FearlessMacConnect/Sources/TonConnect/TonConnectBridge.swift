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

    init(configuration: URLSessionConfiguration = .ephemeral) {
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
        request.httpBody = try channel.box(data).base64EncodedData()
        request.setValue("text/plain", forHTTPHeaderField: "Content-Type")
        _ = try await fetch(request, limit: 8192)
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

    private func fetch(_ request: URLRequest, limit: Int) async throws -> Data {
        let session = URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        let (bytes, response) = try await session.bytes(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
              response.expectedContentLength <= limit else { throw TonConnectError.transport }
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
