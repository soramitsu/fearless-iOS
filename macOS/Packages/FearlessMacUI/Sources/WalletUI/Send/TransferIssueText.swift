import DesignSystem
import Foundation
import WalletCore

/// Where an issue is shown in the send form.
enum SendField: Equatable {
    case recipient
    case comment
    case amount
    case general
}

/// One transfer issue as the user reads it.
struct IssueMessage: Identifiable, Equatable {
    let field: SendField
    let text: String
    /// True when trying again may help (network problems).
    var isRetryable = false

    var id: String { text }
}

/// Maps the engine's transfer issues to plain sentences.
enum TransferIssueText {
    static func message(for issue: TransferIssue, asset: Asset, feeSymbol: String, chain: Chain, locale: Locale = .current) -> IssueMessage {
        func amount(_ value: TokenAmount, _ symbol: String) -> String {
            Money.token(value, symbol: symbol, maximumFractionDigits: chain.ecosystem == .bitcoin ? 8 : 6, locale: locale)
        }
        switch issue {
        case .watchOnlyWallet:
            return IssueMessage(field: .general, text: "This is a watch-only wallet. It has no keys, so it cannot send.")
        case .unsupportedAsset:
            return IssueMessage(field: .general, text: "Sending \(asset.symbol) on \(chain.name) is not supported yet.")
        case .invalidRecipient(let reason):
            return IssueMessage(field: .recipient, text: reason.isEmpty ? "Enter a valid \(chain.name) address." : reason)
        case .recipientIsSender:
            return IssueMessage(field: .recipient, text: "This is your own address on \(chain.name). Choose another recipient.")
        case .amountIsZero:
            return IssueMessage(field: .amount, text: "Enter an amount greater than zero.")
        case .insufficientBalance(let available):
            return IssueMessage(field: .amount, text: "You can send at most \(amount(available, asset.symbol)) before fees.")
        case .insufficientBalanceForFee(let fee) where asset.chainID == TonNetwork.mainnet.chainID && !asset.id.isNative:
            return IssueMessage(field: .amount, text: "Sending \(asset.symbol) needs \(amount(fee, feeSymbol)) in this wallet. Most of it comes back.")
        case .insufficientBalanceForFee(let fee):
            return IssueMessage(field: .amount, text: "Not enough \(feeSymbol) for the network fee of \(amount(fee, feeSymbol)).")
        case .belowMinimumAmount(let minimum):
            return IssueMessage(field: .amount, text: "Send at least \(amount(minimum, asset.symbol)) to this address.")
        case .belowExistentialDeposit(let minimum):
            if chain.ecosystem == .solana {
                return IssueMessage(field: .amount, text: "A new Solana account needs at least \(amount(minimum, asset.symbol)) for rent exemption.")
            }
            return IssueMessage(field: .amount, text: "A new \(chain.name) account must receive at least \(amount(minimum, asset.symbol)). Send more, or the funds would be lost.")
        case .wouldReapSender(let minimumRemaining):
            if chain.ecosystem == .solana {
                return IssueMessage(field: .amount, text: "Send the full available balance or leave at least \(amount(minimumRemaining, asset.symbol)) for rent exemption.")
            }
            return IssueMessage(field: .amount, text: "This would leave less than \(amount(minimumRemaining, asset.symbol)), the minimum \(chain.name) keeps an account open with. Send less, or turn off \u{201C}Keep my account open\u{201D}.")
        case .comment(let reason):
            return IssueMessage(field: .comment, text: reason)
        case .refused(let reason):
            return IssueMessage(field: .general, text: reason)
        case .network(let reason):
            return IssueMessage(field: .general, text: reason.isEmpty ? "The network did not answer. Try again." : reason, isRetryable: true)
        }
    }
}
