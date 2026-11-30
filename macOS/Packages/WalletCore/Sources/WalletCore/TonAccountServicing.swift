import Foundation

public struct TonWebsiteAccount: Sendable {
    public let rawAddress: String
    public let displayAddress: String
    public let publicKey: String
    public let stateInit: String

    public init(rawAddress: String, displayAddress: String, publicKey: String, stateInit: String) {
        self.rawAddress = rawAddress
        self.displayAddress = displayAddress
        self.publicKey = publicKey
        self.stateInit = stateInit
    }
}

public protocol TonAccountServicing: Sendable {
    func tonAccount(for id: WalletID) async throws -> TonWebsiteAccount
    func signTonProof(walletID: WalletID, address: String, domain: String, payload: String,
                      timestamp: UInt64, approval: UserApproval) async throws -> Data
}
