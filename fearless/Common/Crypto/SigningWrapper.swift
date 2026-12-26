import Foundation
import IrohaCrypto
import SoraKeystore
import SSFCrypto
import SSFUtils
import SSFModels

final class SigningWrapper: SigningWrapperProtocol {
    let keystore: KeystoreProtocol
    let metaId: String
    let accountId: AccountId?
    let isEthereumBased: Bool
    let cryptoType: CryptoType
    let publicKeyData: Data
    let mutationAuthorization: MutationOperationAuthorization?

    init(
        keystore: KeystoreProtocol,
        metaId: String,
        accountResponse: ChainAccountResponse,
        mutationAuthorization: MutationOperationAuthorization? = nil
    ) {
        self.mutationAuthorization = mutationAuthorization
        self.keystore = keystore
        self.metaId = metaId
        accountId = accountResponse.isChainAccount ? accountResponse.accountId : nil
        isEthereumBased = accountResponse.isEthereumBased
        cryptoType = accountResponse.cryptoType
        publicKeyData = accountResponse.publicKey
    }

    func sign(_ originalData: Data) throws -> IRSignatureProtocol {
        let tag: String = isEthereumBased ?
            KeystoreTagV2.ethereumSecretKeyTagForMetaId(metaId, accountId: accountId) :
            KeystoreTagV2.substrateSecretKeyTagForMetaId(metaId, accountId: accountId)

        let secretKey: Data
        if let mutationAuthorization {
            secretKey = try mutationAuthorization.withKeyAccess { try keystore.fetchKey(for: tag) }
        } else {
            secretKey = try keystore.fetchKey(for: tag)
        }

        if isEthereumBased {
            return try signEthereumEcdsa(
                originalData,
                secretKey: secretKey
            )
        }

        switch cryptoType {
        case .sr25519:
            return try signSr25519(
                originalData,
                secretKeyData: secretKey,
                publicKeyData: publicKeyData
            )
        case .ed25519:
            return try signEd25519(
                originalData,
                secretKey: secretKey
            )
        case .ecdsa:
            return try signEcdsa(
                originalData,
                secretKey: secretKey
            )
        }
    }
}

/// Proves that a secret key is the key of an account. A Substrate key signs a local, domain-separated
/// message the way `SigningWrapper` signs for that account, and the account's public key verifies the
/// signature; an Ethereum key must give the account's address. A keystore file names its public key
/// next to its secret, and nothing in the file binds the two, so neither an import nor an export may
/// pair them without this proof. Nothing leaves the process.
enum AccountKeyProof {
    private final class Signer: SigningWrapperProtocol {
        private let secretKey: Data
        private let publicKey: Data
        private let cryptoType: CryptoType

        init(secretKey: Data, publicKey: Data, cryptoType: CryptoType) {
            self.secretKey = secretKey
            self.publicKey = publicKey
            self.cryptoType = cryptoType
        }

        func sign(_ originalData: Data) throws -> IRSignatureProtocol {
            switch cryptoType {
            case .sr25519:
                return try signSr25519(originalData, secretKeyData: secretKey, publicKeyData: publicKey)
            case .ed25519:
                return try signEd25519(originalData, secretKey: secretKey)
            case .ecdsa:
                return try signEcdsa(originalData, secretKey: secretKey)
            }
        }
    }

    static func holds(secretKey: Data, publicKey: Data, cryptoType: CryptoType, ethereumBased: Bool) -> Bool {
        do {
            guard !ethereumBased else {
                // Addresses, so a compressed and an uncompressed form of one key are equal.
                let derived = try SECKeyFactory().derive(fromPrivateKey: SECPrivateKey(rawData: secretKey)).publicKey()
                return try derived.rawData().ethereumAddressFromPublicKey() == publicKey.ethereumAddressFromPublicKey()
            }
            let message = Data("FEARLESS-ACCOUNT-KEY-PROOF-v1".utf8) + publicKey
            let signature = try Signer(secretKey: secretKey, publicKey: publicKey, cryptoType: cryptoType).sign(message)
            return try verify(
                signature, message: message, publicKey: publicKey, cryptoType: cryptoType, ethereumBased: false
            )
        } catch {
            return false
        }
    }

    static func verify(
        _ signature: IRSignatureProtocol,
        message: Data,
        publicKey: Data,
        cryptoType: CryptoType,
        ethereumBased: Bool
    ) throws -> Bool {
        if ethereumBased {
            return try SECSignatureVerifier().verify(
                signature, forOriginalData: message.keccak256(),
                usingPublicKey: SECPublicKey(rawData: publicKey)
            )
        }
        switch cryptoType {
        case .sr25519:
            return try SNSignatureVerifier().verify(
                SNSignature(rawData: signature.rawData()),
                forOriginalData: message,
                using: SNPublicKey(rawData: publicKey)
            )
        case .ed25519:
            return try EDSignatureVerifier().verify(
                signature, forOriginalData: message,
                usingPublicKey: EDPublicKey(rawData: publicKey)
            )
        case .ecdsa:
            return try SECSignatureVerifier().verify(
                signature, forOriginalData: message.blake2b32(),
                usingPublicKey: SECPublicKey(rawData: publicKey)
            )
        }
    }
}
