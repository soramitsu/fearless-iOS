import DesignSystem
import SwiftUI
import WalletCore

struct WebsiteRequestHeader: View {
    let service: WebsiteService
    let site: String
    let title: String
    var unverified = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                CrestBadge(size: 44).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(service.rawValue).font(.callout.weight(.medium)).foregroundStyle(.secondary)
                    Text(title).font(.brandDisplay(22)).accessibilityAddTraits(.isHeader)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(alignment: .topTrailing) {
                if service == .iroha {
                    SakuraPetals(.artwork)
                        .frame(width: 160, height: 72)
                        .mask(LinearGradient(colors: [.clear, .white], startPoint: .leading, endPoint: .trailing))
                        .offset(x: 14, y: -16)
                }
            }
            Divider()
            Label {
                Text(verbatim: site).font(.title3.weight(.semibold))
                    .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            } icon: {
                Image(systemName: "globe")
            }
            if unverified {
                InlineMessage(
                    "Website domain unverified. Check the address against your browser.",
                    kind: .warning,
                    boxed: true
                )
            } else if service == .iroha {
                InlineMessage(
                    "The website reported this address. Check it against your browser.",
                    kind: .warning,
                    boxed: true
                )
            }
        }.card()
    }
}

struct WebsiteWalletPicker: View {
    let app: AppModel
    let busy: Bool
    var onSwitch: () -> Void = {}

    var body: some View {
        HStack {
            WalletAvatar(wallet: app.selectedWallet, size: 26)
            Picker("Wallet", selection: Binding(get: { app.selectedWalletID }, set: { id in
                guard let id, id != app.selectedWalletID else { return }
                onSwitch()
                Task { await app.selectWallet(id) }
            })) {
                ForEach(app.wallets) { wallet in Text(verbatim: wallet.name).tag(Optional(wallet.id)) }
            }
            .pickerStyle(.menu)
            .disabled(busy)
        }
    }
}

/// The decision on a request that needs the user's approval. Where Touch ID is on, the main button asks for the
/// fingerprint and the password is the other choice. Nothing here asks for Touch ID before a click: a website decides
/// when its request appears, and must not raise the prompt that approves it. Give every request its own `id`.
struct WebsiteApproval: View {
    /// How long a request is on screen before it can be approved. A website can replace a request at any moment, and
    /// a click that was meant for the one before must not approve it.
    static let settling = Duration.milliseconds(800)

    let app: AppModel
    let title: String
    let busy: Bool
    /// False while something in the request is still to be reviewed or chosen.
    var ready = true
    var declineTitle = "Decline"
    /// Completes "Fearless is trying to …" in the system's prompt.
    let reason: String
    let decline: () -> Void
    let approve: (UserApproval) -> Void

    /// What decides whether Touch ID is asked for its state again: a failed prompt can lock the sensor.
    private struct Prompt: Equatable {
        let unlocked, busy: Bool
    }

    /// Nil until the vault has answered.
    @State private var touchID: Bool?
    @State private var settled = false
    @State private var prefersPassword = false
    @State private var password = ""
    @FocusState private var focused: Bool

    var body: some View {
        let asksPassword = touchID == false || prefersPassword
        VStack(alignment: .trailing, spacing: 10) {
            if asksPassword, ready {
                SecureField("App password", text: $password)
                    .textFieldStyle(.roundedBorder)
                    .focused($focused)
                    .onSubmit { submitPassword() }
                    .accessibilityLabel("App password")
                    .onAppear { focused = true }
            }
            WebsiteDecisionBar(
                title: title, busy: busy,
                canApprove: ready && settled && (asksPassword ? !password.isEmpty : touchID == true),
                symbol: touchID == true && !asksPassword ? "touchid" : nil, declineTitle: declineTitle, decline: decline,
                approve: { asksPassword ? submitPassword() : approve(.biometrics(reason: reason)) }
            )
            if touchID == true, ready {
                Button(prefersPassword ? "Use Touch ID" : "Use Password") {
                    password = ""
                    prefersPassword.toggle()
                }
                .buttonStyle(.link)
                .disabled(busy)
            }
        }
        .onChange(of: app.selectedWalletID) { password = "" }
        .onChange(of: app.isUnlocked) { password = "" }
        .onDisappear { password = "" }
        .task(id: Prompt(unlocked: app.isUnlocked, busy: busy)) {
            guard app.isUnlocked, !busy else { return }
            touchID = await app.services.vault.biometricsAvailability() == .enabled
        }
        .task(id: ready) {
            settled = false
            guard ready, (try? await Task.sleep(for: Self.settling)) != nil else { return }
            settled = true
        }
    }

    private func submitPassword() {
        guard ready, settled, !busy, !password.isEmpty else { return }
        let entered = password
        password = ""
        approve(.password(entered))
    }
}

struct WebsiteDecisionBar: View {
    let title: String
    let busy: Bool
    let canApprove: Bool
    var symbol: String?
    var declineTitle = "Decline"
    let decline: () -> Void
    let approve: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            if busy {
                ProgressView().controlSize(.small).accessibilityLabel("Processing request")
            }
            Spacer()
            // Keep the moving background out of translucent button labels.
            Button(declineTitle, role: .cancel, action: decline)
                .background(Color(nsColor: .windowBackgroundColor), in: Capsule())
            Button(action: approve) {
                if let symbol { Label(title, systemImage: symbol) } else { Text(title) }
            }
            .brandProminentButton()
            .disabled(!canApprove)
            .background(Color(nsColor: .windowBackgroundColor), in: Capsule())
        }
        .disabled(busy)
        .controlSize(.large)
    }
}
