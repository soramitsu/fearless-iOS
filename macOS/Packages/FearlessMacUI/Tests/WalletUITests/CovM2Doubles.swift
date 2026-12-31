import Foundation
import WalletCore
@testable import WalletPreviewSupport
@testable import WalletUI

struct CovM2Failure: LocalizedError {
    let text: String
    var errorDescription: String? { text }
}

/// A gate a double waits on until the test opens it.
final class CovM2Gate: @unchecked Sendable {
    private let mutex = NSLock()
    private var isClosed = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    var closed: Bool { mutex.withLock { isClosed } }

    func close() { mutex.withLock { isClosed = true } }

    func open() {
        let waiting: [CheckedContinuation<Void, Never>] = mutex.withLock {
            isClosed = false
            defer { waiters = [] }
            return waiters
        }
        waiting.forEach { $0.resume() }
    }

    func pass() async {
        await withCheckedContinuation { continuation in
            let now: Bool = mutex.withLock {
                guard isClosed else { return true }
                waiters.append(continuation)
                return false
            }
            if now { continuation.resume() }
        }
    }
}

/// Wallet services that fail or wait where the test says.
final class CovM2Wallets: WalletServicing, @unchecked Sendable {
    private let base: any WalletServicing
    private let mutex = NSLock()
    private var failures: [String: String] = [:]
    let generateGate = CovM2Gate()

    init(base: any WalletServicing) {
        self.base = base
    }

    func fail(_ operation: String, with text: String?) {
        mutex.withLock { failures[operation] = text }
    }

    private func check(_ operation: String) throws {
        if let text = mutex.withLock({ failures[operation] }) { throw CovM2Failure(text: text) }
    }

    var mnemonicWordList: [String] { base.mnemonicWordList }
    func wallets() async throws -> [Wallet] {
        try check("wallets")
        return try await base.wallets()
    }
    func generateMnemonic(length: MnemonicLength) async throws -> [String] {
        await generateGate.pass()
        try check("generate")
        return try await base.generateMnemonic(length: length)
    }
    func validateMnemonic(_ words: [String]) async -> MnemonicValidation { await base.validateMnemonic(words) }
    func previewAddresses(for source: WalletImportSource) async throws -> WalletAddressPreview {
        try check("preview")
        return try await base.previewAddresses(for: source)
    }
    func addWallet(name: String, source: WalletImportSource) async throws -> Wallet {
        try check("add")
        return try await base.addWallet(name: name, source: source)
    }
    func renameWallet(_ id: WalletID, to name: String) async throws {
        try check("rename")
        try await base.renameWallet(id, to: name)
    }
    func deleteWallet(_ id: WalletID) async throws {
        try check("delete")
        try await base.deleteWallet(id)
    }
    func markBackedUp(_ id: WalletID) async throws {
        try check("backup")
        try await base.markBackedUp(id)
    }
    func exportMnemonic(_ id: WalletID, approval: UserApproval) async throws -> MnemonicBackup {
        try await base.exportMnemonic(id, approval: approval)
    }
    func exportJSON(_ id: WalletID, ecosystem: Ecosystem, approval: UserApproval, exportPassword: String) async throws -> Data {
        try await base.exportJSON(id, ecosystem: ecosystem, approval: approval, exportPassword: exportPassword)
    }
    func address(of id: WalletID, on chainID: ChainID) async throws -> String {
        try await base.address(of: id, on: chainID)
    }
}

/// A vault whose chosen operations fail.
final class CovM2Vault: VaultServicing, @unchecked Sendable {
    private let base: any VaultServicing
    private let mutex = NSLock()
    private var failures: [String: String] = [:]

    init(base: any VaultServicing) {
        self.base = base
    }

    func fail(_ operation: String, with text: String?) {
        mutex.withLock { failures[operation] = text }
    }

    private func check(_ operation: String) throws {
        if let text = mutex.withLock({ failures[operation] }) { throw CovM2Failure(text: text) }
    }

    func state() async -> VaultState { await base.state() }
    func stateUpdates() -> AsyncStream<VaultState> { base.stateUpdates() }
    func initialize(password: String) async throws {
        try check("initialize")
        try await base.initialize(password: password)
    }
    func unlock(_ approval: UserApproval) async throws { try await base.unlock(approval) }
    func lock() async { await base.lock() }
    func changePassword(current: String, new: String) async throws { try await base.changePassword(current: current, new: new) }
    func biometricsAvailability() async -> BiometricsAvailability { await base.biometricsAvailability() }
    func setBiometricsEnabled(_ enabled: Bool, password: String) async throws {
        try check("biometrics")
        try await base.setBiometricsEnabled(enabled, password: password)
    }
    func verify(_ approval: UserApproval) async throws { try await base.verify(approval) }
    func eraseAllData() async throws {
        try check("erase")
        try await base.eraseAllData()
    }
}

enum CovM2Services {
    /// Preview services with the wallet and vault services wrapped in doubles.
    static func make(_ scenario: PreviewScenario) -> (WalletServices, CovM2Wallets, CovM2Vault) {
        let base = PreviewWalletServices.make(scenario: scenario.instant())
        let wallets = CovM2Wallets(base: base.wallets)
        let vault = CovM2Vault(base: base.vault)
        let services = WalletServices(
            vault: vault,
            wallets: wallets,
            catalog: base.catalog,
            nodes: base.nodes,
            balances: base.balances,
            prices: base.prices,
            transfers: base.transfers,
            activity: base.activity
        )
        return (services, wallets, vault)
    }
}
