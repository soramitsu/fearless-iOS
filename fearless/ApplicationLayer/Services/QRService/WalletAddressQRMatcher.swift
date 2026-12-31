import Foundation
import SSFQRService

/// Plain Bitcoin, Solana and TON addresses. Receive shows exactly these, and the shared decoder knows only
/// Substrate and Ethereum ones.
final class WalletAddressQRMatcher: QRMatcher {
    private static let bitcoinScheme = "bitcoin:"

    func match(code: String) -> QRMatcherType? {
        Self.address(in: code).map { .qrInfo(.cex(CexQRInfo(address: $0))) }
    }

    /// The address in `code` when it is one, or a Bitcoin payment link (BIP21) to one. The amount in a link is not
    /// taken over: the person types and sees every amount in the send form. A TON link comes back whole, because its
    /// memo must reach the payment: `TonPaymentLink` reads it, or says why it can't be paid.
    static func address(in code: String) -> String? {
        let text = code.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.lowercased().hasPrefix(bitcoinScheme) {
            return bitcoinLinkAddress(text)
        }
        if TonPaymentLink.isLink(text) { return text }
        guard isBitcoin(text) || isSolana(text) || isTon(text) else { return nil }
        return text
    }

    private static func bitcoinLinkAddress(_ link: String) -> String? {
        let parts = link.dropFirst(bitcoinScheme.count).split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false)
        guard let address = parts.first.map(String.init), isBitcoin(address) else { return nil }
        // A wallet that does not know a required parameter must not pay the link.
        let parameters = parts.dropFirst().first?.lowercased().split(separator: "&") ?? []
        return parameters.contains { $0.hasPrefix("req-") } ? nil : address
    }

    private static func isBitcoin(_ address: String) -> Bool {
        [.mainnet, .testnet].contains { BitcoinAddressSupport.recipient(address, network: $0) != nil }
    }

    private static func isSolana(_ address: String) -> Bool {
        (try? SolanaTransferTransactionBuilder.normalizeRecipientAddress(address)) != nil
    }

    private static func isTon(_ address: String) -> Bool {
        (try? TonTransferTransactionBuilder.requiredBounceFlag(forRecipientAddress: address, network: .testnet)) != nil
    }
}
