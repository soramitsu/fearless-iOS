public struct EVMPermit2Allowance: Hashable, Sendable {
    public static let verifyingContract = "0x000000000022d473030f116ddee9f6b43ac78ba3"

    public let chainID: UInt64
    public let token, spender, amount, expiration, nonce, sigDeadline: String

    public init(chainID: UInt64, token: String, spender: String, amount: String, expiration: String, nonce: String, sigDeadline: String) {
        self.chainID = chainID
        self.token = token
        self.spender = spender
        self.amount = amount
        self.expiration = expiration
        self.nonce = nonce
        self.sigDeadline = sigDeadline
    }
}
