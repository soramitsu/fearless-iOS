import Foundation
import Observation
import WalletCore

/// A secret action in Settings ▸ Wallets that needs the user's approval first.
enum WalletSecretAction: Identifiable, Equatable {
    case revealPhrase(Wallet)
    case exportJSON(Wallet)

    var id: String {
        switch self {
        case .revealPhrase(let wallet): return "reveal-\(wallet.id)"
        case .exportJSON(let wallet): return "export-\(wallet.id)"
        }
    }

    var wallet: Wallet {
        switch self {
        case .revealPhrase(let wallet), .exportJSON(let wallet): return wallet
        }
    }
}

/// Whether a written copy of a wallet's words and settings restores it.
///
/// Derivation reads the Polkadot path byte for byte, and someone restoring
/// from paper types what the paper shows. Only printable ASCII
/// (U+0021–U+007E) is sure to come back as the same bytes: it has one
/// spelling on every keyboard, and every password rule reads it alike.
/// Anything else may not: an accent has a precomposed and a decomposed
/// spelling (é, or e + ◌́), compatibility forms (full-width Ｆ) read
/// differently by rule, a space does not show how many there are, and a
/// control or zero-width character does not show at all. So paper is enough
/// only when the whole Polkadot path, junctions and `///password`, is
/// printable ASCII; for any other path the backup sheet offers the encrypted
/// export instead.
///
/// The Ethereum path is BIP-32 digits, `/` and `'` and an optional
/// `///password`, a BIP-39 passphrase read as NFKD. NFKD folds the spellings
/// of an accent but keeps a zero-width character and every space, so the
/// same rule applies to it.
///
/// Codex review 2: `//café///é` read by `.nfkd` does not open from a
/// decomposed retyping, and a zero-width space in a password opens nothing
/// from paper; the round-1 check called both recordable.
enum PaperBackup {
    static func restoresPolkadotAccount(_ options: DerivationOptions) -> Bool {
        recordsExactly(options.substrateDerivationPath)
    }

    static func restoresEthereumAccount(_ options: DerivationOptions) -> Bool {
        recordsExactly(options.evmDerivationPath)
    }

    /// The accounts a written copy may not restore, Polkadot first.
    static func accountsAtRisk(_ options: DerivationOptions) -> [Ecosystem] {
        (restoresPolkadotAccount(options) ? [] : [.substrate]) + (restoresEthereumAccount(options) ? [] : [.evm])
    }

    private static func recordsExactly(_ path: String) -> Bool {
        path.unicodeScalars.allSatisfy { (0x21...0x7E).contains($0.value) }
    }
}

/// Settings ▸ Wallets: rename, back up, export and delete.
@MainActor
@Observable
final class WalletsSettingsModel {
    @ObservationIgnored private let services: WalletServices
    @ObservationIgnored private let onChanged: () async -> Void

    private(set) var wallets: [Wallet] = []
    private(set) var loadError: String?
    var selectedWalletID: WalletID?

    var renameText = ""
    private(set) var actionError: String?
    /// A rename, delete or backup mark is running.
    private var isPerforming = false
    /// An approval of the current secret action is running.
    private var isApproving = false
    var isWorking: Bool { isPerforming || isApproving }

    // Approval for reveal and export.
    /// Set by `begin` and cleared by `finishSecretAction` only, so every
    /// change of action also disowns an approval that is still running.
    private(set) var secretAction: WalletSecretAction?
    /// Counts what an approval in flight cannot outlive: the action ending
    /// (cancel, done, lock), another one starting, the export account or
    /// the bytes of either backup password changing. An approval that
    /// returns under a later count is stale, and what it brings (a phrase, a
    /// keystore, an error) is dropped unseen.
    @ObservationIgnored private var approvalGeneration = 0
    var approvalPassword = ""
    private(set) var approvalError: String?
    private(set) var biometrics: BiometricsAvailability = .unavailable(reason: "")

    private(set) var fileBackup: WalletFileBackupModel?

    func beginFileBackup(_ wallet: Wallet) {
        finishSecretAction()
        fileBackup = WalletFileBackupModel(wallet: wallet, services: services) { [weak self] in
            await self?.load()
            await self?.onChanged()
        }
    }

    func closeFileBackup() {
        fileBackup?.close()
        fileBackup = nil
    }

    // Reveal.
    /// The phrase with its derivation options, after approval.
    private(set) var revealedBackup: MnemonicBackup?
    var isPhraseVisible = false
    private(set) var verification: PhraseVerification?

    // Export.
    // A keystore is of one account, sealed with the export password's exact
    // UTF-8 bytes, and opens only with them. One being approved, or ready
    // to save, is of the account and the bytes the sheet held when approval
    // began: another account or other bytes in either field (two spellings
    // of ä look the same) disown the approval and drop the ready keystore.
    var exportEcosystem: Ecosystem = .substrate {
        didSet { if exportEcosystem != oldValue { exportInputsChanged() } }
    }
    private var passwordText = ExactText(value: "") {
        didSet { if passwordText != oldValue { exportInputsChanged() } }
    }
    private var confirmationText = ExactText(value: "") {
        didSet { if confirmationText != oldValue { exportInputsChanged() } }
    }
    var exportPassword: String {
        get { passwordText.value }
        set { passwordText = ExactText(value: newValue) }
    }
    var exportPasswordConfirmation: String {
        get { confirmationText.value }
        set { confirmationText = ExactText(value: newValue) }
    }
    /// The exported keystore, waiting for the save panel.
    private(set) var exportedJSON: Data?

    var walletPendingDeletion: Wallet?

    init(services: WalletServices, onChanged: @escaping () async -> Void) {
        self.services = services
        self.onChanged = onChanged
    }

    var selectedWallet: Wallet? {
        wallets.first { $0.id == selectedWalletID }
    }

    /// The revealed words; empty until the user approved.
    var revealedPhrase: [String] { revealedBackup?.words ?? [] }

    /// Crypto type and paths, when the words alone do not restore the wallet.
    var revealedDerivation: DerivationOptions? {
        guard let backup = revealedBackup, backup.needsDerivationDetails else { return nil }
        return backup.options
    }

    func needsBackup(_ wallet: Wallet) -> Bool {
        wallet.hasRecoveryPhrase && !wallet.isBackedUp
    }

    func load() async {
        do {
            wallets = try await services.wallets.wallets()
            loadError = nil
            if selectedWallet == nil { selectedWalletID = wallets.first?.id }
            renameText = selectedWallet?.name ?? ""
        } catch {
            loadError = ErrorText.message(for: error)
        }
        biometrics = await services.vault.biometricsAvailability()
    }

    func select(_ id: WalletID?) {
        selectedWalletID = id
        renameText = selectedWallet?.name ?? ""
        actionError = nil
    }

    var canRename: Bool {
        let name = renameText.trimmingCharacters(in: .whitespacesAndNewlines)
        return !name.isEmpty && name != selectedWallet?.name && !isWorking
    }

    func rename() async {
        guard canRename, let wallet = selectedWallet else { return }
        await perform {
            try await self.services.wallets.renameWallet(wallet.id, to: self.renameText.trimmingCharacters(in: .whitespacesAndNewlines))
        }
    }

    func delete(_ wallet: Wallet) async {
        await perform {
            try await self.services.wallets.deleteWallet(wallet.id)
        }
        walletPendingDeletion = nil
    }

    func markBackedUp(_ wallet: Wallet) async {
        await perform {
            try await self.services.wallets.markBackedUp(wallet.id)
        }
    }

    private func perform(_ work: () async throws -> Void) async {
        isPerforming = true
        defer { isPerforming = false }
        do {
            try await work()
            actionError = nil
            await load()
            await onChanged()
        } catch {
            actionError = ErrorText.message(for: error)
        }
    }

    // MARK: Reveal and export

    func exportEcosystems(for wallet: Wallet) -> [Ecosystem] {
        guard !wallet.isWatchOnly else { return [] }
        return [Ecosystem.substrate, .evm].filter { wallet.account(for: $0) != nil }
    }

    /// Starts `action`. An export starts with `account` when the wallet has
    /// it, else with the Polkadot account if there is one.
    func begin(_ action: WalletSecretAction, account: Ecosystem? = nil) {
        clearSecrets()
        if case .exportJSON(let wallet) = action {
            let ecosystems = exportEcosystems(for: wallet)
            guard let first = ecosystems.first else {
                secretAction = nil
                return
            }
            exportEcosystem = account.flatMap { ecosystems.contains($0) ? $0 : nil } ?? first
        }
        secretAction = action
    }

    var canUseBiometrics: Bool { biometrics == .enabled }

    /// Compared byte for byte (`ExactText`): the file opens only with the
    /// bytes it was sealed with, and Swift's `==` calls a precomposed and a
    /// decomposed ä equal.
    var exportPasswordMismatch: String? {
        guard !exportPasswordConfirmation.isEmpty, !ExactText.same(exportPassword, exportPasswordConfirmation) else { return nil }
        return "The backup passwords must match exactly. Type both the same way."
    }

    var canApprove: Bool {
        guard !isWorking, let secretAction else { return false }
        if case .exportJSON(let wallet) = secretAction {
            return exportEcosystems(for: wallet).contains(exportEcosystem)
                && PasswordPolicy.isAcceptable(exportPassword) && ExactText.same(exportPassword, exportPasswordConfirmation)
        }
        return true
    }

    func approve(with approval: UserApproval) async {
        guard canApprove, let action = secretAction else { return }
        let generation = approvalGeneration
        isApproving = true
        approvalError = nil
        // A disowned approval leaves the flag to whatever runs now.
        defer { if generation == approvalGeneration { isApproving = false } }
        do {
            switch action {
            case .revealPhrase(let wallet):
                let backup = try await services.wallets.exportMnemonic(wallet.id, approval: approval)
                // Strings cannot be zeroed; a stale phrase is released here without being stored or shown.
                guard owns(generation, action) else { return }
                revealedBackup = backup
                isPhraseVisible = false
            case .exportJSON(let wallet):
                let account = exportEcosystem
                let sealedWith = exportPassword
                var keystore = try await services.wallets.exportJSON(wallet.id, ecosystem: account, approval: approval, exportPassword: sealedWith)
                // Every edit disowns the approval; the fields are checked
                // too, so the keystore is shown only for what they hold.
                guard owns(generation, action), account == exportEcosystem,
                      ExactText.same(sealedWith, exportPassword), ExactText.same(sealedWith, exportPasswordConfirmation) else {
                    Self.wipe(&keystore)
                    return
                }
                exportedJSON = keystore
            }
            approvalPassword = ""
        } catch WalletError.biometricsCancelled {
            // Dismissed Touch ID; nothing to report.
        } catch {
            guard owns(generation, action) else { return }
            approvalPassword = ""
            approvalError = ErrorText.message(for: error)
        }
    }

    /// True while an approval that began under `generation` for `action`
    /// may still publish: nothing was cancelled, locked or replaced since,
    /// and the sheet is still that wallet's.
    private func owns(_ generation: Int, _ action: WalletSecretAction) -> Bool {
        generation == approvalGeneration && secretAction?.id == action.id
    }

    private func disownApprovals() {
        approvalGeneration &+= 1
        isApproving = false
    }

    /// The export account or a password's bytes changed: an export being
    /// approved is disowned and a ready one dropped, so a save panel opened
    /// for it saves nothing (its ticket is spent too).
    private func exportInputsChanged() {
        disownApprovals()
        dropExport()
    }

    private func dropExport() {
        guard var keystore = exportedJSON else { return }
        exportedJSON = nil
        Self.wipe(&keystore)
    }

    func beginVerification() {
        guard !revealedPhrase.isEmpty else { return }
        isPhraseVisible = false
        verification = PhraseVerification(words: revealedPhrase, wordList: services.wallets.mnemonicWordList)
    }

    func completeVerification() async {
        guard verification?.isComplete == true, let wallet = secretAction?.wallet else { return }
        let generation = approvalGeneration
        await markBackedUp(wallet)
        // The sheet may be another wallet's by now; that one is not this backup's to close.
        guard generation == approvalGeneration else { return }
        finishSecretAction()
    }

    /// Suggested file name for the exported keystore.
    var exportFileName: String {
        let name = secretAction?.wallet.name ?? "wallet"
        let safe = name.map { $0.isLetter || $0.isNumber ? $0 : "-" }
        return "fearless-\(String(safe).lowercased())-\(exportEcosystem.rawValue).json"
    }

    /// Names the export that is ready now. The save panel keeps it, so a
    /// panel left open cannot save a later export under this one's file name.
    var exportTicket: Int { approvalGeneration }

    /// Writes the exported keystore where the save panel pointed. A `ticket`
    /// from an export that was since closed or replaced writes nothing.
    func writeExport(to url: URL, ticket: Int? = nil) {
        guard ticket == nil || ticket == approvalGeneration, let exportedJSON else { return }
        do {
            try exportedJSON.write(to: url, options: [.atomic])
            finishSecretAction()
        } catch {
            approvalError = "The file could not be saved."
        }
    }

    func finishSecretAction() {
        clearSecrets()
        secretAction = nil
    }

    /// Drops every secret this model holds and disowns an approval that is
    /// still running, so what it brings later is dropped too.
    func clearSecrets() {
        closeFileBackup()
        disownApprovals()
        approvalPassword = ""
        approvalError = nil
        revealedBackup = nil
        isPhraseVisible = false
        verification = nil
        exportPassword = ""
        exportPasswordConfirmation = ""
        dropExport()
    }

    /// Overwrites a keystore's bytes before it is released. Best effort:
    /// a copy made elsewhere is not reached.
    private static func wipe(_ keystore: inout Data) {
        keystore.resetBytes(in: keystore.startIndex..<keystore.endIndex)
    }

    func reset() {
        finishSecretAction()
        wallets = []
        selectedWalletID = nil
        renameText = ""
        walletPendingDeletion = nil
    }
}
