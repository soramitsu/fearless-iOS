import DesignSystem
import SwiftUI

extension AppModel {
    var websiteServices: [WebsiteService] {
        WebsiteService.allCases.filter {
            switch $0 {
            case .walletConnect: connections != nil
            case .ton: tonWebsites != nil
            case .iroha: iroha != nil
            }
        }
    }

    var websiteSessionCount: Int {
        guard route == .main else { return 0 }
        var count = (connections?.sessions.count ?? 0) + (tonWebsites?.sessions.count ?? 0)
        if case .connected = iroha?.phase {
            count += 1
        }
        return count
    }

    /// An Iroha handoff can be waiting for unlock or showing feedback on the shared pairing page.
    func showsIrohaSakura(reviewing service: WebsiteService?) -> Bool {
        guard let iroha else { return false }
        if let service {
            return service == .iroha
        }
        return iroha.hasPendingLink || iroha.phase != .idle || iroha.notice != nil || iroha.failure != nil
    }

    var websiteReviews: [WebsiteService] {
        guard route == .main else { return [] }
        var reviews = connections?.prompts.map { _ in WebsiteService.walletConnect } ?? []
        if tonWebsites?.proposal != nil || tonWebsites?.transaction != nil {
            reviews.append(.ton)
        }
        if case .review = iroha?.phase {
            reviews.append(.iroha)
        } else if iroha?.transaction != nil {
            reviews.append(.iroha)
        }
        return reviews
    }
}

struct WebsiteConnectionsView: View {
    let app: AppModel
    @Environment(\.openWindow) private var openWindow
    @State private var reviewing: WebsiteService?

    /// Give each queued request a fresh scroll position and fresh approval controls.
    private enum Page: Hashable {
        case service(WebsiteService?)
        case proposal(String, Int64)
        case signature(String, Int64)
    }

    var body: some View {
        let reviews = app.websiteReviews
        let current = reviewing.flatMap { reviews.contains($0) ? $0 : nil } ?? reviews.first
        let page: Page = if current == .walletConnect, let prompt = app.connections?.prompts.first {
            switch prompt {
            case let .connect(proposal, _): .proposal(proposal.pairingTopic, proposal.id)
            case let .sign(request, _, _, _, _): .signature(request.topic, request.id)
            }
        } else {
            .service(current)
        }
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if reviews.count > 1 {
                    Label("\(reviews.count) requests to review", systemImage: "tray.full")
                        .font(.callout.weight(.medium)).foregroundStyle(.secondary)
                }
                switch current {
                case .walletConnect:
                    if let model = app.connections {
                        WalletConnectView(app: app, model: model)
                    }
                case .ton:
                    if let model = app.tonWebsites {
                        TonWebsitesView(app: app, model: model)
                    }
                case .iroha:
                    if let model = app.iroha {
                        IrohaWebsitesView(app: app, model: model)
                    }
                case nil:
                    WebsitePairingForm(app: app)
                        .id(app.isUnlocked)
                    status
                    if app.route == .main {
                        ConnectedWebsites(app: app)
                    } else {
                        HStack {
                            Label("Unlock or finish setting up Fearless to review connections.", systemImage: "lock")
                                .foregroundStyle(.secondary)
                            Spacer()
                            Button("Open Fearless Wallet") { openWindow(id: FearlessScenes.mainWindowID) }
                        }.card()
                    }
                }
            }
            .frame(maxWidth: 680, alignment: .leading)
            .padding(20)
            .frame(maxWidth: .infinity)
        }
        .id(page)
        .background {
            if app.showsIrohaSakura(reviewing: current) {
                SakuraPetals(.window)
            }
        }
        .frame(minWidth: 460, minHeight: 360)
        // Keep the request being reviewed on screen when another protocol wakes up.
        .onChange(of: current, initial: true) { reviewing = current }
    }

    @ViewBuilder private var status: some View {
        if let model = app.connections {
            if app.route == .main, model.isReviewingTransaction {
                ProgressView("Checking transaction details…").controlSize(.small)
            }
            WebsiteFeedback(service: .walletConnect, failure: model.failure, notice: model.notice) {
                model.failure = nil
                model.notice = nil
            }
        }
        if let model = app.tonWebsites {
            WebsiteFeedback(service: .ton, failure: model.failure, notice: model.notice) {
                model.failure = nil
                model.notice = nil
            }
        }
        if let model = app.iroha {
            if model.hasPendingLink || model.phase == .connecting {
                HStack {
                    if model.hasPendingLink {
                        Label("Iroha Connect link ready", systemImage: "link")
                    } else {
                        ProgressView().controlSize(.small)
                        Text("Waiting for the Iroha website…")
                    }
                    Spacer()
                    Button("Cancel Pairing") { model.disconnect() }
                }.card()
            }
            WebsiteFeedback(
                service: .iroha,
                failure: model.failure,
                notice: model.hasPendingLink ? nil : model.notice
            ) {
                model.failure = nil
                model.notice = nil
            }
        }
    }
}

private struct WebsiteFeedback: View {
    let service: WebsiteService
    let failure: String?
    let notice: String?
    let dismiss: () -> Void

    var body: some View {
        if let message = failure ?? notice {
            InlineMessage(message, kind: failure == nil ? .info : .error, boxed: true) {
                Button("Dismiss", systemImage: "xmark", action: dismiss)
                    .labelStyle(.iconOnly).buttonStyle(.borderless)
                    .help("Dismiss \(service.rawValue) message")
            }
        }
    }
}
