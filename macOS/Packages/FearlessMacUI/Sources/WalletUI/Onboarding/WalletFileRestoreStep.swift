import AppKit
import DesignSystem
import FearlessWalletBackup
import LocalAuthentication
import SwiftUI
import WalletCore

struct WalletFileRestoreStep: View {
    let model: OnboardingModel
    let compact: Bool
    let onCancel: (() -> Void)?

    @State private var file: WalletBackupFile?
    @State private var filename = ""
    @State private var password = ""
    @State private var message: String?
    @State private var addingSpare = false
    @State private var savedFilename: String?
    @State private var work: Task<Void, Never>?

    var body: some View {
        StepScaffold(
            title: "Restore an Encrypted Wallet",
            subtitle: "Choose a backup created by Fearless for Mac, then unlock it with one of its recovery methods.",
            compact: compact
        ) {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Button(file == nil ? "Choose Backup File…" : "Choose Another File…") { choose() }
                    Text(filename).lineLimit(1).truncationMode(.middle)
                }
                if let file {
                    if WalletBackupSecurityKey.isSupported, file.credentials.count < WalletBackupFile.maxKeys {
                        Toggle("Add a spare YubiKey to this file", isOn: $addingSpare)
                        if addingSpare {
                            Text("Unlock the original file, connect the spare key, then save the updated backup.")
                                .font(.callout)
                        }
                    }
                    if !file.credentials.isEmpty {
                        if WalletBackupSecurityKey.isSupported {
                            Button("Unlock with YubiKey…") {
                                guard let window = NSApp.keyWindow else { return }
                                unlock(file) { try await WalletBackupSecurityKey(window: window).unlock(
                                    salt: file.salt,
                                    credentials: file.credentials
                                ) }
                            }
                        } else {
                            Text("YubiKey recovery requires macOS 26.4 or later.")
                        }
                    }
                    if file.hasPassphrase {
                        SecureField("Backup passphrase", text: $password)
                            .textFieldStyle(.roundedBorder).onSubmit { usePassword(file) }
                        HStack {
                            Button("Unlock with Passphrase") { usePassword(file) }.disabled(password.isEmpty)
                            Button("Use iCloud Keychain…") {
                                unlock(file) {
                                    guard try await LAContext().evaluatePolicy(
                                        .deviceOwnerAuthentication,
                                        localizedReason: "Use the saved wallet backup passphrase."
                                    ) else { throw CancellationError() }
                                    try Task.checkCancellation()
                                    let saved = try WalletBackupPassphraseStore().read(salt: file.salt)
                                    return try await passwordKey(saved, file: file)
                                }
                            }
                        }
                    }
                }
                if let savedFilename {
                    Label("Saved and verified “\(savedFilename)”", systemImage: "checkmark.circle")
                }
                if let message {
                    InlineMessage(message, kind: .error)
                }
            }.disabled(work != nil)
        } footer: {
            StepBackButtons(model: model, onCancel: onCancel)
            Spacer()
            StepProgress(isWorking: work != nil)
        }
        .onDisappear {
            work?.cancel()
            work = nil
            password = ""
            file = nil
        }
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        file = nil
        filename = ""
        savedFilename = nil
        addingSpare = false
        password = ""
        do {
            if url.pathExtension.lowercased() == "fearlessbackup" {
                throw WalletError.storage("Open this backup in Fearless for iOS.")
            }
            file = try WalletBackupFile.read(WalletBackupDocument.read(url))
            filename = url.lastPathComponent
            message = nil
        } catch { message = error.localizedDescription }
    }

    private func passwordKey(_ passphrase: String, file: WalletBackupFile) async throws -> (id: Data, secret: Data) {
        let secret = try await Task.detached(priority: .userInitiated) {
            try WalletBackupFile.passphraseSecret(passphrase, salt: file.salt)
        }.value
        return (Data(), secret)
    }

    private func usePassword(_ file: WalletBackupFile) {
        guard !password.isEmpty else { return }
        let entered = password
        unlock(file) { try await passwordKey(entered, file: file) }
    }

    private func unlock(
        _ file: WalletBackupFile,
        with credential: @escaping @MainActor () async throws -> (id: Data, secret: Data)
    ) {
        guard work == nil else { return }
        let generation = model.confirmationGeneration
        message = nil
        work = Task { @MainActor in
            defer { work = nil }
            do {
                let method = try await credential()
                try Task.checkCancellation()
                let opened = try file.unlock(credential: method.id, secret: method.secret)
                let contents = try MacWalletRecoveryFile.decode(opened.payload)
                password = ""
                if addingSpare {
                    try await saveWithSpare(opened, file: file, generation: generation)
                } else {
                    try await model.confirmFile(contents, generation: generation)
                }
            } catch is CancellationError {} catch {
                if !Task.isCancelled {
                    message = error.localizedDescription
                }
            }
        }
    }

    private func saveWithSpare(
        _ opened: (payload: Data, draft: WalletBackupFile.Draft),
        file: WalletBackupFile,
        generation: Int
    ) async throws {
        guard let window = NSApp.keyWindow,
              model.confirmationGeneration == generation else { throw CancellationError() }
        let key = try await WalletBackupSecurityKey(window: window).enroll(salt: file.salt, excluding: file.credentials)
        try Task.checkCancellation()
        var draft = opened.draft
        try draft.add(kind: .yubikey, credential: key.id, secret: key.secret)
        let bytes = try draft.encode(payload: opened.payload)
        guard model.confirmationGeneration == generation else { throw CancellationError() }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "Fearless Wallet with spare key.fearlessmacbackup"
        guard await panel.begin() == .OK, let url = panel.url else { return }
        try Task.checkCancellation()
        guard model.confirmationGeneration == generation else { throw CancellationError() }
        try WalletBackupDocument.writeVerified(bytes, to: url)
        self.file = try WalletBackupFile.read(bytes)
        filename = url.lastPathComponent
        savedFilename = filename
        addingSpare = false
    }
}
