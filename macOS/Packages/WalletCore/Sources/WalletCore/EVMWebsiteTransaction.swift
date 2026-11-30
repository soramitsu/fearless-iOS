import Foundation

/// The exact transaction envelope that the wallet can sign. Monetary fields are
/// decimal integers in wei, and calldata is the complete 0x-prefixed byte string.
public struct EVMWebsiteTransactionReview: Hashable, Sendable {
    public let id: UUID
    public let chainID: ChainID
    public let from, to, data, valueWei, nonce, gasLimit: String
    public let maxFeePerGasWei, maxNetworkFeeWei, nativeSymbol: String
    public let maxPriorityFeePerGasWei: String?
    public let nativeDecimals: Int

    public init(id: UUID = UUID(), chainID: ChainID, from: String, to: String, data: String,
                valueWei: String, nonce: String, gasLimit: String, maxFeePerGasWei: String,
                maxNetworkFeeWei: String, nativeSymbol: String, maxPriorityFeePerGasWei: String?,
                nativeDecimals: Int) {
        self.id = id
        self.chainID = chainID
        self.from = from
        self.to = to
        self.data = data
        self.valueWei = valueWei
        self.nonce = nonce
        self.gasLimit = gasLimit
        self.maxFeePerGasWei = maxFeePerGasWei
        self.maxNetworkFeeWei = maxNetworkFeeWei
        self.nativeSymbol = nativeSymbol
        self.maxPriorityFeePerGasWei = maxPriorityFeePerGasWei
        self.nativeDecimals = nativeDecimals
    }
}

public protocol EVMWebsiteTransactionServicing: Sendable {
    func prepare(fields: [String: String], chainID: ChainID, address: String, walletID: WalletID) async throws -> EVMWebsiteTransactionReview
    /// Returns the transaction hash after node acceptance, or the signed envelope for a sign-only request.
    /// The caller revalidates the current website session and request through `validate`.
    func execute(_ review: EVMWebsiteTransactionReview, walletID: WalletID, approval: UserApproval,
                 broadcast: Bool, validate: @escaping @Sendable () async throws -> Void) async throws -> String
}
