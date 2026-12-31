import Foundation

final class SolanaSendService {
    private let rpcClient: SolanaRpcClientProtocol
    private let balanceProvider: SolanaSendBalanceProvider?

    init(
        rpcClient: SolanaRpcClientProtocol,
        balanceProvider: SolanaSendBalanceProvider? = nil
    ) {
        self.rpcClient = rpcClient
        self.balanceProvider = balanceProvider
    }

    func prepare(_ request: SolanaSendRequest) async throws -> SolanaPreparedTransferTransaction {
        try SolanaTransferTransactionBuilder.requireLamports(request.lamports)
        _ = try SolanaTransferTransactionBuilder.normalizeRecipientAddress(request.recipientAddress)

        let account: SolanaAccount
        do {
            account = try SolanaKeyDerivation.deriveAccount(
                mnemonic: request.mnemonic,
                passphrase: request.passphrase,
                derivationPath: request.derivationPath
            )
        } catch {
            throw SolanaSendServiceError.invalidAccount
        }

        let blockhash = try await rpcClient.latestBlockhash(
            commitment: request.commitment,
            rpcURL: request.rpcURL
        )
        let unsigned = try SolanaTransferTransactionBuilder.buildNativeTransfer(
            senderAddress: account.address,
            recipientAddress: request.recipientAddress,
            lamports: request.lamports,
            recentBlockhash: blockhash.value.blockhash,
            computeBudget: request.computeBudget
        )
        let feeResponse = try await rpcClient.feeForMessage(
            unsigned.messageBase64,
            commitment: request.commitment,
            rpcURL: request.rpcURL
        )
        let fee = feeResponse.value

        guard let fee else {
            throw SolanaSendServiceError.feeUnavailable
        }

        if request.validateBalance {
            let balance = try await requireSufficientSolBalance(
                wallet: account.address,
                requiredLamports: try Self.addUnsignedLamports(request.lamports, fee)
            )
            if let rentRules = request.rentRules, let balance {
                try Self.checkRentRules(
                    rentRules,
                    lamports: request.lamports,
                    feeLamports: fee,
                    senderBalance: balance
                )
            }
        }

        try await rpcClient.verifyCluster(rpcURL: request.rpcURL)
        try SolanaSendAuthorization.requireCurrent()
        let signed = try SolanaTransactionSigner.signSerializedTransaction(
            mnemonic: request.mnemonic,
            transactionBase64: unsigned.transactionBase64,
            expectedSigner: account.address,
            derivationPath: request.derivationPath,
            passphrase: request.passphrase
        )
        let simulation: SolanaSimulationResponse?
        if request.simulateBeforeSend {
            let response = try await rpcClient.simulateTransaction(
                signed.signedTransactionBase64,
                options: request.simulationOptions,
                rpcURL: request.rpcURL
            )
            if response.value.errorJSON != nil {
                throw SolanaSendServiceError.simulationFailed
            }
            simulation = response
        } else {
            simulation = nil
        }

        return SolanaPreparedTransferTransaction(
            blockhash: blockhash,
            feeLamports: fee,
            signed: signed,
            simulation: simulation,
            unsigned: unsigned
        )
    }

    func send(_ request: SolanaSendRequest) async throws -> SolanaSentTransferTransaction {
        let prepared = try await prepare(request)
        let signature = try await rpcClient.sendRawTransaction(
            prepared.signed.signedTransactionBase64,
            options: request.broadcastOptions,
            rpcURL: request.rpcURL
        )

        guard signature == prepared.signed.signatureBase58 else {
            throw SolanaSendServiceError.broadcastSignatureMismatch
        }

        return SolanaSentTransferTransaction(
            prepared: prepared,
            signature: signature
        )
    }

    func prepareTokenTransfer(
        _ request: SolanaTokenSendRequest,
        expectedDestinationExists: Bool? = nil,
        sourcePlan: SolanaTokenPlan? = nil,
        reviewedCosts: SolanaTokenCosts? = nil,
        newAccountSize: Int? = nil
    ) async throws -> SolanaPreparedTokenTransferTransaction {
        let account: SolanaAccount
        do {
            account = try SolanaKeyDerivation.deriveAccount(
                mnemonic: request.mnemonic,
                passphrase: request.passphrase,
                derivationPath: request.derivationPath
            )
        } catch {
            throw SolanaSendServiceError.invalidAccount
        }

        try validateToken2022TransferPolicy(request)

        let blockhash = try await rpcClient.latestBlockhash(
            commitment: request.commitment,
            rpcURL: request.rpcURL
        )
        let (destinationAssociatedTokenAccount, destinationAssociatedTokenAccountExists) =
            try await resolveDestinationAssociatedTokenAccount(request)
        if let expectedDestinationExists, expectedDestinationExists != destinationAssociatedTokenAccountExists {
            throw SolanaSendServiceError.tokenBalanceMismatch
        }
        let unsigned = try SolanaTransferTransactionBuilder.buildTokenSendChecked(
            ownerAddress: account.address,
            sourceTokenAccount: request.sourceTokenAccount,
            destinationTokenAccount: destinationAssociatedTokenAccountExists
                ? destinationAssociatedTokenAccount
                : request.destinationTokenAccount,
            mintAddress: request.mintAddress,
            rawAmount: request.rawAmount,
            decimals: request.decimals,
            recentBlockhash: blockhash.value.blockhash,
            tokenProgram: request.tokenProgram,
            extraAccounts: request.extraAccounts,
            destinationWalletAddress: destinationAssociatedTokenAccountExists
                ? nil
                : request.destinationWalletAddress,
            associatedTokenAccountInstruction: request.associatedTokenAccountInstruction,
            computeBudget: request.computeBudget,
            sourcePlan: sourcePlan
        )
        let feeResponse = try await rpcClient.feeForMessage(
            unsigned.messageBase64,
            commitment: request.commitment,
            rpcURL: request.rpcURL
        )
        let fee = feeResponse.value

        guard let fee else {
            throw SolanaSendServiceError.feeUnavailable
        }

        if request.validateBalance {
            let rentLamports: Int64
            if unsigned.createsDestinationAssociatedTokenAccount, balanceProvider != nil {
                rentLamports = try await rpcClient.minimumBalanceForRentExemption(
                    dataLength: newAccountSize ?? request.tokenProgram.associatedAccountSize,
                    commitment: request.commitment,
                    rpcURL: request.rpcURL
                )
            } else {
                rentLamports = 0
            }
            if let reviewedCosts, reviewedCosts != SolanaTokenCosts(fee: fee, rent: rentLamports) {
                throw SolanaSendServiceError.tokenBalanceMismatch
            }
            try await requireSufficientTokenTransferBalance(
                wallet: account.address,
                request: request,
                plan: unsigned.sourcePlan,
                requiredNativeLamports: try Self.addUnsignedLamports(fee, rentLamports)
            )
        }

        try await rpcClient.verifyCluster(rpcURL: request.rpcURL)
        try SolanaSendAuthorization.requireCurrent()
        let signed = try SolanaTransactionSigner.signSerializedTransaction(
            mnemonic: request.mnemonic,
            transactionBase64: unsigned.transactionBase64,
            expectedSigner: account.address,
            derivationPath: request.derivationPath,
            passphrase: request.passphrase
        )
        let simulation: SolanaSimulationResponse?
        if request.simulateBeforeSend {
            let response = try await rpcClient.simulateTransaction(
                signed.signedTransactionBase64,
                options: request.simulationOptions,
                rpcURL: request.rpcURL
            )
            if response.value.errorJSON != nil {
                throw SolanaSendServiceError.simulationFailed
            }
            simulation = response
        } else {
            simulation = nil
        }

        return SolanaPreparedTokenTransferTransaction(
            blockhash: blockhash,
            feeLamports: fee,
            signed: signed,
            simulation: simulation,
            unsigned: unsigned
        )
    }

    private func resolveDestinationAssociatedTokenAccount(
        _ request: SolanaTokenSendRequest
    ) async throws -> (String?, Bool) {
        let destinationAssociatedTokenAccount: String?
        if let destinationWalletAddress = request.destinationWalletAddress {
            let associated = try SolanaTransferTransactionBuilder.deriveAssociatedTokenAccountAddress(
                walletAddress: destinationWalletAddress,
                mintAddress: request.mintAddress,
                tokenProgram: request.tokenProgram
            )
            if let requestedDestination = request.destinationTokenAccount?.trimmingCharacters(in: .whitespacesAndNewlines),
               !requestedDestination.isEmpty,
               requestedDestination != associated {
                throw SolanaTransferTransactionError.invalidAssociatedTokenAccount
            }
            destinationAssociatedTokenAccount = associated
        } else {
            destinationAssociatedTokenAccount = nil
        }
        let destinationAssociatedTokenAccountExists: Bool
        if let destinationAssociatedTokenAccount {
            destinationAssociatedTokenAccountExists = try await rpcClient.accountExists(
                address: destinationAssociatedTokenAccount,
                commitment: request.commitment,
                rpcURL: request.rpcURL
            )
        } else {
            destinationAssociatedTokenAccountExists = false
        }
        return (destinationAssociatedTokenAccount, destinationAssociatedTokenAccountExists)
    }

    func sendTokenTransfer(_ request: SolanaTokenSendRequest) async throws -> SolanaSentTokenTransferTransaction {
        let prepared = try await prepareTokenTransfer(request)
        let signature = try await rpcClient.sendRawTransaction(
            prepared.signed.signedTransactionBase64,
            options: request.broadcastOptions,
            rpcURL: request.rpcURL
        )

        guard signature == prepared.signed.signatureBase58 else {
            throw SolanaSendServiceError.broadcastSignatureMismatch
        }

        return SolanaSentTokenTransferTransaction(
            prepared: prepared,
            signature: signature
        )
    }

    /// Returns the SOL balance it checked, when a balance provider is configured.
    @discardableResult
    private func requireSufficientSolBalance(
        wallet: String,
        requiredLamports: String
    ) async throws -> Int64? {
        guard let balanceProvider else {
            return nil
        }

        let balance = try await balanceProvider.nativeBalance(wallet: wallet)
        guard Self.compareUnsignedDecimal(balance.amount, requiredLamports) != .orderedAscending else {
            throw SolanaSendServiceError.insufficientSolBalance
        }

        return Int64(balance.amount)
    }

    /// Solana refuses a transfer that opens an account with less than the rent-exempt minimum
    /// or leaves the sender with more than zero but less than it. Both would only fail in
    /// simulation with a generic error, so they are refused here with the reason.
    static func checkRentRules(
        _ rules: SolanaRentRules,
        lamports: Int64,
        feeLamports: Int64,
        senderBalance: Int64
    ) throws {
        if !rules.recipientExists, lamports < rules.rentExemptMinimumLamports {
            throw SolanaTransferRefusal.amountBelowNewAccountMinimum(
                minimumLamports: rules.rentExemptMinimumLamports
            )
        }

        let spent = lamports.addingReportingOverflow(feeLamports)
        guard !spent.overflow, spent.partialValue <= senderBalance else {
            throw SolanaSendServiceError.insufficientSolBalance
        }
        let remainder = senderBalance - spent.partialValue
        if remainder > 0, remainder < rules.rentExemptMinimumLamports {
            throw SolanaTransferRefusal.remainderBelowAccountMinimum(
                minimumLamports: rules.rentExemptMinimumLamports
            )
        }
    }

    private func requireSufficientTokenTransferBalance(
        wallet: String,
        request: SolanaTokenSendRequest,
        plan: SolanaTokenPlan,
        requiredNativeLamports: String
    ) async throws {
        guard let balanceProvider else {
            return
        }

        let balances = try await balanceProvider.balances(wallet: wallet, mint: request.mintAddress)
        guard Self.compareUnsignedDecimal(balances.nativeBalance.amount, requiredNativeLamports) != .orderedAscending else {
            throw SolanaSendServiceError.insufficientSolBalance
        }
        for debit in plan.debits {
            let matches = balances.tokenBalances.filter { $0.tokenAccountId == debit.address }
            guard let balance = matches.first, !balances.frozenTokenAccounts.contains(debit.address) else {
                throw SolanaSendServiceError.insufficientTokenBalance
            }
            guard matches.count == 1, balance.contractAddress == request.mintAddress,
                  balance.decimals == request.decimals,
                  balance.tokenProgram == request.tokenProgram.balanceProgram else {
                throw SolanaSendServiceError.tokenBalanceMismatch
            }
            guard let available = UInt64(balance.amount), available >= debit.units else {
                throw SolanaSendServiceError.insufficientTokenBalance
            }
        }
    }

    private func validateToken2022TransferPolicy(_ request: SolanaTokenSendRequest) throws {
        guard let metadata = request.tokenMetadata else {
            return
        }
        guard metadata.exists, metadata.mint == request.mintAddress else {
            throw SolanaSendServiceError.tokenMetadataMismatch
        }

        guard metadata.program == request.tokenProgram.balanceProgram,
              metadata.programId.map({ $0 == request.tokenProgram.programAddress }) != false else {
            throw SolanaSendServiceError.tokenMetadataMismatch
        }
        guard request.tokenProgram == .token2022 else {
            return
        }

        let extensions = Set(metadata.extensions ?? [])
        if extensions.contains("nonTransferable") {
            throw SolanaSendServiceError.unsupportedToken2022Extension
        }
        if metadata.transferFeeConfig != nil || extensions.contains("transferFeeConfig"),
           !request.acknowledgeToken2022TransferFee {
            throw SolanaSendServiceError.token2022TransferFeeNotAcknowledged
        }
        if metadata.transferHook != nil || extensions.contains("transferHook"), request.extraAccounts.isEmpty {
            throw SolanaSendServiceError.token2022TransferHookAccountsMissing
        }
    }

    private static func compareUnsignedDecimal(_ left: String, _ right: String) -> ComparisonResult {
        let normalizedLeft = normalizeUnsignedDecimal(left)
        let normalizedRight = normalizeUnsignedDecimal(right)

        guard let normalizedLeft, let normalizedRight else {
            return .orderedAscending
        }
        if normalizedLeft.count != normalizedRight.count {
            return normalizedLeft.count < normalizedRight.count ? .orderedAscending : .orderedDescending
        }
        if normalizedLeft == normalizedRight {
            return .orderedSame
        }

        return normalizedLeft < normalizedRight ? .orderedAscending : .orderedDescending
    }

    private static func normalizeUnsignedDecimal(_ value: String) -> String? {
        guard value.range(of: #"^(0|[1-9][0-9]*)$"#, options: .regularExpression) != nil else {
            return nil
        }

        return value
    }

    private static func addUnsignedLamports(_ left: Int64, _ right: Int64) throws -> String {
        guard left >= 0, right >= 0 else {
            throw SolanaSendServiceError.feeUnavailable
        }

        let added = left.addingReportingOverflow(right)
        guard added.overflow else {
            return String(added.partialValue)
        }

        return addUnsignedDecimal(String(left), String(right))
    }

    private static func addUnsignedDecimal(_ left: String, _ right: String) -> String {
        var leftDigits = left.reversed().map { Int(String($0))! }
        var rightDigits = right.reversed().map { Int(String($0))! }
        let maxCount = max(leftDigits.count, rightDigits.count)
        leftDigits += Array(repeating: 0, count: maxCount - leftDigits.count)
        rightDigits += Array(repeating: 0, count: maxCount - rightDigits.count)

        var carry = 0
        var result: [Int] = []
        for index in 0 ..< maxCount {
            let sum = leftDigits[index] + rightDigits[index] + carry
            result.append(sum % 10)
            carry = sum / 10
        }
        if carry > 0 {
            result.append(carry)
        }

        return result.reversed().map(String.init).joined()
    }
}

/// What the chain says about rent for a native transfer: the rent-exempt minimum of an empty
/// account and whether the recipient's account already exists.
struct SolanaRentRules: Equatable {
    let rentExemptMinimumLamports: Int64
    let recipientExists: Bool
}

struct SolanaSendRequest: Equatable {
    let mnemonic: String
    let recipientAddress: String
    let lamports: Int64
    let passphrase: String
    let derivationPath: String
    let commitment: SolanaRpcCommitment
    let rpcURL: String?
    let simulationOptions: SolanaSimulationOptions
    let broadcastOptions: SolanaBroadcastOptions
    let simulateBeforeSend: Bool
    let validateBalance: Bool
    let computeBudget: SolanaComputeBudget?
    let rentRules: SolanaRentRules?

    init(
        mnemonic: String,
        recipientAddress: String,
        lamports: Int64,
        passphrase: String = "",
        derivationPath: String = UniversalWalletDerivationPaths.solanaDefault,
        commitment: SolanaRpcCommitment = .confirmed,
        rpcURL: String? = nil,
        simulationOptions: SolanaSimulationOptions? = nil,
        broadcastOptions: SolanaBroadcastOptions? = nil,
        simulateBeforeSend: Bool = true,
        validateBalance: Bool = true,
        computeBudget: SolanaComputeBudget? = nil,
        rentRules: SolanaRentRules? = nil
    ) {
        self.mnemonic = mnemonic
        self.recipientAddress = recipientAddress
        self.lamports = lamports
        self.passphrase = passphrase
        self.derivationPath = derivationPath
        self.commitment = commitment
        self.rpcURL = rpcURL
        self.computeBudget = computeBudget
        self.rentRules = rentRules
        self.simulationOptions = simulationOptions ?? SolanaSimulationOptions(
            commitment: commitment,
            replaceRecentBlockhash: false,
            sigVerify: true
        )
        self.broadcastOptions = broadcastOptions ?? SolanaBroadcastOptions(preflightCommitment: commitment)
        self.simulateBeforeSend = simulateBeforeSend
        self.validateBalance = validateBalance
    }
}

struct SolanaPreparedTransferTransaction: Equatable {
    let blockhash: SolanaLatestBlockhashResponse
    let feeLamports: Int64
    let signed: SignedSolanaTransaction
    let simulation: SolanaSimulationResponse?
    let unsigned: SolanaUnsignedTransferTransaction
}

struct SolanaSentTransferTransaction: Equatable {
    let prepared: SolanaPreparedTransferTransaction
    let signature: String
}

struct SolanaTokenCosts: Equatable {
    let fee: Int64
    let rent: Int64
}

struct SolanaTokenSendRequest: Equatable {
    let mnemonic: String
    let sourceTokenAccount: String
    let destinationTokenAccount: String?
    let mintAddress: String
    let rawAmount: Int64
    let decimals: Int
    let passphrase: String
    let derivationPath: String
    let commitment: SolanaRpcCommitment
    let rpcURL: String?
    let tokenProgram: SolanaTokenProgram
    let extraAccounts: [SolanaTokenTransferExtraAccount]
    let tokenMetadata: SolanaTokenMetadata?
    let acknowledgeToken2022TransferFee: Bool
    let destinationWalletAddress: String?
    let associatedTokenAccountInstruction: SolanaAssociatedTokenAccountInstruction
    let simulationOptions: SolanaSimulationOptions
    let broadcastOptions: SolanaBroadcastOptions
    let simulateBeforeSend: Bool
    let validateBalance: Bool
    let computeBudget: SolanaComputeBudget?

    init(
        mnemonic: String,
        sourceTokenAccount: String,
        destinationTokenAccount: String? = nil,
        mintAddress: String,
        rawAmount: Int64,
        decimals: Int,
        passphrase: String = "",
        derivationPath: String = UniversalWalletDerivationPaths.solanaDefault,
        commitment: SolanaRpcCommitment = .confirmed,
        rpcURL: String? = nil,
        tokenProgram: SolanaTokenProgram = .splToken,
        extraAccounts: [SolanaTokenTransferExtraAccount] = [],
        tokenMetadata: SolanaTokenMetadata? = nil,
        acknowledgeToken2022TransferFee: Bool = false,
        destinationWalletAddress: String? = nil,
        associatedTokenAccountInstruction: SolanaAssociatedTokenAccountInstruction = .createIdempotent,
        simulationOptions: SolanaSimulationOptions? = nil,
        broadcastOptions: SolanaBroadcastOptions? = nil,
        simulateBeforeSend: Bool = true,
        validateBalance: Bool = true,
        computeBudget: SolanaComputeBudget? = nil
    ) {
        self.mnemonic = mnemonic
        self.computeBudget = computeBudget
        self.sourceTokenAccount = sourceTokenAccount
        self.destinationTokenAccount = destinationTokenAccount
        self.mintAddress = mintAddress
        self.rawAmount = rawAmount
        self.decimals = decimals
        self.passphrase = passphrase
        self.derivationPath = derivationPath
        self.commitment = commitment
        self.rpcURL = rpcURL
        self.tokenProgram = tokenProgram
        self.extraAccounts = extraAccounts
        self.tokenMetadata = tokenMetadata
        self.acknowledgeToken2022TransferFee = acknowledgeToken2022TransferFee
        self.destinationWalletAddress = destinationWalletAddress
        self.associatedTokenAccountInstruction = associatedTokenAccountInstruction
        self.simulationOptions = simulationOptions ?? SolanaSimulationOptions(
            commitment: commitment,
            replaceRecentBlockhash: false,
            sigVerify: true
        )
        self.broadcastOptions = broadcastOptions ?? SolanaBroadcastOptions(preflightCommitment: commitment)
        self.simulateBeforeSend = simulateBeforeSend
        self.validateBalance = validateBalance
    }
}

struct SolanaPreparedTokenTransferTransaction: Equatable {
    let blockhash: SolanaLatestBlockhashResponse
    let feeLamports: Int64
    let signed: SignedSolanaTransaction
    let simulation: SolanaSimulationResponse?
    let unsigned: SolanaUnsignedTokenSendTransaction
}

struct SolanaSentTokenTransferTransaction: Equatable {
    let prepared: SolanaPreparedTokenTransferTransaction
    let signature: String
}

enum SolanaSendServiceError: Error, Equatable {
    case invalidAccount
    case feeUnavailable
    case simulationFailed
    case broadcastSignatureMismatch
    case insufficientSolBalance
    case insufficientTokenBalance
    case tokenBalanceMismatch
    case tokenMetadataMismatch
    case token2022TransferFeeNotAcknowledged
    case token2022TransferHookAccountsMissing
    case unsupportedToken2022Extension
}

protocol SolanaSendBalanceProvider {
    func balances(wallet: String) async throws -> SolanaBalanceSyncResult
    /// What a payment of `mint` can spend, also while nobody lists the wallet's token accounts.
    func balances(wallet: String, mint: String) async throws -> SolanaBalanceSyncResult
    /// SOL alone: a payment of SOL doesn't wait on the token accounts.
    func nativeBalance(wallet: String) async throws -> UniversalWalletIndexedAssetBalance
}

extension SolanaSendBalanceProvider {
    func balances(wallet: String, mint _: String) async throws -> SolanaBalanceSyncResult {
        try await balances(wallet: wallet)
    }

    func nativeBalance(wallet: String) async throws -> UniversalWalletIndexedAssetBalance {
        try await balances(wallet: wallet).nativeBalance
    }
}

final class SolanaBalanceSyncSendBalanceProvider: SolanaSendBalanceProvider {
    private let balanceSync: SolanaBalanceSync
    private let network: UniversalWalletRegistry.SolanaNetwork
    private let baseURL: String?

    init(
        balanceSync: SolanaBalanceSync,
        network: UniversalWalletRegistry.SolanaNetwork = UniversalWalletRegistry.solanaMainnet,
        baseURL: String? = nil
    ) {
        self.balanceSync = balanceSync
        self.network = network
        self.baseURL = baseURL
    }

    func balances(wallet: String) async throws -> SolanaBalanceSyncResult {
        try await balanceSync.balances(
            wallet: wallet,
            network: network,
            baseURL: baseURL,
            includeTokenMetadata: false
        )
    }
}

// MARK: - Ambiguous broadcasts

/// How long the wallet waits for a broadcast transaction to show up confirmed before it
/// answers the user. Solana confirms in about a second; the blockhash expires after roughly
/// 150 blocks (about a minute), which bounds how long an outcome can stay unknown.
struct SolanaConfirmationPolicy: Equatable {
    let timeout: TimeInterval
    let pollInterval: TimeInterval

    static let standard = SolanaConfirmationPolicy(timeout: 30, pollInterval: 1)
}

/// What became of a transfer the wallet tried to send.
enum SolanaTransferOutcome: Equatable {
    /// Confirmed on chain, or accepted by a node and still on its way (`confirmed == false`).
    case sent(signature: String, confirmed: Bool)
    /// The cluster processed it and it failed: the amount did not move, the fee was paid.
    case failedOnChain(signature: String)
    /// Nothing left the wallet, and the reason is known.
    case notSent(SolanaTransferNotSentReason)
    /// It may be with the cluster; the record stays until it lands or expires.
    case unknown(signature: String)
    /// Only one host proved its expiry, which that host's missing history can feign. The record
    /// stays until a second host proves it, one sees it land, or the record is too old to check.
    case expiryUnconfirmed(signature: String)
    /// Its blockhash expired, but the record is too old for any node to prove it never landed
    /// (`SolanaExpiryVerdict`). The record is released once the user has seen this, so the wallet can
    /// send again; the user checks the balance and the transaction first.
    case unverified(signature: String)
    /// The retained payment has no matching original cluster binding, and it is recent enough that it
    /// could still land on its own cluster; no lookup or retry occurred.
    case recoveryUnavailable(signature: String)
    /// Preserved data cannot be read safely; there is no trustworthy signature to look up.
    case recoveryRecordUnreadable
}

enum SolanaTransferNotSentReason: Equatable {
    /// No Solana node could be reached.
    case noConnection
    /// Every node read the transaction and refused it.
    case rejectedByNetwork
    /// Its blockhash expired before any block included it.
    case expired(signature: String)
}

/// What an earlier transfer turned out to be when a new one was about to be signed.
enum SolanaPriorTransferState: Equatable {
    case inProgress
    /// Nothing is pending, or what was pending is settled and the user already knows.
    case clear
    case unreadableRecord
    /// It landed although the user was told its outcome was unknown.
    case sentAfterAll(signature: String)
    /// The user was told it was sent, but it expired without landing or failed on chain.
    case notSentAfterAll(signature: String)
    /// Its blockhash expired, but the record is too old for any node to prove it never landed.
    /// The new transfer stops so the user checks the balance and confirms again; the record is
    /// released once the user has seen why.
    case unverified(signature: String)
    /// It could still land.
    case unresolved(signature: String)
    /// Only one host proved its expiry. The record stays: it may have landed.
    case expiryUnconfirmed(signature: String)
}

/// What an expiry says about a retained transfer, by how many distinct hosts proved it and how
/// long ago it was signed.
enum SolanaExpiryVerdict: Equatable {
    /// Two distinct hosts proved it: nothing left the wallet. The record goes.
    case expired
    /// One host proved it, and its "no trace" can come from a backend that lacks the history.
    /// The nodes still hold that history, so a second host can prove it: the record stays. The
    /// transfer is not sent again, because expired bytes can't land.
    case unconfirmed
    /// Nodes may have pruned the slot, or the signing time is unusable: no number of hosts can
    /// prove it any more, and none need to. The record goes, so sending is never blocked for good,
    /// with a warning.
    case unverified

    /// Distinct hosts whose expiry proof can say a transfer was not sent.
    static let requiredHosts = 2
    /// Nodes keep hours to days of history (about 9 h on api.mainnet-beta.solana.com): an older
    /// transfer can look absent on a node that has pruned its slot.
    static let maxRecordAge: TimeInterval = 6 * 60 * 60

    /// - Parameter hosts: distinct hosts, not endpoints (`SolanaRpcEndpoints.expiryWitnessHost`).
    /// - Parameter recordAge: seconds since the transfer was signed. A signing time in the future
    ///   is unusable.
    init(provingHosts hosts: Int, recordAge: TimeInterval) {
        guard recordAge >= 0, recordAge < Self.maxRecordAge else {
            self = .unverified
            return
        }
        self = hosts >= Self.requiredHosts ? .expired : .unconfirmed
    }
}

/// Hands a signed transaction to the cluster and finds out what became of it. While an
/// earlier transaction for the same account and network could still land, it signs and sends
/// nothing new, whichever wallet sent that one; retrying only ever re-sends the same bytes,
/// which carry the same signature and can land at most once.
///
/// What became of a payment that may have gone through is told by a screen, and the screen can be
/// gone by the time it is known. Such a payment keeps its record as it is until `acknowledge` says
/// that the user has seen the result: an unseen one is told before the next transfer instead.
final class SolanaTransactionBroadcaster {
    private let rpcClient: SolanaRpcClientProtocol
    private let store: SolanaPendingBroadcastStoring
    private let expectedPayer: String
    private let policy: SolanaConfirmationPolicy
    private let unseenResults: SolanaUnseenResults
    private let now: () -> Date
    private let sleep: (TimeInterval) async throws -> Void

    init(
        rpcClient: SolanaRpcClientProtocol,
        expectedPayer: String,
        store: SolanaPendingBroadcastStoring = SolanaPendingBroadcastStore.shared,
        policy: SolanaConfirmationPolicy = .standard,
        unseenResults: SolanaUnseenResults = .shared,
        now: @escaping () -> Date = Date.init,
        sleep: @escaping (TimeInterval) async throws -> Void = { seconds in
            try await Task.sleep(nanoseconds: UInt64(max(0, seconds) * 1_000_000_000))
        }
    ) {
        self.rpcClient = rpcClient
        self.store = store
        self.expectedPayer = expectedPayer
        self.policy = policy
        self.unseenResults = unseenResults
        self.now = now
        self.sleep = sleep
    }

    /// The account whose attempts and payments this broadcaster keeps apart.
    func account(on scope: SolanaPendingBroadcastScope) -> SolanaSendingAccount {
        SolanaSendingAccount(chainId: scope.chainId, address: expectedPayer)
    }

    /// No endpoint may supply the missing identity of a historical retained payment. One that can't
    /// land any more is not reported here: `priorTransferState` releases it.
    func unavailableSignature(for scope: SolanaPendingBroadcastScope) -> String? {
        guard let held = try? heldPayments(for: scope) else { return nil }
        return held.first { !isBound($0.record) && !isUnboundAndOutdated($0.record) }?.record.signature
    }

    /// A synchronous retained-state check never infers clearance from an old RPC result.
    func retainedTransferState(scope: SolanaPendingBroadcastScope) -> SolanaPriorTransferState {
        do {
            guard let snapshot = try heldPayments(for: scope).first else { return .clear }
            return .unresolved(signature: snapshot.record.signature)
        } catch { return .unreadableRecord }
    }

    /// Settles an earlier transfer before a new one is signed, under the same attempt owner.
    func priorTransferState(
        scope: SolanaPendingBroadcastScope,
        rpcURL: String?,
        attempt supplied: SolanaSubmissionRegistry.Attempt? = nil
    ) async -> SolanaPriorTransferState {
        let registry = SolanaSubmissionRegistry.shared, account = account(on: scope)
        guard let attempt = supplied ?? registry.begin(account), registry.owns(attempt, account: account) else {
            return .inProgress
        }
        defer { if supplied == nil { registry.end(attempt) } }
        return await resolvePriorTransfer(scope: scope, rpcURL: rpcURL)
    }

    private func resolvePriorTransfer(
        scope: SolanaPendingBroadcastScope, rpcURL: String?
    ) async -> SolanaPriorTransferState {
        let held: [SolanaPendingBroadcastSnapshot]
        do {
            held = try heldPayments(for: scope)
        } catch { return .unreadableRecord }
        for snapshot in held {
            let state = await resolve(snapshot, scope: scope, rpcURL: rpcURL)
            // One at a time: the user hears about each payment that did not simply settle.
            guard state == .clear else { return state }
        }
        return .clear
    }

    private func resolve(
        _ snapshot: SolanaPendingBroadcastSnapshot, scope: SolanaPendingBroadcastScope, rpcURL: String?
    ) async -> SolanaPriorTransferState {
        let record = snapshot.record
        guard isBound(record) else {
            guard isUnboundAndOutdated(record) else { return .unresolved(signature: record.signature) }
            return unverified(record)
        }
        let resolution: SolanaSignatureResolution
        do {
            resolution = try await self.resolution(of: record, rpcURL: rpcURL)
        } catch { return .unresolved(signature: record.signature) }
        switch resolution {
        case let .landed(status):
            // Told as sent and it landed, or never told and it moved nothing: there is nothing to say.
            let failed = status.errorJSON != nil
            guard failed == record.reportedAsSent else {
                return clear(snapshot) ? .clear : retainedAfterRejectedClear(scope: scope)
            }
            unseenResults.note(.settled, for: record.signature)
            return failed ? .notSentAfterAll(signature: record.signature) : .sentAfterAll(signature: record.signature)
        case let .expired(hosts):
            switch verdict(expiryProvedBy: hosts, for: record) {
            case .unconfirmed:
                return .expiryUnconfirmed(signature: record.signature)
            case .expired:
                guard record.reportedAsSent else {
                    return clear(snapshot) ? .clear : retainedAfterRejectedClear(scope: scope)
                }
                unseenResults.note(.settled, for: record.signature)
                return .notSentAfterAll(signature: record.signature)
            case .unverified:
                return unverified(record)
            }
        case .unprovable where isPastProof(record):
            return unverified(record)
        case .pending, .unprovable: return .unresolved(signature: record.signature)
        }
    }

    private func unverified(_ record: SolanaPendingBroadcast) -> SolanaPriorTransferState {
        unseenResults.note(.settled, for: record.signature)
        return .unverified(signature: record.signature)
    }

    /// The user has seen what became of `signature`. A settled payment is let go; one that a node
    /// accepted but that has not landed yet is marked as told, and the next transfer still checks
    /// that it did. Returns false, and changes nothing, when there was no such result to see. Without
    /// this call the next transfer tells the user what is known by then, and stops once.
    @discardableResult
    func acknowledge(signature: String, scope: SolanaPendingBroadcastScope) -> Bool {
        guard let result = unseenResults.result(for: signature),
              let snapshot = (try? heldPayments(for: scope))?.first(where: { $0.record.signature == signature }) else {
            return false
        }
        let isDone: Bool
        switch result {
        case .settled:
            isDone = clear(snapshot)
        case .accepted:
            isDone = (try? store.markReported(snapshot, for: snapshot.record.scope)) == true
        }
        if isDone {
            unseenResults.forget(signature)
        }
        return isDone
    }

    /// Where a payment is filed, whichever wallet asks.
    private func clear(_ snapshot: SolanaPendingBroadcastSnapshot) -> Bool {
        store.clear(snapshot, for: snapshot.record.scope)
    }

    private func verdict(expiryProvedBy hosts: Set<String>, for record: SolanaPendingBroadcast) -> SolanaExpiryVerdict {
        SolanaExpiryVerdict(provingHosts: hosts.count, recordAge: now().timeIntervalSince(record.createdAt))
    }

    /// So old, or without a usable signing time, that no host's proof is waited for any more.
    private func isPastProof(_ record: SolanaPendingBroadcast) -> Bool {
        verdict(expiryProvedBy: [], for: record) == .unverified
    }

    /// Its cluster is unknown or not the one this wallet uses, so no node here can be asked about it.
    /// Its blockhash ran out long ago on any cluster. A durable nonce never runs out.
    private func isUnboundAndOutdated(_ record: SolanaPendingBroadcast) -> Bool {
        !isBound(record) && isPastProof(record) &&
            (try? record.validatedTransaction(for: record.scope))?.allowsRecentBlockhashExpiry == true
    }

    private func retainedAfterRejectedClear(scope: SolanaPendingBroadcastScope) -> SolanaPriorTransferState {
        let current = retainedTransferState(scope: scope)
        // An unexpected removal is not this attempt's acknowledged clearance.
        return current == .clear ? .inProgress : current
    }

    /// Insert-only retention precedes output. Direct callers share the service attempt gate.
    func broadcast(
        _ signed: SignedSolanaTransaction,
        lastValidBlockHeight: Int64,
        blockhashContextSlot: Int64? = nil,
        scope: SolanaPendingBroadcastScope,
        options: SolanaBroadcastOptions,
        rpcURL: String?,
        attempt supplied: SolanaSubmissionRegistry.Attempt? = nil
    ) async throws -> SolanaTransferOutcome {
        let registry = SolanaSubmissionRegistry.shared, account = account(on: scope)
        guard let attempt = supplied ?? registry.begin(account), registry.owns(attempt, account: account) else {
            throw SolanaPendingBroadcastStoreError.submissionInProgress
        }
        defer { if supplied == nil { registry.end(attempt) } }
        guard (try? heldPayments(for: scope)) != nil else { return .recoveryRecordUnreadable }
        guard let genesisHash = rpcClient.expectedGenesisHash else { throw SolanaRpcClientError.unboundCluster }
        let record = SolanaPendingBroadcast(
            walletId: scope.walletId, chainId: scope.chainId, signature: signed.signatureBase58,
            transactionBase64: signed.signedTransactionBase64, lastValidBlockHeight: lastValidBlockHeight,
            createdAt: now(), reportedAsSent: false,
            genesisHash: genesisHash, blockhashContextSlot: blockhashContextSlot
        )
        guard try record.validatedTransaction(for: scope).accountKeys.first == expectedPayer else {
            throw SolanaPendingBroadcastStoreError.invalidRecord
        }
        let snapshot: SolanaPendingBroadcastSnapshot
        try SolanaSendAuthorization.requireCurrent()
        do { snapshot = try store.admit(record, for: scope) } catch SolanaPendingBroadcastStoreError.unreadableRecord {
            return .recoveryRecordUnreadable
        }
        return await send(snapshot, options: options, rpcURL: rpcURL, isFirstAttempt: true)
    }

    /// Re-sends only the retained bytes and cannot overlap another attempt for this account. Bytes
    /// that a host already proved expired, or that are past any proof, are not sent again: they
    /// can't land. Neither are bytes for another or an unknown cluster.
    func retry(
        signature: String,
        scope: SolanaPendingBroadcastScope,
        options: SolanaBroadcastOptions,
        rpcURL: String?,
        attempt supplied: SolanaSubmissionRegistry.Attempt? = nil
    ) async -> SolanaTransferOutcome? {
        let registry = SolanaSubmissionRegistry.shared, account = account(on: scope)
        guard let attempt = supplied ?? registry.begin(account), registry.owns(attempt, account: account) else { return nil }
        defer { if supplied == nil { registry.end(attempt) } }
        let snapshot: SolanaPendingBroadcastSnapshot
        do {
            let held = try heldPayments(for: scope)
            guard let value = held.first(where: { $0.record.signature == signature }) else { return nil }
            snapshot = value
        } catch { return .recoveryRecordUnreadable }
        let record = snapshot.record
        guard isBound(record) else {
            // Swift 6.4.2 at -O otherwise destroys the snapshot before copying the signature out of it,
            // and the caller receives a freed string. Keep the snapshot alive past the copy.
            return withExtendedLifetime(snapshot) {
                guard isUnboundAndOutdated(record) else {
                    return SolanaTransferOutcome.recoveryUnavailable(signature: record.signature)
                }
                return unverifiedOutcome(of: record)
            }
        }
        switch try? await resolution(of: record, rpcURL: rpcURL) {
        case .expired:
            return await settle(snapshot, rpcURL: rpcURL, acceptedByNode: false)
        case .unprovable where isPastProof(record):
            return await settle(snapshot, rpcURL: rpcURL, acceptedByNode: false)
        case .landed, .unprovable, .pending, nil:
            return await send(snapshot, options: options, rpcURL: rpcURL, isFirstAttempt: false)
        }
    }

    private func resolution(
        of record: SolanaPendingBroadcast,
        rpcURL: String?
    ) async throws -> SolanaSignatureResolution {
        try await rpcClient.resolveSignature(
            record.signature,
            transaction: record.validatedTransaction(for: record.scope),
            blockhashContextSlot: record.blockhashContextSlot,
            rpcURL: rpcURL
        )
    }

    /// Every payment that holds this account, whichever wallet filed it. A payment filed for
    /// another account under this wallet is not one this wallet can judge.
    private func heldPayments(for scope: SolanaPendingBroadcastScope) throws -> [SolanaPendingBroadcastSnapshot] {
        try store.heldSnapshots(for: scope, payer: expectedPayer).map { snapshot in
            let record = snapshot.record
            guard record.scope.chainId == scope.chainId,
                  try record.validatedTransaction(for: record.scope).accountKeys.first == expectedPayer else {
                throw SolanaPendingBroadcastStoreError.unreadableRecord
            }
            return snapshot
        }
    }

    private func isBound(_ record: SolanaPendingBroadcast) -> Bool {
        record.genesisHash != nil && record.genesisHash == rpcClient.expectedGenesisHash
    }

    private func send(
        _ snapshot: SolanaPendingBroadcastSnapshot,
        options: SolanaBroadcastOptions,
        rpcURL: String?,
        isFirstAttempt: Bool
    ) async -> SolanaTransferOutcome {
        let record = snapshot.record
        let failure: SolanaBroadcastFailure
        do {
            let signature = try await rpcClient.sendRawTransaction(
                record.transactionBase64, options: options, rpcURL: rpcURL
            )
            // A node answering with some other signature proves nothing about this one.
            let accepted = signature == record.signature
            return await settle(snapshot, rpcURL: rpcURL, acceptedByNode: accepted)
        } catch let error as SolanaBroadcastFailure {
            failure = error
        } catch {
            failure = SolanaBroadcastFailure(attempts: [SolanaBroadcastAttemptOutcome(error: error)])
        }

        // A first attempt that no node forwarded never existed. Any later attempt is a copy of
        // something that may already be on its way, so a refusal ("already processed",
        // "blockhash not found") proves nothing and only the chain can answer.
        if isFirstAttempt, !failure.mayHaveReachedCluster {
            guard clear(snapshot) else { return .unknown(signature: record.signature) }
            // A node that read the transaction and refused it says more than one that could
            // not be reached.
            return .notSent(failure.someNodeRefused ? .rejectedByNetwork : .noConnection)
        }

        return await settle(snapshot, rpcURL: rpcURL, acceptedByNode: false)
    }

    private func unverifiedOutcome(of record: SolanaPendingBroadcast) -> SolanaTransferOutcome {
        unseenResults.note(.settled, for: record.signature)
        return .unverified(signature: record.signature)
    }

    /// Ends early when the attempt is cancelled, because its screen is gone. Only a payment that did
    /// not go through is let go here; the others wait for `acknowledge`.
    private func settle(
        _ snapshot: SolanaPendingBroadcastSnapshot,
        rpcURL: String?,
        acceptedByNode: Bool
    ) async -> SolanaTransferOutcome {
        let record = snapshot.record
        let deadline = now().addingTimeInterval(policy.timeout)
        var expiryUnconfirmed = false

        repeat {
            if let resolution = try? await resolution(of: record, rpcURL: rpcURL) {
                switch resolution {
                case let .landed(status):
                    guard status.errorJSON != nil else {
                        unseenResults.note(.settled, for: record.signature)
                        return .sent(signature: record.signature, confirmed: true)
                    }
                    guard clear(snapshot) else { return .unknown(signature: record.signature) }
                    return .failedOnChain(signature: record.signature)
                case let .expired(hosts):
                    let verdict = verdict(expiryProvedBy: hosts, for: record)
                    if verdict == .unconfirmed {
                        // A second host may prove it, or one may see it land, before the wait ends.
                        expiryUnconfirmed = true
                        break
                    }
                    guard verdict == .expired else {
                        return unverifiedOutcome(of: record)
                    }
                    guard clear(snapshot) else { return .unknown(signature: record.signature) }
                    return .notSent(.expired(signature: record.signature))
                case .unprovable where isPastProof(record):
                    return unverifiedOutcome(of: record)
                case .pending, .unprovable:
                    break
                }
            }

            guard now() < deadline else {
                break
            }
            do {
                try await sleep(policy.pollInterval)
            } catch {
                break
            }
        } while now() < deadline

        // Whatever a node accepted, a host now says it can no longer land: that is not "sent".
        if expiryUnconfirmed {
            return .expiryUnconfirmed(signature: record.signature)
        }
        // A node accepted it after simulating it; it is on its way. The record stays so the
        // next transfer checks that it really landed. Never report an unaccepted payment as sent.
        guard acceptedByNode else {
            return .unknown(signature: record.signature)
        }
        unseenResults.note(.accepted, for: record.signature)
        return .sent(signature: record.signature, confirmed: false)
    }
}
