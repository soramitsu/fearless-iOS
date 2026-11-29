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
/// Derivation reads the Polkadot path byte for byte, and one visible spelling
/// can have several encodings (ä as one code point, or as a + ◌̈). Someone
/// restoring from paper types the spelling a keyboard produces (NFC), and the
/// import derives that text's account under each password rule. So paper
/// works only when the wallet's bytes come out of that again:
/// - junctions (`//hard/soft`) are used as typed: they must already be NFC;
/// - a `///password` read by `.nfkd` or `.nfc` is normalised first, so every
///   spelling gives the same bytes;
/// - a `///password` read `.asTyped` must equal its own NFC or NFKD form,
///   the two readings the import can still derive from retyped text.
///
/// `docs/substrate-password-vectors.json` has the failing case: the as-typed
/// account of "default24-unicode-decomposed-input" is in no candidate of the
/// composed spelling of the same password.
enum PaperBackup {
    static func restoresPolkadotAccount(_ options: DerivationOptions) -> Bool {
        let path = options.substrateDerivationPath
        let split = path.range(of: "///")
        let junctions = String(path[..<(split?.lowerBound ?? path.endIndex)])
        guard ExactText.same(junctions, junctions.precomposedStringWithCanonicalMapping) else { return false }
        guard options.substratePasswordRule == .asTyped, let split else { return true }
        let password = String(path[split.upperBound...])
        return ExactText.same(password, password.precomposedStringWithCanonicalMapping)
            || ExactText.same(password, password.decomposedStringWithCompatibilityMapping)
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
    /// (cancel, done, lock), another one starting, the export account
    /// changing. An approval that returns under a later count is stale, and
    /// what it brings (a phrase, a keystore, an error) is dropped unseen.
    @ObservationIgnored private var approvalGeneration = 0
    var approvalPassword = ""
    private(set) var approvalError: String?
    private(set) var biometrics: BiometricsAvailability = .unavailable(reason: "")

    // Reveal.
    /// The phrase with its derivation options, after approval.
    private(set) var revealedBackup: MnemonicBackup?
    var isPhraseVisible = false
    private(set) var verification: PhraseVerification?

    // Export.
    var exportEcosystem: Ecosystem = .substrate {
        // An export still being approved is of the account chosen before.
        didSet { if exportEcosystem != oldValue { disownApprovals() } }
    }
    var exportPassword = ""
    var exportPasswordConfirmation = ""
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

    func begin(_ action: WalletSecretAction) {
        clearSecrets()
        if case .exportJSON(let wallet) = action {
            guard let ecosystem = exportEcosystems(for: wallet).first else {
                secretAction = nil
                return
            }
            exportEcosystem = ecosystem
        }
        secretAction = action
    }

    var canUseBiometrics: Bool { biometrics == .enabled }

    var exportPasswordMismatch: String? {
        guard !exportPasswordConfirmation.isEmpty, exportPassword != exportPasswordConfirmation else { return nil }
        return "The backup passwords do not match."
    }

    var canApprove: Bool {
        guard !isWorking, let secretAction else { return false }
        if case .exportJSON(let wallet) = secretAction {
            return exportEcosystems(for: wallet).contains(exportEcosystem)
                && PasswordPolicy.isAcceptable(exportPassword) && exportPassword == exportPasswordConfirmation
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
                var keystore = try await services.wallets.exportJSON(wallet.id, ecosystem: exportEcosystem, approval: approval, exportPassword: exportPassword)
                guard owns(generation, action) else {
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
        disownApprovals()
        approvalPassword = ""
        approvalError = nil
        revealedBackup = nil
        isPhraseVisible = false
        verification = nil
        exportPassword = ""
        exportPasswordConfirmation = ""
        if var keystore = exportedJSON {
            exportedJSON = nil
            Self.wipe(&keystore)
        }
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
