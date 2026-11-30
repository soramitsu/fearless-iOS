import AppKit
import FearlessWalletBackup
import LocalAuthentication
import Observation
import WalletCore

struct MacWalletRecoveryFile: Codable, Sendable {
    let format: String
    let name: String
    let addresses: WalletAddressPreview
    let material: WalletFileMaterial

    static func decode(_ data: Data) throws -> Self {
        guard let file = try? JSONDecoder().decode(Self.self, from: data),
              file.format == "fearless-mac-wallet-v1" else {
            throw WalletError.storage("Choose an encrypted backup created by Fearless for Mac.")
        }
        return file
    }
}

/// A sheet owns its draft. Closing it or locking the vault invalidates any pending authorization or save panel.
@MainActor @Observable
final class WalletFileBackupModel: Identifiable {
    let wallet: Wallet
    private let services: WalletServices
    private let didSave: () async -> Void
    private var draft: WalletBackupFile.Draft?
    private var active = true
    private(set) var busy = false
    private(set) var done = false
    private(set) var message: String?
    var appPassword = ""
    var passphrase = ""
    var confirmation = ""
    var saveToKeychain = false

    init(wallet: Wallet, services: WalletServices, didSave: @escaping () async -> Void) {
        self.wallet = wallet
        self.services = services
        self.didSave = didSave
        do {
            draft = try WalletBackupFile.Draft()
        } catch {
            message = error.localizedDescription
        }
    }

    var keyCount: Int {
        draft?.recipients.count ?? 0
    }

    var passphraseIsValid: Bool {
        passphrase.count >= 12 && passphrase.utf8.count <= 1024 && passphrase == confirmation
    }

    var canSave: Bool {
        active && !busy && !done && draft != nil &&
            ((passphrase.isEmpty && confirmation.isEmpty && keyCount > 0 && !saveToKeychain) || passphraseIsValid)
    }

    func addKey(window: NSWindow) async {
        guard !busy, active, !done, let draft, keyCount < WalletBackupFile.maxKeys else { return }
        busy = true
        defer { busy = false }
        do {
            let key = try await WalletBackupSecurityKey(window: window).enroll(
                salt: draft.salt,
                excluding: draft.recipients.map(\.credential)
            )
            guard active else { return }
            try self.draft?.add(kind: .yubikey, credential: key.id, secret: key.secret)
            message = nil
        } catch is CancellationError {} catch {
            if active {
                message = error.localizedDescription
            }
        }
    }

    func save(approval: UserApproval, chooseDestination: () async -> URL?) async {
        guard canSave, let draft else { return }
        busy = true
        message = nil
        let password = passphrase
        let remember = saveToKeychain
        defer { busy = false; appPassword = "" }
        do {
            let material = try await services.wallets.backupMaterial(wallet.id, approval: approval)
            guard active else { return }
            let addresses = try await services.wallets.previewAddresses(for: material.source)
            let payload = MacWalletRecoveryFile(
                format: "fearless-mac-wallet-v1",
                name: wallet.name,
                addresses: addresses,
                material: material
            )
            let encoded = try await Task.detached(priority: .userInitiated) { [draft] in
                var sealedDraft = draft
                if !password.isEmpty {
                    let key = try WalletBackupFile.passphraseSecret(password, salt: draft.salt)
                    try sealedDraft.add(kind: .passphrase, credential: Data(), secret: key)
                }
                return try sealedDraft.encode(payload: JSONEncoder().encode(payload))
            }.value
            guard passphrase == password, confirmation == password, saveToKeychain == remember,
                  await vaultIsOpen(), let url = await chooseDestination(), await vaultIsOpen() else { return }
            try WalletBackupDocument.writeVerified(encoded, to: url)
            done = true
            if remember {
                do {
                    try WalletBackupPassphraseStore().save(password, salt: draft.salt)
                } catch {
                    message = "File saved. Keychain could not save the passphrase. Keep a separate copy."
                }
            }
            do {
                try await services.wallets.markBackedUp(wallet.id)
            } catch {
                message = [message, "The file was verified. The wallet’s backup status could not be updated."]
                    .compactMap { $0 }.joined(separator: " ")
            }
            self.draft = nil
            passphrase = ""
            confirmation = ""
            await didSave()
        } catch WalletError.biometricsCancelled {} catch {
            if active {
                message = (error as? WalletError).map { ErrorText.message(for: $0) } ?? error.localizedDescription
            }
        }
    }

    private func vaultIsOpen() async -> Bool {
        guard active else { return false }
        let state = await services.vault.state()
        return active && state == .unlocked
    }

    func close() {
        active = false
        draft = nil
        passphrase = ""
        confirmation = ""
        appPassword = ""
    }
}
