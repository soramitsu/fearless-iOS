import DesignSystem
import SwiftUI
import TonConnect
import WalletCore

struct TonConnectionReview: View {
    let app: AppModel
    let model: TonWebsitesModel
    let proposal: TonConnectProposal
    @State private var identity: TonWebsiteAccount?
    @State private var identityWallet: WalletID?
    @State private var identityError: String?

    var body: some View {
        let proof = proposal.request.proofPayload != nil
        let ready = identityWallet == app.selectedWalletID && identity != nil
        return VStack(alignment: .leading, spacing: 14) {
            WebsiteRequestHeader(
                service: .ton,
                site: proposal.site,
                title: proof ? "Sign in with your TON wallet?" : "Share your TON address?"
            )
            accountDetails
            if proof {
                WebsiteApproval(
                    app: app, title: "Sign In and Connect", busy: model.busy, ready: ready,
                    reason: "sign in to \(proposal.site) with your TON wallet",
                    decline: { Task { await model.decline() } }, approve: allow
                )
                .id(model.network)
            } else {
                WebsiteDecisionBar(
                    title: "Allow Connection", busy: model.busy, canApprove: ready,
                    decline: { Task { await model.decline() } }, approve: { allow(nil) }
                )
            }
        }
        .onDisappear { clear() }
        .task(id: app.selectedWalletID) { await loadAccount() }
    }

    private func loadAccount() async {
        identity = nil
        identityWallet = nil
        identityError = nil
        guard let wallet = app.selectedWallet, wallet.hasRecoveryPhrase,
              let service = app.services.tonAccounts else {
            identityError = "Choose a wallet created or imported with a recovery phrase."
            return
        }
        do {
            let account = try await service.tonAccount(for: wallet.id)
            guard !Task.isCancelled, app.selectedWalletID == wallet.id else { return }
            identity = account
            identityWallet = wallet.id
        } catch {
            if !Task.isCancelled {
                identityError = error.localizedDescription
            }
        }
    }

    private var accountDetails: some View {
        VStack(alignment: .leading, spacing: 12) {
            WebsiteWalletPicker(app: app, busy: model.busy)
            if let requested = proposal.request.requestedNetwork {
                LabeledContent("Network", value: requested.displayName)
            } else {
                Picker("Network", selection: Binding(get: { model.network }, set: model.selectNetwork)) {
                    ForEach(TonNetwork.allCases, id: \.self) { network in
                        Text(verbatim: network.displayName).tag(network)
                    }
                }.pickerStyle(.segmented).disabled(model.busy)
            }
            if identityWallet == app.selectedWalletID, let identity {
                WebsiteAddress(address: identity.displayAddress(on: model.network))
                Text(proposal.request.proofPayload != nil
                    ? "This website will receive your TON address and a signed proof that you control it."
                    : "This website will receive your TON address and public key.")
            } else if let identityError {
                InlineMessage(identityError, kind: .warning, boxed: true)
            } else {
                ProgressView("Loading TON account…").controlSize(.small)
            }
        }.card()
    }

    private func allow(_ approval: UserApproval?) {
        guard let identity, let id = identityWallet, id == app.selectedWalletID else { return }
        Task { await model.approve(walletID: id, account: identity, approval: approval) }
    }

    private func clear() {
        identity = nil; identityWallet = nil
    }
}
