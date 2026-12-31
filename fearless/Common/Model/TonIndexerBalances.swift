import BigInt
import Foundation
import TonSwift

/// What ti.soramitsu.io holds an account to have.
struct TonIndexedAmounts: Equatable {
    struct Jetton: Equatable {
        let master: TonSwift.Address
        let wallet: TonSwift.Address
        let amount: BigUInt
        let symbol: String?
        let decimals: Int?
    }

    let toncoin: BigUInt
    let jettons: [Jetton]
    /// Only a list that calls itself whole proves that a jetton it leaves out is not held.
    let listsEveryJetton: Bool
}

protocol TonIndexerBalanceReading {
    /// `nil` means "ask tonapi.io": the service did not prove itself or did not answer. It never means zero.
    func amounts(of address: TonSwift.Address) async -> TonIndexedAmounts?
}

/// TON amounts from Soramitsu's own index, ti.soramitsu.io.
///
/// The service is believed only while it proves itself. Its service-info must describe the read-only mainnet service
/// with the account reads, its health must name the mainnet and be at most a minute behind the chain, and each answer
/// must name the mainnet again. Anything else sends the caller to tonapi.io. The service takes no part in sending.
final actor TonIndexerBalances: TonIndexerBalanceReading {
    static let shared = TonIndexerBalances()

    static let maximumLag: Double = 60
    /// How long a proof holds, and how long a service that failed is left alone.
    static let proofLifetime: TimeInterval = 60
    static let refusalPause: TimeInterval = 600
    /// tonapi.io is waiting behind this service, so it must answer soon or not at all.
    static let requestTimeout: TimeInterval = 4

    private enum Verdict {
        case proven(until: Date)
        case refused(until: Date)
    }

    private let client: TonIndexerClientProtocol
    private let now: () -> Date
    private var verdict: Verdict?
    private var proof: Task<Bool, Never>?

    init(client: TonIndexerClientProtocol? = nil, now: @escaping () -> Date = Date.init) {
        self.client = client ?? TonIndexerClient(transport: Self.transport())
        self.now = now
    }

    func amounts(of address: TonSwift.Address) async -> TonIndexedAmounts? {
        guard await isProven() else { return nil }
        do {
            return try await Self.amounts(in: client.balance(address: address.toRaw(), baseURL: nil))
        } catch {
            // A caller that left says nothing about the service.
            if !Task.isCancelled { verdict = .refused(until: now().addingTimeInterval(Self.refusalPause)) }
            return nil
        }
    }

    private func isProven() async -> Bool {
        switch verdict {
        case let .proven(until) where now() < until: return true
        case let .refused(until) where now() < until: return false
        default: break
        }
        // Screens ask at the same moment: one proof serves them all, whoever leaves first.
        let current = proof ?? Task { [client] in await Self.proves(client) }
        proof = current
        let isProven = await current.value
        if proof == current {
            proof = nil
            verdict = isProven ? .proven(until: now().addingTimeInterval(Self.proofLifetime)) :
                .refused(until: now().addingTimeInterval(Self.refusalPause))
        }
        return isProven
    }

    private static func proves(_ client: TonIndexerClientProtocol) async -> Bool {
        guard let info = try? await client.verifyServiceInfo(baseURL: nil), info.network == "mainnet",
              info.capabilities.contains("account-balance"),
              let health = try? await client.health(baseURL: nil), health.network == "mainnet",
              let lag = health.indexerLagSec
        else { return false }
        return (0 ... maximumLag).contains(lag)
    }

    static func amounts(in answer: TonBalanceResponse) throws -> TonIndexedAmounts {
        guard answer.network == "mainnet", answer.confirmed else { throw TonRemoteBalanceFetchingError.balanceError }
        let jettons = try answer.jettons.map { jetton in
            try TonIndexedAmounts.Jetton(
                master: TonSwift.Address.parse(jetton.master), wallet: TonSwift.Address.parse(jetton.wallet),
                amount: amount(jetton.balance), symbol: jetton.symbol, decimals: jetton.decimals
            )
        }
        guard Set(jettons.map { $0.master.toRaw() }).count == jettons.count,
              Set(jettons.map { $0.wallet.toRaw() }).count == jettons.count
        else { throw TonRemoteBalanceFetchingError.balanceError }
        return try TonIndexedAmounts(
            toncoin: amount(answer.ton.balance), jettons: jettons, listsEveryJetton: answer.listsEveryJetton == true
        )
    }

    private static func amount(_ text: String) throws -> BigUInt {
        guard !text.isEmpty, text.utf8.allSatisfy({ (48 ... 57).contains($0) }), let amount = BigUInt(text) else {
            throw TonRemoteBalanceFetchingError.balanceError
        }
        return amount
    }

    private static func transport() -> UniversalWalletHTTPTransport {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = requestTimeout
        configuration.timeoutIntervalForResource = requestTimeout
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSessionUniversalWalletHTTPTransport(session: URLSession(configuration: configuration))
    }
}
