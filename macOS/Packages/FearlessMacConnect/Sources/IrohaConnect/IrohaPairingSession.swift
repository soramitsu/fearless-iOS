import CryptoKit
import Foundation
import IrohaCrypto
import WalletCore

public enum IrohaPairingInput {
    public static func link(_ input: String) throws -> String {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        _ = try handoff(text)
        return text
    }

    public static func selectQR(_ values: [String]) throws -> String {
        var selected: (link: IrohaConnectWalletURI, value: String)?
        var failure: Error = QRSelectionError.missing
        for value in values {
            guard let components = URLComponents(string: value),
                  let scheme = components.scheme?.lowercased(), ["iroha", "irohaconnect", "fearless"].contains(scheme),
                  components.host?.lowercased() == "connect" else { continue }
            let link: IrohaConnectWalletURI
            do { link = try handoff(value) }
            catch { failure = error; continue }
            if let selected {
                guard selected.link == link else { throw QRSelectionError.multiple }
            } else {
                selected = (link, value)
            }
        }
        guard let selected else { throw failure }
        return selected.value
    }

    private enum QRSelectionError: LocalizedError {
        case missing, multiple

        var errorDescription: String? {
            switch self {
            case .missing: "No Iroha Connect code was found. Show the entire code or paste the wallet link."
            case .multiple: "Several Iroha Connect codes were found. Choose an image containing only the website’s code."
            }
        }
    }

    static func handoff(_ input: String) throws -> IrohaConnectWalletURI {
        guard input.utf8.count <= 4096, let query = input.firstIndex(of: "?"),
              ["fearless://connect", "iroha://connect", "irohaconnect://connect"].contains(input[..<query].lowercased()) else {
            throw IrohaConnectError.invalidURI
        }
        let canonical = "irohaconnect://connect" + input[query...]
        let link = try IrohaConnectWalletURI.parse(canonical, expectedNetwork: nil, allowedNodes: IrohaConnectNetwork.allCases.map(\.rawValue))
        guard link.nonce.contains(where: { $0 != 0 }), link.appPublicKey.contains(where: { $0 != 0 }) else {
            throw IrohaConnectError.invalidURI
        }
        return link
    }
}

final class IrohaPairingSession {
    enum Event {
        case review(site: String)
        case transaction(IrohaReviewedTransaction)
        case reply(Data)
        case ignored
        case closed
    }

    let handoff: IrohaConnectWalletURI
    let network: IrohaConnectNetwork
    private let crypto: IrohaConnectCryptoContext
    private(set) var transactionPermissionRequested = false
    private var permissions = IrohaConnectWireCodec.accountOnly
    private var approvedAccount: IrohaConnectionProof?
    private var pendingTransaction: IrohaReviewedTransaction?
    private enum State { case awaitingOpen, review, approved }
    private var state = State.awaitingOpen
    private var appSequence: UInt64 = 1
    private var walletSequence: UInt64 = 1
    private var serverSequence: UInt64 = 1

    init(_ handoff: IrohaConnectWalletURI, ephemeralPrivateKey: Data? = nil) throws {
        guard let network = IrohaConnectNetwork(rawValue: handoff.nodeURL.absoluteString) else {
            throw IrohaConnectError.unsupportedNode
        }
        self.network = network
        self.handoff = handoff
        crypto = try IrohaConnectCryptoContext(handoff: handoff, ephemeralPrivateKey: ephemeralPrivateKey)
    }

    func receive(_ data: Data) throws -> Event {
        let (sequence, message) = try IrohaConnectWireCodec.relayMessage(data, sessionID: handoff.sessionID)
        if case .serverEvent = message {
            guard sequence == serverSequence else { throw IrohaConnectError.invalidSequence }
            serverSequence += 1
            return .ignored
        }
        guard sequence == appSequence else { throw IrohaConnectError.invalidSequence }
        appSequence += 1
        switch message {
        case let .open(open):
            guard state == .awaitingOpen, sequence == 1 else { throw IrohaConnectError.invalidState }
            guard open.appPublicKey == handoff.appPublicKey, open.networkID == handoff.networkID.bytes else {
                throw IrohaConnectError.sessionIDMismatch
            }
            state = .review
            transactionPermissionRequested = network == .taira && open.permissions?.methods.contains("sign_transaction") == true
            guard let url = open.appMetadata?.url, let host = url.host(percentEncoded: true) else {
                return .review(site: "Unknown website")
            }
            return .review(site: host + (url.port.map { ":\($0)" } ?? ""))
        case let .ping(nonce):
            guard state != .awaitingOpen else { throw IrohaConnectError.invalidState }
            return .reply(IrohaConnectWireCodec.relayPong(sessionID: handoff.sessionID, sequence: takeSequence(), nonce: nonce))
        case .closed:
            guard state != .approved else { throw IrohaConnectError.unsupportedControl }
            return .closed
        case let .ciphertext(ciphertext):
            guard state == .approved else { throw IrohaConnectError.invalidState }
            let plaintext = try crypto.decryptAppCiphertext(ciphertext, sequence: sequence)
            let request = try IrohaConnectWireCodec.appRequest(plaintext, sequence: sequence)
            if case .close = request { return .closed }
            // Responses have no request ID. Parallel requests would make the approval ambiguous.
            guard pendingTransaction == nil else { throw IrohaConnectError.invalidState }
            guard permissions == IrohaConnectWireCodec.reviewedTransactions, let proof = approvedAccount else {
                return try .reply(encrypted(IrohaConnectWireCodec.signDenied))
            }
            guard case let .transaction(bytes) = request else {
                return try .reply(denial(code: "UNSUPPORTED", message: "Raw signing is unavailable."))
            }
            do {
                let tx = try IrohaReviewedTransaction(payload: bytes, network: network, networkID: handoff.networkID.bytes,
                                                      publicKey: proof.publicKey, account: proof.accountID, irohaHash: Self.hash)
                pendingTransaction = tx
                return .transaction(tx)
            } catch {
                return try .reply(denial(code: "INVALID_TRANSACTION", message: error.localizedDescription))
            }
        case .serverEvent:
            return .ignored
        }
    }

    func challenge(allowTransactions: Bool = false) throws -> IrohaConnectionChallenge {
        guard state == .review, !allowTransactions || transactionPermissionRequested else { throw IrohaConnectError.invalidState }
        permissions = allowTransactions ? IrohaConnectWireCodec.reviewedTransactions : IrohaConnectWireCodec.accountOnly
        let networkBytes = handoff.networkID.bytes
        let relay = Data("iroha-connect|relay-auth|v1".utf8) + handoff.sessionID + Data(handoff.relayToken.utf8)
        return try IrohaConnectionChallenge(network: network, networkID: networkBytes,
            constraintsHash: (IrohaConnectWireCodec.encodeConstraints(networkID: networkBytes) as NSData).blake2b(32),
            sessionID: handoff.sessionID, appPublicKey: handoff.appPublicKey, walletPublicKey: crypto.walletPublicKey,
            permissionsHash: (IrohaConnectWireCodec.encodePermissionsValue(permissions) as NSData).blake2b(32),
            relayHash: Data(SHA256.hash(data: relay)))
    }

    func approve(_ proof: IrohaConnectionProof) throws -> Data {
        let preimage = try challenge(allowTransactions: permissions == IrohaConnectWireCodec.reviewedTransactions).preimage(accountID: proof.accountID)
        let key = try Curve25519.Signing.PublicKey(rawRepresentation: proof.publicKey)
        guard key.isValidSignature(proof.signature, for: preimage) else { throw IrohaConnectError.invalidSignature }
        state = .approved
        approvedAccount = proof
        return IrohaConnectWireCodec.relayApproval(sessionID: handoff.sessionID, sequence: takeSequence(),
            walletKey: crypto.walletPublicKey, account: proof.accountID, signature: proof.signature, permissions: permissions)
    }

    func completeTransaction(_ transaction: IrohaReviewedTransaction, signature: Data) throws -> Data {
        guard pendingTransaction == transaction, let proof = approvedAccount else { throw IrohaConnectError.invalidState }
        try transaction.checkTime()
        let key = try Curve25519.Signing.PublicKey(rawRepresentation: proof.publicKey)
        guard try key.isValidSignature(signature, for: Self.hash(transaction.payload)) else { throw IrohaConnectError.invalidSignature }
        let result = try encrypted { try IrohaConnectWireCodec.encodeSignResultEnvelope(sequence: $0, signature: signature) }
        pendingTransaction = nil
        return result
    }

    func declineTransaction() throws -> Data {
        guard pendingTransaction != nil else { throw IrohaConnectError.invalidState }
        pendingTransaction = nil
        return try denial(code: "USER_DENIED", message: "Transaction declined.")
    }

    private func denial(code: String, message: String) throws -> Data {
        try encrypted { IrohaConnectWireCodec.signingError($0, code: code, message: message) }
    }

    static func hash(_ bytes: Data) throws -> Data {
        var digest = try (bytes as NSData).blake2b(32)
        digest[31] |= 1
        return digest
    }

    func goodbye() throws -> Data? {
        switch state {
        case .awaitingOpen: return nil
        case .review: return IrohaConnectWireCodec.relayRejection(sessionID: handoff.sessionID, sequence: takeSequence())
        case .approved: return try encrypted(IrohaConnectWireCodec.closeEnvelope)
        }
    }

    private func encrypted(_ envelope: (UInt64) throws -> Data) throws -> Data {
        let sequence = takeSequence()
        let ciphertext = try crypto.encryptWalletPlaintext(envelope(sequence), sequence: sequence)
        return IrohaConnectWireCodec.relayCiphertext(sessionID: handoff.sessionID, sequence: sequence, ciphertext: ciphertext)
    }

    private func takeSequence() -> UInt64 {
        defer { walletSequence += 1 }
        return walletSequence
    }
}
