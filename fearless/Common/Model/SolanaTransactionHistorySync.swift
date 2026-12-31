import Foundation

final class SolanaTransactionHistorySync {
    private let client: SolanaIndexerClientProtocol

    init(client: SolanaIndexerClientProtocol) {
        self.client = client
    }

    func history(
        wallet: String,
        assetId: String = UniversalWalletRegistry.solanaMainnet.nativeAsset.id,
        isNative: Bool = true,
        network: UniversalWalletRegistry.SolanaNetwork = UniversalWalletRegistry.solanaMainnet,
        baseURL: String? = nil,
        before: String? = nil,
        limit: Int = SolanaIndexerRoutes.defaultLimit
    ) async throws -> SolanaTransactionHistoryPage {
        let resolvedBaseURL: String
        do {
            resolvedBaseURL = try SolanaIndexerRoutes.normalizeBaseURL(baseURL ?? network.indexerBaseURL.absoluteString)
        } catch {
            throw SolanaTransactionHistoryError.invalidInput
        }
        try validateInputs(
            wallet: wallet,
            assetId: assetId,
            isNative: isNative,
            network: network,
            baseURL: resolvedBaseURL,
            before: before,
            limit: limit
        )

        _ = try await client.verifyServiceInfo(
            baseURL: resolvedBaseURL,
            expectedChainId: network.chainId
        )
        let response = try await client.transactions(
            wallet: wallet,
            baseURL: resolvedBaseURL,
            before: before,
            limit: limit
        )
        guard response.wallet == wallet else {
            throw SolanaTransactionHistoryError.walletMismatch
        }
        guard response.syncedAt > 0 else {
            throw SolanaTransactionHistoryError.invalidPage
        }

        let transactions = response.transactions.compactMap {
            normalizeTransaction(
                $0,
                wallet: wallet,
                assetId: assetId,
                isNative: isNative,
                network: network,
                syncedAtMillis: response.syncedAt
            )
        }
        let pageInfo = UniversalWalletIndexerPageInfo(
            nextCursor: response.nextBefore.flatMap { Self.isBase58Signature($0) ? $0 : nil },
            limit: response.limit,
            total: response.total,
            syncedAtMillis: response.syncedAt
        )
        guard pageInfo.validationErrors().isEmpty else {
            throw SolanaTransactionHistoryError.invalidPage
        }

        return SolanaTransactionHistoryPage(
            wallet: wallet,
            networkId: network.id,
            chainId: network.chainId,
            assetId: assetId,
            isNative: isNative,
            transactions: transactions,
            pageInfo: pageInfo
        )
    }

    private func validateInputs(
        wallet: String,
        assetId: String,
        isNative: Bool,
        network: UniversalWalletRegistry.SolanaNetwork,
        baseURL: String,
        before: String?,
        limit: Int
    ) throws {
        do {
            _ = try SolanaIndexerRoutes.transactionsURL(
                wallet: wallet,
                baseURL: baseURL,
                before: before,
                limit: limit
            )
            if isNative {
                guard assetId == network.nativeAsset.id else {
                    throw SolanaIndexerRouteError.invalidMint
                }
            } else {
                _ = try SolanaIndexerRoutes.tokenMetadataURL(mint: assetId, baseURL: baseURL)
            }
        } catch {
            throw SolanaTransactionHistoryError.invalidInput
        }
    }

    private func normalizeTransaction(
        _ transaction: SolanaWalletTransactionRecord,
        wallet _: String,
        assetId: String,
        isNative: Bool,
        network: UniversalWalletRegistry.SolanaNetwork,
        syncedAtMillis: Int64
    ) -> UniversalWalletIndexedTransaction? {
        guard Self.isBase58Signature(transaction.signature), transaction.slot >= 0 else {
            return nil
        }
        guard let amount = amountDelta(transaction, assetId: assetId, isNative: isNative), !amount.isZero else {
            return nil
        }
        guard let fee = Self.unsignedInteger(transaction.feeLamports ?? "0") else {
            return nil
        }
        let timestampMillis = transaction.timestamp.multipliedReportingOverflow(by: 1000)
        guard !timestampMillis.overflow, timestampMillis.partialValue > 0 else {
            return nil
        }
        let status: UniversalWalletIndexedTransactionStatus
        switch transaction.status {
        case "success":
            status = .confirmed
        case "failed":
            status = .failed
        default:
            return nil
        }

        let indexed = UniversalWalletIndexedTransaction(
            accountId: network.id,
            ecosystem: UniversalWalletEcosystem.solana.rawValue,
            chainId: network.chainId,
            transactionId: transaction.signature,
            status: status,
            direction: amount.isNegative ? .outgoing : .incoming,
            operationType: transaction.solswapRoute == nil ? .transfer : .swap,
            timestampMillis: timestampMillis.partialValue,
            amount: amount.absoluteDigits,
            assetId: assetId,
            feeAmount: fee,
            feeAssetId: network.nativeAsset.id,
            counterpartyAddress: nil,
            blockNumber: String(transaction.slot),
            cursor: transaction.signature,
            explorerUrl: nil,
            syncedAtMillis: syncedAtMillis
        )

        return indexed.validationErrors().isEmpty ? indexed : nil
    }

    private func amountDelta(
        _ transaction: SolanaWalletTransactionRecord,
        assetId: String,
        isNative: Bool
    ) -> SignedDecimalInteger? {
        if isNative {
            return Self.signedInteger(transaction.nativeBalanceChangeLamports)
        }

        return transaction.tokenBalanceChanges.reduce(nil) { total, change -> SignedDecimalInteger? in
            guard change.mint == assetId, let delta = Self.signedInteger(change.amountDelta) else {
                return total
            }

            return (total ?? .zero).adding(delta)
        }
    }

    private struct SignedDecimalInteger: Equatable {
        static let zero = SignedDecimalInteger(sign: 0, digits: "0")

        let sign: Int
        let digits: String

        var isZero: Bool {
            sign == 0
        }

        var isNegative: Bool {
            sign < 0
        }

        var absoluteDigits: String {
            digits
        }

        init(sign: Int, digits: String) {
            self.sign = digits == "0" ? 0 : sign
            self.digits = Self.trimLeadingZeros(digits)
        }

        func adding(_ other: SignedDecimalInteger) -> SignedDecimalInteger {
            if isZero {
                return other
            }
            if other.isZero {
                return self
            }
            if sign == other.sign {
                return SignedDecimalInteger(sign: sign, digits: Self.addDigits(digits, other.digits))
            }

            switch Self.compareDigits(digits, other.digits) {
            case 1:
                return SignedDecimalInteger(sign: sign, digits: Self.subtractDigits(digits, other.digits))
            case -1:
                return SignedDecimalInteger(sign: other.sign, digits: Self.subtractDigits(other.digits, digits))
            default:
                return .zero
            }
        }

        private static func addDigits(_ left: String, _ right: String) -> String {
            var carry = 0
            var result: [Character] = []
            let leftDigits = Array(left.reversed()).map { Int(String($0))! }
            let rightDigits = Array(right.reversed()).map { Int(String($0))! }
            let count = max(leftDigits.count, rightDigits.count)

            for index in 0 ..< count {
                let sum = (index < leftDigits.count ? leftDigits[index] : 0) +
                    (index < rightDigits.count ? rightDigits[index] : 0) +
                    carry
                result.append(Character(String(sum % 10)))
                carry = sum / 10
            }
            if carry > 0 {
                result.append(Character(String(carry)))
            }

            return String(result.reversed())
        }

        private static func subtractDigits(_ left: String, _ right: String) -> String {
            var borrow = 0
            var result: [Character] = []
            let leftDigits = Array(left.reversed()).map { Int(String($0))! }
            let rightDigits = Array(right.reversed()).map { Int(String($0))! }

            for index in 0 ..< leftDigits.count {
                var digit = leftDigits[index] - borrow - (index < rightDigits.count ? rightDigits[index] : 0)
                if digit < 0 {
                    digit += 10
                    borrow = 1
                } else {
                    borrow = 0
                }
                result.append(Character(String(digit)))
            }

            return trimLeadingZeros(String(result.reversed()))
        }

        private static func compareDigits(_ left: String, _ right: String) -> Int {
            if left.count != right.count {
                return left.count > right.count ? 1 : -1
            }
            if left == right {
                return 0
            }

            return left > right ? 1 : -1
        }

        private static func trimLeadingZeros(_ value: String) -> String {
            let trimmed = value.drop { $0 == "0" }
            return trimmed.isEmpty ? "0" : String(trimmed)
        }
    }

    private static func signedInteger(_ value: String?) -> SignedDecimalInteger? {
        guard let value, matches(value, #"^-?(0|[1-9][0-9]*)$"#) else {
            return nil
        }
        if value == "0" || value == "-0" {
            return .zero
        }
        if value.hasPrefix("-") {
            return SignedDecimalInteger(sign: -1, digits: String(value.dropFirst()))
        }

        return SignedDecimalInteger(sign: 1, digits: value)
    }

    private static func unsignedInteger(_ value: String) -> String? {
        matches(value, #"^(0|[1-9][0-9]*)$"#) ? value : nil
    }

    private static func isBase58Signature(_ value: String) -> Bool {
        matches(value, #"^[1-9A-HJ-NP-Za-km-z]{64,128}$"#)
    }

    private static func matches(_ value: String, _ pattern: String) -> Bool {
        value.range(of: pattern, options: .regularExpression) != nil
    }
}

struct SolanaTransactionHistoryPage: Equatable {
    let wallet: String
    let networkId: String
    let chainId: String
    let assetId: String
    let isNative: Bool
    let transactions: [UniversalWalletIndexedTransaction]
    let pageInfo: UniversalWalletIndexerPageInfo
}

enum SolanaTransactionHistoryError: Error, Equatable {
    case invalidInput
    case walletMismatch
    case invalidPage
    case unavailableTransaction
}

/// Finalized transfers from the same cluster-checked endpoints as the balance reader.
/// A token credit to an existing ATA may omit the wallet from the account keys.
struct SolanaRpcHistory {
    typealias Network = UniversalWalletRegistry.SolanaNetwork
    typealias Record = [String: Any]
    private typealias Builder = SolanaTransferTransactionBuilder

    struct Signature: Equatable {
        let value: String
        let slot: UInt64
    }

    struct Page {
        let entries: [UniversalWalletIndexedTransaction]
        let context: PaginationContext?
    }

    let client: SolanaFailoverRpcClient
    let network: Network
    let wallet: String
    let mint: String?
    let precision: UInt16
    var knownAccounts: SolanaTokenAccountBook = .shared

    func page(_ pagination: Pagination) async throws -> Page {
        guard client.expectedGenesisHash == network.genesisHash,
              pagination.count >= 1, try Builder.normalizeRecipientAddress(wallet) == wallet else {
            throw SolanaTransactionHistoryError.invalidInput
        }
        let limit = min(pagination.count, 4)
        // Keep the request budget bounded even on a wallet full of swaps. If the
        // first batch has no payments, look ahead before offering a continuation.
        let scanLimit = 8
        var feeds = ["before": wallet]
        var program: SolanaTokenProgram?
        if let mint {
            guard try Builder.normalizeRecipientAddress(mint) == mint,
                  let account = try await client.accountInfo(address: mint, commitment: .finalized, rpcURL: nil),
                  !account.executable,
                  let owner = [SolanaTokenProgram.splToken, .token2022].first(where: { $0.programAddress == account.owner }) else {
                throw SolanaTransactionHistoryError.invalidInput
            }
            program = owner
            let associated = try Builder.deriveAssociatedTokenAccountAddress(
                walletAddress: wallet, mintAddress: mint, tokenProgram: owner
            )
            feeds["tokenBefore"] = associated
            // Some providers disable the owner index. The canonical account and
            // wallet feeds still work there. Never take an RPC address from a cursor.
            let holdings = try? await client.tokenAccountsByOwner(
                owner: wallet, programId: owner.programAddress, commitment: .finalized, rpcURL: nil
            )
            try Task.checkCancellation()
            let extra = Set((holdings ?? []).filter {
                $0.owner == wallet && $0.mint == mint && $0.decimals == Int(precision)
                    && $0.programId == owner.programAddress && $0.address != associated && $0.address != wallet
                    && (try? Builder.normalizeRecipientAddress($0.address)) == $0.address
            }.map(\.address))
            // While no node lists the accounts, the ones the wallet held before still have their history.
            let known = holdings == nil ? knownAccounts.accounts(owner: wallet).filter { $0.value == mint }.map(\.key) : []
            for address in extra.union(known.filter { $0 != associated }).sorted().prefix(6) {
                feeds["tokenBefore:" + address] = address
            }
        }

        var rows: [String: ArraySlice<Signature>] = [:]
        var next = pagination.context ?? [:]
        for (key, address) in feeds {
            if next[key] == "end" { continue }
            rows[key] = try await client.historySignatures(address: address, before: next[key], limit: scanLimit + 1)[...]
        }

        var entries: [UniversalWalletIndexedTransaction] = []
        var missingBodies = 0
        for index in 0 ..< scanLimit {
            if index >= limit, !entries.isEmpty { break }
            let heads = rows.compactMapValues(\.first)
            guard let signature = heads.values.max(by: {
                ($0.slot, $0.value) < ($1.slot, $1.value)
            }) else { break }
            let sources = heads.filter { $0.value == signature }.keys
            let accounts = Set(sources.compactMap { feeds[$0] })
            do {
                let body = try await client.historyTransaction(signature: signature)
                if let entry = try parse(body, signature: signature, program: program, indexedBy: accounts) {
                    entries.append(entry)
                }
            } catch SolanaTransactionHistoryError.unavailableTransaction {
                // A pruned transaction must not discard the rest of the page.
                missingBodies += 1
            }
            for key in sources {
                rows[key]?.removeFirst()
                next[key] = signature.value
            }
        }
        for (key, remaining) in rows where remaining.isEmpty { next[key] = "end" }
        let hasMore = rows.values.contains { !$0.isEmpty }
        if entries.isEmpty, !hasMore, missingBodies > 0 {
            throw SolanaTransactionHistoryError.unavailableTransaction
        }
        return Page(entries: entries, context: hasMore ? next : nil)
    }

    static func unsigned(_ value: Any?) -> UInt64? {
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else { return nil }
        return UInt64(number.stringValue)
    }

    /// Only a single explicit payment establishes an amount and peer. A raw SOL
    /// balance change may also include fees, rent, swaps or program execution.
    private func parse(
        _ body: Record, signature: Signature, program: SolanaTokenProgram?, indexedBy: Set<String>
    ) throws -> UniversalWalletIndexedTransaction? {
        guard let tx = body["transaction"] as? Record, (tx["signatures"] as? [String])?.first == signature.value,
              Self.unsigned(body["slot"]) == signature.slot,
              let message = tx["message"] as? Record, let accounts = message["accountKeys"] as? [Record],
              let instructions = message["instructions"] as? [Record],
              let meta = body["meta"] as? Record, let error = meta["err"], let fee = Self.unsigned(meta["fee"]) else {
            throw SolanaTransactionHistoryError.invalidPage
        }
        let keys = accounts.compactMap { $0["pubkey"] as? String }
        guard keys.count == accounts.count, Set(keys).count == keys.count, indexedBy.isSubset(of: Set(keys)) else {
            throw SolanaTransactionHistoryError.invalidPage
        }
        // In a shared slot the same transaction can reach the two feed heads on
        // different pages. Only the wallet feed emits a row that names the wallet.
        if !indexedBy.contains(wallet), keys.contains(wallet) { return nil }
        let actions = Array(instructions.drop { $0["programId"] as? String == Builder.computeBudgetProgramAddress })
        guard let timestamp = Self.unsigned(body["blockTime"]), timestamp > 0, timestamp <= UInt64(Int64.max / 1000),
              let instruction = actions.last, let parsed = instruction["parsed"] as? Record,
              let info = parsed["info"] as? Record,
              let source = info["source"] as? String, let destination = info["destination"] as? String,
              let fromIndex = keys.firstIndex(of: source), let toIndex = keys.firstIndex(of: destination) else { return nil }
        let sender: String
        let recipient: String
        let amount: UInt64
        if let mint, let program, actions.count > 2 ||
            (actions.count == 2 && actions.first?["programId"] as? String == program.programAddress) {
            let asset = SolanaTokenMovement.Asset(
                mint: mint, program: program.programAddress, decimals: UInt64(precision),
                allowsWithheldFee: program == .token2022
            )
            guard let movement = SolanaTokenMovement.verified(
                actions: actions, accounts: accounts, meta: meta, asset: asset,
                associatedProgram: Builder.associatedTokenProgramAddress,
                instructionOffset: instructions.count - actions.count
            ), movement.sources.count > 1 else { return nil }
            let incoming = movement.recipient == wallet
            let indexedAccount = incoming ? indexedBy.contains(movement.destination) :
                !indexedBy.isDisjoint(with: movement.sources)
            guard indexedBy.contains(wallet) || indexedAccount else { return nil }
            sender = movement.sender
            recipient = movement.recipient
            amount = incoming ? movement.credit : movement.debit
        } else if let mint, let program {
            guard (1 ... 2).contains(actions.count), instruction["programId"] as? String == program.programAddress,
                  let value = transferAmount(parsed: parsed, info: info, mint: mint),
                  let from = tokenBalance(meta, index: fromIndex, mint: mint, program: program),
                  let to = tokenBalance(meta, index: toIndex, mint: mint, program: program),
                  indexedBy.contains(wallet) || indexedBy.contains(from.owner == wallet ? source : destination) else {
                return nil
            }
            if actions.count == 2 {
                guard actions[0]["programId"] as? String == Builder.associatedTokenProgramAddress,
                      let creation = actions[0]["parsed"] as? Record, let fields = creation["info"] as? Record,
                      ["create", "createIdempotent"].contains(creation["type"] as? String ?? ""),
                      fields["mint"] as? String == mint, fields["account"] as? String == destination,
                      fields["wallet"] as? String == to.owner else { return nil }
            }
            if error is NSNull {
                guard let initial = from.before, initial >= from.after, initial - from.after == value,
                      to.before != nil || actions.count == 2,
                      to.after >= (to.before ?? 0) else { return nil }
                let credit = to.after - (to.before ?? 0)
                guard credit == value || (program == .token2022 && credit < value) else { return nil }
                // Token-2022 can withhold a fee from the credit. Report only the
                // actual increase to a recipient, and the full debit to a sender.
                amount = to.owner == wallet ? credit : value
            } else {
                amount = value
            }
            sender = from.owner
            recipient = to.owner
        } else {
            guard mint == nil, actions.count == 1, parsed["type"] as? String == "transfer",
                  instruction["programId"] as? String == Builder.systemProgramAddress,
                  let lamports = Self.unsigned(info["lamports"]) else { return nil }
            sender = source
            recipient = destination
            amount = lamports
        }

        guard sender != recipient, sender == wallet || recipient == wallet, amount > 0,
              try Builder.normalizeRecipientAddress(sender) == sender,
              try Builder.normalizeRecipientAddress(recipient) == recipient else { return nil }
        let entry = UniversalWalletIndexedTransaction(
            accountId: network.id, ecosystem: UniversalWalletEcosystem.solana.rawValue, chainId: network.chainId,
            transactionId: signature.value, status: error is NSNull ? .confirmed : .failed,
            direction: sender == wallet ? .outgoing : .incoming, operationType: .transfer,
            timestampMillis: Int64(timestamp) * 1000, amount: String(amount), assetId: mint ?? network.nativeAsset.id,
            feeAmount: keys.first == wallet ? String(fee) : nil, feeAssetId: network.nativeAsset.id,
            counterpartyAddress: sender == wallet ? recipient : sender, blockNumber: String(signature.slot),
            cursor: signature.value, explorerUrl: nil, syncedAtMillis: Int64(Date().timeIntervalSince1970 * 1000)
        )
        return entry.validationErrors().isEmpty ? entry : nil
    }

    private func transferAmount(parsed: Record, info: Record, mint: String) -> UInt64? {
        switch parsed["type"] as? String {
        case "transferChecked":
            guard info["mint"] as? String == mint, let amount = info["tokenAmount"] as? Record else { return nil }
            return tokenAmount(amount)
        case "transfer":
            // Legacy SPL instructions omit the mint. Both account snapshots must
            // independently match the requested mint, program and precision.
            guard info["mint"] == nil, let raw = info["amount"] as? String,
                  let value = UInt64(raw), String(value) == raw else { return nil }
            return value
        default:
            return nil
        }
    }

    private func tokenAmount(_ amount: Record) -> UInt64? {
        guard Self.unsigned(amount["decimals"]) == UInt64(precision),
              let raw = amount["amount"] as? String, let value = UInt64(raw), String(value) == raw else { return nil }
        return value
    }

    private struct TokenBalance {
        let owner: String
        let before: UInt64?
        let after: UInt64
    }

    private func tokenBalance(_ meta: Record, index: Int, mint: String, program: SolanaTokenProgram) -> TokenBalance? {
        var owner: String?
        var before: UInt64?
        for field in ["preTokenBalances", "postTokenBalances"] {
            guard let rows = meta[field] as? [Record] else { return nil }
            let matching = rows.filter { Self.unsigned($0["accountIndex"]) == UInt64(index) }
            guard matching.count <= 1 else { return nil }
            guard let record = matching.first else { continue }
            guard let wallet = record["owner"] as? String, record["mint"] as? String == mint,
                  record["programId"] as? String == program.programAddress,
                  owner == nil || owner == wallet, let balance = record["uiTokenAmount"] as? Record,
                  let raw = tokenAmount(balance) else { return nil }
            if field == "postTokenBalances" {
                return TokenBalance(owner: wallet, before: before, after: raw)
            }
            owner = wallet
            before = raw
        }
        return nil
    }
}
