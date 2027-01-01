import BigInt
import Foundation
import WalletCore

extension NetworkServices: SolanaDAppSigning {
    nonisolated func review(_ payload: SolanaDAppPayload, address: String) throws -> SolanaDAppReview {
        try store.review(payload, address: address)
    }

    func prepareReview(_ payload: SolanaDAppPayload, address: String) async throws -> SolanaDAppReview {
        if let simple = try? review(payload, address: address) { return simple }
        guard case let .transaction(encoded) = payload else { return try review(payload, address: address) }
        let tx = try SolanaCompiledTransaction(base64: encoded)
        let tableKeys = Array(Set(tx.lookups.map(\.table))).sorted()
        let tables = try await accountData(tableKeys, length: 56 + 256 * 32).mapValues { account -> [String] in
            guard account.program == "AddressLookupTab1e1111111111111111111111111",
                  !account.executable, account.space == account.bytes.count,
                  account.bytes.count >= 56, (account.bytes.count - 56).isMultiple(of: 32),
                  account.bytes.starts(with: [1, 0, 0, 0] + Array(repeating: UInt8.max, count: 8)) else {
                throw SolanaSwapError.accounts
            }
            return stride(from: 56, to: account.bytes.count, by: 32).map { account.key(at: $0)! }
        }
        let all = try tx.resolved(tables)
        let plan = try SolanaSwapPlan(transaction: tx, keys: all, wallet: address)
        var accounts = try await accountData(all, length: 165)
        guard tx.instructions.allSatisfy({ accounts[all[$0.program]]?.executable == true }) else { throw SolanaSwapError.accounts }
        // Legacy instructions can omit the mint addresses. Read them from the actual token accounts.
        let implicitMints = [plan.swap.source, plan.swap.destination].compactMap { accounts[$0]?.key(at: 0) }
        let missing = Set(implicitMints).subtracting(all)
        if !missing.isEmpty { accounts.merge(try await accountData(missing.sorted(), length: 165)) { existing, _ in existing } }
        let options = ["commitment": "confirmed"]
        let fee = try await rpc(.solanaMainnet, "getFeeForMessage", [tx.message.base64EncodedString(), options]) as? [String: Any]
        guard let value = fee?["value"], !(value is NSNull) else { throw SolanaSwapError.stale }
        let rent = try await Self.solanaInteger(rpc(.solanaMainnet, "getMinimumBalanceForRentExemption", [165, options]))
        let rent2022: UInt64
        if accounts.values.contains(where: { $0.program == SolanaPrograms.token2022 && $0.space == 82 }) {
            // The associated token program initializes ImmutableOwner on Token-2022 accounts.
            rent2022 = try await Self.solanaInteger(rpc(.solanaMainnet, "getMinimumBalanceForRentExemption", [170, options]))
        } else { rent2022 = rent }
        return try plan.review(wallet: address, accounts: accounts, writable: tx.writableKeys(all), networkFee: Self.solanaInteger(value), rent: rent, rent2022: rent2022)
    }

    /// The most accounts a node reads at once. PublicNode answers more with HTTP 403 (seen on 2026-12-31).
    static func accountLimit(of node: URL) -> Int { node.host == "solana-rpc.publicnode.com" ? 10 : 100 }

    /// Reads these accounts from one node, in parts if it does not read as many at once. With `inOneAnswer` they
    /// all have to be from the same moment, so a node that would need several answers is passed over.
    func accountData(
        _ keys: [String], length: Int, minContextSlot: UInt64? = nil, inOneAnswer: Bool = false
    ) async throws -> [String: SolanaChainAccount] {
        guard !keys.isEmpty else { return [:] }
        var found = [String: SolanaChainAccount]()
        var options: [String: Any] = ["commitment": "confirmed", "encoding": "base64", "dataSlice": ["offset": 0, "length": length]]
        if let minContextSlot { options["minContextSlot"] = minContextSlot }
        let answers: [(params: [Any], answer: Any)]
        do {
            answers = try await rpc(.solanaMainnet, "getMultipleAccounts") { node in
                let limit = Self.accountLimit(of: node)
                guard !inOneAnswer || keys.count <= limit else { return nil }
                return stride(from: 0, to: keys.count, by: limit).map { [Array(keys[$0..<min($0 + limit, keys.count)]), options] }
            }
        } catch let failure as NodesReadTooLittle {
            throw WalletError.network("This payment needs \(keys.count) accounts read at once, and the Solana node in use reads fewer. Nothing was sent. " +
                (failure.isPinned ? "Choose another Solana node in Networks." : "Try again in a few minutes."))
        }
        for (params, answer) in answers {
            guard let batch = params.first as? [String] else { throw SolanaSwapError.accounts }
            let result = answer as? [String: Any]
            if let minContextSlot {
                let slot = try Self.solanaInteger((result?["context"] as? [String: Any])?["slot"])
                guard slot >= minContextSlot else {
                    throw WalletError.network("Solana balances are older than the account list. Refresh and try again.")
                }
            }
            guard let rows = result?["value"] as? [Any], rows.count == batch.count else { throw SolanaSwapError.accounts }
            for (key, row) in zip(batch, rows) where !(row is NSNull) {
                guard let info = row as? [String: Any], let program = info["owner"] as? String, let executable = info["executable"] as? Bool,
                      let data = info["data"] as? [String], data.count == 2, data[1] == "base64", let bytes = Data(base64Encoded: data[0]),
                      bytes.count <= length else { throw SolanaSwapError.accounts }
                found[key] = try SolanaChainAccount(program: program, bytes: bytes, space: Self.solanaInteger(info["space"]), executable: executable)
            }
        }
        return found
    }

    func sign(_ payload: SolanaDAppPayload, address: String, walletID: WalletID, approval: UserApproval) async throws -> SolanaDAppSignature {
        guard case .transaction = payload else {
            return try await store.sign(payload, address: address, walletID: walletID, approval: approval)
        }
        return try await withSettledAccount(on: .solanaMainnet, sender: address) {
            try await store.sign(payload, address: address, walletID: walletID, approval: approval)
        }
    }

    func sign(_ payload: SolanaDAppPayload, address: String, walletID: WalletID, approval: UserApproval, review: SolanaDAppReview) async throws -> SolanaDAppSignature {
        guard case .transaction = payload else {
            return try await signReviewed(payload, address: address, walletID: walletID, approval: approval, review: review)
        }
        return try await withSettledAccount(on: .solanaMainnet, sender: address) {
            try await signReviewed(payload, address: address, walletID: walletID, approval: approval, review: review)
        }
    }

    func signAndSend(_ payload: SolanaDAppPayload, address: String, walletID: WalletID, approval: UserApproval, review: SolanaDAppReview,
                     validate: @escaping @Sendable () async throws -> Void) async throws -> SolanaDAppSignature {
        let chain = try Catalog.chain(.solanaMainnet)
        let slot = try Self.transferSlot(on: chain.id, sender: address)
        let owner = try await store.beginTransfer(slot)
        var trackingSubmission = false
        do {
            let epoch = await store.generation
            _ = try await settleEarlier(on: chain.id, sender: address)
            guard case let .transaction(reviewed) = payload else { throw SolanaSwapError.malformed }
            async let validity = websiteValidity(SolanaCompiledTransaction(base64: reviewed).blockhash, sender: address)
            let signed = try await signReviewed(payload, address: address, walletID: walletID, approval: approval, review: review)
            let tx = try Self.complete(signed), hash = SolanaWire.base58(tx.signatures[0])
            let item = try Self.websiteItem(review, hash: hash, walletID: walletID, chain: chain, at: await store.now)
            let updates = try await trackSubmission(tx.wire, item: item, chain: chain, slot: slot, owner: owner,
                                                    signed: SignedSlot(sender: address),
                                                    solanaValidity: try await validity,
                                                    approvedGeneration: epoch, beforeWrite: validate)
            trackingSubmission = true
            for try await update in updates {
                switch update {
                case .broadcast: return SolanaDAppSignature(signature: hash, transaction: signed.transaction)
                case let .outcomeUnknown(reason): throw WalletError.network(reason + " " + hash)
                case let .failed(reason): throw WalletError.transferRejected(reason)
                default: continue
                }
            }
            throw WalletError.network("Submission status unknown. Check the explorer using " + hash)
        } catch {
            if !trackingSubmission { await store.endTransfer(slot, owner: owner) }
            throw error
        }
    }

    /// A website's transaction with every signature. The first one, of the account
    /// that pays the fee, is the transaction's ID.
    static func complete(_ signed: SolanaDAppSignature) throws -> SolanaCompiledTransaction {
        guard let encoded = signed.transaction else { throw SolanaSwapError.malformed }
        let tx = try SolanaCompiledTransaction(base64: encoded)
        guard tx.signatures.allSatisfy({ $0.contains(where: { $0 != 0 }) }),
              tx.signatures.contains(where: { SolanaWire.base58($0) == signed.signature }) else { throw SolanaSwapError.accounts }
        return tx
    }

    /// The last block in which a website's transaction can land. The website chose the
    /// blockhash, so this Mac only knows an upper limit: that of a newer blockhash. Nil when
    /// no node could give one; the payment is then never taken for expired.
    private func websiteValidity(_ blockhash: String, sender: String) async -> SolanaBlockhashValidity? {
        let recent = ["commitment": "confirmed"]
        guard let known = try? await rpc(.solanaMainnet, "isBlockhashValid", [blockhash, recent]) as? [String: Any],
              known["value"] as? Bool == true, let slot = try? Self.solanaInteger((known["context"] as? [String: Any])?["slot"]),
              // A server behind that slot could still offer an older blockhash.
              let latest = try? await rpc(.solanaMainnet, "getLatestBlockhash", [["commitment": "confirmed", "minContextSlot": slot]]) as? [String: Any],
              let newer = try? Self.solanaInteger((latest["context"] as? [String: Any])?["slot"]), newer >= slot,
              let last = try? Self.solanaInteger((latest["value"] as? [String: Any])?["lastValidBlockHeight"]) else { return nil }
        return SolanaBlockhashValidity(slot: slot, lastValidBlockHeight: last, sender: sender)
    }

    private static func websiteItem(_ review: SolanaDAppReview, hash: String, walletID: WalletID, chain: Catalog.Network,
                                    at date: Date) throws -> ActivityItem {
        var item = ActivityItem(id: chain.id.rawValue + "/" + hash, walletID: walletID, assetID: .native(chain.id), direction: .outgoing,
                                counterparty: nil, amount: .zero(decimals: 9), fee: nil, timestamp: date, status: .pending,
                                hash: hash, explorerURL: chain.explorer?.transactionURL(hash: hash))
        switch review {
        case .message: throw SolanaSwapError.malformed
        case let .transfer(recipient, lamports):
            item.counterparty = recipient
            item.amount = try amount(BigUInt(lamports), decimals: 9)
        case let .swap(swap):
            func asset(_ mint: String) -> AssetID {
                mint == SolanaPrograms.wrapped ? .native(chain.id) : AssetID(chainID: chain.id, key: "spl:" + mint)
            }
            // The review states an exact amount, without a token's trailing zeros.
            let decimals = swap.inputMint == SolanaPrograms.wrapped ? 9 : swap.maximumInput.split(separator: ".").dropFirst().first?.count ?? 0
            item.direction = .swap
            item.assetID = asset(swap.inputMint)
            item.swapOutputAssetID = asset(swap.outputMint)
            item.amount = TokenAmount(decimalString: swap.maximumInput, decimals: decimals, locale: Locale(identifier: "en_US_POSIX"))
                ?? .zero(decimals: decimals)
            item.fee = try amount(BigUInt(swap.networkFeeLamports), decimals: 9)
            item.title = swap.venue + " swap"
        }
        return item
    }

    private func signReviewed(_ payload: SolanaDAppPayload, address: String, walletID: WalletID, approval: UserApproval,
                              review: SolanaDAppReview) async throws -> SolanaDAppSignature {
        guard case .swap = review, case let .transaction(encoded) = payload else {
            guard try self.review(payload, address: address) == review else { throw SolanaSwapError.stale }
            return try await store.sign(payload, address: address, walletID: walletID, approval: approval)
        }
        guard try await store.address(of: walletID, on: .solanaMainnet) == address else { throw SolanaSwapError.accounts }
        guard try await prepareReview(payload, address: address) == review else { throw SolanaSwapError.stale }
        let transaction = try SolanaCompiledTransaction(base64: encoded)
        let signature = try await store.sign(transaction.message, walletID: walletID, ecosystem: .solana, approval: approval)
        return try SolanaDAppSignature(signature: SolanaWire.base58(signature), transaction: transaction.signed(with: signature, by: address).base64EncodedString())
    }
}
