import Foundation

/// Stable identifier of a wallet stored on this Mac.
public struct WalletID: Hashable, Codable, Sendable, CustomStringConvertible {
    public let rawValue: UUID

    public init(_ rawValue: UUID = UUID()) {
        self.rawValue = rawValue
    }

    public var description: String { rawValue.uuidString }
}

/// Opaque chain identifier chosen by the engine's chain catalog
/// (for Substrate chains the genesis hash in lowercase hex without `0x`,
/// for EVM chains `eip155:<chain id>`). The UI must treat it as opaque.
public struct ChainID: Hashable, Codable, Sendable, RawRepresentable, ExpressibleByStringLiteral, CustomStringConvertible {
    public static let solanaMainnet: ChainID = "solana:mainnet"
    public static let soraMainnet: ChainID = "7e4e32d0feafd4f9c9414b0be86373f9a1efa904809b683453a9af6856d38ad5"

    public let rawValue: String

    public init(rawValue: String) {
        self.rawValue = rawValue
    }

    public init(_ rawValue: String) {
        self.rawValue = rawValue
    }

    public init(stringLiteral value: String) {
        rawValue = value
    }

    public init(from decoder: Decoder) throws {
        rawValue = try decoder.singleValueContainer().decode(String.self)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }

    public var description: String { rawValue }
}

/// Identifies one asset on one chain. `key` is `"native"` for the chain's
/// native token, `"erc20:<checksummed contract>"` for ERC-20 tokens and
/// `"asset:<id>"` for Substrate `assets` pallet tokens.
public struct AssetID: Hashable, Codable, Sendable, CustomStringConvertible {
    public let chainID: ChainID
    public let key: String

    public init(chainID: ChainID, key: String) {
        self.chainID = chainID
        self.key = key
    }

    public static func native(_ chainID: ChainID) -> AssetID {
        AssetID(chainID: chainID, key: "native")
    }

    /// The Mac portfolio shows balances and activity only on a Torii ledger
    /// whose wallet payments have not been qualified (Minamoto). Catalog SPL
    /// tokens and Taira XOR support reviewed direct payments.
    public var isPortfolioOnly: Bool {
        IrohaConnectNetwork.allCases.contains { $0.chainID == chainID && !$0.walletSendEnabled }
    }

    public var isNative: Bool { key == "native" }

    public var description: String { "\(chainID.rawValue)/\(key)" }
}
