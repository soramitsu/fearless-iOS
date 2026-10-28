import AuthenticationServices
import CloudKit
import CryptoKit
import Foundation

struct PasskeyBackupRegistrationChallenge: Equatable {
    let registrationId: String
    let challenge: Data
    let userId: Data
    let userName: String
    let displayName: String
    let storageKey: String
    let schemaVersion: Int

    init(
        registrationId: String,
        challenge: Data,
        userId: Data,
        userName: String,
        displayName: String,
        storageKey: String,
        schemaVersion: Int = PasskeyBackupContract.schemaVersion
    ) throws {
        self.registrationId = try PasskeyBackupContract.validateCeremonyId(registrationId)
        try PasskeyBackupContract.validateChallenge(challenge)
        try PasskeyBackupContract.validateUserId(userId)

        let normalizedDisplayName = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalizedDisplayName.isEmpty, normalizedDisplayName.count <= 128 else {
            throw PasskeyBackupError.invalidDisplayName
        }

        guard schemaVersion == PasskeyBackupContract.schemaVersion else {
            throw PasskeyBackupError.unsupportedSchemaVersion(schemaVersion)
        }

        self.challenge = challenge
        self.userId = userId
        self.userName = try PasskeyBackupContract.validateAccountName(userName)
        self.displayName = normalizedDisplayName
        self.storageKey = try PasskeyBackupContract.validateStorageKey(storageKey)
        self.schemaVersion = schemaVersion
    }
}

struct PasskeyBackupAssertionChallenge: Equatable {
    let assertionId: String
    let challenge: Data
    let storageKey: String
    let credentialId: String?
    let schemaVersion: Int

    init(
        assertionId: String,
        challenge: Data,
        storageKey: String,
        credentialId: String? = nil,
        schemaVersion: Int = PasskeyBackupContract.schemaVersion
    ) throws {
        self.assertionId = try PasskeyBackupContract.validateCeremonyId(assertionId)
        try PasskeyBackupContract.validateChallenge(challenge)

        guard schemaVersion == PasskeyBackupContract.schemaVersion else {
            throw PasskeyBackupError.unsupportedSchemaVersion(schemaVersion)
        }

        self.challenge = challenge
        self.storageKey = try PasskeyBackupContract.validateStorageKey(storageKey)
        self.credentialId = try credentialId.map(PasskeyBackupContract.validateCredentialId)
        self.schemaVersion = schemaVersion
    }
}

struct PasskeyBackupChallengeResult: Equatable {
    let storageKey: String
    let schemaVersion: Int

    init(
        storageKey: String,
        schemaVersion: Int = PasskeyBackupContract.schemaVersion
    ) throws {
        guard schemaVersion == PasskeyBackupContract.schemaVersion else {
            throw PasskeyBackupError.unsupportedSchemaVersion(schemaVersion)
        }

        self.storageKey = try PasskeyBackupContract.validateStorageKey(storageKey)
        self.schemaVersion = schemaVersion
    }
}

struct PasskeyBackupCredentialSummary: Equatable {
    let id: String
    let aaguid: String
    let registrationPlatform: String
    let deviceType: String
    let backedUp: Bool
    let transports: [String]?

    init(
        id: String,
        aaguid: String,
        registrationPlatform: String,
        deviceType: String,
        backedUp: Bool,
        transports: [String]? = nil
    ) throws {
        self.id = try PasskeyBackupContract.validateCredentialId(id)
        guard aaguid.range(
                  of: #"\A[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\z"#,
                  options: .regularExpression
              ) != nil,
              ["android", "ios"].contains(registrationPlatform),
              ["singleDevice", "multiDevice"].contains(deviceType),
              deviceType != "singleDevice" || !backedUp else {
            throw PasskeyBackupError.malformedChallengeServiceResponse
        }
        if let transports {
            let supported = Set(["ble", "cable", "hybrid", "internal", "nfc", "smart-card", "usb"])
            guard transports.count <= supported.count,
                  Set(transports).count == transports.count,
                  transports.allSatisfy(supported.contains) else {
                throw PasskeyBackupError.malformedChallengeServiceResponse
            }
        }
        self.aaguid = aaguid
        self.registrationPlatform = registrationPlatform
        self.deviceType = deviceType
        self.backedUp = backedUp
        self.transports = transports
    }
}

struct PasskeyBackupCredentialListResult: Equatable {
    let storageKey: String
    let credentials: [PasskeyBackupCredentialSummary]
    let schemaVersion: Int

    init(
        storageKey: String,
        credentials: [PasskeyBackupCredentialSummary],
        schemaVersion: Int = PasskeyBackupContract.schemaVersion
    ) throws {
        self.storageKey = try PasskeyBackupContract.validateStorageKey(storageKey)
        guard credentials.count <= 32,
              Set(credentials.map(\.id)).count == credentials.count,
              schemaVersion == PasskeyBackupContract.schemaVersion else {
            throw PasskeyBackupError.malformedChallengeServiceResponse
        }
        self.credentials = credentials
        self.schemaVersion = schemaVersion
    }
}

struct PasskeyBackupCredentialRevokeResult: Equatable {
    let storageKey: String
    let credentialId: String?
    let remainingCredentials: Int
    let schemaVersion: Int

    init(
        storageKey: String,
        credentialId: String?,
        remainingCredentials: Int,
        schemaVersion: Int = PasskeyBackupContract.schemaVersion
    ) throws {
        self.storageKey = try PasskeyBackupContract.validateStorageKey(storageKey)
        self.credentialId = try credentialId.map(PasskeyBackupContract.validateCredentialId)
        guard (0 ... 32).contains(remainingCredentials),
              schemaVersion == PasskeyBackupContract.schemaVersion else {
            throw PasskeyBackupError.malformedChallengeServiceResponse
        }
        self.remainingCredentials = remainingCredentials
        self.schemaVersion = schemaVersion
    }
}

protocol PasskeyBackupChallengeService {
    func registrationChallenge(
        walletId: String,
        accountName: String,
        displayName: String
    ) async throws -> PasskeyBackupRegistrationChallenge

    func completeRegistration(
        registrationId: String,
        credentialResponseJSON: String
    ) async throws -> PasskeyBackupChallengeResult

    func assertionChallenge(storageKey: String) async throws -> PasskeyBackupAssertionChallenge

    func assertionChallenge(storageKey: String, credentialId: String) async throws -> PasskeyBackupAssertionChallenge

    func completeAssertion(
        assertionId: String,
        credentialResponseJSON: String
    ) async throws -> PasskeyBackupChallengeResult

    func listCredentials(storageKey: String) async throws -> PasskeyBackupCredentialListResult

    func revokeCredential(
        storageKey: String,
        credentialId: String
    ) async throws -> PasskeyBackupCredentialRevokeResult

    func revokeIncompleteRegistrationCredential(
        storageKey: String,
        credentialId: String
    ) async throws -> PasskeyBackupCredentialRevokeResult

    func revokeAllCredentials(storageKey: String) async throws -> PasskeyBackupCredentialRevokeResult
}

extension PasskeyBackupChallengeService {
    func assertionChallenge(storageKey _: String, credentialId _: String) async throws -> PasskeyBackupAssertionChallenge {
        throw PasskeyBackupError.unavailableAuthorization
    }

    func listCredentials(storageKey _: String) async throws -> PasskeyBackupCredentialListResult {
        throw PasskeyBackupError.unavailableAuthorization
    }

    func revokeCredential(
        storageKey _: String,
        credentialId _: String
    ) async throws -> PasskeyBackupCredentialRevokeResult {
        throw PasskeyBackupError.unavailableAuthorization
    }

    func revokeIncompleteRegistrationCredential(
        storageKey _: String,
        credentialId _: String
    ) async throws -> PasskeyBackupCredentialRevokeResult {
        throw PasskeyBackupError.unavailableAuthorization
    }

    func revokeAllCredentials(storageKey _: String) async throws -> PasskeyBackupCredentialRevokeResult {
        throw PasskeyBackupError.unavailableAuthorization
    }
}

struct PasskeyBackupAuthorizationRequest: Equatable {
    static let registrationChallengePath = "/api/passkey-backup/v1/registration/challenge"
    static let registrationCompletePath = "/api/passkey-backup/v1/registration/complete"
    static let assertionChallengePath = "/api/passkey-backup/v1/assertion/challenge"
    static let assertionCompletePath = "/api/passkey-backup/v1/assertion/complete"
    static let credentialsListPath = "/api/passkey-backup/v1/credentials/list"
    static let credentialsRevokePath = "/api/passkey-backup/v1/credentials/revoke"
    static let credentialsRevokeAllPath = "/api/passkey-backup/v1/credentials/revoke-all"

    private static let allowedPaths: Set<String> = [
        registrationChallengePath,
        registrationCompletePath,
        assertionChallengePath,
        assertionCompletePath,
        credentialsListPath,
        credentialsRevokePath,
        credentialsRevokeAllPath
    ]

    let method: String
    let path: String
    let bodySha256: String

    init(method: String, path: String, bodySha256: String) throws {
        guard method == "POST",
              Self.allowedPaths.contains(path),
              Self.isCanonicalSHA256(bodySha256) else {
            throw PasskeyBackupError.invalidAuthorizationToken
        }

        self.method = method
        self.path = path
        self.bodySha256 = bodySha256
    }

    private static func isCanonicalSHA256(_ value: String) -> Bool {
        guard let decoded = try? PasskeyBackupContract.decodeBase64URL(value),
              decoded.count == 32 else {
            return false
        }

        return true
    }
}

protocol PasskeyBackupAuthorizationProvider {
    /// Returns a one-time opaque grant for the exact request body. The issuer's
    /// subject must represent stable Fearless wallet ownership, not a raw
    /// Google, Apple, or device account identifier.
    func authorizationToken(for request: PasskeyBackupAuthorizationRequest) async throws -> String
}

final class UnavailableBackupAuthorizationProvider: PasskeyBackupAuthorizationProvider {
    func authorizationToken(for _: PasskeyBackupAuthorizationRequest) async throws -> String {
        throw PasskeyBackupError.unavailableAuthorization
    }
}

struct PasskeyBackupHTTPRequest: Equatable {
    let method: String
    let url: URL
    let headers: [String: String]
    let body: Data?

    init(
        method: String,
        url: URL,
        headers: [String: String] = [:],
        body: Data? = nil
    ) {
        self.method = method
        self.url = url
        self.headers = headers
        self.body = body
    }
}

struct PasskeyBackupHTTPResponse: Equatable {
    let statusCode: Int
    let body: Data

    init(statusCode: Int, body: Data = Data()) {
        self.statusCode = statusCode
        self.body = body
    }
}

protocol PasskeyBackupHTTPTransport {
    func execute(_ request: PasskeyBackupHTTPRequest) async throws -> PasskeyBackupHTTPResponse
}

enum PasskeyBackupHTTPTransportPolicy {
    static let requestTimeout: TimeInterval = 15
    static let resourceTimeout: TimeInterval = 30
    static let maximumResponseBytes = 256 * 1024
    static let followsRedirects = false
}
