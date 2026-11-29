import Foundation
import WalletCore

/// Each source can advance independently, including when a multi-network page takes only one SORA row.
struct SoraFeedPosition: Codable, Hashable, Sendable {
    struct Archive: Codable, Hashable, Sendable {
        let block: Int64?
        let id: String
        let position: SoraHistoryPosition?

        init(_ key: HistoryBoundary, inclusive: Bool = false) {
            block = key.block
            id = inclusive ? "" : key.id
            position = key.sora
        }

        var boundary: HistoryBoundary { .init(timestamp: 0, id: id, block: block, sora: position) }
    }

    var piThrough: Int64
    var piCursor: String?
    var piEnded = false
    var archive: Archive?
    var archiveEnded = false
}

extension NetworkServices {
    func soraActivityBatch(
        _ chain: Catalog.Network, wallet: WalletID, address: String, after: HistoryBoundary?, limit: Int
    ) async throws -> HistoryBatch {
        guard let source = chain.history, let pi = URL(string: source.url), let archiveURL = source.archiveURL else {
            throw WalletError.unsupportedChain
        }
        var state = after?.soraAfter ?? SoraFeedPosition(
            piThrough: after?.timestamp ?? Int64(Date().timeIntervalSince1970),
            archive: after.map { .init($0) }
        )
        var rows: [HistoryRow] = []
        var piAvailable = true, archiveAvailable = true
        while rows.count <= limit {
            try Task.checkCancellation()
            let take = min(100, limit + 1)
            let start = state
            let readPi = !start.piEnded && piAvailable, readArchive = !start.archiveEnded && archiveAvailable
            async let piPage = !readPi ? [] : try? await soraAccountCalls(
                address: address, chain: chain, url: pi, after: start.piCursor, through: start.piThrough, limit: take
            )
            async let archivePage = !readArchive ? [] : try? await soraExplorerRows(
                chain, url: archiveURL, wallet: wallet, address: address, hash: nil, after: start.archive?.boundary, limit: take
            )
            let (piResult, archiveResult) = await (piPage, archivePage)
            try Task.checkCancellation()
            if piResult == nil { piAvailable = false }
            if archiveResult == nil { archiveAvailable = false }
            let calls = piResult ?? []
            let transfers = archiveResult ?? []
            if piAvailable && calls.isEmpty { state.piEnded = true }
            if archiveAvailable && transfers.isEmpty { state.archiveEnded = true }
            if state.archive == nil, let head = transfers.first {
                state.archive = .init(head.key, inclusive: true)
            }

            var p = 0, a = 0
            while rows.count <= limit, p < calls.count || a < transfers.count {
                // Refill before emitting anything potentially older than an unseen row from the other source.
                if p == take || a == take { break }
                let call = p < calls.count ? calls[p].call : nil
                let indexed = a < transfers.count ? transfers[a] : nil
                let same = call != nil && call?.hash == indexed?.item?.hash && indexed?.soraIndexedSend == true
                let usePi = call.map { $0.timestamp >= (indexed?.key.timestamp ?? .min) } ?? false
                let before = state
                var selected: HistoryRow?
                if usePi || same {
                    selected = calls[p].call.historyRow(chain: chain, wallet: wallet, address: address)
                    state.piCursor = calls[p].cursor
                    p += 1
                    if p == calls.count && p < take { state.piEnded = true }
                }
                if !usePi || same, let indexed {
                    state.archive = .init(indexed.key)
                    a += 1
                    if a == transfers.count && a < take { state.archiveEnded = true }
                    // Direct sends found by hash in Pi also belong to its signer feed. Archive-only
                    // sends, batched legs and receipts always come through the account-wide listing.
                    if !same && (!indexed.soraIndexedSend || !piAvailable) { selected = indexed }
                }
                if let selected {
                    var key = selected.key
                    key.soraBefore = before
                    key.soraAfter = state
                    rows.append(HistoryRow(key: key, item: selected.item))
                }
            }
            if (state.piEnded || !piAvailable) && (state.archiveEnded || !archiveAvailable) { break }
            if state == start { throw WalletError.network("SORA history could not advance. Refresh Activity.") }
        }
        let warning: String?
        switch (piAvailable, archiveAvailable) {
        case (true, true): warning = nil
        case (false, true): warning = "The SORA indexer is unavailable. Showing the account’s archived transfers."
        case (true, false): warning = "The SORA transfer archive is unavailable. Showing the sends indexed by Pi."
        case (false, false): throw WalletError.network("SORA transaction history is unavailable.")
        }
        return HistoryBatch(rows: Array(rows.prefix(limit)), hasMore: rows.count > limit, warning: warning)
    }
}
