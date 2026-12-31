import Foundation

public enum SolanaDAppPayload: Hashable, Sendable {
    case message(base58: String)
    case transaction(base64: String)
}

/// Quantities use exact decimal strings denominated in the respective mint.
public struct SolanaSwapReview: Hashable, Sendable {
    public let venue: String
    public let inputMint: String
    public let outputMint: String
    public let maximumInput: String
    public let minimumOutput: String
    public let networkFeeLamports: UInt64
    public let platformFeeBasisPoints: UInt16
    public let platformFeeMint: String?
    public let transactionDigest: Data?
    /// Maximum additional SOL tied up in account creation, before any rent refund.
    public let additionalRentLamports: UInt64

    public init(venue: String, inputMint: String, outputMint: String, maximumInput: String,
                minimumOutput: String, networkFeeLamports: UInt64, additionalRentLamports: UInt64,
                platformFeeBasisPoints: UInt16 = 0, platformFeeMint: String? = nil, transactionDigest: Data? = nil) {
        self.platformFeeBasisPoints = platformFeeBasisPoints
        self.platformFeeMint = platformFeeMint
        self.transactionDigest = transactionDigest
        self.venue = venue
        self.inputMint = inputMint
        self.outputMint = outputMint
        self.maximumInput = maximumInput
        self.minimumOutput = minimumOutput
        self.networkFeeLamports = networkFeeLamports
        self.additionalRentLamports = additionalRentLamports
    }
}

public enum SolanaDAppReview: Hashable, Sendable {
    case message(String)
    case transfer(recipient: String, lamports: UInt64)
    case swap(SolanaSwapReview)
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
    func prepareReview(_ payload: SolanaDAppPayload, address: String) async throws -> SolanaDAppReview
    func sign(_ payload: SolanaDAppPayload, address: String, walletID: WalletID, approval: UserApproval) async throws -> SolanaDAppSignature
    func sign(_ payload: SolanaDAppPayload, address: String, walletID: WalletID, approval: UserApproval, review: SolanaDAppReview) async throws -> SolanaDAppSignature
    /// Signs and submits in one step, so that nothing else can be signed for the
    /// account in between. `validate` runs right before the submission: when it throws,
    /// nothing is sent. `signature` of the result is the transaction's ID.
    func signAndSend(_ payload: SolanaDAppPayload, address: String, walletID: WalletID, approval: UserApproval, review: SolanaDAppReview,
                     validate: @escaping @Sendable () async throws -> Void) async throws -> SolanaDAppSignature
}

public extension SolanaDAppSigning {
    func prepareReview(_ payload: SolanaDAppPayload, address: String) async throws -> SolanaDAppReview {
        try review(payload, address: address)
    }

    func sign(_ payload: SolanaDAppPayload, address: String, walletID: WalletID, approval: UserApproval, review: SolanaDAppReview) async throws -> SolanaDAppSignature {
        guard try await prepareReview(payload, address: address) == review else {
            throw WalletError.transferRejected("The transaction details changed. Request a fresh signature.")
        }
        return try await sign(payload, address: address, walletID: walletID, approval: approval)
    }

    func signAndSend(_: SolanaDAppPayload, address _: String, walletID _: WalletID, approval _: UserApproval, review _: SolanaDAppReview,
                     validate _: @escaping @Sendable () async throws -> Void) async throws -> SolanaDAppSignature { throw WalletError.unsupportedChain }
}
