import SwiftUI
import WalletCore

/// Explicit confirmation keeps scrolling or keyboard navigation from committing an offline key.
struct NexusKeyPicker: View {
    @Binding var selection: NexusKeyAlgorithm
    @State private var draft = NexusKeyAlgorithm.ed25519
    @State private var comparing = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button {
                draft = selection
                comparing = true
            } label: {
                HStack {
                    Label("SORA Nexus signing key", systemImage: "key")
                    Spacer()
                    Text(selection.title).fontWeight(.medium)
                    Image(systemName: "chevron.right").font(.caption)
                }
                .padding(.vertical, 6)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("nexusKeyChoice")
            Text(selection.isPostQuantum ? NexusKeyAlgorithm.localWarning : "Taira and Minamoto · Choose the same algorithm when restoring.")
                .font(.callout)
                .foregroundStyle(selection.isPostQuantum ? Color.orange : Color.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .sheet(isPresented: $comparing) {
            VStack(alignment: .leading, spacing: 16) {
                Text("SORA Nexus signing key").font(.title2.bold())
                Text(NexusKeyAlgorithm.recoveryNote).foregroundStyle(.secondary)
                Picker("Algorithm", selection: $draft) {
                    ForEach(NexusKeyAlgorithm.allCases, id: \.self) { key in
                        VStack(alignment: .leading, spacing: 3) {
                            Text(key.title).fontWeight(.semibold)
                            Text(key.explanation).foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(.vertical, 4)
                        .tag(key)
                        .disabled(!key.available)
                    }
                }
                .pickerStyle(.radioGroup)
                .labelsHidden()
                if !NexusKeyAlgorithm.mlDSA65.available {
                    Text("ML-DSA requires macOS 26 or later.").foregroundStyle(.secondary)
                } else if draft.isPostQuantum {
                    Label(NexusKeyAlgorithm.localWarning, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
                }
                HStack {
                    Spacer()
                    Button("Cancel") { comparing = false }.keyboardShortcut(.cancelAction)
                    Button(draft.isPostQuantum ? "Use Local Key Only" : "Use \(draft.title)") {
                        selection = draft
                        comparing = false
                    }
                    .disabled(!draft.available)
                    .buttonStyle(.borderedProminent)
                }
            }
            .padding(24)
            .frame(width: 480)
        }
    }
}
