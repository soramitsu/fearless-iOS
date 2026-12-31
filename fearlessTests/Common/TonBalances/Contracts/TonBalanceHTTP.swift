import Foundation
import XCTest

final class TonBalanceHTTP {
    enum Reply {
        case response(Int, Data)
        case failure(URLError.Code)
        case held(XCTestExpectation, XCTestExpectation)
    }

    let identifier = UUID().uuidString
    private let lock = NSLock()
    private var replies: [String: [Reply]] = [:]
    private var seen: [URLRequest] = []
    var requests: [URLRequest] { lock.withLock { seen } }

    init() { TonBalanceURLProtocol.attach(self) }

    func configuration() -> URLSessionConfiguration {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [TonBalanceURLProtocol.self]
        configuration.httpAdditionalHeaders = ["X-Ton-Balance-Fixture": identifier]
        return configuration
    }

    func set(_ endpoint: String, json: Any, status: Int = 200) throws {
        let data = try JSONSerialization.data(withJSONObject: json, options: [.fragmentsAllowed, .sortedKeys])
        set(endpoint, reply: .response(status, data))
    }

    func set(_ endpoint: String, reply: Reply) { lock.withLock { replies[endpoint] = [reply] } }

    /// Refuses the next `count` requests as tonapi.io does, then gives the reply that was set before.
    func refuse(_ endpoint: String, count: Int) {
        let refused = Reply.response(429, Data(#"{"error":"rate limit: anonymous tier"}"#.utf8))
        lock.withLock { replies[endpoint] = Array(repeating: refused, count: count) + (replies[endpoint] ?? []) }
    }

    func requestCount(_ endpoint: String) -> Int {
        requests.filter { Self.endpoint(of: $0) == endpoint }.count
    }

    func reply(to request: URLRequest) -> Reply {
        lock.withLock {
            seen.append(request)
            guard request.httpMethod == "GET", request.url?.scheme == "https",
                  request.url?.host?.hasSuffix(".invalid") == true else { return .failure(.unsupportedURL) }
            guard let endpoint = Self.endpoint(of: request) else { return .failure(.unsupportedURL) }
            guard var queue = replies[endpoint], let next = queue.first else { return .failure(.resourceUnavailable) }
            if queue.count > 1 {
                queue.removeFirst()
                replies[endpoint] = queue
            }
            return next
        }
    }

    private static func endpoint(of request: URLRequest) -> String? {
        let parts = (request.url?.path ?? "").split(separator: "/")
        if parts == ["v2", "rates"] { return "rates" }
        guard parts.count >= 3, parts[0] == "v2", parts[1] == "accounts" else { return nil }
        if parts.count == 3 { return "account" }
        return parts.count == 4 && parts[3] == "jettons" ? "jettons" : nil
    }

    func close() { TonBalanceURLProtocol.detach(identifier) }
}
