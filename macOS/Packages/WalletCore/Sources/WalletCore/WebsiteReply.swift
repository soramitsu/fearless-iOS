import Foundation

/// An error with a text that a website may read: this app wrote every word of it.
public protocol WebsiteReply: Error {
    var websiteReply: String { get }
}

public extension WebsiteReply where Self: LocalizedError {
    var websiteReply: String { errorDescription ?? WebsiteReplyText.internalError }
}

public extension Error {
    /// What a website is told about its failed request: fixed text only. An error's own
    /// text is for the user. It can hold the address of the user's node with its key, a
    /// file's path, or the hash of a transfer that is not the website's business.
    var websiteMessage: String { (self as? any WebsiteReply)?.websiteReply ?? WebsiteReplyText.internalError }
}

private enum WebsiteReplyText {
    static let internalError = "Internal error"
}

extension WalletError: WebsiteReply {
    public var websiteReply: String {
        switch self {
        case .vaultNotInitialized, .vaultLocked:
            "The wallet is locked."
        case .wrongPassword, .biometricsUnavailable, .biometricsCancelled:
            "The request was not approved."
        case .walletNotFound, .watchOnly:
            "The connected account is unavailable."
        case .unsupportedChain, .unsupportedAsset:
            "The wallet does not support this request."
        case .invalidAddress:
            "The request is not valid."
        case .network:
            "The wallet got no usable answer from the network. Check the account before you send again."
        case .transferRejected:
            "The wallet or the network refused this transaction."
        case let .earlierTransfer(notice):
            notice.websiteMessage
        case .passwordTooWeak, .invalidMnemonic, .invalidSeed, .invalidJSON, .wrongJSONPassword,
             .duplicateWallet, .storage, .unknown:
            WebsiteReplyText.internalError
        }
    }
}
