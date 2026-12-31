import Foundation

/// Checks a Solana recipient against the chain before anything is signed, so a transfer never
/// sends funds where nobody can spend them.
///
/// - A token transfer creates the recipient's associated token account for whatever address
///   it is given. If that address is itself a token account (an associated token account is
///   off the ed25519 curve; an explicitly created one may be on it) or a program, nobody holds
///   a key for the new account and the tokens are lost. Token transfers therefore need an
///   on-curve address that no token program owns and that is not a program.
/// - SOL sent to a token account becomes part of that account's rent, and SOL sent to a
///   program is locked. Native transfers refuse both, but accept other off-curve addresses:
///   multisig vaults are system accounts at program-derived addresses.
enum SolanaRecipientValidator {
    enum Purpose: Equatable {
        case nativeTransfer
        case tokenTransfer
    }

    static let tokenProgramOwners: Set<String> = [
        SolanaTransferTransactionBuilder.splTokenProgramAddress,
        SolanaTransferTransactionBuilder.token2022ProgramAddress
    ]

    /// Returns the normalized address and its account as the chain has it (nil if it does not
    /// exist yet), or throws the reason the address cannot receive this transfer.
    static func validateRecipientAddress(
        _ recipient: String,
        purpose: Purpose,
        rpcClient: SolanaRpcClientProtocol,
        rpcURL: String?
    ) async throws -> SolanaValidatedRecipient {
        let normalized: String
        do {
            normalized = try SolanaTransferTransactionBuilder.normalizeRecipientAddress(recipient)
        } catch {
            throw SolanaTransferRefusal.invalidRecipient
        }

        if purpose == .tokenTransfer, !SolanaTransferTransactionBuilder.isOnEd25519Curve(address: normalized) {
            throw SolanaTransferRefusal.recipientNotWallet
        }

        let account = try await rpcClient.accountInfo(address: normalized, commitment: .confirmed, rpcURL: rpcURL)
        if let account {
            if tokenProgramOwners.contains(account.owner) {
                throw SolanaTransferRefusal.recipientIsTokenAccount
            }
            if account.executable {
                throw SolanaTransferRefusal.recipientIsProgram
            }
        }

        return SolanaValidatedRecipient(address: normalized, account: account)
    }
}

extension SolanaTokenPaymentAccounts {
    /// Admits a mint and accounts that a plain transfer moves in full: a parsed balance alone cannot
    /// rule out fees, transfer hooks, a frozen account or a classic associated account whose owner
    /// changed. Token-2022 extensions are judged by `SolanaToken2022Policy`.
    /// - Returns: The size of the account that the transfer opens when the recipient has none.
    @discardableResult
    func validate(
        program: SolanaTokenProgram, mintAddress: String, decimals: Int,
        sender: String, recipient: String, plan: SolanaTokenPlan
    ) throws -> Int {
        guard mint.program == program.programAddress, mint.bytes.count >= SolanaToken2022Policy.mintSize,
              mint.bytes[44] == decimals, mint.bytes[45] == 1,
              program == .token2022 || mint.bytes.count == SolanaToken2022Policy.mintSize else {
            throw SolanaTransferRefusal.unsupportedTokenProgram
        }
        let newAccountSize = program == .token2022
            ? try SolanaToken2022Policy.checkMint(mint.bytes, recipientHasAccount: destination != nil)
            : program.associatedAccountSize

        let mintKey = try SolanaTransferTransactionBuilder.decodePublicKey(mintAddress, error: .invalidMint)
        func validateAccount(_ account: Account, wallet: String, side: SolanaToken2022Policy.Side) throws {
            let owner = try SolanaTransferTransactionBuilder.decodePublicKey(wallet, error: .invalidWallet)
            let bytes = account.bytes
            guard account.program == program.programAddress, bytes.count >= SolanaToken2022Policy.accountSize,
                  program == .token2022 || bytes.count == SolanaToken2022Policy.accountSize,
                  bytes.prefix(32) == mintKey, bytes[32 ..< 64] == owner,
                  bytes[108] == 1, bytes[109 ..< 113].allSatisfy({ $0 == 0 }) else {
                throw SolanaTransferRefusal.unsupportedTokenProgram
            }
            if program == .token2022 {
                try SolanaToken2022Policy.checkAccount(bytes, side: side)
            }
        }

        guard sources.count == plan.debits.count else { throw SolanaTransferRefusal.unsupportedTokenProgram }
        for (source, debit) in zip(sources, plan.debits) {
            try validateAccount(source, wallet: sender, side: .sender)
            let available = source.bytes[64 ..< 72].reversed().reduce(UInt64(0)) { ($0 << 8) | UInt64($1) }
            guard available >= debit.units else { throw SolanaTransferRefusal.insufficientTokenBalance }
        }
        if let destination {
            try validateAccount(destination, wallet: recipient, side: .recipient)
        }
        return newAccountSize
    }
}

struct SolanaValidatedRecipient: Equatable {
    let address: String
    /// nil when the account does not exist yet.
    let account: SolanaAccountInfo?
}

/// A Solana transfer the wallet refused before signing, with copy that says what to do next.
/// Nothing left the wallet for any of these.
enum SolanaTransferRefusal: Error, Equatable {
    case invalidRecipient
    /// Off curve: an associated token account or another program-derived address.
    case recipientNotWallet
    case recipientIsTokenAccount
    case recipientIsProgram
    /// A new Solana account must start with at least the rent-exempt minimum.
    case amountBelowNewAccountMinimum(minimumLamports: Int64)
    /// The sender would keep more than zero but less than the rent-exempt minimum, which the
    /// network refuses.
    case remainderBelowAccountMinimum(minimumLamports: Int64)
    /// Not enough SOL for the amount (native) plus the network fee and any account the
    /// transfer opens.
    case insufficientSol
    case insufficientTokenBalance
    /// The amount needs more token accounts than one payment supports.
    case tokenBalanceSplit
    /// The payment's accounts must be read in one answer, and no node that takes so many at once answered.
    case tokenAccountsUnreadable
    /// The mint or the token accounts could not be verified for a plain transfer.
    case unsupportedTokenProgram
    /// The recipient would get less than the amount shown.
    case tokenChargesTransferFee
    /// Another program decides about every transfer.
    case tokenUsesTransferHook
    case tokenIsPaused
    case tokenNotTransferable
    /// The amount shown differs from the amount a transfer moves.
    case tokenAmountIsScaled
    /// The issuer must unfreeze each new account, and the recipient has none.
    case tokenAccountsStartFrozen
    /// An extension that the wallet doesn't know, or does not send with.
    case unsupportedTokenExtension
    case recipientRequiresMemo
    case recipientTakesConfidentialOnly
}

extension SolanaTransferRefusal: ErrorContentConvertible {
    func toErrorContent(for locale: Locale?) -> ErrorContent {
        let locale = locale ?? .current
        let bundle = Self.bundle(for: locale)

        switch self {
        case .invalidRecipient:
            return ErrorContent(
                title: NSLocalizedString(
                    "solana.transfer.recipient_invalid.title",
                    bundle: bundle,
                    value: "This isn't a Solana address",
                    comment: ""
                ),
                message: NSLocalizedString(
                    "solana.transfer.recipient_invalid.message",
                    bundle: bundle,
                    value: "Check the address and try again. Nothing was sent.",
                    comment: ""
                )
            )
        case .recipientNotWallet, .recipientIsTokenAccount:
            return ErrorContent(
                title: NSLocalizedString(
                    "solana.transfer.recipient_token_account.title",
                    bundle: bundle,
                    value: "This is a token account, not a wallet",
                    comment: ""
                ),
                message: NSLocalizedString(
                    "solana.transfer.recipient_token_account.message",
                    bundle: bundle,
                    value: "This looks like a token account, not a wallet address. Funds sent here could " +
                        "be lost. Ask the recipient for their Solana wallet address. Nothing was sent.",
                    comment: ""
                )
            )
        case .recipientIsProgram:
            return ErrorContent(
                title: NSLocalizedString(
                    "solana.transfer.recipient_program.title",
                    bundle: bundle,
                    value: "This is a program, not a wallet",
                    comment: ""
                ),
                message: NSLocalizedString(
                    "solana.transfer.recipient_program.message",
                    bundle: bundle,
                    value: "This address belongs to a Solana program. Funds sent here would be locked. " +
                        "Ask the recipient for their Solana wallet address. Nothing was sent.",
                    comment: ""
                )
            )
        case let .amountBelowNewAccountMinimum(minimumLamports):
            let format = NSLocalizedString(
                "solana.transfer.below_new_account_minimum.message",
                bundle: bundle,
                value: "This address has no SOL yet. Solana requires at least %@ SOL to open it. " +
                    "Send at least that much. Nothing was sent.",
                comment: "Minimum SOL amount"
            )
            return ErrorContent(
                title: NSLocalizedString(
                    "solana.transfer.below_new_account_minimum.title",
                    bundle: bundle,
                    value: "Amount too small for a new account",
                    comment: ""
                ),
                message: String(format: format, locale: locale, Self.sol(minimumLamports, locale: locale))
            )
        case let .remainderBelowAccountMinimum(minimumLamports):
            let format = NSLocalizedString(
                "solana.transfer.remainder_below_minimum.message",
                bundle: bundle,
                value: "Solana requires a wallet to keep either nothing or at least %@ SOL. Send " +
                    "everything (Max) or leave at least that much. Nothing was sent.",
                comment: "Minimum SOL amount"
            )
            return ErrorContent(
                title: NSLocalizedString(
                    "solana.transfer.remainder_below_minimum.title",
                    bundle: bundle,
                    value: "Leave more SOL or send it all",
                    comment: ""
                ),
                message: String(format: format, locale: locale, Self.sol(minimumLamports, locale: locale))
            )
        case .insufficientSol:
            return ErrorContent(
                title: NSLocalizedString(
                    "solana.transfer.insufficient_sol.title",
                    bundle: bundle,
                    value: "Not enough SOL",
                    comment: ""
                ),
                message: NSLocalizedString(
                    "solana.transfer.insufficient_sol.message",
                    bundle: bundle,
                    value: "This wallet doesn't hold enough SOL for the amount and the network fee, plus, " +
                        "for a first-time token holder, the account Solana opens for them. Add SOL or " +
                        "lower the amount. Nothing was sent.",
                    comment: ""
                )
            )
        case .insufficientTokenBalance:
            return ErrorContent(
                title: NSLocalizedString(
                    "solana.transfer.insufficient_token.title",
                    bundle: bundle,
                    value: "Not enough tokens",
                    comment: ""
                ),
                message: NSLocalizedString(
                    "solana.transfer.insufficient_token.message",
                    bundle: bundle,
                    value: "This wallet doesn't hold that many of this token in one account. Lower the " +
                        "amount and try again. Nothing was sent.",
                    comment: ""
                )
            )
        case .tokenBalanceSplit:
            return ErrorContent(
                title: NSLocalizedString(
                    "solana.transfer.token_balance_split.title",
                    bundle: bundle,
                    value: "Balance held in several token accounts",
                    comment: ""
                ),
                message: NSLocalizedString(
                    "solana.transfer.token_balance_split.message",
                    bundle: bundle,
                    value: "This payment needs more than 16 token accounts. Try a smaller amount. Nothing was sent.",
                    comment: ""
                )
            )
        case .tokenAccountsUnreadable:
            return ErrorContent(
                title: NSLocalizedString(
                    "solana.transfer.token_accounts_unreadable.title",
                    bundle: bundle,
                    value: "Token accounts can't be checked now",
                    comment: ""
                ),
                message: NSLocalizedString(
                    "solana.transfer.token_accounts_unreadable.message",
                    bundle: bundle,
                    value: "This amount is spread over many token accounts, and no node that can read them together is " +
                        "answering. Try a smaller amount, or try again later. Nothing was sent.",
                    comment: ""
                )
            )
        case .unsupportedTokenProgram:
            return ErrorContent(
                title: NSLocalizedString(
                    "solana.transfer.token_program_unsupported.title",
                    bundle: bundle,
                    value: "This token can't be sent yet",
                    comment: ""
                ),
                message: NSLocalizedString(
                    "solana.transfer.token_program_unsupported.message",
                    bundle: bundle,
                    value: "We couldn't verify a standard SPL or plain Token-2022 transfer. Nothing was sent.",
                    comment: ""
                )
            )
        case .tokenChargesTransferFee, .tokenUsesTransferHook, .tokenIsPaused, .tokenNotTransferable,
             .tokenAmountIsScaled, .tokenAccountsStartFrozen, .unsupportedTokenExtension, .recipientRequiresMemo,
             .recipientTakesConfidentialOnly:
            let text = tokenRuleText
            return ErrorContent(
                title: NSLocalizedString(
                    "solana.transfer.\(text.key).title", bundle: bundle, value: text.title, comment: ""
                ),
                message: NSLocalizedString(
                    "solana.transfer.\(text.key).message", bundle: bundle, value: text.message, comment: ""
                )
            )
        }
    }

    /// The English text of a refusal that a token's own rules or the recipient's settings cause.
    private var tokenRuleText: (key: String, title: String, message: String) {
        switch self {
        case .tokenChargesTransferFee:
            return (
                "token_fee", "This token charges a transfer fee",
                "The recipient would get less than you send. This version can't send it. Nothing was sent."
            )
        case .tokenUsesTransferHook:
            return (
                "token_hook", "This token runs another program",
                "Another program decides about every transfer of this token. This version can't send it. Nothing was sent."
            )
        case .tokenIsPaused:
            return ("token_paused", "This token is paused", "Its issuer has paused all transfers. Nothing was sent.")
        case .tokenNotTransferable:
            return ("token_locked", "This token can't be transferred", "Its issuer doesn't allow transfers. Nothing was sent.")
        case .tokenAmountIsScaled:
            return (
                "token_scaled", "This token's amount changes over time",
                "The amount shown may differ from the amount sent. This version can't send it. Nothing was sent."
            )
        case .tokenAccountsStartFrozen:
            return (
                "token_frozen", "The recipient isn't approved yet",
                "The issuer must approve each new holder of this token. Nothing was sent."
            )
        case .recipientRequiresMemo:
            return (
                "recipient_memo", "The recipient needs a memo",
                "This account only takes transfers with a memo, which this version can't add. Nothing was sent."
            )
        case .recipientTakesConfidentialOnly:
            return (
                "recipient_confidential", "The recipient takes confidential transfers only",
                "This version can't send confidential transfers. Nothing was sent."
            )
        default:
            return (
                "token_extension", "This token has a rule we don't know",
                "This version can't tell what a transfer of this token would do. Nothing was sent."
            )
        }
    }

    static func sol(_ lamports: Int64, locale: Locale) -> String {
        let formatter = NumberFormatter()
        formatter.locale = locale
        formatter.numberStyle = .decimal
        formatter.minimumFractionDigits = 0
        formatter.maximumFractionDigits = 9
        let value = Decimal(lamports) / Decimal(1_000_000_000)
        return formatter.string(from: value as NSDecimalNumber) ?? "\(value)"
    }

    private static func bundle(for locale: Locale) -> Bundle {
        Bundle.localizationBundle(for: locale)
    }
}
