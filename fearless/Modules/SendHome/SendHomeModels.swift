import BigInt
import Foundation
import SSFModels

/// What the wallet can send from, read from storage in one go.
struct SendHomeSnapshot {
    let wallet: MetaAccountModel
    /// Every coin the wallet shows and this version can send, with or without a balance.
    let chainAssets: [ChainAsset]
    /// Coins on networks this version cannot send from. One with a balance is named, never offered.
    let unsendable: [ChainAsset]
    let accountInfos: [AssetKey: AccountInfo]
    let contacts: [Contact]
}

/// One coin the wallet holds on one network.
struct SendHomeCoin {
    let chainAsset: ChainAsset
    let balance: Decimal
    let fiat: Decimal?
    let balanceText: String
    let fiatText: String?

    var symbol: String { chainAsset.asset.symbolUppercased }
    var networkName: String { chainAsset.chain.name }

    /// The network mark tells the same token on two networks apart. A network's own coin needs none.
    var networkIcon: URL? {
        chainAsset.asset.isUtility ? nil : chainAsset.chain.icon
    }
}

/// Where the money goes: a typed, pasted or scanned address, or a saved contact.
struct SendHomeRecipient: Equatable {
    let address: String
    /// Set only when the person picked a contact, which was saved for one network.
    let contact: Contact?
    /// The TON payment link that the address came from. It goes on to the send form whole, with its memo.
    let paymentLink: String?

    static let none = SendHomeRecipient(address: "", contact: nil)

    init(address: String, contact: Contact? = nil) {
        let text = address.trimmingCharacters(in: .whitespacesAndNewlines)
        let link = (try? TonPaymentLink(text)) ?? nil
        self.address = link?.address ?? text
        self.contact = contact
        paymentLink = link == nil ? nil : text
    }

    init(contact: Contact) {
        self.init(address: contact.address, contact: contact)
    }

    var isEmpty: Bool { address.isEmpty }
    /// What the send form starts with.
    var sendText: String { paymentLink ?? address }
}

enum SendHomeRecipientStatus: Equatable {
    case empty
    /// No network of this wallet accepts the address.
    case unknown
    case accepted(networks: [String])
}

/// Why the coin list has no rows.
enum SendHomePlaceholder: Equatable {
    case loading
    case failed
    case noCoins
    case noCoinsForRecipient
    case noSearchResults(String)
}

struct SendHomeViewModel {
    let coins: [SendHomeCoin]
    let recipientStatus: SendHomeRecipientStatus
    let placeholder: SendHomePlaceholder?
    let showsSearch: Bool
    /// Coins the wallet holds but this version cannot send.
    let unsendable: [String]
}

/// Turns stored balances into the rows of the send screen. Pure, so every rule is testable without a screen.
struct SendHomeViewModelFactory {
    /// Below this many coins the whole list fits on the screen, and a search field only adds noise.
    static let searchThreshold = 6
    static let namedNetworks = 3

    let formatterFactory: AssetBalanceFormatterFactoryProtocol

    init(formatterFactory: AssetBalanceFormatterFactoryProtocol = AssetBalanceFormatterFactory()) {
        self.formatterFactory = formatterFactory
    }

    /// Coins with something to send, the most valuable first. Coins without a price follow, largest amount first.
    func coins(from snapshot: SendHomeSnapshot, locale: Locale) -> [SendHomeCoin] {
        let currency = snapshot.wallet.selectedCurrency
        let fiatFormatter = formatterFactory
            .createTokenFormatter(for: AssetBalanceDisplayInfo.forCurrency(currency), usageCase: .fiat)
            .value(for: locale)
        var seen = Set<AssetKey>()

        return snapshot.chainAssets.compactMap { chainAsset -> SendHomeCoin? in
            guard !chainAsset.chain.disabled, seen.insert(chainAsset.assetKey).inserted,
                  let info = snapshot.accountInfos[chainAsset.assetKey],
                  let balance = Decimal.fromSubstrateAmount(
                      info.data.sendAvailable, precision: chainAsset.asset.displayInfo.assetPrecision
                  ), balance > .zero else { return nil }
            let fiat = AssetTrustResolver.displayPrice(for: chainAsset, currency: currency)
                .flatMap { Decimal(string: $0.price, locale: Locale(identifier: "en_US_POSIX")) }
                .map { $0 * balance }
            return SendHomeCoin(
                chainAsset: chainAsset,
                balance: balance,
                fiat: fiat,
                balanceText: Self.amountText(balance, locale: locale),
                fiatText: fiat.flatMap { fiatFormatter.stringFromDecimal($0) }
            )
        }.sorted(by: Self.precedes)
    }

    func viewModel(
        coins: [SendHomeCoin],
        snapshot: SendHomeSnapshot,
        recipient: SendHomeRecipient,
        query: String,
        accepts: (String, ChainModel) -> Bool
    ) -> SendHomeViewModel {
        let networks = Self.networks(of: snapshot.chainAssets, accepting: recipient, accepts: accepts)
        let status: SendHomeRecipientStatus
        if recipient.isEmpty {
            status = .empty
        } else if networks.isEmpty {
            status = .unknown
        } else {
            status = .accepted(networks: networks.map(\.name))
        }

        // An address nothing accepts keeps the list, so a typo never looks like an empty wallet.
        let chainIds = Set(networks.map(\.chainId))
        let sendable = chainIds.isEmpty ? coins : coins.filter { chainIds.contains($0.chainAsset.chain.chainId) }
        let trimmedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let found = Self.search(trimmedQuery, in: sendable)
        let placeholder: SendHomePlaceholder?
        if coins.isEmpty {
            placeholder = .noCoins
        } else if sendable.isEmpty {
            placeholder = .noCoinsForRecipient
        } else if found.isEmpty {
            placeholder = .noSearchResults(trimmedQuery)
        } else {
            placeholder = nil
        }
        return SendHomeViewModel(
            coins: found,
            recipientStatus: status,
            placeholder: placeholder,
            showsSearch: sendable.count >= Self.searchThreshold || !trimmedQuery.isEmpty,
            unsendable: Self.unsendableNames(in: snapshot)
        )
    }

    private static func unsendableNames(in snapshot: SendHomeSnapshot) -> [String] {
        var seen = Set<String>()
        return snapshot.unsendable.compactMap { chainAsset in
            guard let info = snapshot.accountInfos[chainAsset.assetKey], info.data.total > .zero else { return nil }
            let (symbol, network) = (chainAsset.asset.symbolUppercased, chainAsset.chain.name)
            // The same symbol can be sent from another network, so the network is named too.
            let name = symbol.caseInsensitiveCompare(network) == .orderedSame ? symbol : "\(symbol) (\(network))"
            return seen.insert(name).inserted ? name : nil
        }
    }

    static func list(_ names: [String], locale: Locale) -> String {
        names.joined(separator: ["ja", "zh"].contains(locale.languageCode) ? "、" : ", ")
    }

    /// The networks the recipient can be paid on. A contact belongs to the network it was saved for: the same
    /// characters on another network can be an account nobody holds.
    static func networks(
        of chainAssets: [ChainAsset],
        accepting recipient: SendHomeRecipient,
        accepts: (String, ChainModel) -> Bool
    ) -> [ChainModel] {
        guard !recipient.isEmpty else { return [] }
        var seen = Set<ChainModel.Id>()
        return chainAssets.map(\.chain).filter { chain in
            guard !chain.disabled, seen.insert(chain.chainId).inserted else { return false }
            if let contact = recipient.contact, contact.chainId != chain.chainId { return false }
            return accepts(recipient.address, chain)
        }.sorted { ($0.rank ?? .max, $0.name) < ($1.rank ?? .max, $1.name) }
    }

    /// Rounded down, so the list never shows more than there is.
    static func amountText(_ amount: Decimal, locale: Locale) -> String {
        let formatter = NumberFormatter()
        formatter.locale = locale
        formatter.numberStyle = .decimal
        formatter.roundingMode = .down
        formatter.minimumFractionDigits = 0
        formatter.maximumFractionDigits = amount < 1 ? 8 : 4
        let smallest = Decimal(sign: .plus, exponent: -8, significand: 1)
        if amount > .zero, amount < smallest {
            return "<" + (formatter.string(from: smallest as NSDecimalNumber) ?? smallest.description)
        }
        return formatter.string(from: amount as NSDecimalNumber) ?? amount.description
    }

    private static func search(_ query: String, in coins: [SendHomeCoin]) -> [SendHomeCoin] {
        guard !query.isEmpty else { return coins }
        return coins.filter { coin in
            [coin.symbol, coin.chainAsset.asset.name, coin.networkName].contains {
                $0.range(of: query, options: [.caseInsensitive, .diacriticInsensitive]) != nil
            }
        }
    }

    private static func precedes(_ lhs: SendHomeCoin, _ rhs: SendHomeCoin) -> Bool {
        let (left, right) = (lhs.fiat ?? .zero, rhs.fiat ?? .zero)
        if left != right { return left > right }
        if lhs.balance != rhs.balance { return lhs.balance > rhs.balance }
        return (lhs.symbol, lhs.networkName, lhs.chainAsset.asset.id) <
            (rhs.symbol, rhs.networkName, rhs.chainAsset.asset.id)
    }
}
