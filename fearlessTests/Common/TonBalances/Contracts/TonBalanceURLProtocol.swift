import Foundation
import XCTest

final class TonBalanceURLProtocol: URLProtocol {
    private static let lock = NSLock()
    private static var sessions: [String: TonBalanceHTTP] = [:]
    private let stopLock = NSLock()
    private var stopped: XCTestExpectation?

    static func attach(_ fixture: TonBalanceHTTP) { lock.withLock { sessions[fixture.identifier] = fixture } }
    static func detach(_ identifier: String) { lock.withLock { sessions[identifier] = nil } }

    override static func canInit(with _: URLRequest) -> Bool { true }
    override static func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let identifier = request.value(forHTTPHeaderField: "X-Ton-Balance-Fixture") ?? ""
        let fixture = Self.lock.withLock { Self.sessions[identifier] }
        guard let fixture = fixture else {
            client?.urlProtocol(self, didFailWithError: URLError(.unsupportedURL))
            return
        }
        switch fixture.reply(to: request) {
        case let .failure(code):
            client?.urlProtocol(self, didFailWithError: URLError(code))
        case let .response(status, data):
            guard let url = request.url,
                  let response = HTTPURLResponse(
                      url: url,
                      statusCode: status,
                      httpVersion: nil,
                      headerFields: ["Content-Type": "application/json"]
                  ) else {
                client?.urlProtocol(self, didFailWithError: URLError(.badURL))
                return
            }
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        case let .held(started, stopped):
            stopLock.withLock { self.stopped = stopped }
            started.fulfill()
        }
    }

    override func stopLoading() {
        let acknowledgement = stopLock.withLock { () -> XCTestExpectation? in
            defer { stopped = nil }
            return stopped
        }
        acknowledgement?.fulfill()
    }
}
