import Foundation
import IrohaCrypto
import WalletCore

extension NetworkServices {
    func reconcileAfterUnlock() async {
        try? await store.nameSenders()
        guard let records = try? await store.localTransfers() else { return }
        await reconcile(records)
    }

    /// Brings pending records up to date. A record turns failed, and stops
    /// holding its account without a word, only on a final answer of the network.
    func reconcile(_ records: [LocalTransfer]) async {
        for record in records where record.item.status == .pending && record.mortality?.exhausted != true {
            guard !Task.isCancelled else { return }
            let item = record.item
            do {
                let chain = try Catalog.chain(item.assetID.chainID)
                if records.contains(where: { $0.item.status == .success && $0.excludes(record) }) {
                    // The payment that took its place landed.
                    try await store.update(item, status: .failed)
                } else if chain.ecosystem == .bitcoin {
                    try await reconcileBitcoin(record)
                } else if let network = chain.ton {
                    let node = TonNode(network: network, session: session)
                    if case let .confirmed(fee) = try await node.finality(item, sender: account(of: record)) {
                        try await store.update(item, status: .success, actualFee: fee)
                    }
                } else if let deployment = chain.iroha, let hash = item.hash {
                    let ledger = IrohaLedger(deployment: deployment, session: session)
                    if case let .confirmed(fee) = try await ledger.finality(hash) {
                        try await store.update(item, status: .success, actualFee: fee)
                    }
                } else if chain.ecosystem == .solana, let signature = item.hash {
                    let age = await store.now.timeIntervalSince(item.timestamp)
                    if case .confirmed = try await solanaFinality(signature, on: chain.id, validity: record.solanaValidity, age: age) {
                        try await store.update(item, status: .success)
                    }
                } else if chain.evmID != nil {
                    if case let .confirmed(fee) = try await receipt(item, chain: chain, included: { _ in }) {
                        try await store.update(item, status: .success, actualFee: fee)
                    }
                } else if let mortality = record.mortality {
                    try await reconcileMortal(record, chain: chain, mortality: mortality)
                } else if let finding = try await indexed(record, chain: chain, sender: account(of: record)) {
                    try await store.update(item, status: finding.verdict == .nothingMoved ? .failed : .success, actualFee: finding.fee)
                }
            } catch WalletError.transferRejected {
                _ = try? await store.update(item, status: .failed)
            } catch { /* Retain pending and retry when activity is next requested. */ }
        }
    }

    private func account(of record: LocalTransfer) async throws -> String {
        if let sender = record.sender { return sender }
        guard let account = try await store.transferAccount(of: store.wallet(record.item.walletID), on: record.item.assetID.chainID) else {
            throw WalletError.walletNotFound
        }
        return account
    }

    /// Older versions persisted only the extrinsic hash. Query it directly where an indexer exists.
    func indexed(_ record: LocalTransfer, chain: Catalog.Network, sender: String?) async throws -> Finding? {
        let item = record.item
        guard let hash = item.hash, let sender, Self.readsHistory(of: chain) else { return nil }
        let rows = try await history(chain, wallet: item.walletID, address: sender, hash: hash)
        guard let row = rows.first(where: {
            $0.hash?.lowercased() == hash.lowercased() && $0.direction == item.direction &&
                $0.amount == item.amount && $0.assetID == item.assetID && $0.counterparty == item.counterparty
        }) else { return nil }
        return Finding(row.status == .failed ? .nothingMoved : .reachedNetwork, isFinal: true, fee: row.fee)
    }

    private func reconcileMortal(_ record: LocalTransfer, chain: Catalog.Network, mortality: MortalTransfer) async throws {
        guard chain.prefix != nil, mortality.birth <= UInt64.max - MortalTransfer.period else { return }
        let head = try await blockHash(chain.id)
        let height = try await substrateHeight(chain.id, block: head)
        if height < mortality.birth + MortalTransfer.period {
            guard let nonce = try await finalizedNonce(account(of: record), chain: chain, block: head),
                  nonce > UInt64(mortality.nonce) else { return }
        }
        switch try await searchEra(record.item, chain: chain.id, mortality: mortality, height: height) {
        case .succeeded: try await store.update(record.item, status: .success)
        case .failed: try await store.update(record.item, status: .failed)
        case .absent:
            // No block of the era has it. The nonce of a later finalized block tells whether it can never land.
            let nonce = try await finalizedNonce(account(of: record), chain: chain, block: head)
            guard HoldRule.substrate(recorded: mortality.nonce, birth: mortality.birth, period: MortalTransfer.period,
                                     head: height, nonce: nonce, search: .absent) == .nothingMoved else { return }
            try await store.update(record.item, status: .failed)
        case .unread: break
        }
    }

    func substrateHeight(_ id: ChainID, block: String) async throws -> UInt64 {
        guard let header = try await rpc(id, "chain_getHeader", [block]) as? [String: Any],
              let number = header["number"], let height = try UInt64(exactly: Self.quantity(number)) else {
            throw WalletError.network("Missing block height.")
        }
        return height
    }

    /// The account's nonce in the state of this block, so that it and the
    /// block's height cannot come from two servers or two forks.
    func finalizedNonce(_ address: String?, chain: Catalog.Network, block: String) async throws -> UInt64? {
        guard let address, let prefix = chain.prefix else { return nil }
        let key = try SS58AddressFactory().accountId(fromAddress: address, type: prefix)
        let rt = try await runtime(chain.id, block: block)
        guard let account = try await value(rt, chain.id, block: block, module: "System", name: "Account", keys: [key]) else {
            return 0
        }
        return try UInt64(exactly: SubstrateRuntime.number(account["nonce"]))
    }

    /// Looks for the payment in the finalized blocks that could contain this signed era.
    /// Checkpoints complete batches.
    func searchEra(_ item: ActivityItem, chain id: ChainID, mortality: MortalTransfer, height: UInt64) async throws -> HoldRule.EraSearch {
        guard let hash = item.hash, mortality.birth <= UInt64.max - MortalTransfer.period else { return .unread }
        let end = mortality.birth + MortalTransfer.period
        let last = min(height, end - 1)
        var cursor = mortality.nextHeight ?? mortality.birth
        while cursor <= last {
            try Task.checkCancellation()
            let batch = cursor + min(3, last - cursor)
            let match = try await withThrowingTaskGroup(of: (String, String, Int)?.self) { group in
                for number in cursor ... batch {
                    group.addTask {
                        guard let block = try await self.rpc(id, "chain_getBlockHash", [number]) as? String else {
                            throw WalletError.network("Finalized block unavailable.")
                        }
                        let (parent, calls) = try await self.finalizedBody(id, block: block)
                        return try Self.extrinsicIndex(hash, in: calls).map { (block, parent, $0) }
                    }
                }
                for try await found in group {
                    if let found {
                        group.cancelAll(); return found as (String, String, Int)?
                    }
                }
                return nil
            }
            if let (block, parent, index) = match {
                do { try await dispatch(id, block: block, parent: parent, index: index) }
                catch WalletError.transferRejected { return .failed }
                return .succeeded
            }
            cursor = batch + 1
            var checkpoint = mortality
            checkpoint.nextHeight = cursor
            checkpoint.exhausted = cursor == end
            try await store.update(item, status: .pending, scanned: checkpoint)
        }
        return cursor >= end ? .absent : .unread
    }
}
