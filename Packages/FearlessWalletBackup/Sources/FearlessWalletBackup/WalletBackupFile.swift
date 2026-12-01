import CommonCrypto
import CryptoKit
import Foundation
import Security

public enum WalletBackupFileError: LocalizedError {
    case invalidFile, noRecoveryMethod, wrongCredential, incompleteWallet, weakPassphrase, keychain, tooManyKeys

    public var errorDescription: String? {
        switch self {
        case .invalidFile: return NSLocalizedString(
                "This file is damaged or uses an unsupported backup format.",
                comment: ""
            )
        case .noRecoveryMethod: return NSLocalizedString("Add a YubiKey or a backup passphrase first.", comment: "")
        case .wrongCredential: return NSLocalizedString(
                "This recovery method could not unlock the backup. Check the key or passphrase and try again.",
                comment: ""
            )
        case .incompleteWallet: return NSLocalizedString(
                "Fearless could not verify every account in this wallet. Keep your existing backups.",
                comment: ""
            )
        case .weakPassphrase: return NSLocalizedString(
                "Use a backup passphrase of at least 12 characters, and enter it twice.",
                comment: ""
            )
        case .keychain: return NSLocalizedString(
                "The backup passphrase could not be accessed in Keychain.",
                comment: ""
            )
        case .tooManyKeys: return NSLocalizedString(
                "This backup already has the maximum number of security keys.",
                comment: ""
            )
        }
    }
}

/// An independent file. Only the recipient descriptors, encrypted data key and ciphertext leave memory.
public struct WalletBackupFile: Sendable {
    private struct Envelope: Codable {
        let version: Int
        let salt: Data
        let recipients: [Recipient]
        let ciphertext: Data
    }

    public enum RecipientKind: String, Codable, Sendable { case yubikey, passphrase }

    public struct Recipient: Codable, Sendable {
        public let kind: RecipientKind
        public let credential: Data
        let wrappedKey: Data
    }

    public static let maxSize = 2 * 1024 * 1024
    public static let maxKeys = 16
    private static let domain = Data("Fearless Wallet backup v1".utf8)
    public let salt: Data
    public let recipients: [Recipient]
    let ciphertext: Data

    public var credentials: [Data] {
        recipients.filter { $0.kind == .yubikey }.map(\.credential)
    }

    public var hasPassphrase: Bool {
        recipients.contains { $0.kind == .passphrase }
    }

    public static func read(_ bytes: Data) throws -> Self {
        guard bytes.count <= maxSize,
              let file = try? JSONDecoder().decode(Envelope.self, from: bytes),
              file.version == 1, file.salt.count == 32,
              file.ciphertext.count > 28, (1 ... maxKeys + 1).contains(file.recipients.count),
              file.recipients.filter({ $0.kind == .yubikey }).count <= maxKeys,
              Set(file.recipients.map(\.credential)).count == file.recipients.count,
              file.recipients.allSatisfy({ recipient in
                  recipient.wrappedKey.count == 60 && (recipient.kind == .passphrase
                      ? recipient.credential.isEmpty : (1 ... 1023).contains(recipient.credential.count))
              }) else { throw WalletBackupFileError.invalidFile }
        return Self(salt: file.salt, recipients: file.recipients, ciphertext: file.ciphertext)
    }

    public func unlock(credential: Data, secret: Data) throws -> (payload: Data, draft: Draft) {
        guard secret.count == 32, let recipient = recipients.first(where: { $0.credential == credential }) else {
            throw WalletBackupFileError.wrongCredential
        }
        let context = Self.context(salt: salt, kind: recipient.kind, credential: credential)
        do {
            let rawKey = try AES.GCM.open(
                AES.GCM.SealedBox(combined: recipient.wrappedKey),
                using: Self.wrappingKey(secret: secret, context: context),
                authenticating: context
            )
            guard rawKey.count == 32 else { throw WalletBackupFileError.invalidFile }
            let key = SymmetricKey(data: rawKey)
            let payload = try AES.GCM.open(
                AES.GCM.SealedBox(combined: ciphertext),
                using: key,
                authenticating: Self.header(salt: salt, recipients: recipients)
            )
            return (payload, Draft(salt: salt, key: key, recipients: recipients))
        } catch { throw WalletBackupFileError.wrongCredential }
    }

    public static func passphraseSecret(_ passphrase: String, salt: Data) throws -> Data {
        // v1 fixes the KDF and its work factor. An untrusted file cannot request more work.
        let password = Array(passphrase.precomposedStringWithCanonicalMapping.utf8)
        guard !password.isEmpty, password.count <= 1024, salt.count == 32 else {
            throw WalletBackupFileError.wrongCredential
        }
        let kdfSalt = Array(domain + Data("/passphrase".utf8) + salt)
        var output = [UInt8](repeating: 0, count: 32)
        let status = password.withUnsafeBytes { pointer in
            CCKeyDerivationPBKDF(
                CCPBKDFAlgorithm(kCCPBKDF2),
                pointer.bindMemory(to: Int8.self).baseAddress,
                password.count,
                kdfSalt,
                kdfSalt.count,
                CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256),
                600_000,
                &output,
                32
            )
        }
        guard status == kCCSuccess else { throw WalletBackupFileError.invalidFile }
        return Data(output)
    }

    static func randomBytes() throws -> Data {
        var bytes = [UInt8](repeating: 0, count: 32)
        guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else {
            throw WalletBackupFileError.invalidFile
        }
        return Data(bytes)
    }

    /// Length-prefix variable fields so neither the order nor membership of the recipient list can change.
    private static func context(salt: Data, kind: RecipientKind, credential: Data) -> Data {
        var length = UInt16(credential.count).bigEndian
        return domain + salt + Data([kind == .yubikey ? 1 : 2]) + withUnsafeBytes(of: &length) { Data($0) } + credential
    }

    private static func header(salt: Data, recipients: [Recipient]) -> Data {
        recipients.reduce(into: domain + Data("/payload".utf8) + salt) { bytes, recipient in
            bytes.append(context(salt: salt, kind: recipient.kind, credential: recipient.credential))
            bytes.append(recipient.wrappedKey)
        }
    }

    private static func wrappingKey(secret: Data, context: Data) -> SymmetricKey {
        HKDF<SHA256>.deriveKey(inputKeyMaterial: SymmetricKey(data: secret), info: context, outputByteCount: 32)
    }

    public struct Draft: Sendable {
        public let salt: Data
        private let key: SymmetricKey
        public private(set) var recipients: [Recipient] = []

        public init() throws {
            key = SymmetricKey(size: .bits256)
            salt = try WalletBackupFile.randomBytes()
        }

        fileprivate init(salt: Data, key: SymmetricKey, recipients: [Recipient]) {
            self.salt = salt
            self.key = key
            self.recipients = recipients
        }

        public mutating func add(kind: RecipientKind, credential: Data, secret: Data) throws {
            guard secret.count == 32,
                  kind == .passphrase ? credential.isEmpty : (1 ... 1023).contains(credential.count),
                  !recipients.contains(where: { $0.credential == credential }) else {
                throw WalletBackupFileError.invalidFile
            }
            if kind == .yubikey, recipients.filter({ $0.kind == .yubikey }).count >= WalletBackupFile.maxKeys {
                throw WalletBackupFileError.tooManyKeys
            }
            let context = WalletBackupFile.context(salt: salt, kind: kind, credential: credential)
            let kek = WalletBackupFile.wrappingKey(secret: secret, context: context)
            let rawKey = key.withUnsafeBytes { Data($0) }
            let box = try AES.GCM.seal(rawKey, using: kek, authenticating: context)
            guard let wrapped = box.combined,
                  try AES.GCM.open(AES.GCM.SealedBox(combined: wrapped), using: kek, authenticating: context) == rawKey
            else {
                throw WalletBackupFileError.invalidFile
            }
            recipients.append(Recipient(kind: kind, credential: credential, wrappedKey: wrapped))
        }

        public func encode(payload: Data) throws -> Data {
            guard !recipients.isEmpty else { throw WalletBackupFileError.noRecoveryMethod }
            let header = WalletBackupFile.header(salt: salt, recipients: recipients)
            guard !payload.isEmpty, payload.count <= WalletBackupFile.maxSize / 2,
                  let ciphertext = try AES.GCM.seal(payload, using: key, authenticating: header).combined else {
                throw WalletBackupFileError.invalidFile
            }
            let bytes = try JSONEncoder().encode(Envelope(
                version: 1,
                salt: salt,
                recipients: recipients,
                ciphertext: ciphertext
            ))
            let file = try WalletBackupFile.read(bytes)
            guard try AES.GCM.open(
                AES.GCM.SealedBox(combined: file.ciphertext),
                using: key,
                authenticating: WalletBackupFile.header(salt: file.salt, recipients: file.recipients)
            ) == payload else {
                throw WalletBackupFileError.invalidFile
            }
            return bytes
        }
    }
}
