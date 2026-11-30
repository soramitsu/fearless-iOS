import Foundation

public enum TonNetwork: String, Codable, CaseIterable, Sendable {
    case mainnet = "-239"
    case testnet = "-3"

    public var displayName: String {
        switch self {
        case .mainnet: "Mainnet"
        case .testnet: "Testnet"
        }
    }
}

public struct TonWebsiteAccount: Sendable {
    public let rawAddress: String
    public let displayAddress: String
    public let testnetDisplayAddress: String
    public let publicKey: String
    public let stateInit: String

    public init(rawAddress: String, displayAddress: String, testnetDisplayAddress: String, publicKey: String, stateInit: String) {
        self.rawAddress = rawAddress
        self.displayAddress = displayAddress
        self.testnetDisplayAddress = testnetDisplayAddress
        self.publicKey = publicKey
        self.stateInit = stateInit
    }

    public func displayAddress(on network: TonNetwork) -> String {
        network == .testnet ? testnetDisplayAddress : displayAddress
    }
}

public protocol TonAccountServicing: Sendable {
    func tonAccount(for id: WalletID) async throws -> TonWebsiteAccount
    func signTonProof(walletID: WalletID, address: String, domain: String, payload: String,
                      timestamp: UInt64, approval: UserApproval) async throws -> Data
}
