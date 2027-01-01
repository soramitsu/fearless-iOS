import Foundation
import WalletCore

/// Where the addresses of a wallet's token accounts come from. A supplier says
/// only which accounts to look at. Who owns them, their mint and their amount
/// are read afterwards from a node that proved it serves Solana mainnet.
enum SolanaListingSupplier: Hashable {
    case node(URL)
    /// Reads only: nothing is simulated or submitted through these two.
    case moltNode
    case jupiter

    static let moltNodeURL = URL(string: "https://moltnode.ag/solana")!
    static let jupiterURL = URL(string: "https://api.jup.ag/ultra/v1/holdings/")!
}

struct SolanaListing {
    let addresses: [String]
    /// The oldest state in which every listed account can be read.
    let slot: UInt64?
    /// False when the supplier is known to leave accounts out.
    let isComplete: Bool
}

/// When a supplier that refused may be asked again.
struct SolanaListingHold {
    /// Before this moment it is not asked at all (`Retry-After`).
    var closedUntil: Date = .distantPast
    /// Before this moment it is asked after the others.
    var lastUntil: Date = .distantPast
}

private struct ListingRefused: Error {
    var closedFor: TimeInterval = 0
    var lastFor: TimeInterval = 60
}

extension NetworkServices {
    /// Asks one supplier after another until one gives a list that `verify` can
    /// confirm on chain. `SolanaReadFailure` from `verify` is a node's fault, not the
    /// supplier's, and ends the search.
    func solanaListing<Result>(of owner: String, verify: (SolanaListing) async throws -> Result) async throws -> Result {
        let route = await ordered(.solanaMainnet)
        // A node the user pinned is the only one asked, as for every other call.
        let all = route.nodes.map { SolanaListingSupplier.node($0.url) } + (route.pinned ? [] : [.moltNode, .jupiter])
        let now = await store.now
        let open = all.filter { (solanaListingHolds[$0]?.closedUntil ?? .distantPast) <= now }
        let isLast = { [solanaListingHolds] (supplier: SolanaListingSupplier) in (solanaListingHolds[supplier]?.lastUntil ?? .distantPast) > now }
        for supplier in open.filter({ !isLast($0) }) + open.filter(isLast) {
            try Task.checkCancellation()
            do {
                let result = try await verify(listing(of: owner, from: supplier))
                solanaListingHolds[supplier] = nil
                return result
            } catch let failure as SolanaReadFailure {
                throw failure
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                try Task.checkCancellation()
                let refusal = error as? ListingRefused ?? ListingRefused()
                let moment = await store.now
                solanaListingHolds[supplier] = SolanaListingHold(closedUntil: moment.addingTimeInterval(refusal.closedFor),
                                                                 lastUntil: moment.addingTimeInterval(refusal.lastFor))
            }
        }
        throw WalletError.network(route.pinned ? "The selected Solana node does not list token accounts. Choose another node or automatic selection."
            : "No service could list the token accounts of this wallet.")
    }

    private func listing(of owner: String, from supplier: SolanaListingSupplier) async throws -> SolanaListing {
        switch supplier {
        case let .node(url):
            try await proveNetwork(of: url, .solanaMainnet)
            return try await nodeListing(url, owner: owner)
        case .moltNode:
            // Its slot is a claim, not a proof, so the accounts are read at any state.
            let listing = try await nodeListing(SolanaListingSupplier.moltNodeURL, owner: owner)
            return SolanaListing(addresses: listing.addresses, slot: nil, isComplete: true)
        case .jupiter:
            return try await jupiterListing(owner)
        }
    }

    private func nodeListing(_ url: URL, owner: String) async throws -> SolanaListing {
        async let classic = accounts(of: owner, program: SolanaPrograms.token, from: url)
        async let extended = accounts(of: owner, program: SolanaPrograms.token2022, from: url)
        let parts = try await [classic, extended]
        let addresses = parts.flatMap(\.addresses)
        guard Set(addresses).count == addresses.count else { throw ListingRefused() }
        return SolanaListing(addresses: addresses, slot: parts.map(\.slot).max(), isComplete: true)
    }

    private func accounts(of owner: String, program: String, from url: URL) async throws -> (addresses: [String], slot: UInt64) {
        let options: [String: Any] = ["encoding": "base64", "commitment": "confirmed", "dataSlice": ["offset": 0, "length": 0]]
        var request = URLRequest(url: url, timeoutInterval: 8)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "jsonrpc": "2.0", "id": 1, "method": "getTokenAccountsByOwner", "params": [owner, ["programId": program], options] as [Any]
        ])
        let body = try await listingBody(request) as? [String: Any]
        // An error in the answer is the node's rule about this method, not an outage.
        guard body?["error"] == nil else { throw ListingRefused(lastFor: 3600) }
        guard let result = body?["result"] as? [String: Any], let rows = result["value"] as? [[String: Any]] else { throw ListingRefused() }
        let slot = try Self.solanaInteger((result["context"] as? [String: Any])?["slot"])
        let addresses = try rows.map { row in
            guard let key = row["pubkey"] as? String, SolanaWire.decode(key) != nil,
                  (row["account"] as? [String: Any])?["owner"] as? String == program else { throw ListingRefused() }
            return key
        }
        return (addresses, slot)
    }

    private func jupiterListing(_ owner: String) async throws -> SolanaListing {
        var request = URLRequest(url: SolanaListingSupplier.jupiterURL.appendingPathComponent(owner), timeoutInterval: 8)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        guard let body = try await listingBody(request) as? [String: Any], let tokens = body["tokens"] as? [String: [[String: Any]]] else {
            throw ListingRefused()
        }
        let addresses = try tokens.values.flatMap { $0 }.map { row in
            guard let key = row["account"] as? String, SolanaWire.decode(key) != nil, let program = row["programId"] as? String,
                  SolanaPrograms.isToken(program) else { throw ListingRefused() }
            return key
        }
        // It leaves accounts out, so an empty list does not say that there are none.
        guard !addresses.isEmpty, Set(addresses).count == addresses.count else { throw ListingRefused() }
        return SolanaListing(addresses: addresses.sorted(), slot: nil, isComplete: false)
    }

    private func listingBody(_ request: URLRequest) async throws -> Any {
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw ListingRefused() }
        switch http.statusCode {
        case 200: return try JSONSerialization.jsonObject(with: data)
        case 429, 503:
            let wait = await Self.retryDelay(http.value(forHTTPHeaderField: "Retry-After"), now: store.now) ?? 60
            throw ListingRefused(closedFor: wait, lastFor: max(wait, 60))
        case 400..<500: throw ListingRefused(lastFor: 3600)
        default: throw ListingRefused()
        }
    }

    /// Seconds or an HTTP date, kept within a day.
    static func retryDelay(_ header: String?, now: Date) -> TimeInterval? {
        guard let header = header?.trimmingCharacters(in: .whitespaces) else { return nil }
        if let seconds = TimeInterval(header), seconds.isFinite { return min(max(seconds, 0), 86400) }
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.timeZone = TimeZone(identifier: "GMT")
        format.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        return format.date(from: header).map { min(max($0.timeIntervalSince(now), 0), 86400) }
    }
}
