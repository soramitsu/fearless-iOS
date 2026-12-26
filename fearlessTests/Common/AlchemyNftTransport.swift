import Foundation
import XCTest
@testable import fearless

enum AlchemyNftProbeError: Error, Equatable { case unexpectedIO, invalidRequest, timeout, repository }

enum AlchemyNftEndpoint: String {
    case nfts, collections, page, owners

    init(suffix: String) throws {
        switch suffix {
        case "getNFTs", "getNFTsForOwner": self = .nfts
        case "getContractsForOwner": self = .collections
        case "getNFTsForCollection", "getNFTsForContract": self = .page
        case "getOwnersForToken", "getOwnersForNFT": self = .owners
        default: throw AlchemyNftProbeError.invalidRequest
        }
    }
}

struct AlchemyNftRoute: Hashable {
    let endpoint: AlchemyNftEndpoint
    var host = "eth-mainnet.g.alchemy.com"
    var address = AlchemyNftFixture.owner
    var token: String?
    var cursor: String?
}

struct AlchemyNftRequest {
    let route: AlchemyNftRoute
    let endpoint: String
    let usesV3: Bool
    let method: String?
    let filters: [String]
    let metadata: String?
    let limit: String?

    init(_ request: URLRequest) throws {
        guard let url = request.url,
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let host = url.host else { throw AlchemyNftProbeError.invalidRequest }
        let items = components.queryItems ?? []
        func value(_ name: String) -> String? {
            items.first { $0.name == name }?.value
        }
        endpoint = url.lastPathComponent
        usesV3 = url.pathComponents.contains("v3")
        route = try AlchemyNftRoute(
            endpoint: AlchemyNftEndpoint(suffix: endpoint), host: host,
            address: value("owner") ?? value("contractAddress") ?? "",
            token: value("tokenId"), cursor: value("pageKey") ?? value("startToken")
        )
        method = request.httpMethod
        filters = items.filter { $0.name == "excludeFilters[]" }.compactMap(\.value)
        metadata = value("withMetadata")
        limit = value("limit")
        // Never retain the URL/path or any API-key component.
    }
}

struct AlchemyNftReply {
    var body: Data?
    var status = 200
    var error: Error?
    var gate: AlchemyNftGate?

    static func json(_ value: [String: Any], status: Int = 200, gate: AlchemyNftGate? = nil) throws -> Self {
        try Self(body: JSONSerialization.data(withJSONObject: value), status: status, gate: gate)
    }
}

final class AlchemyNftGate {
    let started = XCTestExpectation(description: "Offline NFT response entered")
    private let condition = NSCondition()
    private var released = false
    private var closed = false
    private var expired = false
    var timedOut: Bool {
        condition.lock(); defer { condition.unlock() }
        return expired
    }

    func wait() -> Bool {
        condition.lock(); defer { condition.unlock() }
        started.fulfill()
        let deadline = Date().addingTimeInterval(10)
        while !released, !closed {
            if !condition.wait(until: deadline) {
                expired = true
                return false
            }
        }
        return !closed
    }

    func release() {
        condition.lock(); defer { condition.unlock() }
        released = true
        condition.broadcast()
    }

    func close() {
        condition.lock(); defer { condition.unlock() }
        closed = true
        condition.broadcast()
    }
}
