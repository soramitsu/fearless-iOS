import Foundation
import SSFModels
import TonSwift

/// The comment that travels with a TON payment. Exchanges credit a deposit by it.
enum TonMemo {
    /// The comment for what was typed. Nil for an empty field: the payment then carries no comment at all.
    static func comment(from text: String) throws -> String? {
        // The same letter can be stored in two ways; a payment uses the composed one.
        let comment = text.trimmingCharacters(in: .whitespacesAndNewlines).precomposedStringWithCanonicalMapping
        guard !comment.isEmpty else { return nil }
        do {
            try TonTransferTransactionBuilder.validateComment(comment)
        } catch {
            throw TonTransferRefusal.memoInvalid
        }
        return comment
    }

    /// The comment inside a site's message body (base64), for the review. Nil when the body is not a plain comment.
    /// Characters that can't be seen or that turn the text around are written as their numbers.
    static func text(inBody body: String) -> String? {
        guard let data = Data(base64Encoded: body), let cell = try? Cell.fromBoc(src: data).first,
              let slice = try? cell.beginParse(), slice.remainingBits >= 32, (try? slice.loadUint(bits: 32)) == 0
        else { return nil }
        var bytes = Data(), part = slice
        for _ in 0 ..< 64 {
            guard part.remainingBits % 8 == 0, let more = try? part.loadBytes(part.remainingBits / 8) else { return nil }
            bytes += more
            guard part.remainingRefs > 0 else {
                guard let text = String(data: bytes, encoding: .utf8), !text.isEmpty else { return nil }
                return text.unicodeScalars.map(shown).joined()
            }
            guard part.remainingRefs == 1, let next = try? part.loadRef().beginParse() else { return nil }
            part = next
        }
        return nil
    }

    private static func shown(_ scalar: Unicode.Scalar) -> String {
        switch scalar.properties.generalCategory {
        case .control, .format, .lineSeparator, .paragraphSeparator, .privateUse, .surrogate, .unassigned:
            return String(format: "\\u{%X}", scalar.value)
        default:
            return String(scalar)
        }
    }
}

/// `ton://transfer/<address>?text=<memo>&jetton=<token>&amount=<units>`, as exchanges and shops show it. The amount is not
/// taken over: the person types and sees every amount in the send form.
struct TonPaymentLink: Equatable {
    private static let scheme = "ton:"
    private static let start = "ton://transfer/"
    /// A payload or a contract that would be left out of the payment without a word.
    private static let unsupported: Set<String> = ["bin", "init", "st", "extra", "extra-currency"]

    let address: String
    let memo: String?
    /// The raw address of the token that the link asks for.
    let jetton: String?

    static func isLink(_ text: String) -> Bool {
        text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased().hasPrefix(scheme)
    }

    /// Nil when `text` is not a TON link. A link that can't be paid as it asks is refused.
    init?(_ text: String, now: Date = Date()) throws {
        guard Self.isLink(text) else { return nil }
        let link = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard link.lowercased().hasPrefix(Self.start) else { throw TonTransferRefusal.linkUnsupported }
        let parts = link.dropFirst(Self.start.count).split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false)
        let path = String(parts[0])
        address = path.hasSuffix("/") ? String(path.dropLast()) : path
        guard (try? TonTransferTransactionBuilder.requiredBounceFlag(
            forRecipientAddress: address, network: .testnet
        )) != nil else { throw TonTransferRefusal.linkUnsupported }

        let values = try Self.values(in: parts.dropFirst().first ?? "")
        if let expiry = values["exp"] {
            guard let seconds = UInt64(expiry), Double(seconds) > now.timeIntervalSince1970 else {
                throw TonTransferRefusal.linkUnsupported
            }
        }
        memo = try TonMemo.comment(from: values["text"] ?? "")
        jetton = try values["jetton"].map {
            guard let token = Self.tokenAddress($0) else { throw TonTransferRefusal.linkUnsupported }
            return token
        }
    }

    /// Whether `chainAsset` is the token that the link asks for.
    static func isToken(_ jetton: String, _ chainAsset: ChainAsset) -> Bool {
        TonChainSelection.network(for: chainAsset.chain) == .mainnet && tokenAddress(chainAsset.asset.id) == jetton
    }

    private static func tokenAddress(_ text: String) -> String? {
        try? TonTransferTransactionBuilder.canonicalMainnetAddress(text, basechainOnly: true)
    }

    private static func values(in query: Substring) throws -> [String: String] {
        var values: [String: String] = [:]
        for item in query.split(separator: "&") {
            let pair = item.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            let name = pair[0].lowercased()
            guard !unsupported.contains(name), values[name] == nil,
                  let value = String(pair.dropFirst().first ?? "").removingPercentEncoding else {
                throw TonTransferRefusal.linkUnsupported
            }
            values[name] = value
        }
        return values
    }
}

/// Why nothing was signed for a TON payment, in words that say what to do next.
enum TonTransferRefusal: Error, Equatable {
    /// TonAPI knows that the recipient, usually an exchange, needs a memo, and there is none.
    case memoRequired
    case memoInvalid
    case linkUnsupported
    case linkAsksForAnotherToken
}

extension TonTransferRefusal: ErrorContentConvertible {
    func toErrorContent(for locale: Locale?) -> ErrorContent {
        let bundle = Bundle.localizationBundle(for: locale ?? .current)
        func text(_ key: String, _ value: String) -> String {
            NSLocalizedString("ton.transfer.\(key)", bundle: bundle, value: value, comment: "")
        }
        switch self {
        case .memoRequired:
            return ErrorContent(
                title: text("memo_required.title", "The recipient needs a memo"),
                message: text(
                    "memo_required.message",
                    "Add the memo that the recipient gave you. Without it, the payment could be lost. Nothing was sent."
                )
            )
        case .memoInvalid:
            return ErrorContent(
                title: text("memo_invalid.title", "This memo can't be sent"),
                message: text(
                    "memo_invalid.message",
                    "A memo holds up to 123 letters and digits, fewer in some scripts, and no hidden characters. " +
                        "Nothing was sent."
                )
            )
        case .linkUnsupported:
            return ErrorContent(
                title: text("link_unsupported.title", "This payment link can't be used"),
                message: text(
                    "link_unsupported.message",
                    "It may have expired, or ask for something that this version can't send. Ask the recipient for " +
                        "their address and memo. Nothing was sent."
                )
            )
        case .linkAsksForAnotherToken:
            return ErrorContent(
                title: text("link_token.title", "This link asks for another token"),
                message: text(
                    "link_token.message",
                    "Choose the token that the recipient asked for. Nothing was sent."
                )
            )
        }
    }
}
