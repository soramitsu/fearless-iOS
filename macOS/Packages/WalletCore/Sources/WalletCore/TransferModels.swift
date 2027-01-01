import Foundation

public struct TransferRequest: Hashable, Sendable {
    public var walletID: WalletID
    public var assetID: AssetID
    public var recipient: String
    public var amount: TokenAmount
    /// Substrate: refuse to drop the sender below the existential deposit
    /// (`transfer_keep_alive`). Ignored on EVM chains.
    public var keepAlive: Bool
    /// TON: the text sent along with the payment. Exchanges ask for one to find the account.
    public var comment: String?

    public init(walletID: WalletID, assetID: AssetID, recipient: String, amount: TokenAmount, keepAlive: Bool? = nil, comment: String? = nil) {
        self.walletID = walletID
        self.assetID = assetID
        self.recipient = recipient
        self.amount = amount
        self.keepAlive = keepAlive ?? (assetID.chainID != .soraMainnet)
        self.comment = comment
    }
}

public enum RecipientValidation: Hashable, Sendable {
    /// Valid; `normalized` is the address formatted for the chain.
    case valid(normalized: String)
    case empty
    case invalid(reason: String)
    /// A valid address of another network (e.g. a Kusama address on Polkadot).
    case wrongNetwork(reason: String)
}

public struct FeeEstimate: Hashable, Sendable {
    public var assetID: AssetID
    public var amount: TokenAmount

    /// If present this is the part of the total SOL cost used to fund the recipient’s associated token account.
    public var accountDeposit: TokenAmount? = nil

    /// What the token's issuer keeps from the sent amount. The recipient gets the rest.
    public var tokenFee: TokenAmount? = nil

    /// TON that travels with a token transfer to pay for it. What is not used comes back, and `amount` is the part that does not.
    public var attached: TokenAmount? = nil

    public init(assetID: AssetID, amount: TokenAmount) {
        self.assetID = assetID
        self.amount = amount
    }
}

public enum TransferIssue: Hashable, Sendable {
    case watchOnlyWallet
    case unsupportedAsset
    case invalidRecipient(String)
    case recipientIsSender
    case amountIsZero
    case insufficientBalance(available: TokenAmount)
    case insufficientBalanceForFee(fee: TokenAmount)
    /// The recipient output needs at least this amount.
    case belowMinimumAmount(minimum: TokenAmount)
    /// A new account on a Substrate chain must receive at least this much.
    case belowExistentialDeposit(minimum: TokenAmount)
    /// The send would leave the sender below the existential deposit.
    case wouldReapSender(minimumRemaining: TokenAmount)
    case network(String)
    /// The rules of the asset or of an account do not allow this transfer. Trying again does not help.
    case refused(String)
    /// The comment is missing or cannot be sent.
    case comment(String)

    /// Blocking issues stop the Send button; others are warnings.
    public var isBlocking: Bool { true }
}

public struct TransferPreparation: Hashable, Sendable {
    public var request: TransferRequest
    public var fee: FeeEstimate?
    public var issues: [TransferIssue]
    /// Largest amount that can be sent after the fee and existential deposit.
    public var maxSendable: TokenAmount?

    public init(request: TransferRequest, fee: FeeEstimate?, issues: [TransferIssue], maxSendable: TokenAmount?) {
        self.request = request
        self.fee = fee
        self.issues = issues
        self.maxSendable = maxSendable
    }

    public var canSubmit: Bool { fee != nil && !issues.contains(where: \.isBlocking) }
}

/// Stages of a submitted transfer, in order. The stream ends after
/// `.finalized`, `.failed` or `.outcomeUnknown`.
public enum TransferProgress: Hashable, Sendable {
    case signed
    case broadcast(hash: String, explorerURL: URL?)
    /// Included in a block (Substrate in-block / EVM receipt).
    case included(blockHash: String?)
    case finalized
    /// The network definitively rejected or failed the transaction.
    case failed(reason: String)
    /// The transaction was broadcast but its final outcome could not be
    /// confirmed (connection lost, deadline passed). It may still succeed:
    /// the user should check the explorer before sending again.
    case outcomeUnknown(reason: String)
}
