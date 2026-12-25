import Foundation

/// A registered SORA 2 AssetId32 and the metadata used to display its smallest units.
public struct PolkaswapAsset: Hashable, Identifiable, Sendable {
    public let id: String
    public let currencyID: Data
    public let symbol, name: String
    public let decimals: Int

    public init?(id: String, symbol: String, name: String, decimals: Int) {
        guard id.utf8.count == 66, id.hasPrefix("0x"), (0...TokenAmount.maximumDecimals).contains(decimals) else { return nil }
        var bytes = Data()
        let hex = Array(id.utf8.dropFirst(2))
        func nibble(_ char: UInt8) -> UInt8? {
            switch char {
            case 48...57: return char - 48
            case 65...70: return char - 55
            case 97...102: return char - 87
            default: return nil
            }
        }
        for start in stride(from: 0, to: 64, by: 2) {
            guard let high = nibble(hex[start]), let low = nibble(hex[start + 1]) else { return nil }
            bytes.append(high << 4 | low)
        }
        self.id = id.lowercased()
        currencyID = bytes
        // Labels come from issuers. Strip invisible controls that can reorder an address or break the review layout.
        let cleanSymbol = Self.label(symbol)
        self.symbol = cleanSymbol.isEmpty ? self.id : cleanSymbol
        let cleanName = Self.label(name)
        self.name = cleanName.isEmpty ? self.symbol : cleanName
        self.decimals = decimals
    }

    private static func label(_ value: String) -> String {
        let text = value.unicodeScalars.filter {
            !CharacterSet.controlCharacters.contains($0) && !CharacterSet.newlines.contains($0)
        }
        return String(String.UnicodeScalarView(text)).trimmingCharacters(in: .whitespaces)
    }

    private init(predefined code: UInt8, symbol: String, name: String) {
        currencyID = Data([2, 0, code]) + Data(repeating: 0, count: 29)
        id = "0x0200" + String(format: "%02x", code) + String(repeating: "00", count: 29)
        self.symbol = symbol
        self.name = name
        decimals = 18
    }

    public static let xor = Self(predefined: 0, symbol: "XOR", name: "1M XOR")
    public static let val = Self(predefined: 4, symbol: "VAL", name: "SORA Validator")
    public static let pswap = Self(predefined: 5, symbol: "PSWAP", name: "Polkaswap")
    public static let builtIns = [xor, val, pswap]

    public static func currencyID(for assetID: AssetID) -> String? {
        guard assetID.chainID == .soraMainnet else { return nil }
        if let token = builtIns.first(where: { $0.assetID == assetID }) { return token.id }
        guard assetID.key.hasPrefix("sora:") else { return nil }
        let hex = String(assetID.key.dropFirst(5))
        guard hex.utf8.count == 66, hex.hasPrefix("0x"),
              hex.utf8.dropFirst(2).allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }) else { return nil }
        return hex
    }

    public var assetID: AssetID {
        // Retain the asset identifiers used by earlier versions for their balances, preferences and history.
        if id == Self.xor.id { return .native(.soraMainnet) }
        if id == Self.val.id { return AssetID(chainID: .soraMainnet, key: "sora:VAL") }
        if id == Self.pswap.id { return AssetID(chainID: .soraMainnet, key: "sora:PSWAP") }
        return AssetID(chainID: .soraMainnet, key: "sora:" + id)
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

/// What the liquidity pools keep of a swap, in one of the tokens it passes through.
public struct PolkaswapFee: Hashable, Sendable {
    public let asset: PolkaswapAsset
    public let amount: TokenAmount

    public init(asset: PolkaswapAsset, amount: TokenAmount) {
        self.asset = asset
        self.amount = amount
    }
}

public struct PolkaswapQuote: Hashable, Sendable {
    public let id: UUID
    public let request: PolkaswapRequest
    public let expectedOutput, minimumOutput, networkFee: TokenAmount
    public let dexID: UInt32
    public let expiresAt: Date
    /// The return at the price before this trade moves it. For display; nil when the node does not say.
    public let outputWithoutImpact: TokenAmount?
    /// Already taken out of the expected return. For display; nil when the node does not say.
    public let liquidityFees: [PolkaswapFee]?
    /// Asset IDs from input to output. For display; empty when the node does not say.
    public let route: [String]

    public init(id: UUID, request: PolkaswapRequest, expectedOutput: TokenAmount, minimumOutput: TokenAmount,
                networkFee: TokenAmount, expiresAt: Date, dexID: UInt32 = 0, outputWithoutImpact: TokenAmount? = nil,
                liquidityFees: [PolkaswapFee]? = nil, route: [String] = []) {
        self.id = id
        self.request = request
        self.expectedOutput = expectedOutput
        self.minimumOutput = minimumOutput
        self.networkFee = networkFee
        self.dexID = dexID
        self.expiresAt = expiresAt
        self.outputWithoutImpact = outputWithoutImpact
        self.liquidityFees = liquidityFees
        self.route = route
    }

    /// The share of the return lost because the trade itself moves the price, from 0 to 1.
    public var priceImpact: Decimal? {
        guard let outputWithoutImpact, !outputWithoutImpact.isZero else { return nil }
        return max(0, 1 - expectedOutput.decimalValue / outputWithoutImpact.decimalValue)
    }
}

public protocol PolkaswapServicing: Sendable {
    func cachedAssets() async -> [PolkaswapAsset]
    func assets(refresh: Bool) async throws -> [PolkaswapAsset]
    func quote(_ request: PolkaswapRequest) async throws -> PolkaswapQuote
    func submit(_ quote: PolkaswapQuote, approval: UserApproval) async throws -> AsyncThrowingStream<TransferProgress, Error>
}

public extension PolkaswapServicing {
    func assets() async throws -> [PolkaswapAsset] { try await assets(refresh: false) }
    func cachedAssets() async -> [PolkaswapAsset] { PolkaswapAsset.builtIns }
}
