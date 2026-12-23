import CryptoKit
import Foundation
import SSFUtils

/// How the app and the wallet agree on a session key. The ledger's data model fixes it, so the network of a link picks
/// it and nothing in a frame can change it (hyperledger-iroha specs/account_id_commitment.md, section 6.4).
enum IrohaConnectKeyAgreement: Equatable {
    /// Data model 4. The approval names the account, whose address holds its key.
    case x25519
    /// Data model 5. The approval also carries the account's key, because the address no longer holds it.
    case mlKEM768

    static let kemName = "ml-kem-768"

    init(_ dataModel: IrohaDataModel) {
        self = dataModel == .committed ? .mlKEM768 : .x25519
    }

    var appKeyBytes: Int { self == .x25519 ? 32 : IrohaMLKEM768.publicKeyBytes }
    /// The wallet's X25519 public key or its ML-KEM ciphertext.
    var walletShareBytes: Int { self == .x25519 ? 32 : IrohaMLKEM768.ciphertextBytes }
    var sessionIDPrefix: Data { Data(("iroha-connect|sid|" + label).utf8) }
    fileprivate var saltPrefix: Data { Data(("iroha-connect|salt|" + label).utf8) }
    private var label: String { self == .x25519 ? "" : Self.kemName + "|" }

    /// An ML-KEM key must be the canonical encoding of its coefficients.
    func accepts(appPublicKey: Data) -> Bool {
        appPublicKey.count == appKeyBytes && appPublicKey.contains { $0 != 0 } &&
            (self == .x25519 || IrohaMLKEM768.isValidPublicKey(appPublicKey))
    }
}

/// The wallet's side of the key agreement of one session: what it sends to the app, and the secret both derive.
struct IrohaConnectWalletShare {
    let agreement: IrohaConnectKeyAgreement
    let publicShare: Data
    fileprivate let secret: SymmetricKey

    /// Draws a fresh share for the app's key.
    init(agreement: IrohaConnectKeyAgreement, appPublicKey: Data) throws {
        switch agreement {
        case .x25519:
            try self.init(privateKey: Curve25519.KeyAgreement.PrivateKey(), appPublicKey: appPublicKey)
        case .mlKEM768:
            guard let result = try? IrohaMLKEM768.encapsulate(to: appPublicKey) else { throw Self.failure }
            self.init(result)
        }
    }

    init(privateKey: Curve25519.KeyAgreement.PrivateKey, appPublicKey: Data) throws {
        guard let appKey = try? Curve25519.KeyAgreement.PublicKey(rawRepresentation: appPublicKey),
              let shared = try? privateKey.sharedSecretFromKeyAgreement(with: appKey) else { throw Self.failure }
        agreement = .x25519
        publicShare = privateKey.publicKey.rawRepresentation
        secret = shared.hkdfDerivedSymmetricKey(
            using: SHA256.self,
            salt: Data("iroha:x25519:hkdf:v1".utf8),
            sharedInfo: Data("iroha:x25519:session-key".utf8),
            outputByteCount: 32
        )
    }

    /// Only tests pass `entropy`, to replay published vectors: the X25519 private key or the ML-KEM coins.
    init(agreement: IrohaConnectKeyAgreement, appPublicKey: Data, entropy: Data) throws {
        switch agreement {
        case .x25519:
            guard let key = try? Curve25519.KeyAgreement.PrivateKey(rawRepresentation: entropy) else { throw Self.failure }
            try self.init(privateKey: key, appPublicKey: appPublicKey)
        case .mlKEM768:
            guard let result = try? IrohaMLKEM768.encapsulate(to: appPublicKey, entropy: entropy) else { throw Self.failure }
            self.init(result)
        }
    }

    private init(_ result: IrohaMLKEM768.Encapsulation) {
        agreement = .mlKEM768
        publicShare = result.ciphertext
        secret = result.sharedSecret
    }

    private static let failure = IrohaConnectError.invalidFrame("the session keys could not be derived")
}

/// Direction-separated ChaCha20-Poly1305 keys: the shared secret -> HKDF-SHA256 per direction.
struct IrohaConnectDirectionKeys {
    private static let tagBytes = 16

    let agreement: IrohaConnectKeyAgreement
    let appKey: SymmetricKey
    let walletKey: SymmetricKey

    init(share: IrohaConnectWalletShare, sessionID: Data) throws {
        guard let salt = try? (share.agreement.saltPrefix + sessionID).blake2b32() else {
            throw IrohaConnectError.invalidFrame("the session keys could not be derived")
        }
        agreement = share.agreement
        appKey = HKDF<SHA256>.deriveKey(
            inputKeyMaterial: share.secret,
            salt: salt,
            info: Data("iroha-connect|k_app".utf8),
            outputByteCount: 32
        )
        walletKey = HKDF<SHA256>.deriveKey(
            inputKeyMaterial: share.secret,
            salt: salt,
            info: Data("iroha-connect|k_wallet".utf8),
            outputByteCount: 32
        )
    }

    func openApp(_ aead: Data, sessionID: Data, sequence: UInt64) -> Data? {
        guard aead.count >= Self.tagBytes else {
            return nil
        }
        do {
            let box = try ChaChaPoly.SealedBox(
                nonce: ChaChaPoly.Nonce(data: Self.nonce(sequence)),
                ciphertext: aead.dropLast(Self.tagBytes),
                tag: aead.suffix(Self.tagBytes)
            )
            return try ChaChaPoly.open(
                box,
                using: appKey,
                authenticating: Self.additionalData(sessionID: sessionID, direction: .appToWallet, sequence: sequence)
            )
        } catch {
            return nil
        }
    }

    func sealWallet(_ plaintext: Data, sessionID: Data, sequence: UInt64) -> Data? {
        do {
            let box = try ChaChaPoly.seal(
                plaintext,
                using: walletKey,
                nonce: ChaChaPoly.Nonce(data: Self.nonce(sequence)),
                authenticating: Self.additionalData(sessionID: sessionID, direction: .walletToApp, sequence: sequence)
            )
            return box.ciphertext + box.tag
        } catch {
            return nil
        }
    }

    static func nonce(_ sequence: UInt64) -> Data {
        Data(count: 4) + IrohaConnectNorito.u64(sequence)
    }

    static func additionalData(sessionID: Data, direction: IrohaConnectDirection, sequence: UInt64) -> Data {
        Data("connect:v1".utf8) + sessionID + Data([UInt8(direction.rawValue)]) + IrohaConnectNorito.u64(sequence) + Data([1])
    }
}
