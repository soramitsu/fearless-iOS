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

    func accountData(
        _ keys: [String], length: Int, minContextSlot: UInt64? = nil
    ) async throws -> [String: SolanaChainAccount] {
        var found = [String: SolanaChainAccount]()
        var options: [String: Any] = ["commitment": "confirmed", "encoding": "base64", "dataSlice": ["offset": 0, "length": length]]
        if let minContextSlot { options["minContextSlot"] = minContextSlot }
        for start in stride(from: 0, to: keys.count, by: 100) {
            let batch = Array(keys[start..<min(start + 100, keys.count)])
            let result = try await rpc(.solanaMainnet, "getMultipleAccounts", [batch, options]) as? [String: Any]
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
        try await store.sign(payload, address: address, walletID: walletID, approval: approval)
    }

    func sign(_ payload: SolanaDAppPayload, address: String, walletID: WalletID, approval: UserApproval, review: SolanaDAppReview) async throws -> SolanaDAppSignature {
        guard case .swap = review, case let .transaction(encoded) = payload else {
            guard try self.review(payload, address: address) == review else { throw SolanaSwapError.stale }
            return try await sign(payload, address: address, walletID: walletID, approval: approval)
        }
        guard try await store.address(of: walletID, on: .solanaMainnet) == address else { throw SolanaSwapError.accounts }
        guard try await prepareReview(payload, address: address) == review else { throw SolanaSwapError.stale }
        let transaction = try SolanaCompiledTransaction(base64: encoded)
        let signature = try await store.sign(transaction.message, walletID: walletID, ecosystem: .solana, approval: approval)
        return try SolanaDAppSignature(signature: SolanaWire.base58(signature), transaction: transaction.signed(with: signature, by: address).base64EncodedString())
    }

    func broadcast(_ signed: SolanaDAppSignature) async throws -> String {
        guard let encoded = signed.transaction else { throw SolanaSwapError.malformed }
        let tx = try SolanaCompiledTransaction(base64: encoded)
        guard tx.signatures.allSatisfy({ $0.contains(where: { $0 != 0 }) }),
              tx.signatures.contains(where: { SolanaWire.base58($0) == signed.signature }) else { throw SolanaSwapError.accounts }
        let primary = SolanaWire.base58(tx.signatures[0])
        try await submitSolana(tx.wire, hash: primary, on: .solanaMainnet)
        return primary
    }
}
