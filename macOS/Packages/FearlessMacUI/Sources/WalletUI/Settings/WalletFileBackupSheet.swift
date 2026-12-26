import AppKit
import DesignSystem
import FearlessWalletBackup
import SwiftUI
import WalletCore

struct WalletFileBackupSheet: View {
    @Bindable var model: WalletFileBackupModel
    let biometrics: Bool
    let close: () -> Void
    @State private var enrollment: Task<Void, Never>?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Back Up “\(model.wallet.name)”").font(.title2.bold())
            if model.done {
                Label("Backup saved and verified", systemImage: "checkmark.circle")
                Text("Keep the file somewhere you can reach if you lose this Mac.")
            } else {
                Text("Each added key or the backup passphrase can restore this wallet independently.")
                    .foregroundStyle(.secondary)
                if WalletBackupSecurityKey.isSupported {
                    HStack {
                        Button(model.keyCount == 0 ? "Add YubiKey…" : "Add Another YubiKey…") {
                            guard let window = NSApp.keyWindow else { return }
                            enrollment = Task { await model.addKey(window: window) }
                        }
                        .disabled(model.busy || model.keyCount >= WalletBackupFile.maxKeys)
                        Text("Security keys added: \(model.keyCount)").foregroundStyle(.secondary)
                    }
                    Text(
                        "Connect a PRF-capable FIDO2 YubiKey. Follow the prompts to register and verify it."
                    )
                    .font(.callout).foregroundStyle(.secondary)
                } else {
                    Text("YubiKey recovery requires macOS 26.4 or later. You can use a backup passphrase on this Mac.")
                        .font(.callout)
                }
                Divider()
                SecureField("Backup passphrase (at least 12 characters)", text: $model.passphrase)
                    .textContentType(.newPassword).disabled(model.busy)
                SecureField("Confirm backup passphrase", text: $model.confirmation).disabled(model.busy)
                Toggle("Save backup passphrase in iCloud Keychain", isOn: $model.saveToKeychain).disabled(model.busy)
                if model.saveToKeychain {
                    Text("Other devices can retrieve it when iCloud Keychain sync is enabled.").font(.callout)
                }
                Divider()
                ApprovalField(
                    password: $model.appPassword,
                    canUseBiometrics: biometrics,
                    isWorking: model.busy,
                    error: nil,
                    actionTitle: "Back up wallet",
                    canSubmit: model.canSave,
                    submitPassword: { save(.password(model.appPassword)) },
                    submitBiometrics: { save(.biometrics(reason: "back up this wallet")) }
                )
            }
            if let message = model.message {
                Text(message).font(.callout).textSelection(.enabled)
            }
            HStack {
                if model.busy {
                    ProgressView().controlSize(.small)
                }
                Spacer()
                Button(model.done ? "Done" : "Cancel", action: close).keyboardShortcut(.cancelAction)
                if !model.done {
                    Button("Save Backup…") { save(.password(model.appPassword)) }
                        .disabled(!model.canSave || model.appPassword.isEmpty).keyboardShortcut(.defaultAction)
                }
            }
        }
        .padding(24).frame(width: 490)
        .onDisappear {
            enrollment?.cancel()
            model.close()
        }
    }

    private func save(_ approval: UserApproval) {
        Task {
            await model.save(approval: approval) {
                let panel = NSSavePanel()
                panel.nameFieldStringValue = "Fearless Wallet.fearlessmacbackup"
                panel.canCreateDirectories = true
                guard await panel.begin() == .OK else { return nil }
                return panel.url
            }
        }
    }
}
