/// Ethereum personal messages and scoped Uniswap Permit2 allowance signatures.
public protocol EVMDAppSigning: Sendable {
    func review(message: String) throws -> String
    func sign(message: String, address: String, walletID: WalletID, approval: UserApproval) async throws -> String
    func sign(permit: EVMPermit2Allowance, address: String, walletID: WalletID, approval: UserApproval) async throws -> String
}

public extension EVMDAppSigning {
    func sign(permit: EVMPermit2Allowance, address: String, walletID: WalletID, approval: UserApproval) async throws -> String {
        throw WalletError.unsupportedChain
    }
}
