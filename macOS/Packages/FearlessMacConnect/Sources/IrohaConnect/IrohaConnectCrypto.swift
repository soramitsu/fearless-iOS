import CryptoKit
import Foundation
import IrohaCrypto
import WalletCore

struct IrohaConnectCryptoContext {
    /// The wallet's X25519 public key on data model 4, its ML-KEM-768 ciphertext on data model 5.
    let walletShare: Data

    private let appKey: SymmetricKey
    private let walletKey: SymmetricKey
    private let sessionID: Data

    /// Only tests pass `entropy`, to replay recorded sessions: the X25519 private key or the ML-KEM coins.
    init(handoff: IrohaConnectWalletURI, entropy: Data? = nil) throws {
        do {
            let secret: SymmetricKey
            if handoff.network.hasCommittedAccounts {
                let result = try entropy.map { try IrohaMLKEM768.encapsulate(to: handoff.appPublicKey, entropy: $0) }
                    ?? IrohaMLKEM768.encapsulate(to: handoff.appPublicKey)
                walletShare = result.ciphertext
                secret = result.sharedSecret
            } else {
                let privateKey = try entropy.map { try Curve25519.KeyAgreement.PrivateKey(rawRepresentation: $0) }
                    ?? Curve25519.KeyAgreement.PrivateKey()
                let appPublicKey = try Curve25519.KeyAgreement.PublicKey(rawRepresentation: handoff.appPublicKey)
                walletShare = privateKey.publicKey.rawRepresentation
                secret = try privateKey.sharedSecretFromKeyAgreement(with: appPublicKey).hkdfDerivedSymmetricKey(
                    using: SHA256.self,
                    salt: Data("iroha:x25519:hkdf:v1".utf8),
                    sharedInfo: Data("iroha:x25519:session-key".utf8),
                    outputByteCount: 32
                )
            }
            let saltInput = Data(("iroha-connect|salt|" + handoff.network.connectLabel).utf8) + handoff.sessionID
            let salt = try (saltInput as NSData).blake2b(32)
            let derive = { (purpose: String) in
                HKDF<SHA256>.deriveKey(inputKeyMaterial: secret, salt: salt, info: Data(purpose.utf8), outputByteCount: 32)
            }
            appKey = derive("iroha-connect|k_app")
            walletKey = derive("iroha-connect|k_wallet")
            sessionID = handoff.sessionID
        } catch {
            throw IrohaConnectError.cryptographyFailed
        }
    }

    func decryptAppCiphertext(
        _ ciphertext: Data,
        sequence: UInt64
    ) throws -> Data {
        guard ciphertext.count >= 16 else {
            throw IrohaConnectError.authenticationFailed
        }
        do {
            let nonce = try ChaChaPoly.Nonce(data: nonce(sequence: sequence))
            let sealed = try ChaChaPoly.SealedBox(
                nonce: nonce,
                ciphertext: ciphertext.dropLast(16),
                tag: ciphertext.suffix(16)
            )
            return try ChaChaPoly.open(
                sealed,
                using: appKey,
                authenticating: additionalAuthenticatedData(
                    direction: .appToWallet,
                    sequence: sequence
                )
            )
        } catch {
            throw IrohaConnectError.authenticationFailed
        }
    }

    func encryptWalletPlaintext(
        _ plaintext: Data,
        sequence: UInt64
    ) throws -> Data {
        do {
            let sealed = try ChaChaPoly.seal(
                plaintext,
                using: walletKey,
                nonce: ChaChaPoly.Nonce(data: nonce(sequence: sequence)),
                authenticating: additionalAuthenticatedData(
                    direction: .walletToApp,
                    sequence: sequence
                )
            )
            return sealed.ciphertext + sealed.tag
        } catch {
            throw IrohaConnectError.cryptographyFailed
        }
    }

    private func additionalAuthenticatedData(
        direction: IrohaConnectDirection,
        sequence: UInt64
    ) -> Data {
        Data("connect:v1".utf8) +
            sessionID +
            Data([UInt8(direction.rawValue)]) +
            littleEndian(sequence) +
            Data([1])
    }

    private func nonce(sequence: UInt64) -> Data {
        Data(repeating: 0, count: 4) + littleEndian(sequence)
    }

    private func littleEndian(_ value: UInt64) -> Data {
        var encoded = value.littleEndian
        return Data(bytes: &encoded, count: MemoryLayout<UInt64>.size)
    }
}

/// The ledger's data model fixes the key agreement, so a frame or a link cannot change it: X25519 on data model 4,
/// ML-KEM-768 on data model 5.
extension IrohaConnectNetwork {
    var appKeyBytes: Int { hasCommittedAccounts ? IrohaMLKEM768.publicKeyBytes : 32 }
    /// Added to the prefixes of the session ID and the key schedule.
    var connectLabel: String { hasCommittedAccounts ? "ml-kem-768|" : "" }

    /// An ML-KEM key must be the canonical encoding of its coefficients.
    func acceptsAppKey(_ key: Data) -> Bool {
        key.count == appKeyBytes && key.contains { $0 != 0 } && (!hasCommittedAccounts || IrohaMLKEM768.isValidPublicKey(key))
    }
}
