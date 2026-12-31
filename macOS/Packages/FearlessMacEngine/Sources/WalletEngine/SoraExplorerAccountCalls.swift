import Foundation
import WalletCore

private let invalidSignerPage = WalletError.network("The SORA signer index returned an incomplete history page.")

struct SoraSignerExtrinsic: Codable {
    let args_json, events_json: String?
    let hash, section, method, signer, time, extrinsic_id: String
    let block: UInt32
    let success: Int
}

private struct SignerPage: Decodable {
    let data: [SoraSignerExtrinsic]
    let total, page, totalPages: Int
}

extension NetworkServices {
    static func soraExplorerDate(_ time: String) throws -> Date {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.timeZone = TimeZone(identifier: "Europe/Madrid")
        format.dateFormat = "dd/MM/yyyy HH:mm:ss"
        guard let date = format.date(from: time) else { throw WalletError.network("Invalid SORA transfer timestamp.") }
        return date
    }

    /// The signer endpoint uses numbered pages. Walk its newest-first index back to the
    /// immutable (block, hash) cursor on each continuation. Finish a whole block before
    /// emitting its calls in Pi's descending hash order. A changed total invalidates the
    /// offset scan, so retry it once before reporting the source as incomplete.
    func soraExplorerAccountCalls(address: String, chain: Catalog.Network, url: URL, after: String?,
                                  through: Int64?, limit: Int) async throws -> [(cursor: String, call: SoraIndexedCall)] {
        guard chain.id == .soraMainnet, limit > 0 else { return [] }
        var cursorBlock: UInt32?
        if let after {
            let fields = after.split(separator: "/")
            guard fields.count == 2, let block = UInt32(fields[0]), Self.validSoraHash(String(fields[1])) else { throw invalidSignerPage }
            cursorBlock = block
        }
        let endpoint = url.appending(path: "history/extrinsics").appendingPathComponent(address)
        let pageSize = 100
        for _ in 0..<2 {
            var results: [(cursor: String, call: SoraIndexedCall)] = []
            var currentBlock: UInt32?, pending: [SoraSignerExtrinsic] = []
            var total: Int?, seenCursor = after == nil, page = 1

            func finishBlock() async throws {
                for row in pending.sorted(by: { $0.hash.lowercased() > $1.hash.lowercased() }) {
                    let key = "\(row.block)/\(row.hash.lowercased())"
                    if !seenCursor {
                        if key == after { seenCursor = true }
                        continue
                    }
                    let timestamp = Int64(try Self.soraExplorerDate(row.time).timeIntervalSince1970)
                    if let through, timestamp > through { continue }
                    if let call = try await soraExplorerSignerDetail(row, url: url, timestamp: timestamp) {
                        results.append((key, call))
                        if results.count == limit { return }
                    }
                }
            }

            while true {
                try Task.checkCancellation()
                let data = try await historyHTTPData(at: endpoint, query: [
                    .init(name: "page", value: String(page)), .init(name: "limit", value: String(pageSize))
                ], retryRateLimit: true)
                let listing = try JSONDecoder().decode(SignerPage.self, from: data)
                if let total, listing.total != total { break }
                guard listing.total >= 0, listing.totalPages == listing.total / pageSize + (listing.total % pageSize == 0 ? 0 : 1),
                      listing.page == page, page <= max(1, listing.totalPages),
                      listing.data.count == min(pageSize, listing.total - (page - 1) * pageSize) else { throw invalidSignerPage }
                total = listing.total
                for row in listing.data {
                    guard row.block > 0, row.signer == address, !row.section.isEmpty, !row.method.isEmpty,
                          Self.validSoraHash(row.hash), (0...1).contains(row.success) else { throw invalidSignerPage }
                    if let previous = currentBlock, previous != row.block {
                        guard previous > row.block else { throw invalidSignerPage }
                        try await finishBlock()
                        if results.count == limit { return results }
                        pending.removeAll(keepingCapacity: true)
                    }
                    currentBlock = row.block
                    if row.section.lowercased() == "assets", row.method.lowercased() == "transfer",
                       cursorBlock.map({ row.block <= $0 }) ?? true {
                        guard !pending.contains(where: { $0.hash.lowercased() == row.hash.lowercased() }) else { throw invalidSignerPage }
                        pending.append(row)
                    }
                }
                if page >= listing.totalPages {
                    try await finishBlock()
                    guard seenCursor else { throw invalidSignerPage }
                    return results
                }
                page += 1
            }
        }
        throw invalidSignerPage
    }

    func soraExplorerSignerDetail(_ row: SoraSignerExtrinsic, url: URL, timestamp: Int64) async throws -> SoraIndexedCall? {
        let hash = row.hash.lowercased()
        func parse(_ data: Data, search: Bool) throws -> SoraIndexedCall? {
            try Self.soraDirectCall(data, hash: hash, block: row.block, signer: row.signer, succeeded: row.success == 1,
                                    timestamp: timestamp, search: search)
        }
        if row.extrinsic_id.lowercased() != hash {
            let parts = row.extrinsic_id.split(separator: "-")
            guard parts.count == 2, UInt32(parts[0]) == row.block, let index = UInt32(parts[1]) else { throw invalidSignerPage }
            let endpoint = url.appending(path: "history/extrinsic/\(row.block)/\(index)")
            let key = "\(endpoint.absoluteString)/\(hash)" as NSString
            let data: Data?
            if let cached = soraDetailCache.object(forKey: key) {
                data = cached as Data
            } else {
                data = try? await historyHTTPData(at: endpoint)
                try Task.checkCancellation()
            }
            if let data {
                do {
                    let call = try parse(data, search: false)
                    soraDetailCache.setObject(data as NSData, forKey: key, cost: data.count)
                    return call
                } catch SoraSignerDetailError.missingArgumentsOrEvents {
                    // The historical hash lookup may supply the missing arguments.
                }
            }
        }
        // Historical direct transfers may expose the exact call arguments only on the hash lookup.
        if let data = try? await historyHTTPData(at: url.appending(path: "search"), query: [.init(name: "q", value: hash)], retryRateLimit: true) {
            do {
                return try parse(data, search: true)
            } catch SoraSignerDetailError.missingArgumentsOrEvents {
                // An older listing may contain its own complete call data.
            }
        }
        try Task.checkCancellation()
        return try parse(JSONEncoder().encode(row), search: false)
    }
}
