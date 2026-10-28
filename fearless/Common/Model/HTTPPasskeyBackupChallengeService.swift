import AuthenticationServices
import CloudKit
import CryptoKit
import Foundation

final class HTTPPasskeyBackupChallengeService: PasskeyBackupChallengeService {
    private static let expectedResponseKeysByPath: [String: Set<String>] = [
        PasskeyBackupAuthorizationRequest.registrationChallengePath: [
            "registrationId", "challenge", "userId", "userName", "displayName",
            "storageKey", "rpId", "schemaVersion"
        ],
        PasskeyBackupAuthorizationRequest.registrationCompletePath: [
            "storageKey", "rpId", "schemaVersion"
        ],
        PasskeyBackupAuthorizationRequest.assertionChallengePath: [
            "assertionId", "challenge", "storageKey", "rpId", "schemaVersion"
        ],
        PasskeyBackupAuthorizationRequest.assertionCompletePath: [
            "storageKey", "rpId", "schemaVersion"
        ],
        PasskeyBackupAuthorizationRequest.credentialsListPath: [
            "storageKey", "credentials", "rpId", "schemaVersion"
        ],
        PasskeyBackupAuthorizationRequest.credentialsRevokePath: [
            "storageKey", "credentialId", "remainingCredentials", "rpId", "schemaVersion"
        ],
        PasskeyBackupAuthorizationRequest.credentialsRevokeAllPath: [
            "storageKey", "remainingCredentials", "rpId", "schemaVersion"
        ]
    ]

    private let baseURL: URL
    private let transport: PasskeyBackupHTTPTransport
    private let authorizationProvider: PasskeyBackupAuthorizationProvider

    convenience init(
        baseURL: String,
        transport: PasskeyBackupHTTPTransport,
        authorizationProvider: PasskeyBackupAuthorizationProvider =
            UnavailableBackupAuthorizationProvider()
    ) throws {
        let normalized = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard normalized == baseURL, let url = URL(string: normalized) else {
            throw PasskeyBackupError.invalidChallengeServiceURL(baseURL)
        }

        try self.init(
            baseURL: url,
            transport: transport,
            authorizationProvider: authorizationProvider
        )
    }

    init(
        baseURL: URL,
        transport: PasskeyBackupHTTPTransport,
        authorizationProvider: PasskeyBackupAuthorizationProvider =
            UnavailableBackupAuthorizationProvider()
    ) throws {
        self.baseURL = try Self.normalizedBaseURL(baseURL)
        self.transport = transport
        self.authorizationProvider = authorizationProvider
    }

    @available(iOS 15.0, macOS 12.0, *)
    convenience init(
        baseURL: String,
        authorizationProvider: PasskeyBackupAuthorizationProvider =
            UnavailableBackupAuthorizationProvider()
    ) throws {
        try self.init(
            baseURL: baseURL,
            transport: try URLSessionPasskeyBackupHTTPTransport(),
            authorizationProvider: authorizationProvider
        )
    }

    private func post(path: String, body: [String: Any]) async throws -> [String: Any] {
        let requestBody = try JSONSerialization.data(withJSONObject: body, options: [])
        let authorizationRequest = try PasskeyBackupAuthorizationRequest(
            method: "POST",
            path: path,
            bodySha256: Self.sha256Base64URL(requestBody)
        )
        let authorizationToken = try Self.validAuthorizationToken(
            await authorizationProvider.authorizationToken(for: authorizationRequest)
        )
        let response: PasskeyBackupHTTPResponse
        do {
            response = try await transport.execute(
                PasskeyBackupHTTPRequest(
                    method: "POST",
                    url: endpoint(path: path),
                    headers: [
                        "Content-Type": "application/json; charset=utf-8",
                        "Authorization": "Bearer \(authorizationToken)"
                    ],
                    body: requestBody
                )
            )
        } catch let error as CancellationError {
            if path == PasskeyBackupAuthorizationRequest.registrationCompletePath {
                throw PasskeyBackupError.registrationCompletionOutcomeUnknown
            }
            throw error
        } catch {
            if path == PasskeyBackupAuthorizationRequest.registrationCompletePath {
                throw PasskeyBackupError.registrationCompletionOutcomeUnknown
            }
            throw error
        }

        // Keep the service safe when a test, alternate client, or future
        // composition injects a transport that does not enforce URLSession's
        // streaming response cap.
        guard response.body.count <= PasskeyBackupHTTPTransportPolicy.maximumResponseBytes else {
            throw PasskeyBackupError.challengeServiceResponseTooLarge
        }

        guard response.statusCode == 200 else {
            if path == PasskeyBackupAuthorizationRequest.registrationCompletePath,
               Self.isAmbiguousRegistrationCompletionStatus(response.statusCode) {
                throw PasskeyBackupError.registrationCompletionOutcomeUnknown
            }
            throw PasskeyBackupError.challengeServiceHTTPStatus(response.statusCode)
        }

        guard !response.body.isEmpty else {
            if path == PasskeyBackupAuthorizationRequest.registrationCompletePath {
                throw PasskeyBackupError.registrationCompletionOutcomeUnknown
            }
            throw PasskeyBackupError.emptyChallengeServiceResponse
        }

        do {
            guard let root = try JSONSerialization.jsonObject(with: response.body) as? [String: Any],
                  let expectedKeys = Self.expectedResponseKeysByPath[path],
                  Set(root.keys) == (path == PasskeyBackupAuthorizationRequest.assertionChallengePath &&
                      body["credentialId"] != nil ? expectedKeys.union(["credentialId"]) : expectedKeys) else {
                throw PasskeyBackupError.malformedChallengeServiceResponse
            }

            return root
        } catch let error as PasskeyBackupError {
            if path == PasskeyBackupAuthorizationRequest.registrationCompletePath,
               error == .malformedChallengeServiceResponse {
                throw PasskeyBackupError.registrationCompletionOutcomeUnknown
            }
            throw error
        } catch {
            if path == PasskeyBackupAuthorizationRequest.registrationCompletePath {
                throw PasskeyBackupError.registrationCompletionOutcomeUnknown
            }
            throw PasskeyBackupError.malformedChallengeServiceResponse
        }
    }

    private func endpoint(path: String) -> URL {
        var components = URLComponents(url: baseURL, resolvingAgainstBaseURL: false)!
        var basePath = components.percentEncodedPath.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let endpointPath = path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))

        if !basePath.isEmpty {
            basePath += "/"
        }

        components.percentEncodedPath = "/" + basePath + endpointPath
        return components.url!
    }

    private static func isAmbiguousRegistrationCompletionStatus(_ statusCode: Int) -> Bool {
        (500 ... 599).contains(statusCode) || [408, 425, 429].contains(statusCode)
    }

    private func challengeResult(_ response: [String: Any]) throws -> PasskeyBackupChallengeResult {
        try requireRelyingPartyId(response)
        return try PasskeyBackupChallengeResult(
            storageKey: requiredString(response, name: "storageKey"),
            schemaVersion: requiredInt(response, name: "schemaVersion")
        )
    }

    private func requireRelyingPartyId(_ response: [String: Any]) throws {
        try PasskeyBackupContract.validateRelyingPartyId(requiredString(response, name: "rpId"))
    }

    private func credentialJSONObject(_ credentialResponseJSON: String) throws -> [String: Any] {
        let normalized = credentialResponseJSON.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalized.isEmpty, let data = normalized.data(using: .utf8) else {
            throw PasskeyBackupError.invalidCredentialResponse
        }

        do {
            guard let credential = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  !credential.isEmpty else {
                throw PasskeyBackupError.invalidCredentialResponse
            }

            return credential
        } catch let error as PasskeyBackupError {
            throw error
        } catch {
            throw PasskeyBackupError.invalidCredentialResponse
        }
    }

    private func requiredString(_ response: [String: Any], name: String) throws -> String {
        guard let value = response[name] as? String,
              !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw PasskeyBackupError.malformedChallengeServiceResponse
        }

        return value
    }

    private func requiredInt(_ response: [String: Any], name: String) throws -> Int {
        guard let value = response[name] as? NSNumber,
              String(cString: value.objCType) != "c",
              value.stringValue.range(
                  of: #"\A(0|[1-9][0-9]*)\z"#,
                  options: .regularExpression
              ) != nil,
              let parsed = Int(value.stringValue) else {
            throw PasskeyBackupError.malformedChallengeServiceResponse
        }

        return parsed
    }

    private func requiredBool(_ response: [String: Any], name: String) throws -> Bool {
        guard let value = response[name] as? NSNumber,
              String(cString: value.objCType) == "c" else {
            throw PasskeyBackupError.malformedChallengeServiceResponse
        }
        return value.boolValue
    }

    private static func requiredLocalString(_ value: String) throws -> String {
        let normalized = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalized.isEmpty, normalized.count <= 128 else {
            throw PasskeyBackupError.malformedChallengeServiceResponse
        }

        return normalized
    }

    private static func sha256Base64URL(_ data: Data) -> String {
        Data(SHA256.hash(data: data))
            .base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    private static func validAuthorizationToken(_ token: String) throws -> String {
        guard (1 ... 4096).contains(token.utf8.count),
              token.range(
                  of: #"\A[A-Za-z0-9._~+/\-]+={0,}\z"#,
                  options: .regularExpression
              ) != nil else {
            throw PasskeyBackupError.invalidAuthorizationToken
        }
        return token
    }

    private static func normalizedBaseURL(_ url: URL) throws -> URL {
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              components.scheme == "https",
              !(components.host ?? "").isEmpty,
              components.host == components.host?.lowercased(),
              components.user == nil,
              components.password == nil,
              components.port == nil,
              components.query == nil,
              components.fragment == nil,
              components.percentEncodedPath.isEmpty || components.percentEncodedPath == "/" else {
            throw PasskeyBackupError.invalidChallengeServiceURL(url.absoluteString)
        }

        let host = components.host!
        let canonicalURL = "https://\(host)"
        guard url.absoluteString == canonicalURL || url.absoluteString == canonicalURL + "/" else {
            throw PasskeyBackupError.invalidChallengeServiceURL(url.absoluteString)
        }
        components.percentEncodedPath = ""

        guard let normalized = components.url else {
            throw PasskeyBackupError.invalidChallengeServiceURL(url.absoluteString)
        }

        return normalized
    }
}

extension HTTPPasskeyBackupChallengeService {
    func registrationChallenge(
        walletId: String,
        accountName: String,
        displayName: String
    ) async throws -> PasskeyBackupRegistrationChallenge {
        let normalizedWalletId = try PasskeyBackupContract.validateWalletId(walletId)
        let normalizedAccountName = try PasskeyBackupContract.validateAccountName(accountName)
        let normalizedDisplayName = try Self.requiredLocalString(displayName)

        let response = try await post(
            path: PasskeyBackupAuthorizationRequest.registrationChallengePath,
            body: [
                "walletId": normalizedWalletId,
                "accountName": normalizedAccountName,
                "displayName": normalizedDisplayName,
                "rpId": PasskeyBackupContract.passkeyRelyingPartyId,
                "schemaVersion": PasskeyBackupContract.schemaVersion
            ]
        )

        try requireRelyingPartyId(response)
        let schemaVersion = try requiredInt(response, name: "schemaVersion")

        return try PasskeyBackupRegistrationChallenge(
            registrationId: requiredString(response, name: "registrationId"),
            challenge: try PasskeyBackupContract.decodeBase64URL(
                requiredString(response, name: "challenge")
            ),
            userId: try PasskeyBackupContract.decodeBase64URL(
                requiredString(response, name: "userId")
            ),
            userName: requiredString(response, name: "userName"),
            displayName: requiredString(response, name: "displayName"),
            storageKey: requiredString(response, name: "storageKey"),
            schemaVersion: schemaVersion
        )
    }

    func completeRegistration(
        registrationId: String,
        credentialResponseJSON: String
    ) async throws -> PasskeyBackupChallengeResult {
        let response = try await post(
            path: PasskeyBackupAuthorizationRequest.registrationCompletePath,
            body: [
                "registrationId": try PasskeyBackupContract.validateCeremonyId(registrationId),
                "rpId": PasskeyBackupContract.passkeyRelyingPartyId,
                "credential": try credentialJSONObject(credentialResponseJSON)
            ]
        )

        do {
            return try challengeResult(response)
        } catch {
            throw PasskeyBackupError.registrationCompletionOutcomeUnknown
        }
    }

    func assertionChallenge(storageKey: String) async throws -> PasskeyBackupAssertionChallenge {
        try await assertionChallenge(storageKey: storageKey, credentialId: nil)
    }

    func assertionChallenge(storageKey: String, credentialId: String) async throws -> PasskeyBackupAssertionChallenge {
        try await assertionChallenge(storageKey: storageKey, credentialId: Optional(credentialId))
    }

    private func assertionChallenge(storageKey: String, credentialId: String?) async throws -> PasskeyBackupAssertionChallenge {
        let normalizedStorageKey = try PasskeyBackupContract.validateStorageKey(storageKey)
        var body: [String: Any] = [
            "storageKey": normalizedStorageKey,
            "rpId": PasskeyBackupContract.passkeyRelyingPartyId,
            "schemaVersion": PasskeyBackupContract.schemaVersion
        ]
        if let credentialId {
            body["credentialId"] = try PasskeyBackupContract.validateCredentialId(credentialId)
        }
        let response = try await post(
            path: PasskeyBackupAuthorizationRequest.assertionChallengePath,
            body: body
        )

        try requireRelyingPartyId(response)
        let responseStorageKey = try PasskeyBackupContract.validateStorageKey(
            requiredString(response, name: "storageKey")
        )

        guard responseStorageKey == normalizedStorageKey else {
            throw PasskeyBackupError.mismatchedChallengeStorageKey
        }
        guard (response["credentialId"] as? String) == credentialId else {
            throw PasskeyBackupError.mismatchedChallengeCredentialId
        }

        return try PasskeyBackupAssertionChallenge(
            assertionId: requiredString(response, name: "assertionId"),
            challenge: try PasskeyBackupContract.decodeBase64URL(
                requiredString(response, name: "challenge")
            ),
            storageKey: responseStorageKey,
            credentialId: credentialId,
            schemaVersion: requiredInt(response, name: "schemaVersion")
        )
    }

    func completeAssertion(
        assertionId: String,
        credentialResponseJSON: String
    ) async throws -> PasskeyBackupChallengeResult {
        let response = try await post(
            path: PasskeyBackupAuthorizationRequest.assertionCompletePath,
            body: [
                "assertionId": try PasskeyBackupContract.validateCeremonyId(assertionId),
                "rpId": PasskeyBackupContract.passkeyRelyingPartyId,
                "credential": try credentialJSONObject(credentialResponseJSON)
            ]
        )

        return try challengeResult(response)
    }
}

extension HTTPPasskeyBackupChallengeService {
    func listCredentials(storageKey: String) async throws -> PasskeyBackupCredentialListResult {
        let normalizedStorageKey = try PasskeyBackupContract.validateStorageKey(storageKey)
        let response = try await post(
            path: PasskeyBackupAuthorizationRequest.credentialsListPath,
            body: lifecycleBody(storageKey: normalizedStorageKey)
        )
        try requireRelyingPartyId(response)
        try requireResponseStorageKey(response, expected: normalizedStorageKey)
        guard let rawCredentials = response["credentials"] as? [Any], rawCredentials.count <= 32 else {
            throw PasskeyBackupError.malformedChallengeServiceResponse
        }
        let credentials = try rawCredentials.map { value -> PasskeyBackupCredentialSummary in
            guard let credential = value as? [String: Any] else {
                throw PasskeyBackupError.malformedChallengeServiceResponse
            }
            let requiredKeys: Set<String> = [
                "id", "aaguid", "registrationPlatform", "deviceType", "backedUp"
            ]
            guard Set(credential.keys) == requiredKeys ||
                Set(credential.keys) == requiredKeys.union(["transports"]) else {
                throw PasskeyBackupError.malformedChallengeServiceResponse
            }
            let transports: [String]?
            if let rawTransports = credential["transports"] {
                guard let values = rawTransports as? [String] else {
                    throw PasskeyBackupError.malformedChallengeServiceResponse
                }
                transports = values
            } else {
                transports = nil
            }
            return try PasskeyBackupCredentialSummary(
                id: requiredString(credential, name: "id"),
                aaguid: requiredString(credential, name: "aaguid"),
                registrationPlatform: requiredString(credential, name: "registrationPlatform"),
                deviceType: requiredString(credential, name: "deviceType"),
                backedUp: try requiredBool(credential, name: "backedUp"),
                transports: transports
            )
        }
        return try PasskeyBackupCredentialListResult(
            storageKey: normalizedStorageKey,
            credentials: credentials,
            schemaVersion: requiredInt(response, name: "schemaVersion")
        )
    }

    func revokeCredential(
        storageKey: String,
        credentialId: String
    ) async throws -> PasskeyBackupCredentialRevokeResult {
        try await revokeCredential(
            storageKey: storageKey,
            credentialId: credentialId,
            confirmIncompleteRegistrationRollback: false
        )
    }

    func revokeIncompleteRegistrationCredential(
        storageKey: String,
        credentialId: String
    ) async throws -> PasskeyBackupCredentialRevokeResult {
        try await revokeCredential(
            storageKey: storageKey,
            credentialId: credentialId,
            confirmIncompleteRegistrationRollback: true
        )
    }

    private func revokeCredential(
        storageKey: String,
        credentialId: String,
        confirmIncompleteRegistrationRollback: Bool
    ) async throws -> PasskeyBackupCredentialRevokeResult {
        let normalizedStorageKey = try PasskeyBackupContract.validateStorageKey(storageKey)
        let normalizedCredentialId = try PasskeyBackupContract.validateCredentialId(credentialId)
        var body = lifecycleBody(storageKey: normalizedStorageKey)
        body["credentialId"] = normalizedCredentialId
        if confirmIncompleteRegistrationRollback {
            // This credential was never accepted as a usable recovery route.
            // The server binds the exception to this exact one-time grant body.
            body["confirmFinalRecoveryRemoval"] = true
        }
        let response = try await post(
            path: PasskeyBackupAuthorizationRequest.credentialsRevokePath,
            body: body
        )
        try requireRelyingPartyId(response)
        try requireResponseStorageKey(response, expected: normalizedStorageKey)
        guard try requiredString(response, name: "credentialId") == normalizedCredentialId else {
            throw PasskeyBackupError.malformedChallengeServiceResponse
        }
        return try PasskeyBackupCredentialRevokeResult(
            storageKey: normalizedStorageKey,
            credentialId: normalizedCredentialId,
            remainingCredentials: requiredInt(response, name: "remainingCredentials"),
            schemaVersion: requiredInt(response, name: "schemaVersion")
        )
    }

    func revokeAllCredentials(storageKey: String) async throws -> PasskeyBackupCredentialRevokeResult {
        let normalizedStorageKey = try PasskeyBackupContract.validateStorageKey(storageKey)
        let response = try await post(
            path: PasskeyBackupAuthorizationRequest.credentialsRevokeAllPath,
            body: lifecycleBody(storageKey: normalizedStorageKey)
        )
        try requireRelyingPartyId(response)
        try requireResponseStorageKey(response, expected: normalizedStorageKey)
        let remainingCredentials = try requiredInt(response, name: "remainingCredentials")
        guard remainingCredentials == 0 else {
            throw PasskeyBackupError.malformedChallengeServiceResponse
        }
        return try PasskeyBackupCredentialRevokeResult(
            storageKey: normalizedStorageKey,
            credentialId: nil,
            remainingCredentials: remainingCredentials,
            schemaVersion: requiredInt(response, name: "schemaVersion")
        )
    }

    private func lifecycleBody(storageKey: String) -> [String: Any] {
        [
            "storageKey": storageKey,
            "rpId": PasskeyBackupContract.passkeyRelyingPartyId,
            "schemaVersion": PasskeyBackupContract.schemaVersion
        ]
    }

    private func requireResponseStorageKey(
        _ response: [String: Any],
        expected: String
    ) throws {
        guard try PasskeyBackupContract.validateStorageKey(
            requiredString(response, name: "storageKey")
        ) == expected else {
            throw PasskeyBackupError.mismatchedChallengeStorageKey
        }
    }
}
