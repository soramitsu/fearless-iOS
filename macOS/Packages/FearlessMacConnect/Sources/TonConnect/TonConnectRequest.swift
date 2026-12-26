import CryptoKit
import Foundation
import WalletCore

enum TonConnectError: LocalizedError {
    case invalidLink, invalidManifest, unavailableManifest, unsupportedNetwork
    case transport, locked, unavailableSession, duplicate, invalidAccount

    var errorDescription: String? {
        switch self {
        case .invalidLink: "Use a TON Connect v2 pairing link from the website."
        case .invalidManifest: "The website’s TON Connect manifest could not be verified."
        case .unavailableManifest: "Fearless could not load the website’s TON Connect manifest."
        case .unsupportedNetwork: "This website requested an unsupported TON network."
        case .transport: "The TON Connect bridge could not be reached. Try again."
        case .locked: "Unlock your wallet to connect."
        case .unavailableSession: "The TON Connect session could not be restored."
        case .duplicate: "This pairing link has already been used. Request a fresh QR code from the website."
        case .invalidAccount: "The TON account could not be shared with the website."
        }
    }
}

public enum TonSwapTestnet {
    static let host = "test.tonswap.org"
    public static let swapURL = URL(string: "https://" + host + "/swap")
}

public struct TonConnectRequest: Equatable, Sendable {
    public let clientID: String
    public let manifestURL: URL
    public let requestedNetwork: TonNetwork?
    public let proofPayload: String?
    let unsupportedItems: [String]
    let traceID: UUID?

    private struct Wire: Decodable {
        struct Item: Decodable {
            let name: String
            let network: String?
            let payload: String?
        }
        let manifestUrl: URL
        let items: [Item]
    }

    /// Session named by a link that only brings the wallet forward (`?id=…&ret=back`), as websites open it after
    /// sending a request over the bridge. Nil for pairing links and anything else. The id selects what to show and
    /// grants nothing: the request itself arrives encrypted from the connected website.
    public static func returningSession(_ input: String) -> String? {
        guard let query = try? walletQuery(input),
              query.allSatisfy({ ["id", "trace_id", "ret"].contains($0.name) }),
              let id = try? value("id", in: query).lowercased(), Data(tonHex: id)?.count == 32 else { return nil }
        return id
    }

    /// Query items of a link addressed to this wallet.
    private static func walletQuery(_ input: String) throws -> [URLQueryItem] {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.utf8.count <= 65_536,
              let url = URL(string: text, encodingInvalidCharacters: false),
              var parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              parts.user == nil, parts.password == nil, parts.port == nil, parts.fragment == nil else {
            throw TonConnectError.invalidLink
        }
        let host = parts.host?.lowercased() ?? ""
        let path = parts.percentEncodedPath
        switch parts.scheme?.lowercased() {
        case "tc", "fearless-tc":
            guard host.isEmpty && (path.isEmpty || path == "/") else { throw TonConnectError.invalidLink }
        case "fearless":
            guard host == "ton-connect" && path.isEmpty || host.isEmpty && path == "/ton-connect" else {
                throw TonConnectError.invalidLink
            }
        case "https":
            // These wallet-specific QR wrappers use the same public TonAPI bridge as Fearless.
            switch (host, path) {
            case ("fearlesswallet.io", "/ton-connect"), ("fearlesswallet.io", "/ton-connect/mac"),
                 ("fearlesswallet.io", "/ton-connect/mac/"), ("app.tonkeeper.com", "/ton-connect"),
                 ("app.tonkeeper.com", "/pro/ton-connect"): break
            default: throw TonConnectError.invalidLink
            }
        default: throw TonConnectError.invalidLink
        }
        // The SDK serializes its links with URLSearchParams (form URL encoding).
        parts.percentEncodedQuery = parts.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%20")
        return parts.queryItems ?? []
    }

    private static func value(_ key: String, in query: [URLQueryItem]) throws -> String {
        let matches = query.filter { $0.name == key }
        guard matches.count == 1, let value = matches[0].value else { throw TonConnectError.invalidLink }
        return value
    }

    public static func parse(_ input: String) throws -> Self {
        let query = try walletQuery(input)
        guard try value("v", in: query) == "2" else { throw TonConnectError.invalidLink }
        let clientID = try value("id", in: query).lowercased()
        guard let key = Data(tonHex: clientID), key.count == 32,
              // CryptoKit rejects low-order X25519 points that would make a shared key predictable.
              let publicKey = try? Curve25519.KeyAgreement.PublicKey(rawRepresentation: key),
              (try? Curve25519.KeyAgreement.PrivateKey().sharedSecretFromKeyAgreement(with: publicKey)) != nil,
              let wire = try? JSONDecoder().decode(Wire.self, from: Data(value("r", in: query).utf8)),
              let manifest = URLComponents(url: wire.manifestUrl, resolvingAgainstBaseURL: false),
              manifest.scheme?.lowercased() == "https", manifest.host?.isEmpty == false,
              manifest.user == nil, manifest.password == nil, manifest.fragment == nil,
              (1...16).contains(wire.items.count),
              Set(wire.items.map(\.name)).count == wire.items.count,
              wire.items.allSatisfy({ !$0.name.isEmpty && $0.name.utf8.count <= 128 }),
              let address = wire.items.first(where: { $0.name == "ton_addr" }) else { throw TonConnectError.invalidLink }
        var network = try address.network.map { value in
            guard let network = TonNetwork(rawValue: value) else { throw TonConnectError.unsupportedNetwork }
            return network
        }
        // Older TONSWAP QR codes omit the network. Never default the test site to mainnet.
        if origin(of: wire.manifestUrl) == TonSwapTestnet.host {
            guard network != .mainnet else { throw TonConnectError.unsupportedNetwork }
            network = .testnet
        }
        let proof = wire.items.first { $0.name == "ton_proof" }
        if let proof {
            guard let payload = proof.payload, !payload.isEmpty, payload.utf8.count <= 1024 else { throw TonConnectError.invalidLink }
        }
        return Self(clientID: clientID, manifestURL: wire.manifestUrl, requestedNetwork: network, proofPayload: proof?.payload,
                    unsupportedItems: wire.items.map(\.name).filter { $0 != "ton_addr" && $0 != "ton_proof" },
                    traceID: query.first { $0.name == "trace_id" }?.value.flatMap(UUID.init(uuidString:)))
    }

    /// Normalize HTTPS authorities before presenting the site or binding a proof.
    static func origin(of url: URL) -> String? {
        guard let parts = URLComponents(url: url, resolvingAgainstBaseURL: false), parts.scheme?.lowercased() == "https",
              parts.user == nil, parts.password == nil, parts.fragment == nil,
              let host = url.host(percentEncoded: true)?.lowercased(), host.utf8.count <= 253 else { return nil }
        let labels = host.components(separatedBy: ".")
        guard labels.count >= 2, labels.allSatisfy({ label in
            (1...63).contains(label.utf8.count) && label.first != "-" && label.last != "-" &&
                label.utf8.allSatisfy { (97...122).contains($0) || (48...57).contains($0) || $0 == 45 }
        }), let tld = labels.last, tld.contains(where: \.isLetter), tld != "local", tld != "localhost",
              parts.port.map({ (1...65535).contains($0) }) ?? true else { return nil }
        return host + (parts.port.flatMap { $0 == 443 ? nil : ":\($0)" } ?? "")
    }
}

public struct TonConnectProposal: Equatable, Sendable {
    public let request: TonConnectRequest
    public let site: String
    public let domain: String
    public let name: String
    let generation: UUID

    struct Manifest: Decodable {
        let url: URL
        let name: String
    }

    init(request: TonConnectRequest, data: Data, generation: UUID) throws {
        guard let manifest = try? JSONDecoder().decode(Manifest.self, from: data),
              let source = TonConnectRequest.origin(of: request.manifestURL),
              let claimed = TonConnectRequest.origin(of: manifest.url),
              request.proofPayload == nil || source == claimed else { throw TonConnectError.invalidManifest }
        let name = manifest.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name.utf8.count <= 256,
              !name.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) else {
            throw TonConnectError.invalidManifest
        }
        self.request = request
        self.generation = generation
        // A manifest on an unrelated origin cannot authenticate the site it names.
        site = source
        domain = source
        self.name = name
    }
}

public struct TonConnectProof: Sendable {
    public let timestamp: UInt64
    public let signature: String

    public init(timestamp: UInt64, signature: String) {
        self.timestamp = timestamp
        self.signature = signature
    }
}

extension Data {
    init?(tonHex: String) {
        let chars = Array(tonHex.utf8)
        guard chars.count.isMultiple(of: 2), chars.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }) else { return nil }
        self.init(stride(from: 0, to: chars.count, by: 2).map { index -> UInt8 in
            func value(_ c: UInt8) -> UInt8 { c <= 57 ? c - 48 : c - 87 }
            return value(chars[index]) << 4 | value(chars[index + 1])
        })
    }

    var tonHex: String { map { String(format: "%02x", $0) }.joined() }
}
