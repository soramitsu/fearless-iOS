import Foundation
import SSFModels

enum PortfolioLens: String, CaseIterable {
    case token
    case network
}

/// A request belongs to a particular wallet/presentation generation. Delivery
/// is checked on the main queue, after any queued wallet selection changes.
final class PortfolioCallbackScope {
    private let lock = NSLock()
    private var generation = UUID()

    func snapshot() -> UUID {
        lock.lock()
        defer { lock.unlock() }
        return generation
    }

    @discardableResult
    func invalidate() -> UUID {
        lock.lock()
        defer { lock.unlock() }
        generation = UUID()
        return generation
    }

    func isCurrent(_ request: UUID) -> Bool {
        snapshot() == request
    }

    func deliver(_ request: UUID, _ action: @escaping () -> Void) {
        DispatchQueue.main.async { [weak self] in
            guard self?.isCurrent(request) == true else { return }
            action()
        }
    }
}

/// Spaces out the list rebuilds that arriving balances ask for. A rebuild sorts and groups the whole catalog, so
/// rebuilding for every balance of a wallet with many tokens left the main thread no time for touches. Requests
/// made before a rebuild runs share it, and after each one the main thread gets a pause that grows with its cost.
final class PortfolioRebuildPacer {
    private let minimumPause: TimeInterval
    private let pausePerRebuildTime: Double
    private let lock = NSLock()
    private var scheduled: UUID?
    private var earliestStart: TimeInterval = 0

    init(minimumPause: TimeInterval = 0.5, pausePerRebuildTime: Double = 5) {
        self.minimumPause = minimumPause
        self.pausePerRebuildTime = pausePerRebuildTime
    }

    /// Runs `rebuild` on the main queue, at once after a quiet time or when the pause ends. A request made while one
    /// waits needs no rebuild of its own: the waiting one reads the newest balances when it starts.
    func request(_ rebuild: @escaping () -> Void) {
        lock.lock()
        defer { lock.unlock() }
        guard scheduled == nil else { return }
        let id = UUID()
        scheduled = id
        let run = { [weak self] in
            guard let self, self.start(id) else { return }
            let began = ProcessInfo.processInfo.systemUptime
            rebuild()
            self.finish(began: began)
        }
        let delay = earliestStart - ProcessInfo.processInfo.systemUptime
        if delay > 0 {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: run)
        } else {
            DispatchQueue.main.async(execute: run)
        }
    }

    /// The list is being rebuilt anyway, so a waiting rebuild has nothing left to add.
    func cancelWaiting() {
        lock.lock()
        defer { lock.unlock() }
        scheduled = nil
    }

    /// Another wallet's list never waits for the last one's pause.
    func reset() {
        lock.lock()
        defer { lock.unlock() }
        scheduled = nil
        earliestStart = 0
    }

    private func start(_ id: UUID) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard scheduled == id else { return false }
        scheduled = nil
        return true
    }

    private func finish(began: TimeInterval) {
        let now = ProcessInfo.processInfo.systemUptime
        lock.lock()
        defer { lock.unlock() }
        earliestStart = now + max(minimumPause, (now - began) * pausePerRebuildTime)
    }
}

/// Keeps a subscription's original wallet and generation even if its last
/// callback was already queued when the adapter was reset.
final class PortfolioAccountInfoListener: AccountInfoSubscriptionAdapterHandler {
    private let wallet: MetaAccountModel
    private let scope: PortfolioCallbackScope
    private let request: UUID
    private let receive: (Result<AccountInfo?, Error>, ChainAsset) -> Void

    init(wallet: MetaAccountModel, scope: PortfolioCallbackScope, receive: @escaping (Result<AccountInfo?, Error>, ChainAsset) -> Void) {
        self.wallet = wallet
        self.scope = scope
        request = scope.snapshot()
        self.receive = receive
    }

    func handleAccountInfo(result: Result<AccountInfo?, Error>, accountId: AccountId, chainAsset: ChainAsset) {
        guard wallet.fetch(for: chainAsset.chain.accountRequest())?.accountId == accountId else { return }
        scope.deliver(request) { [receive] in receive(result, chainAsset) }
    }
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
