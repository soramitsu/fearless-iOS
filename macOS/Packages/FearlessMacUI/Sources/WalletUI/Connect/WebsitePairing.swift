import Foundation
import IrohaConnect
import SolanaConnect
import TonConnect

enum WebsiteService: String, CaseIterable, Identifiable {
    case walletConnect = "WalletConnect"
    case ton = "TON Connect"
    case iroha = "Iroha Connect"

    var id: Self {
        self
    }

    var symbol: String {
        switch self {
        case .walletConnect: "wave.3.right"
        case .ton: "diamond"
        case .iroha: "hexagon"
        }
    }
}

/// Only the existing protocol parsers decide which links are valid. A screenshot
/// containing several different pairings must never pick one by detection order.
struct WebsitePairing: Equatable {
    let service: WebsiteService
    let link: String

    enum InputError: LocalizedError {
        case link, missing, multiple, unavailable

        var errorDescription: String? {
            switch self {
            case .link: "Copy the pairing link from the website’s Connect Wallet menu. A website address won’t work."
            case .missing: "No connection code found. Show the entire QR code or paste the pairing link."
            case .multiple: "More than one connection code found. Choose a window or image with just one code."
            case .unavailable: "This connection type isn’t available in this wallet."
            }
        }
    }

    static func parse(_ input: String) throws -> Self {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.utf8.count <= 65536 else { throw InputError.link }
        let prefix = text.prefix(32).lowercased()
        if prefix.hasPrefix("wc:") || prefix.hasPrefix("fearless://wc") {
            guard let link = try PairingInput.link(text) else { throw InputError.link }
            return Self(service: .walletConnect, link: link)
        }
        if prefix.hasPrefix("iroha:") || prefix.hasPrefix("irohaconnect:") || prefix.hasPrefix("fearless://connect") {
            return try Self(service: .iroha, link: IrohaPairingInput.link(text))
        }
        if prefix.hasPrefix("tc:") || prefix.hasPrefix("fearless-tc:") || prefix.hasPrefix("fearless:") {
            _ = try TonConnectRequest.parse(text)
        } else if (try? TonConnectRequest.parse(text)) == nil {
            throw InputError.link
        }
        return Self(service: .ton, link: text)
    }

    static func selectQR(_ values: [String]) throws -> Self {
        var candidates: [WebsiteService: [String]] = [:]
        var failure: Error = InputError.missing
        for value in values {
            do {
                let pairing = try parse(value)
                candidates[pairing.service, default: []].append(pairing.link)
            } catch InputError.link {
                continue
            } catch {
                failure = error
            }
        }
        guard let (service, links) = candidates.first else { throw failure }
        guard candidates.count == 1 else { throw InputError.multiple }
        let link = switch service {
        case .walletConnect: try PairingInput.selectQR(links)
        case .ton: try TonWebsitesModel.selectQR(links)
        case .iroha: try IrohaPairingInput.selectQR(links)
        }
        return Self(service: service, link: link)
    }

    @MainActor func open(in app: AppModel) async throws {
        switch service {
        case .walletConnect:
            guard let model = app.connections else { throw InputError.unavailable }
            await model.open(link)
        case .ton:
            guard let model = app.tonWebsites else { throw InputError.unavailable }
            await model.open(link)
        case .iroha:
            guard let model = app.iroha else { throw InputError.unavailable }
            await model.open(link)
        }
    }
}
