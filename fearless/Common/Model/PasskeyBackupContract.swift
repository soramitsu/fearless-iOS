import AuthenticationServices
import CloudKit
import CryptoKit
import Foundation

enum PasskeyBackupError: Error, Equatable {
    case unsupportedRelyingParty(String)
    case invalidChallengeLength(Int)
    case invalidUserIdLength(Int)
    case invalidUserName
    case invalidDisplayName
    case invalidStorageKey
    case invalidWalletId
    case invalidCreatedAtMillis
    case emptyEncryptedPayload
    case encryptedPayloadMetadataRequired
    case invalidEncryptedEnvelope
    case invalidBackupKeyLength(Int)
    case envelopeAuthenticationFailed
    case unavailableBackupKey
    case unsupportedSchemaVersion(Int)
    case unavailableCloudStorage
    case unavailableCloudKitAccount
    case invalidCloudKitRecordType(String)
    case missingCloudKitEncryptedPayload
    case invalidChallengeServiceURL(String)
    case invalidCeremonyId
    case challengeServiceHTTPStatus(Int)
    case emptyChallengeServiceResponse
    case malformedChallengeServiceResponse
    case invalidCredentialResponse
    case unexpectedCredentialType
    case ceremonyInProgress
    case ceremonyCancelled
    case invalidCompensationTimeout
    case invalidTransportConfiguration
    case invalidResponseSizeLimit
    case challengeServiceResponseTooLarge
    case registrationCompletionOutcomeUnknown
    case unavailableAuthorization
    case invalidAuthorizationToken
    case mismatchedChallengeStorageKey
    case mismatchedChallengeCredentialId
    case missingCloudBackup
    case cloudBackupReadbackMismatch
    case passkeyBackupDisabled
}

enum PasskeyBackupRegistrationCompensationFailureKind: Equatable {
    case revokeFailed
    case timedOut
}

struct PasskeyBackupRegistrationCompensationError: Error {
    let primaryError: Error
    let failureKind: PasskeyBackupRegistrationCompensationFailureKind
    let cleanupError: Error?
}

/// Associated data an envelope is sealed under; the reader supplies it again, never the ciphertext.
protocol PasskeyBackupEnvelopeBinding {
    func canonicalAdditionalAuthenticatedData() -> Data
}

/// FPBKAAD1 binding of the older single-file backup. It includes the Google account name.
struct PasskeyBackupEnvelopeMetadata: Equatable, PasskeyBackupEnvelopeBinding {
    let storageKey: String
    let walletId: String
    let accountName: String
    let createdAtMillis: Int64
    let schemaVersion: Int

    init(
        storageKey: String,
        walletId: String,
        accountName: String,
        createdAtMillis: Int64,
        schemaVersion: Int = PasskeyBackupContract.schemaVersion
    ) throws {
        self.storageKey = try PasskeyBackupContract.validateStorageKey(storageKey)
        self.walletId = try PasskeyBackupContract.validateWalletId(walletId)
        self.accountName = try PasskeyBackupContract.validateAccountName(accountName)
        self.createdAtMillis = try PasskeyBackupContract.validateCreatedAtMillis(createdAtMillis)
        guard schemaVersion == PasskeyBackupContract.schemaVersion else {
            throw PasskeyBackupError.unsupportedSchemaVersion(schemaVersion)
        }
        self.schemaVersion = schemaVersion
    }

    func canonicalAdditionalAuthenticatedData() -> Data {
        var data = Data("FPBKAAD1".utf8)
        data.appendBigEndian(UInt32(schemaVersion))
        data.appendBigEndian(UInt64(bitPattern: createdAtMillis))
        data.appendCanonicalUTF8(storageKey)
        data.appendCanonicalUTF8(walletId)
        data.appendCanonicalUTF8(accountName)
        return data
    }
}

/// FPBKGEN2 envelope binding, shared with Android. It names the wallet by storage key and wallet ID
/// and leaves out the Google account name, so no generation file has to carry the name for a reader
/// to rebuild it. The reader takes both values from its authenticated head, not from the file.
struct PasskeyBackupGenerationEnvelopeMetadata: Equatable, PasskeyBackupEnvelopeBinding,
    CustomStringConvertible, CustomDebugStringConvertible {
    let storageKey: String
    let walletId: String
    let createdAtMillis: Int64
    let schemaVersion: Int

    init(
        storageKey: String,
        walletId: String,
        createdAtMillis: Int64,
        schemaVersion: Int = PasskeyBackupContract.schemaVersion
    ) throws {
        // Canonical values only, as on Android: a reader never trims what it binds.
        guard try PasskeyBackupContract.validateStorageKey(storageKey) == storageKey else {
            throw PasskeyBackupError.invalidStorageKey
        }
        guard try PasskeyBackupContract.validateWalletId(walletId) == walletId else {
            throw PasskeyBackupError.invalidWalletId
        }
        self.storageKey = storageKey
        self.walletId = walletId
        self.createdAtMillis = try PasskeyBackupContract.validateCreatedAtMillis(createdAtMillis)
        guard schemaVersion == PasskeyBackupContract.schemaVersion else {
            throw PasskeyBackupError.unsupportedSchemaVersion(schemaVersion)
        }
        self.schemaVersion = schemaVersion
    }

    var description: String { "PasskeyBackupGenerationEnvelopeMetadata(<redacted>)" }
    var debugDescription: String { description }

    func canonicalAdditionalAuthenticatedData() -> Data {
        var data = Data("FPBKAAD2".utf8)
        data.appendBigEndian(UInt32(schemaVersion))
        data.appendBigEndian(UInt64(bitPattern: createdAtMillis))
        data.appendCanonicalUTF8(storageKey)
        data.appendCanonicalUTF8(walletId)
        return data
    }
}

protocol RecoverablePasskeyBackupKeyProvider {
    /// Returns exactly 32 recoverable bytes shared by the same wallet on every device.
    /// A device-local Keychain key is not a valid implementation of this contract.
    func backupKey(for metadata: PasskeyBackupEnvelopeMetadata) async throws -> Data
}

final class UnavailablePasskeyBackupKeyProvider: RecoverablePasskeyBackupKeyProvider {
    func backupKey(for _: PasskeyBackupEnvelopeMetadata) async throws -> Data {
        throw PasskeyBackupError.unavailableBackupKey
    }
}

protocol PasskeyBackupEnvelopeCryptography {
    /// Implementations must emit and consume PasskeyBackupEnvelopeV1Format envelopes.
    func encrypt(
        _ plaintext: Data,
        metadata: any PasskeyBackupEnvelopeBinding,
        key: Data
    ) throws -> Data

    func decrypt(
        _ envelope: Data,
        metadata: any PasskeyBackupEnvelopeBinding,
        key: Data
    ) throws -> Data

    func validateCanonicalEnvelope(_ envelope: Data) throws
}

enum PasskeyBackupEnvelopeV1Format {
    fileprivate static let magic = Data("FPBKAEAD".utf8)
    fileprivate static let version: UInt8 = 1
    fileprivate static let algorithmAES256GCM: UInt8 = 1
    fileprivate static let keyBytes = 32
    fileprivate static let nonceBytes = 12
    fileprivate static let tagBytes = 16
    fileprivate static let headerBytes = 16
    fileprivate static let maxEnvelopeBytes = 256 * 1024
    fileprivate static let maxPlaintextBytes = maxEnvelopeBytes - headerBytes - nonceBytes - tagBytes
    fileprivate static let minEnvelopeBytes = headerBytes + nonceBytes + tagBytes + 1

    static func validateCanonicalEnvelope(_ envelope: Data) throws {
        _ = try parse(envelope)
    }

    fileprivate static func parse(_ envelope: Data) throws -> ParsedEnvelope {
        guard (minEnvelopeBytes ... maxEnvelopeBytes).contains(envelope.count),
              envelope.prefix(magic.count) == magic,
              envelope[8] == version,
              envelope[9] == algorithmAES256GCM,
              envelope[10] == UInt8(nonceBytes),
              envelope[11] == UInt8(tagBytes) else {
            throw PasskeyBackupError.invalidEncryptedEnvelope
        }
        let ciphertextLength = Int(
            UInt32(envelope[12]) << 24 |
                UInt32(envelope[13]) << 16 |
                UInt32(envelope[14]) << 8 |
                UInt32(envelope[15])
        )
        guard (1 ... maxPlaintextBytes).contains(ciphertextLength),
              envelope.count == headerBytes + nonceBytes + ciphertextLength + tagBytes else {
            throw PasskeyBackupError.invalidEncryptedEnvelope
        }
        let nonceStart = headerBytes
        let ciphertextStart = nonceStart + nonceBytes
        let tagStart = ciphertextStart + ciphertextLength
        return ParsedEnvelope(
            nonce: envelope.subdata(in: nonceStart ..< ciphertextStart),
            ciphertext: envelope.subdata(in: ciphertextStart ..< tagStart),
            tag: envelope.subdata(in: tagStart ..< envelope.count)
        )
    }

    fileprivate struct ParsedEnvelope {
        let nonce: Data
        let ciphertext: Data
        let tag: Data
    }
}

struct AESGCMPasskeyBackupEnvelopeCryptography: PasskeyBackupEnvelopeCryptography {
    func encrypt(
        _ plaintext: Data,
        metadata: any PasskeyBackupEnvelopeBinding,
        key: Data
    ) throws -> Data {
        guard !plaintext.isEmpty,
              plaintext.count <= PasskeyBackupEnvelopeV1Format.maxPlaintextBytes else {
            throw PasskeyBackupError.invalidEncryptedEnvelope
        }
        let symmetricKey = try validatedKey(key)
        let sealed = try AES.GCM.seal(
            plaintext,
            using: symmetricKey,
            authenticating: metadata.canonicalAdditionalAuthenticatedData()
        )
        let nonce = Data(sealed.nonce)
        guard nonce.count == PasskeyBackupEnvelopeV1Format.nonceBytes,
              sealed.tag.count == PasskeyBackupEnvelopeV1Format.tagBytes,
              sealed.ciphertext.count == plaintext.count else {
            throw PasskeyBackupError.invalidEncryptedEnvelope
        }

        var envelope = PasskeyBackupEnvelopeV1Format.magic
        envelope.append(PasskeyBackupEnvelopeV1Format.version)
        envelope.append(PasskeyBackupEnvelopeV1Format.algorithmAES256GCM)
        envelope.append(UInt8(PasskeyBackupEnvelopeV1Format.nonceBytes))
        envelope.append(UInt8(PasskeyBackupEnvelopeV1Format.tagBytes))
        envelope.appendBigEndian(UInt32(sealed.ciphertext.count))
        envelope.append(nonce)
        envelope.append(sealed.ciphertext)
        envelope.append(sealed.tag)
        try validateCanonicalEnvelope(envelope)
        return envelope
    }

    func decrypt(
        _ envelope: Data,
        metadata: any PasskeyBackupEnvelopeBinding,
        key: Data
    ) throws -> Data {
        let parsed = try PasskeyBackupEnvelopeV1Format.parse(envelope)
        let symmetricKey = try validatedKey(key)
        let sealedBox: AES.GCM.SealedBox
        do {
            sealedBox = try AES.GCM.SealedBox(
                nonce: AES.GCM.Nonce(data: parsed.nonce),
                ciphertext: parsed.ciphertext,
                tag: parsed.tag
            )
            let plaintext = try AES.GCM.open(
                sealedBox,
                using: symmetricKey,
                authenticating: metadata.canonicalAdditionalAuthenticatedData()
            )
            guard !plaintext.isEmpty,
                  plaintext.count <= PasskeyBackupEnvelopeV1Format.maxPlaintextBytes else {
                throw PasskeyBackupError.envelopeAuthenticationFailed
            }
            return plaintext
        } catch let error as PasskeyBackupError {
            throw error
        } catch {
            throw PasskeyBackupError.envelopeAuthenticationFailed
        }
    }

    func validateCanonicalEnvelope(_ envelope: Data) throws {
        try PasskeyBackupEnvelopeV1Format.validateCanonicalEnvelope(envelope)
    }

    private func validatedKey(_ key: Data) throws -> SymmetricKey {
        guard key.count == PasskeyBackupEnvelopeV1Format.keyBytes else {
            throw PasskeyBackupError.invalidBackupKeyLength(key.count)
        }
        return SymmetricKey(data: key)
    }
}

private extension Data {
    mutating func appendBigEndian(_ value: UInt32) {
        append(UInt8((value >> 24) & 0xFF))
        append(UInt8((value >> 16) & 0xFF))
        append(UInt8((value >> 8) & 0xFF))
        append(UInt8(value & 0xFF))
    }

    mutating func appendBigEndian(_ value: UInt64) {
        for shift in stride(from: 56, through: 0, by: -8) {
            append(UInt8((value >> UInt64(shift)) & 0xFF))
        }
    }

    mutating func appendCanonicalUTF8(_ value: String) {
        let encoded = Data(value.utf8)
        appendBigEndian(UInt32(encoded.count))
        append(encoded)
    }
}

enum PasskeyBackupContract {
    static let passkeyRelyingPartyId = "fearlesswallet.io"
    static let schemaVersion = 1

    static func validateRelyingPartyId(_ relyingPartyId: String = passkeyRelyingPartyId) throws {
        guard relyingPartyId == passkeyRelyingPartyId else {
            throw PasskeyBackupError.unsupportedRelyingParty(relyingPartyId)
        }
    }

    static func validateChallenge(_ challenge: Data) throws {
        guard (16 ... 1024).contains(challenge.count) else {
            throw PasskeyBackupError.invalidChallengeLength(challenge.count)
        }
    }

    static func validateUserId(_ userId: Data) throws {
        guard userId.count == 32 else {
            throw PasskeyBackupError.invalidUserIdLength(userId.count)
        }
    }

    static func validateAccountName(_ accountName: String) throws -> String {
        let normalized = accountName.trimmingCharacters(in: .whitespacesAndNewlines)

        guard !normalized.isEmpty else {
            throw PasskeyBackupError.invalidUserName
        }

        guard normalized.count <= 320 else {
            throw PasskeyBackupError.invalidUserName
        }

        guard normalized.rangeOfCharacter(from: .whitespacesAndNewlines) == nil,
              normalized.rangeOfCharacter(from: .controlCharacters) == nil,
              normalized.filter({ $0 == "@" }).count == 1,
              !normalized.hasPrefix("@"),
              !normalized.hasSuffix("@") else {
            throw PasskeyBackupError.invalidUserName
        }

        return normalized
    }

    static func validateMatchingAccountName(
        expected: String,
        actual: String
    ) throws -> String {
        let normalizedExpected = try validateAccountName(expected)
        let normalizedActual = try validateAccountName(actual)

        guard normalizedActual.caseInsensitiveCompare(normalizedExpected) == .orderedSame else {
            throw PasskeyBackupError.invalidUserName
        }

        return normalizedExpected
    }

    static func validateStorageKey(_ storageKey: String) throws -> String {
        let normalized = storageKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let pattern = #"^[A-Za-z0-9._:-]{8,128}$"#
        let range = NSRange(normalized.startIndex ..< normalized.endIndex, in: normalized)
        let regex = try NSRegularExpression(pattern: pattern)

        guard regex.firstMatch(in: normalized, range: range) != nil else {
            throw PasskeyBackupError.invalidStorageKey
        }

        return normalized
    }

    static func validateWalletId(_ walletId: String) throws -> String {
        let normalized = walletId.trimmingCharacters(in: .whitespacesAndNewlines)
        let pattern = #"^[A-Za-z0-9._:-]{8,128}$"#
        let range = NSRange(normalized.startIndex ..< normalized.endIndex, in: normalized)
        let regex = try NSRegularExpression(pattern: pattern)

        guard regex.firstMatch(in: normalized, range: range) != nil else {
            throw PasskeyBackupError.invalidWalletId
        }

        return normalized
    }

    static func validateCreatedAtMillis(_ createdAtMillis: Int64) throws -> Int64 {
        guard createdAtMillis > 0,
              createdAtMillis <= 4_102_444_800_000 else {
            throw PasskeyBackupError.invalidCreatedAtMillis
        }

        return createdAtMillis
    }

    static func validateCeremonyId(_ ceremonyId: String) throws -> String {
        let normalized = ceremonyId.trimmingCharacters(in: .whitespacesAndNewlines)
        let pattern = #"^[A-Za-z0-9._:-]{8,128}$"#
        let range = NSRange(normalized.startIndex ..< normalized.endIndex, in: normalized)
        let regex = try NSRegularExpression(pattern: pattern)

        guard regex.firstMatch(in: normalized, range: range) != nil else {
            throw PasskeyBackupError.invalidCeremonyId
        }

        return normalized
    }

    static func validateCredentialId(_ credentialId: String) throws -> String {
        guard (1 ... 512).contains(credentialId.count),
              let decoded = try? decodeBase64URL(credentialId),
              !decoded.isEmpty else {
            throw PasskeyBackupError.invalidCredentialResponse
        }
        return credentialId
    }

    static func decodeBase64URL(_ value: String) throws -> Data {
        guard !value.isEmpty,
              value.range(of: #"\A[A-Za-z0-9_-]+\z"#, options: .regularExpression) != nil,
              value.count % 4 != 1 else {
            throw PasskeyBackupError.malformedChallengeServiceResponse
        }

        var base64 = value
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")

        switch base64.count % 4 {
        case 0:
            break
        case 2:
            base64.append("==")
        case 3:
            base64.append("=")
        default:
            throw PasskeyBackupError.malformedChallengeServiceResponse
        }

        guard let data = Data(base64Encoded: base64),
              data.base64EncodedString()
              .replacingOccurrences(of: "+", with: "-")
              .replacingOccurrences(of: "/", with: "_")
              .replacingOccurrences(of: "=", with: "") == value else {
            throw PasskeyBackupError.malformedChallengeServiceResponse
        }

        return data
    }
}

enum PasskeyCredentialResponseSerializer {
    private static let maxCredentialIdEncodedLength = 512
    private static let maxClientDataEncodedLength = 8192
    private static let maxCredentialBlobEncodedLength = 32768

    static func registrationJSON(
        credentialID: Data,
        clientDataJSON: Data,
        attestationObject: Data,
        authenticatorData: Data? = nil
    ) throws -> String {
        var response: [String: Any] = [
            "clientDataJSON": try encodeRequired(
                clientDataJSON,
                maxEncodedLength: maxClientDataEncodedLength
            ),
            "attestationObject": try encodeRequired(attestationObject)
        ]

        if let authenticatorData {
            response["authenticatorData"] = try encodeRequired(authenticatorData)
        }

        return try credentialJSON(
            credentialID: credentialID,
            response: response
        )
    }

    static func assertionJSON(
        credentialID: Data,
        clientDataJSON: Data,
        authenticatorData: Data,
        signature: Data,
        userHandle: Data
    ) throws -> String {
        try assertionJSON(
            credentialID: credentialID, clientDataJSON: clientDataJSON,
            authenticatorData: authenticatorData, signature: signature,
            userHandle: userHandle, allowNullUserHandle: false
        )
    }

    /// WebAuthn permits a null handle only when the server challenge names an exact credential.
    static func credentialDirectedAssertionJSON(
        credentialID: Data,
        allowedCredentialID: Data,
        clientDataJSON: Data,
        authenticatorData: Data,
        signature: Data,
        userHandle: Data?
    ) throws -> String {
        guard credentialID == allowedCredentialID else {
            throw PasskeyBackupError.invalidCredentialResponse
        }
        return try assertionJSON(
            credentialID: credentialID, clientDataJSON: clientDataJSON,
            authenticatorData: authenticatorData, signature: signature,
            userHandle: userHandle, allowNullUserHandle: true
        )
    }

    private static func assertionJSON(
        credentialID: Data,
        clientDataJSON: Data,
        authenticatorData: Data,
        signature: Data,
        userHandle: Data?,
        allowNullUserHandle: Bool
    ) throws -> String {
        let encodedHandle: Any
        if let userHandle {
            do {
                try PasskeyBackupContract.validateUserId(userHandle)
                encodedHandle = try encodeRequired(userHandle)
            } catch {
                throw PasskeyBackupError.invalidCredentialResponse
            }
        } else if allowNullUserHandle {
            encodedHandle = NSNull()
        } else {
            throw PasskeyBackupError.invalidCredentialResponse
        }

        let response: [String: Any] = [
            "clientDataJSON": try encodeRequired(
                clientDataJSON,
                maxEncodedLength: maxClientDataEncodedLength
            ),
            "authenticatorData": try encodeRequired(authenticatorData),
            "signature": try encodeRequired(signature),
            "userHandle": encodedHandle
        ]

        return try credentialJSON(
            credentialID: credentialID,
            response: response
        )
    }

    @available(iOS 15.0, macOS 12.0, *)
    static func registrationJSON(
        for credential: ASAuthorizationPlatformPublicKeyCredentialRegistration
    ) throws -> String {
        guard let attestationObject = credential.rawAttestationObject else {
            throw PasskeyBackupError.invalidCredentialResponse
        }

        return try registrationJSON(
            credentialID: credential.credentialID,
            clientDataJSON: credential.rawClientDataJSON,
            attestationObject: attestationObject
        )
    }

    @available(iOS 15.0, macOS 12.0, *)
    static func assertionJSON(
        for credential: ASAuthorizationPlatformPublicKeyCredentialAssertion
    ) throws -> String {
        try assertionJSON(
            credentialID: credential.credentialID,
            clientDataJSON: credential.rawClientDataJSON,
            authenticatorData: credential.rawAuthenticatorData,
            signature: credential.signature,
            userHandle: credential.userID
        )
    }

    private static func credentialJSON(
        credentialID: Data,
        response: [String: Any]
    ) throws -> String {
        let encodedCredentialID = try encodeRequired(
            credentialID,
            maxEncodedLength: maxCredentialIdEncodedLength
        )
        let credential: [String: Any] = [
            "id": encodedCredentialID,
            "rawId": encodedCredentialID,
            "response": response,
            "type": "public-key",
            "clientExtensionResults": [String: Any](),
            "authenticatorAttachment": "platform"
        ]

        guard JSONSerialization.isValidJSONObject(credential),
              let json = try? JSONSerialization.data(
                  withJSONObject: credential,
                  options: [.sortedKeys]
              ),
              let serialized = String(data: json, encoding: .utf8) else {
            throw PasskeyBackupError.invalidCredentialResponse
        }

        return serialized
    }

    private static func encodeRequired(
        _ data: Data,
        maxEncodedLength: Int = maxCredentialBlobEncodedLength
    ) throws -> String {
        guard !data.isEmpty else {
            throw PasskeyBackupError.invalidCredentialResponse
        }

        let encoded = data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")

        guard encoded.count <= maxEncodedLength else {
            throw PasskeyBackupError.invalidCredentialResponse
        }

        return encoded
    }
}

enum PasskeyBackupReleaseConfig {
    static let challengeServiceBaseURL = URL(string: "https://backup.fearlesswallet.io")!
    static let isPasskeyBackupEnabled = false
    static let passkeyBackupEnabled = isPasskeyBackupEnabled

    static func validateEnabled(_ isEnabled: Bool = isPasskeyBackupEnabled) throws {
        guard isEnabled else {
            throw PasskeyBackupError.passkeyBackupDisabled
        }
    }
}
