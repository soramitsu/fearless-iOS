import Foundation
import Network
import Security
import XCTest

/// A JSON-RPC WebSocket server on the loopback interface, for driving the
/// engine's socket without any outside network. With `tls` it serves `wss`
/// with a throwaway self-signed certificate held only in memory.
final class CovM3RPCServer: @unchecked Sendable {
    enum Frame {
        case text(String)
        case binary(Data)
        case close
    }

    /// Replies to one request: frames sent back in order.
    typealias Handler = (_ method: String, _ params: [Any], _ id: Int) -> [Frame]

    private let listener: NWListener
    private let queue = DispatchQueue(label: "covm3.rpc-server")
    private let lock = NSLock()
    private var handler: Handler
    private var connections: [NWConnection] = []
    private var requests: [(method: String, params: [Any])] = []
    private var accepted = 0
    let tls: Bool

    init(tls: Bool = false, handler: @escaping Handler) throws {
        self.tls = tls
        self.handler = handler
        let parameters: NWParameters
        if tls {
            let options = NWProtocolTLS.Options()
            guard let identity = sec_identity_create(try CovM3RPCServer.identity()) else {
                throw NSError(domain: "CovM3RPCServer", code: 1)
            }
            sec_protocol_options_set_local_identity(options.securityProtocolOptions, identity)
            parameters = NWParameters(tls: options)
        } else {
            parameters = NWParameters.tcp
        }
        let socket = NWProtocolWebSocket.Options()
        socket.autoReplyPing = true
        socket.maximumMessageSize = 32 * 1024 * 1024
        parameters.defaultProtocolStack.applicationProtocols.insert(socket, at: 0)
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        listener = try NWListener(using: parameters)
        listener.newConnectionHandler = { [weak self] connection in
            guard let self else { return }
            self.lock.withLock {
                self.connections.append(connection)
                self.accepted += 1
            }
            connection.start(queue: self.queue)
            self.receive(on: connection)
        }
    }

    /// Starts listening and returns the server's URL.
    func start() async throws -> URL {
        let port: UInt16 = try await withCheckedThrowingContinuation { continuation in
            var resumed = false
            listener.stateUpdateHandler = { [listener] state in
                guard !resumed else { return }
                switch state {
                case .ready:
                    resumed = true
                    continuation.resume(returning: listener.port?.rawValue ?? 0)
                case let .failed(error):
                    resumed = true
                    continuation.resume(throwing: error)
                default: break
                }
            }
            listener.start(queue: queue)
        }
        return try XCTUnwrap(URL(string: "\(tls ? "wss" : "ws")://127.0.0.1:\(port)"))
    }

    func stop() {
        listener.cancel()
        let open = lock.withLock { connections }
        open.forEach { $0.cancel() }
    }

    func setHandler(_ handler: @escaping Handler) {
        lock.withLock { self.handler = handler }
    }

    var methods: [String] { lock.withLock { requests.map(\.method) } }
    var connectionCount: Int { lock.withLock { accepted } }

    func params(of method: String) -> [[Any]] {
        lock.withLock { requests.filter { $0.method == method }.map(\.params) }
    }

    /// Sends frames to every open connection (subscription notifications).
    func push(_ frames: [Frame]) {
        let open = lock.withLock { connections }
        for connection in open {
            frames.forEach { send($0, on: connection) }
        }
    }

    /// Closes every connection from the server side.
    func dropConnections() {
        let open = lock.withLock { connections }
        open.forEach { $0.cancel() }
    }

    private func receive(on connection: NWConnection) {
        connection.receiveMessage { [weak self] data, _, _, error in
            guard let self else { return }
            if let data, let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let method = object["method"] as? String {
                let params = object["params"] as? [Any] ?? []
                let id = object["id"] as? Int ?? 0
                let handler = self.lock.withLock { () -> Handler in
                    self.requests.append((method, params))
                    return self.handler
                }
                for frame in handler(method, params, id) {
                    self.send(frame, on: connection)
                }
            }
            if error == nil, connection.state == .ready || connection.state == .preparing {
                self.receive(on: connection)
            }
        }
    }

    private func send(_ frame: Frame, on connection: NWConnection) {
        switch frame {
        case let .text(text):
            let metadata = NWProtocolWebSocket.Metadata(opcode: .text)
            connection.send(content: Data(text.utf8), contentContext: .init(identifier: "text", metadata: [metadata]), isComplete: true, completion: .contentProcessed { _ in })
        case let .binary(data):
            let metadata = NWProtocolWebSocket.Metadata(opcode: .binary)
            connection.send(content: data, contentContext: .init(identifier: "binary", metadata: [metadata]), isComplete: true, completion: .contentProcessed { _ in })
        case .close:
            connection.cancel()
        }
    }

    // MARK: Frames

    static func json(_ object: Any) -> Frame {
        let data = (try? JSONSerialization.data(withJSONObject: object)) ?? Data("{}".utf8)
        return .text(String(decoding: data, as: UTF8.self))
    }

    static func result(_ id: Int, _ value: Any) -> Frame {
        json(["jsonrpc": "2.0", "id": id, "result": value])
    }

    static func error(_ id: Int, code: Int = -32000, message: String) -> Frame {
        json(["jsonrpc": "2.0", "id": id, "error": ["code": code, "message": message] as [String: Any]])
    }

    static func notification(_ subscription: Any, _ result: Any) -> Frame {
        json(["jsonrpc": "2.0", "method": "author_extrinsicUpdate", "params": ["subscription": subscription, "result": result] as [String: Any]])
    }

    // MARK: Certificate

    private static let identityLock = NSLock()
    private static var cachedIdentity: SecIdentity?

    /// A self-signed certificate for 127.0.0.1, made with the system's
    /// openssl and imported into memory only (never into a keychain).
    static func identity() throws -> SecIdentity {
        try identityLock.withLock {
            if let cachedIdentity { return cachedIdentity }
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("covm3-tls-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: folder) }
            func openssl(_ arguments: [String]) throws {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: "/usr/bin/openssl")
                process.arguments = arguments
                process.currentDirectoryURL = folder
                process.standardOutput = FileHandle.nullDevice
                process.standardError = FileHandle.nullDevice
                try process.run()
                process.waitUntilExit()
                guard process.terminationStatus == 0 else { throw NSError(domain: "CovM3RPCServer.openssl", code: Int(process.terminationStatus)) }
            }
            try openssl(["req", "-x509", "-newkey", "rsa:2048", "-nodes", "-subj", "/CN=127.0.0.1", "-days", "1", "-keyout", "key.pem", "-out", "cert.pem"])
            try openssl(["pkcs12", "-export", "-inkey", "key.pem", "-in", "cert.pem", "-passout", "pass:covm3", "-out", "identity.p12"])
            let data = try Data(contentsOf: folder.appendingPathComponent("identity.p12"))
            guard #available(macOS 15.0, *) else { throw NSError(domain: "CovM3RPCServer.import", code: -1) }
            var items: CFArray?
            let options = [kSecImportExportPassphrase: "covm3", kSecImportToMemoryOnly: true] as CFDictionary
            let status = SecPKCS12Import(data as CFData, options, &items)
            guard status == errSecSuccess, let first = (items as? [[String: Any]])?.first,
                  let value = first[kSecImportItemIdentity as String] else {
                throw NSError(domain: "CovM3RPCServer.import", code: Int(status))
            }
            let identity = value as! SecIdentity // swiftlint:disable:this force_cast
            cachedIdentity = identity
            return identity
        }
    }
}

/// Trusts the loopback test server's self-signed certificate and nothing else.
final class CovM3LoopbackTrust: NSObject, URLSessionDelegate, URLSessionTaskDelegate {
    func urlSession(
        _ session: URLSession,
        didReceive challenge: URLAuthenticationChallenge,
        completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
    ) {
        if challenge.protectionSpace.host == "127.0.0.1", let trust = challenge.protectionSpace.serverTrust {
            completionHandler(.useCredential, URLCredential(trust: trust))
        } else {
            completionHandler(.performDefaultHandling, nil)
        }
    }

    /// A session for the loopback server only: no stubs, no caches.
    static func session() -> URLSession {
        URLSession(configuration: .ephemeral, delegate: CovM3LoopbackTrust(), delegateQueue: nil)
    }
}
