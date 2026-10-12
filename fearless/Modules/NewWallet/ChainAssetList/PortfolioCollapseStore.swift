import Foundation

enum PortfolioLens: String, CaseIterable {
    case token
    case network
}

/// Presentation preferences only. Invalid or oversized state falls back without touching wallet data.
final class PortfolioCollapseStore {
    private let defaults: UserDefaults
    private let limit = 256

    init(userDefaults: UserDefaults = .standard) {
        defaults = userDefaults
    }

    func lens(walletId: String) -> PortfolioLens {
        defaults.string(forKey: "portfolio.lens:\(walletId)").flatMap(PortfolioLens.init(rawValue:)) ?? .token
    }

    func setLens(_ lens: PortfolioLens, walletId: String) {
        defaults.set(lens.rawValue, forKey: "portfolio.lens:\(walletId)")
    }

    func identifiers(walletId: String, kind: String) -> Set<String> {
        guard let values = defaults.array(forKey: key(walletId, kind)) as? [String],
              values.count <= limit,
              values.allSatisfy({ !$0.isEmpty && $0.count <= 256 }) else { return [] }
        return Set(values)
    }

    func setIdentifiers(_ ids: Set<String>, walletId: String, kind: String) {
        guard ids.count <= limit, ids.allSatisfy({ !$0.isEmpty && $0.count <= 256 }) else { return }
        defaults.set(ids.sorted(), forKey: key(walletId, kind))
    }

    private func key(_ walletId: String, _ kind: String) -> String {
        "portfolio.collapsed:\(walletId):\(kind)"
    }
}
