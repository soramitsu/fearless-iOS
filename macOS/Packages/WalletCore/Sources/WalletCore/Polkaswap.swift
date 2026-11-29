import Foundation

/// SORA 2 assets supported by the XOR DEX swap flow.
public enum PolkaswapAsset: String, CaseIterable, Sendable {
    case xor = "XOR"
    case val = "VAL"
    case pswap = "PSWAP"

    public var decimals: Int { 18 }
    public var assetID: AssetID {
        self == .xor ? .native(.soraMainnet) : AssetID(chainID: .soraMainnet, key: "sora:" + rawValue)
    }
}

public struct PolkaswapRequest: Hashable, Sendable {
    public let walletID: WalletID
    public let input, output: PolkaswapAsset
    public let amount: TokenAmount
    public let slippageBps: UInt16

    public init(walletID: WalletID, input: PolkaswapAsset, output: PolkaswapAsset, amount: TokenAmount, slippageBps: UInt16) {
        self.walletID = walletID
        self.input = input
        self.output = output
        self.amount = amount
        self.slippageBps = slippageBps
    }
}

public struct PolkaswapQuote: Hashable, Sendable {
    public let id: UUID
    public let request: PolkaswapRequest
    public let expectedOutput, minimumOutput, networkFee: TokenAmount
    public let expiresAt: Date

    public init(id: UUID, request: PolkaswapRequest, expectedOutput: TokenAmount, minimumOutput: TokenAmount,
                networkFee: TokenAmount, expiresAt: Date) {
        self.id = id
        self.request = request
        self.expectedOutput = expectedOutput
        self.minimumOutput = minimumOutput
        self.networkFee = networkFee
        self.expiresAt = expiresAt
    }
}

public protocol PolkaswapServicing: Sendable {
    func quote(_ request: PolkaswapRequest) async throws -> PolkaswapQuote
    func submit(_ quote: PolkaswapQuote, approval: UserApproval) async throws -> AsyncThrowingStream<TransferProgress, Error>
}
