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

    // Cursors from earlier versions used Pi as the primary provider.
    var provider: SoraHistoryProvider?
    var piThrough: Int64
    var piCursor: String?
    var piEnded = false
    // Signer cursors belong to one API. Older saved positions used Pi.
    var explorerSigner: Bool?
    var lastSignerExtrinsic: String?
    var archive: Archive?
    var archiveEnded = false
    // A source recovering on a later page starts at its tip. Resume it on Refresh so it cannot
    // reinsert previously displayed transfers ahead of the current page.
    var piUnavailable = false
    var archiveUnavailable = false
    // Pi sorts same-block sends by hash, and the explorer sorts by event position.
    var overlapBlock: Int64?
    var unpairedPiHashes: Set<String> = []
}

extension NetworkServices {
    private func soraSignerPage(
        _ chain: Catalog.Network, address: String, pi: URL, archive: URL, position: SoraFeedPosition, limit: Int
    ) async throws -> (calls: [(cursor: String, call: SoraIndexedCall)], explorer: Bool) {
        if position.explorerSigner != true {
            do {
                let calls = try await soraAccountCalls(address: address, chain: chain, url: pi, after: position.piCursor,
                                                       through: position.piThrough, limit: limit)
                return (calls, false)
            } catch {
                try Task.checkCancellation()
                // The explorer must find our last Pi extrinsic before yielding older calls.
                guard position.piCursor == nil || position.lastSignerExtrinsic != nil else { throw error }
            }
        }
        let after = position.explorerSigner == true ? position.piCursor : position.lastSignerExtrinsic
        let calls = try await soraExplorerAccountCalls(address: address, chain: chain, url: archive, after: after,
                                                       through: position.piThrough, limit: limit)
        return (calls, true)
    }

    func soraActivityBatch(
        _ chain: Catalog.Network, wallet: WalletID, address: String, after: HistoryBoundary?, limit: Int
    ) async throws -> HistoryBatch {
        guard let source = chain.history, let pi = URL(string: source.url), let archiveURL = source.archiveURL else {
            throw WalletError.unsupportedChain
        }
        let provider = soraHistoryProvider()
        if let previous = after?.soraAfter, (previous.provider ?? .pi) != provider {
            throw WalletError.network("The SORA history provider changed. Refresh Activity.")
        }
        var state = after?.soraAfter ?? SoraFeedPosition(
            piThrough: after?.timestamp ?? Int64(Date().timeIntervalSince1970),
            archive: after.map { .init($0) }
        )
        state.provider = provider
        if provider == .soraMetrics { state.explorerSigner = true }
        var rows: [HistoryRow] = []
        var signerAvailable = !state.piUnavailable, archiveAvailable = !state.archiveUnavailable
        while rows.count <= limit {
            try Task.checkCancellation()
            let take = min(100, limit + 1)
            let start = state
            let readSigner = !start.piEnded && signerAvailable, readArchive = !start.archiveEnded && archiveAvailable
            let signerResult = !readSigner ? nil : try? await soraSignerPage(
                chain, address: address, pi: pi, archive: archiveURL, position: start, limit: take
            )
            try Task.checkCancellation()
            if readSigner, signerResult == nil {
                signerAvailable = false
                state.piUnavailable = true
            }
            if let signerResult, signerResult.explorer {
                if state.explorerSigner != true { state.piCursor = state.lastSignerExtrinsic }
                state.explorerSigner = true
            }
            // Pi discovers sends by signer. Discover incoming and older transfers in the
            // archive, using Pi for details only while its account feed is available.
            let archiveResult = !readArchive ? [] : try? await soraExplorerRows(
                chain, url: archiveURL, wallet: wallet, address: address, hash: nil, after: start.archive?.boundary,
                limit: take, enrichWithPi: signerAvailable && state.explorerSigner != true
            )
            try Task.checkCancellation()
            if archiveResult == nil {
                archiveAvailable = false
                state.archiveUnavailable = true
            }
            let calls = signerResult?.calls ?? []
            let transfers = archiveResult ?? []
            if signerAvailable && calls.isEmpty { state.piEnded = true }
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
                            state.unpairedPiHashes = []
                            state.overlapBlock = height
                        }
                        state.unpairedPiHashes.insert(call.hash)
                    }
                    state.piCursor = calls[p].cursor
                    state.lastSignerExtrinsic = "\(calls[p].call.block)/\(calls[p].call.hash.lowercased())"
                    p += 1
                    if p == calls.count && p < take { state.piEnded = true }
                }
                if !useSigner || same, let indexed {
                    state.archive = .init(indexed.key)
                    a += 1
                    if a == transfers.count && a < take { state.archiveEnded = true }
                    // Direct sends found by hash in Pi also belong to its signer feed. Archive-only
                    // sends, batched legs and receipts always come through the account-wide listing.
                    if state.overlapBlock != nil, state.overlapBlock != indexed.key.block {
                        state.overlapBlock = nil
                        state.unpairedPiHashes = []
                    }
                    let alreadyShown = indexed.item?.hash.flatMap { state.unpairedPiHashes.remove($0) } != nil
                    if !same && !alreadyShown && (!indexed.soraIndexedSend || !signerAvailable || state.explorerSigner == true) { selected = indexed }
                }
                if let selected {
                    var key = selected.key
                    key.soraBefore = before
                    key.soraAfter = state
                    rows.append(HistoryRow(key: key, item: selected.item))
                }
            }
            if (state.piEnded || !signerAvailable) && (state.archiveEnded || !archiveAvailable) { break }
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
