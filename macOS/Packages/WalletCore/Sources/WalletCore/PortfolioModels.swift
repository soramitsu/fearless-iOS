import Foundation

public struct AssetBalance: Hashable, Sendable {
    public var assetID: AssetID
    /// Everything the account owns of the asset (free + reserved).
    public var total: TokenAmount
    /// What can be sent right now.
    public var transferable: TokenAmount
    /// Reserved, frozen, staked or otherwise locked.
    public var locked: TokenAmount
    public var updatedAt: Date
    /// False for the last known amount of an account that could not be read
    /// again: it was right at `updatedAt` and may have changed since.
    public var isCurrent: Bool

    public init(assetID: AssetID, total: TokenAmount, transferable: TokenAmount, locked: TokenAmount, updatedAt: Date = Date(),
                isCurrent: Bool = true) {
        self.assetID = assetID
        self.total = total
        self.transferable = transferable
        self.locked = locked
        self.updatedAt = updatedAt
        self.isCurrent = isCurrent
    }
}

/// The tokens of one account on a network where the account itself, not the
/// app's catalog, says which tokens it holds.
public struct HeldTokens: Hashable, Sendable {
    /// Catalog tokens of the network and every other token the account holds.
    public var assets: [Asset]
    /// Amounts that were read now, and last known amounts with `isCurrent`
    /// false. An asset without an entry could not be read: never show a zero.
    public var balances: [AssetID: AssetBalance]
    /// Why the list is not complete and current; nil when it is.
    public var problem: WalletError?

    public init(assets: [Asset], balances: [AssetID: AssetBalance], problem: WalletError? = nil) {
        self.assets = assets
        self.balances = balances
        self.problem = problem
    }
}

public struct FiatCurrency: Hashable, Codable, Sendable, Identifiable {
    /// Lowercase ISO code as used by price feeds (`"usd"`).
    public var code: String
    public var symbol: String
    public var name: String

    public var id: String { code }

    public init(code: String, symbol: String, name: String) {
        self.code = code
        self.symbol = symbol
        self.name = name
    }

    public static let usd = FiatCurrency(code: "usd", symbol: "$", name: "US Dollar")
    public static let eur = FiatCurrency(code: "eur", symbol: "€", name: "Euro")
    public static let jpy = FiatCurrency(code: "jpy", symbol: "¥", name: "Japanese Yen")
    public static let gbp = FiatCurrency(code: "gbp", symbol: "£", name: "British Pound")
    public static let chf = FiatCurrency(code: "chf", symbol: "CHF", name: "Swiss Franc")
    public static let krw = FiatCurrency(code: "krw", symbol: "₩", name: "South Korean Won")
    public static let cny = FiatCurrency(code: "cny", symbol: "¥", name: "Chinese Yuan")
    public static let inr = FiatCurrency(code: "inr", symbol: "₹", name: "Indian Rupee")
    public static let rub = FiatCurrency(code: "rub", symbol: "₽", name: "Russian Ruble")
    public static let brl = FiatCurrency(code: "brl", symbol: "R$", name: "Brazilian Real")

    public static let all: [FiatCurrency] = [.usd, .eur, .jpy, .gbp, .chf, .krw, .cny, .inr, .rub, .brl]

    public static func named(_ code: String) -> FiatCurrency? {
        all.first { $0.code == code.lowercased() }
    }
}

public struct AssetPrice: Hashable, Sendable {
    public var priceID: String
    public var currency: FiatCurrency
    public var value: Decimal
    /// 24 h change in percent (e.g. `-2.5`).
    public var change24h: Decimal?
    public var updatedAt: Date

    public init(priceID: String, currency: FiatCurrency, value: Decimal, change24h: Decimal?, updatedAt: Date = Date()) {
        self.priceID = priceID
        self.currency = currency
        self.value = value
        self.change24h = change24h
        self.updatedAt = updatedAt
    }
}

public enum ActivityDirection: String, Codable, Sendable, Hashable {
    case outgoing
    case incoming
    case selfTransfer
    case swap
    case other
}

public enum ActivityStatus: String, Codable, Sendable, Hashable {
    case pending
    case success
    case failed
}

public struct ActivityItem: Identifiable, Hashable, Codable, Sendable {
    public var id: String
    public var walletID: WalletID
    public var assetID: AssetID
    public var direction: ActivityDirection
    /// Other party's address, formatted for the chain.
    public var counterparty: String?
    public var amount: TokenAmount
    public var fee: TokenAmount?
    public var timestamp: Date
    public var status: ActivityStatus
    public var hash: String?
    public var explorerURL: URL?
    /// Short label for `.other` items (e.g. "Staking reward").
    public var title: String?
    public var assetSymbol: String?
    public var swapOutputAssetID: AssetID?
    /// Text sent along with a TON payment. Anybody can write anything there.
    public var comment: String?

    public init(
        id: String,
        walletID: WalletID,
        assetID: AssetID,
        direction: ActivityDirection,
        counterparty: String?,
        amount: TokenAmount,
        fee: TokenAmount?,
        timestamp: Date,
        status: ActivityStatus,
        hash: String?,
        explorerURL: URL?,
        title: String? = nil,
        assetSymbol: String? = nil,
        swapOutputAssetID: AssetID? = nil,
        comment: String? = nil
    ) {
        self.id = id
        self.walletID = walletID
        self.assetID = assetID
        self.direction = direction
        self.counterparty = counterparty
        self.amount = amount
        self.fee = fee
        self.timestamp = timestamp
        self.status = status
        self.hash = hash
        self.explorerURL = explorerURL
        self.title = title
        self.assetSymbol = assetSymbol
        self.swapOutputAssetID = swapOutputAssetID
        self.comment = comment
    }
}

/// Where the next, older page of a wallet's history starts.
///
/// Opaque: only the service that returned it reads `state`. The UI keeps it
/// and passes it back unchanged with the same wallet and asset filter.
public struct ActivityCursor: Hashable, Sendable {
    /// The service's own encoding of the position. Never read or built by the UI.
    public let state: Data

    public init(state: Data) {
        self.state = state
    }
}

public struct ActivityPage: Hashable, Sendable {
    /// Rows the page asks for when the caller does not say.
    public static let defaultLimit = 100

    /// Newest first. Every page holds the current record of each transfer
    /// sent from this Mac that the wallet lists, so a later page repeats the
    /// `id` of such an item returned on an earlier page; the copy on the later
    /// page replaces the earlier one (a pending transfer that turned final
    /// between pages, for example).
    public var items: [ActivityItem]
    /// Chains whose history could not be loaded for this page, with a short
    /// user-facing reason. Asking again can work.
    public var unavailable: [ChainID: String]
    /// Chains of the wallet and asset filter that have no history feed the
    /// service can read. Their history holds only transfers sent from this
    /// Mac, and asking again gives the same answer, so they are not in
    /// `unavailable`.
    public var localOnly: Set<ChainID>
    /// Pass to `ActivityServicing.activity(of:assets:before:limit:)` for the
    /// next, older page; nil when no network has older rows.
    public var nextCursor: ActivityCursor?

    public init(
        items: [ActivityItem],
        unavailable: [ChainID: String] = [:],
        localOnly: Set<ChainID> = [],
        nextCursor: ActivityCursor? = nil
    ) {
        self.items = items
        self.unavailable = unavailable
        self.localOnly = localOnly
        self.nextCursor = nextCursor
    }
}
