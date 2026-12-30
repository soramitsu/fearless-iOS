import DesignSystem
import SwiftUI

struct ConnectedWebsites: View {
    let app: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text("Connected websites").font(.brandDisplay(18)).accessibilityAddTraits(.isHeader)
                if app.websiteSessionCount > 0 {
                    Text("\(app.websiteSessionCount)").font(.callout.bold()).monospacedDigit()
                        .foregroundStyle(BrandColor.gain)
                        .padding(.horizontal, 7).padding(.vertical, 2)
                        .background(BrandColor.gain.opacity(0.1), in: Capsule())
                }
            }
            if app.websiteSessionCount == 0 {
                HStack(spacing: 14) {
                    Image(systemName: "globe").font(.system(size: 26, weight: .light))
                        .foregroundStyle(.secondary).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("No websites connected").font(.headline)
                        Text("You can review and disconnect approved sites here.").foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading).card()
            } else {
                sessions
            }
        }
    }

    @ViewBuilder private var sessions: some View {
        if let model = app.connections {
            ForEach(model.sessions, id: \.topic) { session in
                let names = Set(session.accounts.map { model.networkName(for: $0.blockchain) })
                WebsiteSessionRow(
                    site: Self.siteName(session.peer.url), service: .walletConnect,
                    network: names.sorted().joined(separator: ", "),
                    addresses: Set(session.accounts.map(\.address)).sorted()
                ) {
                    model.failure = nil
                    model.notice = nil
                    await model.disconnect(session.topic)
                    if model.failure == nil, model.notice == nil,
                       !model.sessions.contains(where: { $0.topic == session.topic }) {
                        model.notice = "Website disconnected."
                    }
                }.disabled(model.busy)
            }
        }
        if let model = app.tonWebsites {
            ForEach(model.sessions, id: \.id) { session in
                WebsiteSessionRow(
                    site: session.site, service: .ton, network: session.network.displayName,
                    addresses: [session.address]
                ) {
                    await model.disconnect(session.id)
                }.disabled(model.busy)
            }
        }
        if let model = app.iroha, case let .connected(site, account, network) = model.phase {
            WebsiteSessionRow(site: site, service: .iroha, network: network.displayName, addresses: [account]) {
                model.disconnect()
            }.disabled(model.busy)
        }
    }

    static func siteName(_ url: String) -> String {
        guard let parts = URLComponents(string: url), let host = parts.url?.host(percentEncoded: true),
              !host.isEmpty else { return "Unknown website" }
        return host + (parts.port.map { ":\($0)" } ?? "")
    }
}

private struct WebsiteSessionRow: View {
    let site: String
    let service: WebsiteService
    let network: String
    let addresses: [String]
    let disconnect: () async -> Void
    @State private var disconnecting = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: service.symbol)
                    .font(.title3.weight(.medium)).foregroundStyle(BrandColor.gain)
                    .frame(width: 34, height: 34)
                    .background(BrandColor.gain.opacity(0.1), in: Circle())
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(verbatim: site).font(.headline).textSelection(.enabled)
                    Text(verbatim: "\(service.rawValue) · \(network)").font(.callout).foregroundStyle(.secondary)
                }
                Spacer(minLength: 4)
                Button("Disconnect") {
                    disconnecting = true
                    Task {
                        await disconnect()
                        disconnecting = false
                    }
                }
                .disabled(disconnecting)
                .help("Disconnect \(site) from \(service.rawValue)")
            }
            ForEach(addresses, id: \.self) { address in
                WebsiteAddress(address: address)
            }
        }.card()
    }
}

struct WebsiteAddress: View {
    let address: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(verbatim: address).font(.callout.monospaced()).textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            CopyButton(value: address, label: "Copy Address")
        }
        .padding(9)
        .background(.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 7))
    }
}
