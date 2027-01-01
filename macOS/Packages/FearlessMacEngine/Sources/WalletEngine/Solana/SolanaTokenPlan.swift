import Foundation

/// A single checked payment. The input order returned by RPC must never
/// determine which accounts the wallet signs for.
struct SolanaTokenPlan: Equatable {
    struct Amount: Equatable {
        let address: String
        let units: UInt64
    }

    enum Failure: Error {
        case invalidAccount
        case insufficientBalance
        case tooManyAccounts
    }

    static let limit = 16
    /// A transfer that names its token fee is longer, so fewer of them fit into one transaction.
    static let limitWithFee = 15
    let debits: [Amount]
    let total: UInt64

    init(holdings: [Amount], associated: String?, amount: UInt64, limit: Int = Self.limit) throws {
        guard amount > 0, holdings.allSatisfy({ !$0.address.isEmpty }),
              Set(holdings.map(\.address)).count == holdings.count else {
            throw Failure.invalidAccount
        }
        total = amount
        if let preferred = holdings.first(where: { $0.address == associated && $0.units >= amount }) {
            debits = [Amount(address: preferred.address, units: amount)]
            return
        }
        let ordered = holdings.filter { $0.units > 0 }.sorted { left, right in
            if left.units != right.units {
                return left.units > right.units
            }
            if left.address == associated || right.address == associated {
                return left.address != right.address && left.address == associated
            }
            return left.address < right.address
        }

        // Subtract from the target instead of summing untrusted balances.
        var remaining = amount
        var selected: [Amount] = []
        for holding in ordered {
            let units = min(remaining, holding.units)
            guard selected.count < limit else {
                throw Failure.tooManyAccounts
            }
            selected.append(Amount(address: holding.address, units: units))
            remaining -= units
            if remaining == 0 {
                break
            }
        }
        guard remaining == 0 else {
            throw Failure.insufficientBalance
        }
        debits = selected
    }
}
