import CryptoKit
import Foundation
import SoraFoundation
import SoraKeystore
import TonSwift
import TweetNacl

enum LegacyTonConnectError: LocalizedError {
    case invalidRequest
    case invalidSession
    case unsupportedRequest
    case expiredRequest
    case unavailableWallet
    case unavailableBridge
    case transportFailed
    case busy
    /// The remote `ton_connect_enabled: false` veto is in force.
    case disabled
    /// The remote `ton_dapp_signing_enabled: false` veto is in force: transactions and sign-in proofs are refused.
    case signingPaused
    /// An earlier payment of the account stopped this request: the user hears what became of it first.
    case earlierPaymentFirst
    /// This request was signed earlier, and nobody can say whether it went through.
    case unverifiedOutcome
    /// This version sends on TON Mainnet only from a native TON account (`TonProductionSendReleasePolicy`).
    case mainnetSendingUnavailable
    /// A sign-in proof was requested for a site that the host serving the manifest does not vouch for.
    case unverifiedApplication(claimedHost: String, sourceHost: String)

    var errorDescription: String? {
        switch self {
        case .invalidRequest: return "The TonConnect request is invalid."
        case .invalidSession: return "This TonConnect session could not be unlocked. Its stored data has been preserved."
        case .unsupportedRequest: return "This TonConnect request is not supported."
        case .expiredRequest: return "This TonConnect request has expired. Request it again in the application."
        case .unavailableWallet: return "Unlock the wallet originally connected to this application and try again."
        case .unavailableBridge: return "The original TonConnect bridge is unavailable. Try again after the TON network loads."
        case .transportFailed: return "The TonConnect bridge could not be reached. Try again."
        case .busy: return "Finish the current TonConnect approval before opening another request."
        case .earlierPaymentFirst:
            return "An earlier transaction from this account had to be checked first. Nothing was sent."
        case .unverifiedOutcome:
            return "This transaction may have gone through. Check the account before requesting it again."
        case .mainnetSendingUnavailable:
            return "This version of the wallet cannot send from this account on TON Mainnet. Nothing was sent."
        case .disabled:
            return R.string.localizable.tonconnectDisabled(preferredLanguages: LegacyTonConnectProtocol.languages)
        case .signingPaused:
            return R.string.localizable.walletConnectSigningPausedMessage(
                preferredLanguages: LegacyTonConnectProtocol.languages
            )
        case let .unverifiedApplication(claimedHost, sourceHost):
            return R.string.localizable.tonconnectProofRefused(
                sourceHost,
                claimedHost,
                preferredLanguages: LegacyTonConnectProtocol.languages
            )
        }
    }
}

/// What an application hears when its request fails: fixed text only.
///
/// An error's own text can hold the address and key of the user's node, a file path or another application's request,
/// so only a `LegacyTonConnectError` keeps it, and only where it names nothing. The user's alerts keep the details.
enum LegacyTonConnectApplicationReply {
    static let internalError = "Internal error"
    static let unverifiedApplication = "The manifest url is not on the host that serves the manifest"

    static func text(for error: Error) -> String {
        guard let error = error as? LegacyTonConnectError else {
            return internalError
        }
        if case .unverifiedApplication = error {
            // The person's text names both hosts.
            return unverifiedApplication
        }
        return error.errorDescription ?? internalError
    }
}

/// The TON account a wallet shows to applications and signs with: its native TON account, or the Wallet V4R2 account
/// that its recovery phrase derives.
struct TonConnectAccount: Equatable {
    let identity: LegacyTonAccount
    /// Kept from a release before 4.2, whose sending never depended on `TonProductionSendReleasePolicy`.
    let isNative: Bool

    var address: String {
        identity.address
    }

    init?(wallet: MetaAccountModel, network: String) {
        if let native = wallet.legacyTonAccount {
            identity = native
            isNative = true
            return
        }
        guard let row = UniversalWalletSlot.ton.storedAccount(in: wallet) else { return nil }
        if network == TonChainSelection.testnetChainId {
            // A wallet holding another account for the testnet would show one account and sign with the other.
            let request = UniversalWalletRegistry.tonTestnetChainModel.accountRequest()
            guard wallet.fetch(for: request)?.publicKey == row.publicKey else { return nil }
        }
        guard let address = try? WalletV4R2(publicKey: row.publicKey).address(),
              let serialized = try? JSONEncoder().encode(address),
              let derived = try? LegacyTonAccount(
                  serializedAddress: serialized, publicKey: row.publicKey, contractVersion: "v4R2"
              ) else { return nil }
        identity = derived
        isNative = false
    }

    /// The account `TonSendService` must find to be a native one; nil for a derived account.
    var nativeAccount: LegacyTonAccount? {
        isNative ? identity : nil
    }

    /// - Parameter walletId: The id under which the session keeps its wallet; a native key is stored under it.
    func signingCredentials(
        for wallet: MetaAccountModel, walletId: String, keystore: KeystoreProtocol
    ) throws -> TonSigningCredentials {
        if isNative {
            return try identity.signingCredentials(keystore: keystore, metaId: walletId)
        }
        // Only the secret that derives the stored account's own key is returned.
        guard let secret = try KeychainUniversalWalletMnemonicProvider(keystore: keystore)
            .secret(for: wallet, slot: .ton) else { throw TonSendServiceError.invalidAccount }
        return TonSigningCredentials(mnemonic: secret.mnemonic, passphrase: secret.passphrase)
    }

    /// The 64-byte key that signs a proof of ownership.
    func proofKey(for wallet: MetaAccountModel, walletId: String, keystore: KeystoreProtocol) throws -> Data {
        let credentials = try signingCredentials(for: wallet, walletId: walletId, keystore: keystore)
        if let native = credentials.legacyNativePrivateKey {
            return try identity.validatedPrivateKey(native)
        }
        let derived = try TonKeyDerivation.deriveAccount(
            mnemonic: credentials.mnemonic, passphrase: credentials.passphrase, derivationPath: credentials.derivationPath
        )
        return try identity.validatedPrivateKey(derived.privateKey + derived.publicKey)
    }
}

struct LegacyTonConnectSession: Equatable {
    let identifier: String
    let walletId: String
    let clientId: String
    let appUrl: URL
    let name: String
    let iconUrl: URL?
    let publicKey: Data
    let privateKey: Data
    let connectionType: String

    func validated() throws -> LegacyTonConnectSession {
        guard !identifier.isEmpty, !walletId.isEmpty,
              ["http", "js"].contains(connectionType),
              LegacyTonConnectProtocol.origin(appUrl) != nil,
              publicKey.count == 32, privateKey.count == 32,
              try NaclBox.keyPair(fromSecretKey: privateKey).publicKey == publicKey,
              connectionType == "js" || LegacyTonConnectProtocol.clientKey(clientId) != nil else {
            throw LegacyTonConnectError.invalidSession
        }
        return self
    }

    func encrypt(_ message: Data) throws -> Data {
        _ = try validated()
        guard message.count <= LegacyTonConnectProtocol.maximumMessageBytes,
              let recipient = LegacyTonConnectProtocol.clientKey(clientId) else {
            throw LegacyTonConnectError.invalidRequest
        }
        let nonce = try NaclUtil.secureRandomData(count: 24)
        return try nonce + NaclBox.box(message: message, nonce: nonce, publicKey: recipient, secretKey: privateKey)
    }

    func decrypt(_ message: Data, from sender: String) throws -> Data {
        _ = try validated()
        guard sender.lowercased() == clientId.lowercased(),
              let senderKey = LegacyTonConnectProtocol.clientKey(sender),
              (40 ... LegacyTonConnectProtocol.maximumMessageBytes + 40).contains(message.count) else {
            throw LegacyTonConnectError.invalidRequest
        }
        return try NaclBox.open(message: Data(message.dropFirst(24)), nonce: Data(message.prefix(24)), publicKey: senderKey, secretKey: privateKey)
    }
}

struct LegacyTonConnectManifest: Decodable {
    let url: URL
    let name: String
    let iconUrl: URL?

    func validated() throws -> LegacyTonConnectManifest {
        guard LegacyTonConnectProtocol.origin(url) != nil,
              !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              name.utf8.count <= 256,
              iconUrl.map({ LegacyTonConnectProtocol.origin($0) != nil }) ?? true else {
            throw LegacyTonConnectError.invalidRequest
        }
        return self
    }
}

struct LegacyTonConnectConnectRequest: Decodable {
    struct Item: Decodable {
        let name: String
        let payload: String?
    }

    let manifestUrl: URL
    let items: [Item]

    func validated() throws -> LegacyTonConnectConnectRequest {
        guard LegacyTonConnectProtocol.origin(manifestUrl) != nil,
              (1 ... 2).contains(items.count),
              Set(items.map(\.name)).count == items.count,
              items.contains(where: { $0.name == "ton_addr" }),
              items.allSatisfy({ item in
                  item.name == "ton_addr" ||
                      (item.name == "ton_proof" && item.payload.map { !$0.isEmpty && $0.utf8.count <= 1024 } == true)
              }) else { throw LegacyTonConnectError.invalidRequest }
        return self
    }
}

struct LegacyTonConnectRPCRequest: Decodable {
    let id: String
    let method: String
    let params: [String]

    static func decode(_ data: Data) throws -> LegacyTonConnectRPCRequest {
        guard data.count <= LegacyTonConnectProtocol.maximumMessageBytes else { throw LegacyTonConnectError.invalidRequest }
        let request = try JSONDecoder().decode(Self.self, from: data)
        guard !request.id.isEmpty, request.id.utf8.count <= 128,
              request.params.count <= 1 else { throw LegacyTonConnectError.invalidRequest }
        guard ["sendTransaction", "disconnect"].contains(request.method) else { throw LegacyTonConnectError.unsupportedRequest }
        guard request.method != "sendTransaction" || request.params.count == 1 else { throw LegacyTonConnectError.invalidRequest }
        return request
    }
}

struct LegacyTonConnectTransactionParameters: Decodable {
    struct Message: Decodable {
        let address: String
        let amount: String
        let payload: String?
        let stateInit: String?
    }

    private enum CodingKeys: String, CodingKey {
        case validUntil = "valid_until"
        case network, from, messages
    }

    let validUntil: UInt64
    let network: String?
    let from: String?
    let messages: [Message]

    static func decode(_ data: Data, sender: String, network expectedNetwork: String, now: UInt64) throws -> Self {
        guard data.count <= LegacyTonConnectProtocol.maximumMessageBytes,
              ["-239", "-3"].contains(expectedNetwork) else { throw LegacyTonConnectError.invalidRequest }
        let value = try JSONDecoder().decode(Self.self, from: data)
        guard value.validUntil > now else { throw LegacyTonConnectError.expiredRequest }
        let senderAddress = try TonSwift.Address.parse(sender)
        guard value.network == nil || value.network == expectedNetwork,
              (1 ... 4).contains(value.messages.count),
              value.from.map({ (try? TonSwift.Address.parse($0)) == senderAddress }) ?? true else {
            throw LegacyTonConnectError.invalidRequest
        }
        return value
    }
}

enum LegacyTonConnectProtocol {
    static let maximumMessageBytes = 65536

    static var languages: [String]? {
        LocalizationManager.shared.selectedLocale.rLanguages
    }

    /// A manifest names the site it belongs to, but anyone can publish a manifest naming any
    /// site. The claim is trusted only when the vouching host (the page in the in-app browser,
    /// otherwise the host that served the manifest) is that site, a subdomain of it, or its
    /// parent domain. Hosts are compared in lowercase; IP addresses must match exactly.
    static func isVouched(claimed: URL, by voucher: URL) -> Bool {
        guard let claimedHost = claimed.host?.lowercased(), let voucherHost = voucher.host?.lowercased(),
              !claimedHost.isEmpty, !voucherHost.isEmpty else { return false }
        if claimedHost == voucherHost { return true }
        let isAddress: (String) -> Bool = { host in
            host.contains(":") || host.unicodeScalars.allSatisfy { CharacterSet(charactersIn: "0123456789.").contains($0) }
        }
        guard !isAddress(claimedHost), !isAddress(voucherHost) else { return false }
        return claimedHost.hasSuffix("." + voucherHost) || voucherHost.hasSuffix("." + claimedHost)
    }

    static func origin(_ url: URL) -> String? {
        guard let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              parts.scheme?.lowercased() == "https", let host = parts.host?.lowercased(), !host.isEmpty,
              parts.user == nil, parts.password == nil else { return nil }
        return "https://" + host + (parts.port.flatMap { $0 == 443 ? nil : ":\($0)" } ?? "")
    }

    static func clientKey(_ text: String) -> Data? {
        guard text.utf8.count == 64, text.utf8.allSatisfy({ (48 ... 57).contains($0) || (65 ... 70).contains($0) || (97 ... 102).contains($0) }) else { return nil }
        let characters = Array(text)
        let bytes = stride(from: 0, to: characters.count, by: 2).compactMap {
            UInt8(String(characters[$0 ... $0 + 1]), radix: 16)
        }
        return bytes.count == 32 ? Data(bytes) : nil
    }

    /// Release-pinned SSFQRService accepted both tc: and /ton-connect links.
    static func canonicalLink(_ url: URL) -> URL? {
        guard url.absoluteString.utf8.count <= maximumMessageBytes else { return nil }
        if url.scheme?.lowercased() == "tc" {
            return url
        }
        guard url.path == "/ton-connect",
              ["https", "fearless"].contains(url.scheme?.lowercased() ?? ""),
              let original = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        var result = URLComponents()
        result.scheme = "tc"
        result.queryItems = original.queryItems
        return result.url
    }

    static func parseLink(_ url: URL) throws -> (clientId: String, request: LegacyTonConnectConnectRequest) {
        guard url.absoluteString.utf8.count <= maximumMessageBytes,
              let canonical = canonicalLink(url), let parts = URLComponents(url: canonical, resolvingAgainstBaseURL: false) else {
            throw LegacyTonConnectError.invalidRequest
        }
        let query = parts.queryItems ?? []
        guard ["v", "id", "r"].allSatisfy({ key in query.filter { $0.name == key }.count == 1 }),
              query.first(where: { $0.name == "v" })?.value == "2",
              let clientId = query.first(where: { $0.name == "id" })?.value, clientKey(clientId) != nil,
              let text = query.first(where: { $0.name == "r" })?.value else { throw LegacyTonConnectError.invalidRequest }
        let request = try JSONDecoder().decode(LegacyTonConnectConnectRequest.self, from: Data(text.utf8)).validated()
        return (clientId.lowercased(), request)
    }

    /// `voucher` is the page that asked in the in-app browser; a link is vouched for by the
    /// manifest's own URL. A proof is signed only for a claimed site that its voucher backs.
    static func connectEvent(
        account: LegacyTonAccount, privateKey: Data?, network: String,
        request: LegacyTonConnectConnectRequest, manifest: LegacyTonConnectManifest, timestamp: UInt64,
        vouchedBy voucher: URL? = nil
    ) throws -> Data {
        _ = try request.validated()
        _ = try manifest.validated()
        guard ["-239", "-3"].contains(network), let domain = manifest.url.host else { throw LegacyTonConnectError.invalidRequest }
        let vouchingURL = voucher ?? request.manifestUrl
        let address = try TonSwift.Address.parse(account.address)
        let stateInit = try WalletV4R2(publicKey: account.publicKey).stateInit
        let builder = Builder()
        try stateInit.storeTo(builder: builder)
        var items: [[String: Any]] = try [[
            "name": "ton_addr", "address": address.toRaw(), "network": network,
            "publicKey": account.publicKey.map { String(format: "%02x", $0) }.joined(),
            "walletStateInit": builder.endCell().toBoc().base64EncodedString()
        ]]
        if let proof = request.items.first(where: { $0.name == "ton_proof" }), let payload = proof.payload {
            // The proof logs the user in to `domain`; a site the manifest only claims never gets one.
            guard isVouched(claimed: manifest.url, by: vouchingURL) else {
                throw LegacyTonConnectError.unverifiedApplication(claimedHost: domain, sourceHost: vouchingURL.host ?? "")
            }
            guard let privateKey else { throw LegacyTonConnectError.unavailableWallet }
            let validated = try account.validatedPrivateKey(privateKey)
            let message = proofDigest(address: address, domain: domain, payload: payload, timestamp: timestamp)
            let signature = try NaclSign.signDetached(message: message, secretKey: validated)
            items.append(["name": "ton_proof", "proof": [
                "timestamp": timestamp, "domain": ["lengthBytes": domain.utf8.count, "value": domain],
                "payload": payload, "signature": signature.base64EncodedString()
            ]])
        }
        return try JSONSerialization.data(withJSONObject: [
            "event": "connect", "id": timestamp,
            "payload": ["items": items, "device": [
                "platform": "iphone", "appName": "Fearless", "appVersion": Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "",
                "maxProtocolVersion": 2,
                "features": [["name": "SendTransaction", "maxMessages": 4]]
            ]]
        ])
    }

    static func proofDigest(address: TonSwift.Address, domain: String, payload: String, timestamp: UInt64) -> Data {
        var workchain = Int32(address.workchain).bigEndian
        var domainLength = UInt32(domain.utf8.count).littleEndian
        var time = timestamp.littleEndian
        var message = Data("ton-proof-item-v2/".utf8)
        message.append(withUnsafeBytes(of: &workchain) { Data($0) })
        message.append(address.hash)
        message.append(withUnsafeBytes(of: &domainLength) { Data($0) })
        message.append(Data(domain.utf8))
        message.append(withUnsafeBytes(of: &time) { Data($0) })
        message.append(Data(payload.utf8))
        return Data(SHA256.hash(data: Data([0xFF, 0xFF]) + Data("ton-connect".utf8) + Data(SHA256.hash(data: message))))
    }

    static func response(id: String, result: String? = nil, errorCode: Int? = nil, message: String = "") throws -> Data {
        if let result {
            return try JSONSerialization.data(withJSONObject: ["id": id, "result": result])
        }
        return try JSONSerialization.data(withJSONObject: ["id": id, "error": ["code": errorCode ?? 0, "message": message]])
    }
}
