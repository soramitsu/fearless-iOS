import DesignSystem
import SwiftUI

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

struct WebsiteDecisionBar: View {
    let title: String
    let busy: Bool
    let canApprove: Bool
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
            Button(title, action: approve)
                .brandProminentButton()
                .disabled(!canApprove)
                .background(Color(nsColor: .windowBackgroundColor), in: Capsule())
        }
        .disabled(busy)
        .controlSize(.large)
    }
}
