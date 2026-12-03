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

    enum Feed: String, Codable, Sendable { case pi, soraMetrics }

    // Missing on pre-account-feed cursors, which must be refreshed before switching query formats.
    var feed: Feed?
    var throughBlock: UInt32?
    var piCursor: String?
    var archiveThrough: Int64?
    var signerCursor: String?
    var signerEnded = false
    var archive: Archive?
    var archiveEnded = false
    // A source recovering on a later page starts at its tip. Resume it on Refresh so it cannot
    // reinsert previously displayed transfers ahead of the current page.
    var signerUnavailable = false
    var archiveUnavailable = false
    // The signer and transfer listings have independent same-block order.
    var overlapBlock: Int64?
    var unpairedSignerHashes: Set<String> = []

    // Decode earlier multi-network cursors so their other networks can still continue.
    // Their SORA position has no feed and prompts a fresh account query.
    private enum CodingKeys: String, CodingKey {
        case feed, throughBlock, piCursor, signerCursor, archive, archiveEnded, archiveUnavailable, overlapBlock
        case archiveThrough = "piThrough"
        case signerEnded = "piEnded"
        case signerUnavailable = "piUnavailable"
        case unpairedSignerHashes = "unpairedPiHashes"
    }
}

extension NetworkServices {
    func soraActivityBatch(
        _ chain: Catalog.Network, wallet: WalletID, address: String, after: HistoryBoundary?, limit: Int
    ) async throws -> HistoryBatch {
        guard let source = chain.history, let url = URL(string: source.url), let archiveURL = source.archiveURL else {
            throw WalletError.unsupportedChain
        }
        var state: SoraFeedPosition
        if let saved = after?.soraAfter {
            guard saved.feed != nil else {
                throw WalletError.network("Refresh Activity to load the current SORA history.")
            }
            state = saved
        } else {
            state = SoraFeedPosition(feed: .pi, throughBlock: after?.block.flatMap(UInt32.init(exactly:)),
                                     archiveThrough: after?.timestamp ?? Int64(Date().timeIntervalSince1970),
                                     archive: after.map { .init($0) })
        }
        if state.feed == .soraMetrics {
            // Backup cursors use a different order. Once Pi recovers, start a fresh Pi snapshot.
            let pi = try? await soraPiAccountPage(chain, url: url, wallet: wallet, address: address,
                                                  state: .init(feed: .pi), limit: 1)
            try Task.checkCancellation()
            guard pi == nil else { throw WalletError.network("Pi is available again. Refresh Activity to load its history.") }
        } else {
            do {
                return try await soraPiAccountPage(chain, url: url, wallet: wallet, address: address, state: state, limit: limit)
            } catch {
                try Task.checkCancellation()
                // Each provider owns its ordering and cursors. Only a fresh listing can switch.
                guard after?.soraAfter == nil else { throw WalletError.network("Pi is unavailable. Refresh Activity to use SoraMetrics.") }
                state.feed = .soraMetrics
            }
        }
        return try await soraMetricsActivity(chain, archiveURL: archiveURL, wallet: wallet, address: address, state: state, limit: limit)
    }

    private func soraMetricsActivity(
        _ chain: Catalog.Network, archiveURL: URL, wallet: WalletID, address: String, state initial: SoraFeedPosition, limit: Int
    ) async throws -> HistoryBatch {
        var state = initial
        var rows: [HistoryRow] = []
        var signerAvailable = !state.signerUnavailable, archiveAvailable = !state.archiveUnavailable
        while rows.count <= limit {
            try Task.checkCancellation()
            let take = min(100, limit + 1)
            let start = state
            let readSigner = !start.signerEnded && signerAvailable, readArchive = !start.archiveEnded && archiveAvailable
            async let signerPage = !readSigner ? [] : try? await soraExplorerAccountCalls(
                address: address, chain: chain, url: archiveURL, after: start.signerCursor, through: start.archiveThrough, limit: take
            )
            async let transferPage = !readArchive ? [] : try? await soraExplorerRows(
                chain, url: archiveURL, wallet: wallet, address: address, hash: nil, after: start.archive?.boundary, limit: take
            )
            let (signerResult, archiveResult) = await (signerPage, transferPage)
            try Task.checkCancellation()
            if signerResult == nil {
                signerAvailable = false
                state.signerUnavailable = true
            }
            if archiveResult == nil {
                archiveAvailable = false
                state.archiveUnavailable = true
            }
            let calls = signerResult ?? []
            let transfers = archiveResult ?? []
            if signerAvailable && calls.isEmpty { state.signerEnded = true }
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
                let fromSigner = call?.historyRow(chain: chain, wallet: wallet, address: address)
                let same = fromSigner?.item != nil && fromSigner?.item?.id == indexed?.item?.id &&
                    fromSigner?.item?.amount == indexed?.item?.amount && fromSigner?.item?.counterparty == indexed?.item?.counterparty
                let useSigner = call.map { Int64($0.block) >= (indexed?.key.block ?? .min) } ?? false
                let before = state
                var selected: HistoryRow?
                if useSigner || same {
                    selected = fromSigner
                    if !same, let call, let height = indexed?.key.block, Int64(call.block) == height {
                        if state.overlapBlock != height {
                            state.unpairedSignerHashes = []
                            state.overlapBlock = height
                        }
                        state.unpairedSignerHashes.insert(call.hash)
                    }
                    state.signerCursor = calls[p].cursor
                    p += 1
                    if p == calls.count && p < take { state.signerEnded = true }
                }
                if !useSigner || same, let indexed {
                    state.archive = .init(indexed.key)
                    a += 1
                    if a == transfers.count && a < take { state.archiveEnded = true }
                    if state.overlapBlock != nil, state.overlapBlock != indexed.key.block {
                        state.overlapBlock = nil
                        state.unpairedSignerHashes = []
                    }
                    let alreadyShown = indexed.item?.hash.flatMap { state.unpairedSignerHashes.remove($0) } != nil
                    if !same && !alreadyShown { selected = indexed }
                }
                if let selected {
                    var key = selected.key
                    key.soraBefore = before
                    key.soraAfter = state
                    rows.append(HistoryRow(key: key, item: selected.item))
                }
            }
            if (state.signerEnded || !signerAvailable) && (state.archiveEnded || !archiveAvailable) { break }
            if state == start { throw WalletError.network("SORA history could not advance. Refresh Activity.") }
        }
        let warning: String?
        switch (signerAvailable, archiveAvailable) {
        case (true, true): warning = nil
        case (false, true): warning = "The SORA signer history is unavailable. Showing transfers from SoraMetrics. Refresh Activity to retry."
        case (true, false): warning = "The SoraMetrics transfer history is unavailable. Showing indexed sends. Refresh Activity to retry."
        case (false, false): throw WalletError.network("SORA transaction history is unavailable.")
        }
        return HistoryBatch(rows: Array(rows.prefix(limit)), hasMore: rows.count > limit, warning: warning)
    }
}
