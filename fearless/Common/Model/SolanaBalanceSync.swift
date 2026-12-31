import Foundation

final class SolanaBalanceSync {
    private let client: SolanaIndexerClientProtocol

    init(client: SolanaIndexerClientProtocol) {
        self.client = client
    }

    func balances(
        wallet: String,
        network: UniversalWalletRegistry.SolanaNetwork = UniversalWalletRegistry.solanaMainnet,
        baseURL: String? = nil,
        includeTokenMetadata: Bool = true
    ) async throws -> SolanaBalanceSyncResult {
        let resolvedBaseURL = baseURL ?? network.indexerBaseURL.absoluteString
        _ = try SolanaIndexerRoutes.balancesURL(wallet: wallet, baseURL: resolvedBaseURL)

        _ = try await client.verifyServiceInfo(
            baseURL: resolvedBaseURL,
            expectedChainId: network.chainId
        )
        let response = try await client.balances(wallet: wallet, baseURL: resolvedBaseURL)
        guard response.wallet == wallet else {
            throw SolanaBalanceSyncError.walletMismatch
        }
        guard response.syncedAt > 0 else {
            throw SolanaBalanceSyncError.invalidSyncTimestamp
        }

        let native = try nativeBalance(
            response.native,
            wallet: wallet,
            network: network,
            syncedAtMillis: response.syncedAt
        )
        let normalizedTokens = response.tokens.compactMap {
            tokenBalance(
                $0,
                wallet: wallet,
                network: network,
                syncedAtMillis: response.syncedAt
            )
        }
        let metadataByMint = includeTokenMetadata
            ? try await tokenMetadataByMint(normalizedTokens.map(\.source.mint), baseURL: resolvedBaseURL)
            : [:]
        let tokens = normalizedTokens.map { normalized in
            UniversalWalletIndexedAssetBalance(
                accountId: normalized.balance.accountId,
                ecosystem: normalized.balance.ecosystem,
                chainId: normalized.balance.chainId,
                assetId: normalized.balance.assetId,
                amount: normalized.balance.amount,
                decimals: normalized.balance.decimals,
                isNative: normalized.balance.isNative,
                symbol: tokenSymbol(mint: normalized.source.mint, metadata: metadataByMint[normalized.source.mint]),
                name: tokenName(mint: normalized.source.mint, metadata: metadataByMint[normalized.source.mint]),
                uiAmountString: normalized.balance.uiAmountString,
                tokenAccountId: normalized.balance.tokenAccountId,
                contractAddress: normalized.balance.contractAddress,
                tokenProgram: normalized.balance.tokenProgram,
                syncedAtMillis: normalized.balance.syncedAtMillis
            )
        }
        let allBalances = [native] + tokens

        return SolanaBalanceSyncResult(
            wallet: wallet,
            networkId: network.id,
            chainId: network.chainId,
            syncedAtMillis: response.syncedAt,
            nativeBalance: native,
            tokenBalances: tokens,
            balances: allBalances
        )
    }

    private func nativeBalance(
        _ native: SolanaNativeBalance,
        wallet _: String,
        network: UniversalWalletRegistry.SolanaNetwork,
        syncedAtMillis: Int64
    ) throws -> UniversalWalletIndexedAssetBalance {
        guard native.type == "native",
              native.mint == network.nativeAsset.id,
              Self.isUnsignedInteger(native.lamports),
              Self.decimalRange.contains(native.decimals),
              Self.isHumanText(native.uiAmountString, maxLength: 80) else {
            throw SolanaBalanceSyncError.invalidNativeBalance
        }

        let balance = UniversalWalletIndexedAssetBalance(
            accountId: network.id,
            ecosystem: .solana,
            chainId: network.chainId,
            assetId: network.nativeAsset.id,
            amount: native.lamports,
            decimals: native.decimals,
            isNative: true,
            symbol: network.nativeAsset.symbol,
            name: network.name,
            uiAmountString: native.uiAmountString,
            syncedAtMillis: syncedAtMillis
        )
        guard balance.validationErrors().isEmpty else {
            throw SolanaBalanceSyncError.invalidNativeBalance
        }

        return balance
    }

    private func tokenBalance(
        _ token: SolanaTokenBalance,
        wallet: String,
        network: UniversalWalletRegistry.SolanaNetwork,
        syncedAtMillis: Int64
    ) -> NormalizedSolanaTokenBalance? {
        guard token.type == "token",
              token.owner == wallet,
              !token.isNative,
              Self.supportedTokenPrograms.contains(token.program),
              Self.isBase58PublicKey(token.accountAddress),
              Self.isBase58PublicKey(token.mint),
              Self.isBase58PublicKey(token.programId),
              Self.isUnsignedInteger(token.amount),
              Self.decimalRange.contains(token.decimals),
              Self.isHumanText(token.uiAmountString, maxLength: 80) else {
            return nil
        }

        let balance = UniversalWalletIndexedAssetBalance(
            accountId: network.id,
            ecosystem: .solana,
            chainId: network.chainId,
            assetId: token.mint,
            amount: token.amount,
            decimals: token.decimals,
            isNative: false,
            symbol: Self.shortenMint(token.mint),
            name: token.mint,
            uiAmountString: token.uiAmountString,
            tokenAccountId: token.accountAddress,
            contractAddress: token.mint,
            tokenProgram: token.program,
            syncedAtMillis: syncedAtMillis
        )

        guard balance.validationErrors().isEmpty else {
            return nil
        }

        return NormalizedSolanaTokenBalance(source: token, balance: balance)
    }

    private func tokenMetadataByMint(
        _ mints: [String],
        baseURL: String
    ) async throws -> [String: SolanaTokenMetadata] {
        let uniqueMints = Array(Set(mints)).sorted()
        guard !uniqueMints.isEmpty else {
            return [:]
        }

        var metadataByMint: [String: SolanaTokenMetadata] = [:]
        do {
            for chunk in uniqueMints.chunked(size: SolanaIndexerRoutes.maxMetadataBatchSize) {
                let response = try await client.tokenMetadataBatch(mints: chunk, baseURL: baseURL)
                response.tokens.forEach { metadata in
                    if metadata.exists, Self.isBase58PublicKey(metadata.mint) {
                        metadataByMint[metadata.mint] = metadata
                    }
                }
            }
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            return [:]
        }

        return metadataByMint
    }

    private func tokenSymbol(mint: String, metadata: SolanaTokenMetadata?) -> String {
        Self.safeHumanText(metadata?.symbol, maxLength: 32) ?? Self.shortenMint(mint)
    }

    private func tokenName(mint: String, metadata: SolanaTokenMetadata?) -> String {
        Self.safeHumanText(metadata?.name, maxLength: 96) ?? mint
    }

    private struct NormalizedSolanaTokenBalance {
        let source: SolanaTokenBalance
        let balance: UniversalWalletIndexedAssetBalance
    }

    private static let decimalRange = 0 ... 255
    private static let supportedTokenPrograms: Set<String> = ["spl-token", "token-2022"]

    private static func isUnsignedInteger(_ value: String) -> Bool {
        matches(value, #"^(0|[1-9][0-9]*)$"#)
    }

    private static func isBase58PublicKey(_ value: String) -> Bool {
        matches(value, #"^[1-9A-HJ-NP-Za-km-z]{32,44}$"#)
    }

    private static func isHumanText(_ value: String, maxLength: Int) -> Bool {
        let normalized = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return !normalized.isEmpty &&
            normalized.count <= maxLength &&
            normalized.rangeOfCharacter(from: .controlCharacters) == nil
    }

    private static func safeHumanText(_ value: String?, maxLength: Int) -> String? {
        guard let normalized = value?.trimmingCharacters(in: .whitespacesAndNewlines),
              isHumanText(normalized, maxLength: maxLength) else {
            return nil
        }

        return normalized
    }

    private static func shortenMint(_ mint: String) -> String {
        guard mint.count > 12 else {
            return mint
        }

        return "\(mint.prefix(4))...\(mint.suffix(4))"
    }

    private static func matches(_ value: String, _ pattern: String) -> Bool {
        value.range(of: pattern, options: .regularExpression) != nil
    }
}

/// Reads SOL and SPL token balances straight from Solana JSON-RPC (`getBalance`, and the token
/// accounts that `SolanaTokenListing` finds) through the failover node list. Mainnet balances
/// never depend on the SORA indexer, which serves testnet.
final class SolanaRpcBalanceSync {
    /// Solana mainnet over the public nodes (and the build's provider, if it has one).
    static let mainnet: SolanaRpcBalanceSync? = SolanaFailoverRpcClient.mainnet.map {
        SolanaRpcBalanceSync(rpcClient: $0, listing: .mainnet)
    }

    private let rpcClient: SolanaRpcClientProtocol
    private let listing: SolanaTokenListing
    private let now: () -> Date

    /// By default the nodes alone list the token accounts.
    init(
        rpcClient: SolanaRpcClientProtocol,
        listing: SolanaTokenListing = SolanaTokenListing(),
        now: @escaping () -> Date = Date.init
    ) {
        self.rpcClient = rpcClient
        self.listing = listing
        self.now = now
    }

    /// SOL alone, which needs nothing from the token accounts.
    func nativeBalance(
        wallet: String,
        network: UniversalWalletRegistry.SolanaNetwork
    ) async throws -> UniversalWalletIndexedAssetBalance {
        guard try SolanaRpcRoutes.normalizePublicKey(wallet) == wallet else {
            throw SolanaBalanceSyncError.walletMismatch
        }
        let rpcClient = try rpcClient.bound(toGenesisHash: network.genesisHash)
        let lamports = try await rpcClient.balance(address: wallet, commitment: .confirmed, rpcURL: nil)
        return try Self.native(lamports, network: network, syncedAtMillis: Int64(now().timeIntervalSince1970 * 1000))
    }

    /// What a payment of `mint` can spend. While nobody lists the wallet's accounts, the accounts of that token whose
    /// addresses are known still are read, so a token the wallet holds can be sent; the result then says that others
    /// may exist (`tokenBalancesUnavailable`).
    func balances(
        wallet: String,
        network: UniversalWalletRegistry.SolanaNetwork,
        mint: String
    ) async throws -> SolanaBalanceSyncResult {
        try await read(wallet: wallet, network: network, rpcURL: nil, purpose: .payment(mint: mint))
    }

    /// `rpcURL` names the node to start with; nil starts at the top of the client's list.
    /// Every read must succeed: a send needs the token accounts it spends from.
    func balances(
        wallet: String,
        network: UniversalWalletRegistry.SolanaNetwork,
        rpcURL: String? = nil
    ) async throws -> SolanaBalanceSyncResult {
        try await read(wallet: wallet, network: network, rpcURL: rpcURL, purpose: .everything)
    }

    /// The portfolio's read. SOL does not wait on the token accounts: some public nodes serve
    /// `getBalance` but refuse `getTokenAccountsByOwner`. When nobody lists the token accounts,
    /// the result says so (`tokenBalancesUnavailable`) and carries SOL and the amounts found in
    /// accounts whose addresses are known. It never reports "no tokens", so the caller keeps the
    /// other token balances it last knew.
    func portfolioBalances(
        wallet: String,
        network: UniversalWalletRegistry.SolanaNetwork,
        rpcURL: String?
    ) async throws -> SolanaBalanceSyncResult {
        try await read(wallet: wallet, network: network, rpcURL: rpcURL, purpose: .portfolio)
    }

    private enum Purpose: Equatable {
        case everything
        case portfolio
        case payment(mint: String)
    }

    private func read(
        wallet: String,
        network: UniversalWalletRegistry.SolanaNetwork,
        rpcURL: String?,
        purpose: Purpose
    ) async throws -> SolanaBalanceSyncResult {
        let normalizedWallet = try SolanaRpcRoutes.normalizePublicKey(wallet)
        guard normalizedWallet == wallet else {
            throw SolanaBalanceSyncError.walletMismatch
        }

        let rpcClient = try rpcClient.bound(toGenesisHash: network.genesisHash)
        let lamports = try await rpcClient.balance(address: wallet, commitment: .confirmed, rpcURL: rpcURL)
        var tokenAccounts: [SolanaParsedTokenAccount] = []
        var readMints: Set<String>?
        var tokenBalancesUnavailable = false
        do {
            let holdings = try await listing.holdings(
                owner: wallet, network: network, client: rpcClient, rpcURL: rpcURL
            )
            tokenAccounts = holdings.accounts
            readMints = holdings.readMints
            if case let .payment(mint) = purpose, let read = holdings.readMints, !read.contains(mint) {
                // The list may leave this token out: look where the wallet would hold it.
                let found = try await listing.knownHoldings(
                    owner: wallet, network: network, mint: mint, client: rpcClient, rpcURL: rpcURL
                ).filter { $0.amount != "0" }
                tokenAccounts += found
                tokenBalancesUnavailable = found.isEmpty
            }
        } catch {
            if purpose == .everything || error is CancellationError {
                throw error
            }
            var mint: String?
            if case let .payment(paid) = purpose { mint = paid }
            do {
                // Only what was found counts: an account that is missing or empty says nothing about the token's others.
                tokenAccounts = try await listing.knownHoldings(
                    owner: wallet, network: network, mint: mint, client: rpcClient, rpcURL: rpcURL
                ).filter { $0.amount != "0" }
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                tokenAccounts = []
            }
            if mint != nil, tokenAccounts.isEmpty { throw error }
            tokenBalancesUnavailable = true
        }

        let syncedAtMillis = Int64(now().timeIntervalSince1970 * 1000)
        let native = try Self.native(lamports, network: network, syncedAtMillis: syncedAtMillis)

        let tokens = tokenAccounts.compactMap { account -> UniversalWalletIndexedAssetBalance? in
            // Wrapped SOL is SOL the wallet already counts natively once unwrapped; an account
            // another owner holds is not this wallet's balance.
            guard account.owner == wallet, !account.isNative,
                  let programName = Self.programName(account.programId) else {
                return nil
            }

            let balance = UniversalWalletIndexedAssetBalance(
                accountId: network.id,
                ecosystem: .solana,
                chainId: network.chainId,
                assetId: account.mint,
                amount: account.amount,
                decimals: account.decimals,
                isNative: false,
                symbol: Self.shortenMint(account.mint),
                name: account.mint,
                uiAmountString: account.uiAmountString,
                tokenAccountId: account.address,
                contractAddress: account.mint,
                tokenProgram: programName,
                syncedAtMillis: syncedAtMillis
            )
            return balance.validationErrors().isEmpty ? balance : nil
        }

        return SolanaBalanceSyncResult(
            wallet: wallet,
            networkId: network.id,
            chainId: network.chainId,
            syncedAtMillis: syncedAtMillis,
            nativeBalance: native,
            tokenBalances: tokens,
            balances: [native] + tokens,
            tokenBalancesUnavailable: tokenBalancesUnavailable,
            readTokenMints: readMints,
            frozenTokenAccounts: Set(tokenAccounts.filter { $0.state == "frozen" }.map(\.address))
        )
    }

    private static func native(
        _ lamports: Int64,
        network: UniversalWalletRegistry.SolanaNetwork,
        syncedAtMillis: Int64
    ) throws -> UniversalWalletIndexedAssetBalance {
        let native = UniversalWalletIndexedAssetBalance(
            accountId: network.id,
            ecosystem: .solana,
            chainId: network.chainId,
            assetId: network.nativeAsset.id,
            amount: String(lamports),
            decimals: network.nativeAsset.decimals,
            isNative: true,
            symbol: network.nativeAsset.symbol,
            name: network.name,
            syncedAtMillis: syncedAtMillis
        )
        guard native.validationErrors().isEmpty else {
            throw SolanaBalanceSyncError.invalidNativeBalance
        }
        return native
    }

    /// The names the SORA indexer contract used, which the rest of the wallet already checks.
    private static func programName(_ programId: String) -> String? {
        switch programId {
        case SolanaTransferTransactionBuilder.splTokenProgramAddress:
            return "spl-token"
        case SolanaTransferTransactionBuilder.token2022ProgramAddress:
            return "token-2022"
        default:
            return nil
        }
    }

    private static func shortenMint(_ mint: String) -> String {
        guard mint.count > 12 else {
            return mint
        }

        return "\(mint.prefix(4))...\(mint.suffix(4))"
    }
}

struct SolanaBalanceSyncResult: Equatable {
    let wallet: String
    let networkId: String
    let chainId: String
    let syncedAtMillis: Int64
    let nativeBalance: UniversalWalletIndexedAssetBalance
    let tokenBalances: [UniversalWalletIndexedAssetBalance]
    let balances: [UniversalWalletIndexedAssetBalance]
    /// Nobody listed the token accounts: `tokenBalances` holds at most the tokens found in
    /// accounts whose addresses are known. The wallet may hold others.
    var tokenBalancesUnavailable = false
    /// The mints that were read, when the list of token accounts may leave others out; nil when
    /// it leaves none out. A token that is neither here nor in `tokenBalances` keeps its last
    /// known balance.
    var readTokenMints: Set<String>?
    var frozenTokenAccounts: Set<String> = []
}

enum SolanaBalanceSyncError: Error, Equatable {
    case walletMismatch
    case invalidSyncTimestamp
    case invalidNativeBalance
    /// SOL was read but no node returned the token accounts.
    case tokenBalancesUnavailable
}

private extension Array {
    func chunked(size: Int) -> [[Element]] {
        stride(from: 0, to: count, by: size).map {
            Array(self[$0 ..< Swift.min($0 + size, count)])
        }
    }
}
