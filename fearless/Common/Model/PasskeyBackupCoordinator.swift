import AuthenticationServices
import CloudKit
import CryptoKit
import Foundation

@available(iOS 15.0, *)
final class PasskeyBackupCoordinator {
    let relyingPartyId: String

    private let provider: ASAuthorizationPlatformPublicKeyCredentialProvider
    private let cloudStorage: PasskeyBackupCloudStorage
    private let challengeService: PasskeyBackupChallengeService?
    private let backupKeyProvider: RecoverablePasskeyBackupKeyProvider
    private let envelopeCryptography: PasskeyBackupEnvelopeCryptography
    private let isReleaseEnabled: Bool

    init(
        relyingPartyId: String = PasskeyBackupContract.passkeyRelyingPartyId,
        cloudStorage: PasskeyBackupCloudStorage = UnavailablePasskeyBackupCloudStorage(),
        challengeService: PasskeyBackupChallengeService? = nil,
        backupKeyProvider: RecoverablePasskeyBackupKeyProvider =
            UnavailablePasskeyBackupKeyProvider(),
        envelopeCryptography: PasskeyBackupEnvelopeCryptography =
            AESGCMPasskeyBackupEnvelopeCryptography(),
        isReleaseEnabled: Bool = PasskeyBackupReleaseConfig.isPasskeyBackupEnabled
    ) throws {
        try PasskeyBackupContract.validateRelyingPartyId(relyingPartyId)

        self.relyingPartyId = relyingPartyId
        provider = ASAuthorizationPlatformPublicKeyCredentialProvider(
            relyingPartyIdentifier: relyingPartyId
        )
        self.cloudStorage = cloudStorage
        self.challengeService = challengeService
        self.backupKeyProvider = backupKeyProvider
        self.envelopeCryptography = envelopeCryptography
        self.isReleaseEnabled = isReleaseEnabled
    }

    func registrationRequest(
        challenge: Data,
        userId: Data,
        userName: String,
        displayName: String
    ) throws -> ASAuthorizationPlatformPublicKeyCredentialRegistrationRequest {
        try PasskeyBackupReleaseConfig.validateEnabled(isReleaseEnabled)
        try PasskeyBackupContract.validateChallenge(challenge)
        try PasskeyBackupContract.validateUserId(userId)

        let normalizedDisplayName = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalizedDisplayName.isEmpty, normalizedDisplayName.count <= 128 else {
            throw PasskeyBackupError.invalidDisplayName
        }

        return provider.createCredentialRegistrationRequest(
            challenge: challenge,
            name: try PasskeyBackupContract.validateAccountName(userName),
            userID: userId
        )
    }

    func assertionRequest(
        challenge: Data
    ) throws -> ASAuthorizationPlatformPublicKeyCredentialAssertionRequest {
        try PasskeyBackupReleaseConfig.validateEnabled(isReleaseEnabled)
        try PasskeyBackupContract.validateChallenge(challenge)
        return provider.createCredentialAssertionRequest(challenge: challenge)
    }

    func saveEncryptedCloudBackup(_ record: PasskeyBackupEncryptedRecord) async throws {
        try PasskeyBackupReleaseConfig.validateEnabled(isReleaseEnabled)
        try await requireAuthenticatedEnvelope(record)
        try await cloudStorage.savePasskeyBackup(record)
        guard let downloaded = try await cloudStorage.loadPasskeyBackup(storageKey: record.storageKey) else {
            throw PasskeyBackupError.missingCloudBackup
        }
        guard downloaded == record else {
            throw PasskeyBackupError.cloudBackupReadbackMismatch
        }
        try await requireAuthenticatedEnvelope(downloaded)
    }

    func loadEncryptedCloudBackup(storageKey: String) async throws -> PasskeyBackupEncryptedRecord? {
        try PasskeyBackupReleaseConfig.validateEnabled(isReleaseEnabled)
        guard let record = try await cloudStorage.loadPasskeyBackup(
            storageKey: try PasskeyBackupContract.validateStorageKey(storageKey)
        ) else {
            return nil
        }
        try await requireAuthenticatedEnvelope(record)
        return record
    }

    func deleteEncryptedCloudBackup(storageKey: String) async throws {
        try PasskeyBackupReleaseConfig.validateEnabled(isReleaseEnabled)
        let normalizedStorageKey = try PasskeyBackupContract.validateStorageKey(storageKey)
        guard let challengeService else {
            throw PasskeyBackupError.unavailableAuthorization
        }
        let revoked = try await challengeService.revokeAllCredentials(storageKey: normalizedStorageKey)
        guard revoked.storageKey == normalizedStorageKey,
              revoked.credentialId == nil,
              revoked.remainingCredentials == 0 else {
            throw PasskeyBackupError.malformedChallengeServiceResponse
        }
        try await cloudStorage.deletePasskeyBackup(
            storageKey: normalizedStorageKey
        )
    }

    private func requireAuthenticatedEnvelope(
        _ record: PasskeyBackupEncryptedRecord
    ) async throws {
        let metadata = try record.envelopeMetadata()
        var key = try await backupKeyProvider.backupKey(for: metadata)
        defer { key.resetBytes(in: 0 ..< key.count) }
        var plaintext = try envelopeCryptography.decrypt(
            record.encryptedPayload,
            metadata: metadata,
            key: key
        )
        plaintext.resetBytes(in: 0 ..< plaintext.count)
    }
}

@available(iOS 15.0, macOS 12.0, *)
@MainActor
protocol PasskeyBackupCeremonyExecutor {
    func performRegistration(_ pending: PendingPasskeyBackupRegistration) async throws -> String
    func performAssertion(_ pending: PendingPasskeyBackupAssertion) async throws -> String
}

@available(iOS 15.0, macOS 12.0, *)
@MainActor
final class ASPasskeyBackupCeremonyExecutor: NSObject,
    PasskeyBackupCeremonyExecutor,
    ASAuthorizationControllerDelegate,
    ASAuthorizationControllerPresentationContextProviding {
    private enum Ceremony {
        case registration
        case assertion
    }

    private let provider: ASAuthorizationPlatformPublicKeyCredentialProvider
    private let presentationAnchorProvider: () -> ASPresentationAnchor
    private let isReleaseEnabled: Bool
    private var activeController: ASAuthorizationController?
    private var activeCeremony: Ceremony?
    private var continuation: CheckedContinuation<String, Error>?

    init(
        relyingPartyId: String = PasskeyBackupContract.passkeyRelyingPartyId,
        isReleaseEnabled: Bool = PasskeyBackupReleaseConfig.isPasskeyBackupEnabled,
        presentationAnchorProvider: @escaping () -> ASPresentationAnchor
    ) throws {
        try PasskeyBackupContract.validateRelyingPartyId(relyingPartyId)
        provider = ASAuthorizationPlatformPublicKeyCredentialProvider(
            relyingPartyIdentifier: relyingPartyId
        )
        self.isReleaseEnabled = isReleaseEnabled
        self.presentationAnchorProvider = presentationAnchorProvider
    }

    func performRegistration(_ pending: PendingPasskeyBackupRegistration) async throws -> String {
        try PasskeyBackupReleaseConfig.validateEnabled(isReleaseEnabled)
        try PasskeyBackupContract.validateChallenge(pending.challenge)
        try PasskeyBackupContract.validateUserId(pending.userId)
        let request = provider.createCredentialRegistrationRequest(
            challenge: pending.challenge,
            name: try PasskeyBackupContract.validateAccountName(pending.userName),
            userID: pending.userId
        )
        request.displayName = pending.displayName
        request.userVerificationPreference = .required
        request.attestationPreference = .none
        return try await authorize(request: request, ceremony: .registration)
    }

    func performAssertion(_ pending: PendingPasskeyBackupAssertion) async throws -> String {
        try PasskeyBackupReleaseConfig.validateEnabled(isReleaseEnabled)
        try PasskeyBackupContract.validateChallenge(pending.challenge)
        let request = provider.createCredentialAssertionRequest(challenge: pending.challenge)
        request.allowedCredentials = []
        request.userVerificationPreference = .required
        return try await authorize(request: request, ceremony: .assertion)
    }

    func presentationAnchor(for _: ASAuthorizationController) -> ASPresentationAnchor {
        presentationAnchorProvider()
    }

    func authorizationController(
        controller: ASAuthorizationController,
        didCompleteWithAuthorization authorization: ASAuthorization
    ) {
        guard controller === activeController, let ceremony = activeCeremony else {
            return
        }

        do {
            let response: String
            switch (ceremony, authorization.credential) {
            case let (.registration, credential as ASAuthorizationPlatformPublicKeyCredentialRegistration):
                response = try PasskeyCredentialResponseSerializer.registrationJSON(for: credential)
            case let (.assertion, credential as ASAuthorizationPlatformPublicKeyCredentialAssertion):
                response = try PasskeyCredentialResponseSerializer.assertionJSON(for: credential)
            default:
                throw PasskeyBackupError.unexpectedCredentialType
            }
            finish(.success(response))
        } catch {
            finish(.failure(error))
        }
    }

    func authorizationController(
        controller: ASAuthorizationController,
        didCompleteWithError error: Error
    ) {
        guard controller === activeController else {
            return
        }
        finish(.failure(error))
    }

    private func authorize(
        request: ASAuthorizationRequest,
        ceremony: Ceremony
    ) async throws -> String {
        try Task.checkCancellation()
        guard continuation == nil else {
            throw PasskeyBackupError.ceremonyInProgress
        }

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let controller = ASAuthorizationController(authorizationRequests: [request])
                self.continuation = continuation
                activeCeremony = ceremony
                activeController = controller
                controller.delegate = self
                controller.presentationContextProvider = self
                controller.performRequests()
            }
        } onCancel: {
            Task { @MainActor [weak self] in
                self?.finish(.failure(PasskeyBackupError.ceremonyCancelled))
            }
        }
    }

    private func finish(_ result: Result<String, Error>) {
        guard let continuation else {
            return
        }
        self.continuation = nil
        activeController = nil
        activeCeremony = nil
        continuation.resume(with: result)
    }
}

@available(iOS 15.0, macOS 12.0, *)
@MainActor
final class PasskeyBackupClient {
    private let workflow: PasskeyBackupWorkflow
    private let ceremonyExecutor: PasskeyBackupCeremonyExecutor
    private let isReleaseEnabled: Bool

    init(
        workflow: PasskeyBackupWorkflow,
        ceremonyExecutor: PasskeyBackupCeremonyExecutor,
        isReleaseEnabled: Bool = PasskeyBackupReleaseConfig.isPasskeyBackupEnabled
    ) {
        self.workflow = workflow
        self.ceremonyExecutor = ceremonyExecutor
        self.isReleaseEnabled = isReleaseEnabled
    }

    func registerBackup(
        walletId: String,
        accountName: String,
        displayName: String,
        plaintextBackup: Data
    ) async throws -> PasskeyBackupEncryptedRecord {
        try PasskeyBackupReleaseConfig.validateEnabled(isReleaseEnabled)
        let pending = try await workflow.beginRegistration(
            walletId: walletId,
            accountName: accountName,
            displayName: displayName
        )
        let response = try await ceremonyExecutor.performRegistration(pending)
        return try await workflow.finishRegistrationWithPlaintext(
            pending: pending,
            credentialResponseJSON: response,
            plaintextBackup: plaintextBackup
        )
    }

    func restoreBackup(storageKey: String) async throws -> Data {
        try PasskeyBackupReleaseConfig.validateEnabled(isReleaseEnabled)
        let pending = try await workflow.beginRestore(storageKey: storageKey)
        let response = try await ceremonyExecutor.performAssertion(pending)
        return try await workflow.finishRestoreWithDecryption(
            pending: pending,
            credentialResponseJSON: response
        )
    }

    func listCredentials(storageKey: String) async throws -> PasskeyBackupCredentialListResult {
        try PasskeyBackupReleaseConfig.validateEnabled(isReleaseEnabled)
        return try await workflow.listCredentials(storageKey: storageKey)
    }

    func revokeCredential(
        storageKey: String,
        credentialId: String
    ) async throws -> PasskeyBackupCredentialRevokeResult {
        try PasskeyBackupReleaseConfig.validateEnabled(isReleaseEnabled)
        return try await workflow.revokeCredential(
            storageKey: storageKey,
            credentialId: credentialId
        )
    }

    func deleteBackup(storageKey: String) async throws {
        try PasskeyBackupReleaseConfig.validateEnabled(isReleaseEnabled)
        try await workflow.deleteBackup(storageKey: storageKey)
    }
}

@available(iOS 15.0, macOS 12.0, *)
@MainActor
enum PasskeyBackupComposition {
    static func makeClient(
        challengeService: PasskeyBackupChallengeService,
        cloudStorage: PasskeyBackupCloudStorage,
        backupKeyProvider: RecoverablePasskeyBackupKeyProvider =
            UnavailablePasskeyBackupKeyProvider(),
        envelopeCryptography: PasskeyBackupEnvelopeCryptography =
            AESGCMPasskeyBackupEnvelopeCryptography(),
        isReleaseEnabled: Bool = PasskeyBackupReleaseConfig.isPasskeyBackupEnabled,
        presentationAnchorProvider: @escaping () -> ASPresentationAnchor
    ) throws -> PasskeyBackupClient {
        let workflow = try PasskeyBackupWorkflow(
            challengeService: challengeService,
            cloudStorage: cloudStorage,
            backupKeyProvider: backupKeyProvider,
            envelopeCryptography: envelopeCryptography,
            isReleaseEnabled: isReleaseEnabled
        )
        let executor = try ASPasskeyBackupCeremonyExecutor(
            isReleaseEnabled: isReleaseEnabled,
            presentationAnchorProvider: presentationAnchorProvider
        )
        return PasskeyBackupClient(
            workflow: workflow,
            ceremonyExecutor: executor,
            isReleaseEnabled: isReleaseEnabled
        )
    }
}
