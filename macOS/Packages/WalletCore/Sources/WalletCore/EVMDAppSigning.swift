/// Ethereum `personal_sign`. The message is the original, 0x-prefixed hex data from the website.
public protocol EVMDAppSigning: Sendable {
    func review(message: String) throws -> String
    func sign(message: String, address: String, walletID: WalletID, approval: UserApproval) async throws -> String
}
