import LocalAuthentication
import UIKit

@MainActor
struct WalletBackupForm {
    enum Action { case choose, addKey, passphrase, save, unlockKey, unlockPassphrase, useKeychain, restore }

    let draft: WalletBackupFile.Draft?
    let file: WalletBackupFile?
    let exporting: Bool
    let restored: Bool
    let modified: Bool
    let working: Bool
    let message: String?

    var actions: [(Action, String)] {
        var rows: [(Action, String)] = []
        if let draft {
            let count = draft.recipients.filter { $0.kind == .yubikey }.count
            if count < WalletBackupFile.maxKeys, WalletBackupSecurityKey.isSupported {
                rows.append((.addKey, count == 0 ? tr("Add YubiKey") : tr("Add another YubiKey")))
            }
            if !draft.recipients.contains(where: { $0.kind == .passphrase }) {
                rows.append((.passphrase, tr("Add backup passphrase")))
            }
            if restored {
                rows.append((.restore, tr("Restore this wallet")))
            }
            if !draft.recipients.isEmpty, exporting || modified {
                rows.append((.save, tr("Save encrypted backup to Files")))
            }
        } else if let file {
            if !file.credentials.isEmpty, WalletBackupSecurityKey.isSupported {
                rows.append((.unlockKey, tr("Unlock with YubiKey")))
            }
            if file.hasPassphrase {
                rows.append((.unlockPassphrase, tr("Enter backup passphrase")))
                rows.append((.useKeychain, tr("Use passphrase from iCloud Keychain")))
            }
            rows.append((.choose, tr("Choose another backup file")))
        } else if !exporting {
            rows.append((.choose, tr("Choose backup file")))
        }
        return rows
    }

    var footer: String {
        var lines = [String]()
        if let draft {
            let count = draft.recipients.filter { $0.kind == .yubikey }.count
            lines.append(String(format: tr("Security keys added: %d"), count))
            if draft.recipients.contains(where: { $0.kind == .passphrase }) {
                lines.append(tr("Backup passphrase added"))
            }
            lines.append(tr("Keep a copy of the file somewhere you can access if you lose this device. " +
                    "Any enrolled YubiKey or the backup passphrase can unlock it."))
            if restored, modified {
                lines.append(tr("Save a new copy to include your added recovery methods."))
            }
        }
        if !WalletBackupSecurityKey.isSupported {
            lines.append(tr("Security key backup requires iOS 26.4 or later."))
        }
        if working {
            lines.append(tr("Working…"))
        }
        if let message {
            lines.append(message)
        }
        return lines.joined(separator: "\n\n")
    }

    /// Report completion only after every recovery method the user requested is available.
    static func finishExport(
        wallet: MetaAccountModel?, passphrase: String?, salt: Data,
        savePassphrase: (String, Data) throws -> Void = WalletBackupPassphraseStore().save,
        markBackedUp: (MetaAccountModel) async -> Bool = { wallet in
            await withCheckedContinuation { continuation in
                SelectedWalletSettings.shared.recordBackup(of: wallet) { result in
                    continuation.resume(returning: (try? result.get()) != nil)
                }
            }
        }
    ) async throws -> String {
        var status = NSLocalizedString("Backup saved and verified.", comment: "")
        if let passphrase {
            try savePassphrase(passphrase, salt)
            status += " " + NSLocalizedString("Passphrase saved in iCloud Keychain.", comment: "")
        }
        if let wallet, await markBackedUp(wallet) == false {
            status += " " + NSLocalizedString(
                "Wallet details changed or could not be updated. " +
                    "Check the wallet before relying on this file.",
                comment: ""
            )
        }
        return status
    }

    static func authenticatedPassphraseSecret(for file: WalletBackupFile) async throws -> Data {
        let context = LAContext()
        guard try await context.evaluatePolicy(
            .deviceOwnerAuthentication,
            localizedReason: NSLocalizedString("Unlock your wallet backup with its saved passphrase.", comment: "")
        ) else {
            throw CancellationError()
        }
        try Task.checkCancellation()
        return try await Task.detached(priority: .userInitiated) {
            let passphrase = try WalletBackupPassphraseStore().read(salt: file.salt)
            return try WalletBackupFile.passphraseSecret(passphrase, salt: file.salt)
        }.value
    }

    func passphrasePrompt(
        enrolling: Bool, onInvalid: @escaping () -> Void, onSubmit: @escaping (String, Bool) -> Void
    ) -> UIAlertController {
        let title = enrolling ? tr("Add backup passphrase") : tr("Enter backup passphrase")
        let explanation = enrolling ?
            tr("Choose at least 12 characters. Saving to iCloud Keychain lets your other devices " +
                "retrieve it when Keychain sync is enabled.") : nil
        let alert = UIAlertController(title: title, message: explanation, preferredStyle: .alert)
        for placeholder in enrolling ? [tr("Backup passphrase"), tr("Confirm passphrase")] : [tr("Backup passphrase")] {
            alert.addTextField { field in
                field.placeholder = placeholder
                field.isSecureTextEntry = true
                field.autocapitalizationType = .none
                field.autocorrectionType = .no
                field.textContentType = enrolling ? .newPassword : .password
            }
        }
        let submit: (Bool) -> Void = { [weak alert] save in
            guard let fields = alert?.textFields else { return }
            let text = fields.first?.text ?? ""
            let confirmation = fields.last?.text
            fields.forEach { $0.text = nil }
            if enrolling, text.count < 12 || text.utf8.count > 1024 || text != confirmation {
                onInvalid()
                return
            }
            onSubmit(text, save)
        }
        alert
            .addAction(UIAlertAction(title: enrolling ? tr("Use passphrase") : tr("Unlock"), style: .default) { _ in
                submit(false)
            })
        if enrolling {
            alert
                .addAction(UIAlertAction(title: tr("Use and save in iCloud Keychain"), style: .default) { _ in
                    submit(true)
                })
        }
        alert.addAction(UIAlertAction(title: tr("Cancel"), style: .cancel) { [weak alert] _ in
            alert?.textFields?.forEach { $0.text = nil }
        })
        return alert
    }

    private func tr(_ text: String) -> String {
        NSLocalizedString(text, comment: "")
    }
}

extension WalletBackupForm {
    /// Files can present out of process. Retain the delegate's current picker independently of UIKit's view hierarchy.
    @MainActor
    final class FilePicker {
        private(set) var active: UIDocumentPickerViewController?

        func present(_ picker: UIDocumentPickerViewController, from host: UIViewController & UIDocumentPickerDelegate) {
            guard active == nil else { return }
            active = picker
            picker.delegate = host
            host.present(picker, animated: true)
        }

        func finish(_ picker: UIDocumentPickerViewController) -> Bool {
            guard picker === active else { return false }
            picker.delegate = nil
            active = nil
            return true
        }

        func dismiss() {
            guard let active, finish(active) else { return }
            active.dismiss(animated: false)
        }
    }
}
