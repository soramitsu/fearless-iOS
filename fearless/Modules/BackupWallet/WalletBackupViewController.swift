import CryptoKit
import RobinHood
import UIKit
import UniformTypeIdentifiers

/// Both entry points operate on one user-selected file. The picker only ever receives ciphertext.
final class WalletBackupViewController: UITableViewController, UIDocumentPickerDelegate, AuthorizationPresentable,
    ControllerBackedProtocol {
    private let wallet: MetaAccountModel?
    private let onboarding: Bool
    private let onRestored: (() -> Void)?
    private var file: WalletBackupFile?
    private var draft: WalletBackupFile.Draft?
    private var unlockedPayload: Data?
    private var restoredIdentity: MetaAccountModel?
    private var pendingPassphrase: String?
    private var stagedURL: URL?
    private var expectedDigest: SHA256.Digest?
    private var work: Task<Void, Never>?
    private var installing = false
    private var restoreFinished = false
    private var actions: [(WalletBackupForm.Action, String)] = []
    private var message: String?
    private var modified = false

    init(wallet: MetaAccountModel? = nil, onboarding: Bool = false, onRestored: (() -> Void)? = nil) {
        self.onboarding = onboarding
        self.wallet = wallet
        self.onRestored = onRestored
        super.init(style: .insetGrouped)
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = tr("Encrypted iOS wallet backup")
        navigationItem.leftBarButtonItem = .init(barButtonSystemItem: .close, target: self, action: #selector(close))
        if wallet != nil {
            resetDraft()
        }
        NotificationCenter.default.addObserver(
            self, selector: #selector(backgrounded), name: UIApplication.didEnterBackgroundNotification, object: nil
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(finishRestore), name: UIApplication.didBecomeActiveNotification, object: nil
        )
        refresh()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        finishRestore()
    }

    deinit {
        work?.cancel()
        if let stagedURL {
            try? FileManager.default.removeItem(at: stagedURL.deletingLastPathComponent())
        }
    }

    private func tr(_ text: String) -> String {
        NSLocalizedString(text, comment: "")
    }

    private func resetDraft() {
        do { draft = try WalletBackupFile.Draft() } catch { draft = nil; message = error.localizedDescription }
    }

    @objc private func close() {
        guard !installing else { return }
        work?.cancel()
        dismiss(animated: true)
    }

    @objc private func backgrounded() {
        // A key write already bound to a wallet save must finish or roll back. Drop
        // the screen's decrypted copy even while that transaction is completing.
        if !installing {
            work?.cancel()
        }
        draft = nil
        unlockedPayload = nil
        restoredIdentity = nil
        pendingPassphrase = nil
        modified = false
        if let alert = presentedViewController as? UIAlertController {
            alert.textFields?.forEach { $0.text = nil }
            alert.dismiss(animated: false)
        }
        if let picker = presentedViewController as? UIDocumentPickerViewController {
            picker.delegate = nil
            picker.dismiss(animated: false)
        }
        clearStaging()
        if wallet != nil {
            resetDraft()
        }
        message = tr("Backup locked. Choose your recovery method again.")
        refresh()
    }

    private var form: WalletBackupForm {
        WalletBackupForm(
            draft: draft,
            file: file,
            exporting: wallet != nil,
            restored: restoredIdentity != nil,
            modified: modified,
            working: work != nil,
            message: message
        )
    }

    private func refresh() {
        actions = form.actions
        tableView.reloadData()
        navigationItem.leftBarButtonItem?.isEnabled = !installing
        navigationController?.isModalInPresentation = installing || work != nil
    }

    override func tableView(_: UITableView, numberOfRowsInSection _: Int) -> Int {
        actions.count
    }

    override func tableView(_: UITableView, titleForHeaderInSection _: Int) -> String? {
        if let restoredIdentity {
            return restoredIdentity.name + "\n" + restoredIdentity.backupAddress
        }
        return wallet?.name ?? tr("Restore from an encrypted file")
    }

    override func tableView(_: UITableView, titleForFooterInSection _: Int) -> String? {
        form.footer
    }

    override func tableView(_: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = UITableViewCell(style: .default, reuseIdentifier: nil)
        cell.textLabel?.text = actions[indexPath.row].1
        cell.textLabel?.numberOfLines = 0
        cell.textLabel?.textColor = view.tintColor
        cell.accessibilityTraits.insert(.button)
        cell.isUserInteractionEnabled = work == nil && !installing
        return cell
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        guard work == nil, !installing, actions.indices.contains(indexPath.row) else { return }
        switch actions[indexPath.row].0 {
        case .choose:
            let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.data], asCopy: false)
            picker.delegate = self
            present(picker, animated: true)
        case .addKey, .unlockKey:
            useKey(enrolling: actions[indexPath.row].0 == .addKey)
        case .passphrase, .unlockPassphrase:
            promptPassphrase(enrolling: actions[indexPath.row].0 == .passphrase)
        case .useKeychain:
            unlockWithSavedPassphrase()
        case .save:
            saveBackup()
        case .restore:
            if onboarding {
                install()
            } else {
                authorize(animated: true, cancellable: true, from: self) { [weak self] granted in
                    if granted {
                        self?.install()
                    }
                }
            }
        }
    }

    private func run(_ operation: @escaping () async throws -> Void) {
        guard work == nil else { return }
        message = nil
        work = Task { @MainActor in
            do {
                try await operation()
            } catch {
                if !Task.isCancelled, !(error is CancellationError) {
                    self.message = error.localizedDescription
                }
            }
            self.work = nil
            self.refresh()
        }
        refresh()
    }

    private func useKey(enrolling: Bool) {
        guard let window = view.window else { return }
        let provider = WalletBackupSecurityKey(window: window)
        run {
            if enrolling, let draft = self.draft {
                let ids = draft.recipients.filter { $0.kind == .yubikey }.map(\.credential)
                let response = try await provider.enroll(salt: draft.salt, excluding: ids)
                try Task.checkCancellation()
                try self.draft?.add(kind: .yubikey, credential: response.id, secret: response.secret)
                self.modified = true
            } else if let file = self.file {
                let response = try await provider.unlock(salt: file.salt, credentials: file.credentials)
                try await self.unlock(file, credential: response.id, secret: response.secret)
            }
        }
    }

    private func promptPassphrase(enrolling: Bool) {
        let prompt = form.passphrasePrompt(enrolling: enrolling, onInvalid: { [weak self] in
            self?.message = WalletBackupFileError.weakPassphrase.localizedDescription
            self?.refresh()
        }, onSubmit: { [weak self] text, save in
            self?.applyPassphrase(text, enrolling: enrolling, save: save)
        })
        present(prompt, animated: true)
    }

    private func applyPassphrase(_ passphrase: String, enrolling: Bool, save: Bool) {
        guard let salt = enrolling ? draft?.salt : file?.salt else { return }
        run {
            let key = try await Task.detached(priority: .userInitiated) {
                try WalletBackupFile.passphraseSecret(passphrase, salt: salt)
            }.value
            try Task.checkCancellation()
            if enrolling {
                try self.draft?.add(kind: .passphrase, credential: Data(), secret: key)
                self.pendingPassphrase = save ? passphrase : nil
                self.modified = true
            } else if let file = self.file {
                try await self.unlock(file, credential: Data(), secret: key)
            }
        }
    }

    private func unlockWithSavedPassphrase() {
        guard let file else { return }
        run {
            let secret = try await WalletBackupForm.authenticatedPassphraseSecret(for: file)
            try await self.unlock(file, credential: Data(), secret: secret)
        }
    }

    private func unlock(_ file: WalletBackupFile, credential: Data, secret: Data) async throws {
        let opened = try file.unlock(credential: credential, secret: secret)
        let identity = try WalletBackupMaterial.preview(opened.payload)
        try Task.checkCancellation()
        draft = opened.draft
        unlockedPayload = opened.payload
        restoredIdentity = identity
    }
}

extension WalletBackupViewController {
    private func saveBackup() {
        if wallet == nil {
            exportFile()
        } else {
            authorize(animated: true, cancellable: true, from: self) { [weak self] granted in
                if granted {
                    self?.exportFile()
                }
            }
        }
    }

    private func exportFile() {
        guard let draft, let window = viewIfLoaded?.window,
              window.windowScene?.activationState == .foregroundActive else { return }
        let source = wallet
        let existingPayload = unlockedPayload
        run {
            let capture = Task.detached(priority: .userInitiated) {
                let payload: Data
                if let source {
                    payload = try WalletBackupMaterial.capture(wallet: source)
                } else if let existingPayload {
                    payload = existingPayload
                } else {
                    throw WalletBackupFileError.incompleteWallet
                }
                return try draft.encode(payload: payload)
            }
            let bytes = try await withTaskCancellationHandler { try await capture.value } onCancel: { capture.cancel() }
            try Task.checkCancellation()
            self.clearStaging()
            let url = try WalletBackupDocument.stage(bytes)
            self.stagedURL = url
            self.expectedDigest = SHA256.hash(data: bytes)
            // Move our disposable ciphertext. The moved file's security-scoped URL lets
            // providers grant readback access after the user selects a destination.
            let picker = UIDocumentPickerViewController(forExporting: [url], asCopy: false)
            picker.delegate = self
            self.present(picker, animated: true)
        }
    }

    private func clearStaging() {
        if let stagedURL {
            try? FileManager.default.removeItem(at: stagedURL.deletingLastPathComponent())
        }
        stagedURL = nil
        expectedDigest = nil
    }

    func documentPickerWasCancelled(_: UIDocumentPickerViewController) {
        clearStaging(); refresh()
    }

    func documentPicker(_: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        guard let url = urls.first else { clearStaging(); return }
        let digest = expectedDigest
        clearStaging()
        if digest == nil {
            file = nil
            if url.pathExtension.lowercased() == "fearlessmacbackup" {
                message = tr("Open this Mac wallet backup in Fearless for Mac.")
                refresh()
                return
            }
        }
        run {
            let bytes = try await Task.detached(priority: .userInitiated) { try WalletBackupDocument.read(url) }.value
            try Task.checkCancellation()
            if let digest {
                guard SHA256.hash(data: bytes) == digest else { throw WalletBackupFileError.invalidFile }
                var status = self.tr("Backup saved and verified.")
                if let passphrase = self.pendingPassphrase, let salt = self.draft?.salt {
                    do {
                        try WalletBackupPassphraseStore().save(passphrase, salt: salt)
                        status += " " + self.tr("Passphrase saved in iCloud Keychain.")
                    } catch {
                        status += " " + self.tr("Keychain could not save the passphrase. Keep a separate copy.")
                    }
                }
                self.pendingPassphrase = nil
                if let wallet = self.wallet {
                    let marked: Bool = await withCheckedContinuation { continuation in
                        SelectedWalletSettings.shared.recordBackup(of: wallet) { result in
                            continuation.resume(returning: (try? result.get()) != nil)
                        }
                    }
                    if !marked {
                        status += " " + self.tr("Wallet details changed or could not be updated. " +
                            "Check the wallet before relying on this file.")
                    }
                }
                self.modified = false
                self.message = status
            } else {
                self.file = try WalletBackupFile.read(bytes)
                self.draft = nil
            }
        }
    }

    private func install() {
        guard let bytes = unlockedPayload, restoredIdentity != nil, !installing else { return }
        installing = true
        run {
            defer { self.installing = false }
            let operation = try WalletBackupMaterial.restoreOperation(bytes)
            let restored = try await Task.detached(priority: .userInitiated) {
                operation.start()
                return try operation.extractNoCancellableResultData()
            }.value
            do {
                let saved: MetaAccountModel = try await withCheckedThrowingContinuation { continuation in
                    SelectedWalletSettings.shared
                        .save(value: restored, runningCompletionIn: .main) { continuation.resume(with: $0) }
                }
                operation.commitKeychainChanges()
                if SelectedWalletSettings.shared.value == saved {
                    EventCenter.shared.notify(with: SelectedAccountChanged(account: saved))
                }
            } catch {
                try operation.rollbackKeychainChanges()
                throw error
            }
            self.unlockedPayload = nil
            self.draft = nil
            self.restoredIdentity = nil
            self.pendingPassphrase = nil
            self.restoreFinished = true
            self.finishRestore()
        }
    }

    @objc private func finishRestore() {
        guard restoreFinished, viewIfLoaded?.window?.windowScene?.activationState == .foregroundActive,
              presentedViewController == nil, navigationController?.topViewController === self else { return }
        restoreFinished = false
        dismiss(animated: true, completion: onRestored)
    }
}
