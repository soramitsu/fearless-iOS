import Foundation

public enum SolanaDAppPayload: Hashable, Sendable {
    case message(base58: String)
    case transaction(base64: String)
}

public enum SolanaDAppReview: Hashable, Sendable {
    case message(String)
    case transfer(recipient: String, lamports: UInt64)
}

public struct SolanaDAppSignature: Sendable {
    public let signature: String
    public let transaction: String?

    public init(signature: String, transaction: String? = nil) {
        self.signature = signature
        self.transaction = transaction
    }
}

public protocol SolanaDAppSigning: Sendable {
    func review(_ payload: SolanaDAppPayload, address: String) throws -> SolanaDAppReview
    func sign(_ payload: SolanaDAppPayload, address: String, walletID: WalletID, approval: UserApproval) async throws -> SolanaDAppSignature
}
