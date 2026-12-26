import AuthenticationServices
import CloudKit
import CryptoKit
import Foundation

struct PendingPasskeyBackupRegistration: Equatable {
    let registrationId: String
    let storageKey: String
    let walletId: String
    let accountName: String
    let challenge: Data
    let userId: Data
    let userName: String
    let displayName: String

    init(
        challenge: PasskeyBackupRegistrationChallenge,
        walletId: String,
        accountName: String
    ) throws {
        registrationId = challenge.registrationId
        storageKey = challenge.storageKey
        self.walletId = try PasskeyBackupContract.validateWalletId(walletId)
        self.accountName = try PasskeyBackupContract.validateAccountName(accountName)
        self.challenge = challenge.challenge
        userId = challenge.userId
        userName = challenge.userName
        displayName = challenge.displayName
    }
}

struct PendingPasskeyBackupAssertion: Equatable {
    let assertionId: String
    let storageKey: String
    let challenge: Data
    let credentialId: String?

    init(challenge: PasskeyBackupAssertionChallenge) {
        assertionId = challenge.assertionId
        storageKey = challenge.storageKey
        self.challenge = challenge.challenge
        credentialId = challenge.credentialId
    }
}

private enum PasskeyBackupRegistrationCompensationOutcome {
    case succeeded
    case revokeFailed(Error)
    case timedOut
}

private actor PasskeyBackupCompensationLatch {
    private var outcome: PasskeyBackupRegistrationCompensationOutcome?
    private var waiters: [
        CheckedContinuation<PasskeyBackupRegistrationCompensationOutcome, Never>
    ] = []

    func wait() async -> PasskeyBackupRegistrationCompensationOutcome {
        if let outcome {
            return outcome
        }
        return await withCheckedContinuation { continuation in
            waiters.append(continuation)
        }
    }

    func finish(_ outcome: PasskeyBackupRegistrationCompensationOutcome) {
        guard self.outcome == nil else {
            return
        }
        self.outcome = outcome
        let pendingWaiters = waiters
        waiters.removeAll()
        pendingWaiters.forEach { $0.resume(returning: outcome) }
    }
}

final class PasskeyBackupWorkflow {
    private let challengeService: PasskeyBackupChallengeService
    private let cloudStorage: PasskeyBackupCloudStorage
    private let backupKeyProvider: RecoverablePasskeyBackupKeyProvider
    private let envelopeCryptography: PasskeyBackupEnvelopeCryptography
    private let isReleaseEnabled: Bool
    private let createdAtMillisProvider: () -> Int64
    private let compensationTimeoutNanoseconds: UInt64

    init(
        challengeService: PasskeyBackupChallengeService,
        cloudStorage: PasskeyBackupCloudStorage,
        backupKeyProvider: RecoverablePasskeyBackupKeyProvider =
            UnavailablePasskeyBackupKeyProvider(),
        envelopeCryptography: PasskeyBackupEnvelopeCryptography =
            AESGCMPasskeyBackupEnvelopeCryptography(),
        relyingPartyId: String = PasskeyBackupContract.passkeyRelyingPartyId,
        isReleaseEnabled: Bool = PasskeyBackupReleaseConfig.isPasskeyBackupEnabled,
        compensationTimeoutNanoseconds: UInt64 = 5_000_000_000,
        createdAtMillisProvider: @escaping () -> Int64 = {
            Int64(Date().timeIntervalSince1970 * 1000)
        }
    ) throws {
        guard (1_000_000 ... 30_000_000_000).contains(compensationTimeoutNanoseconds) else {
            throw PasskeyBackupError.invalidCompensationTimeout
        }
        try PasskeyBackupContract.validateRelyingPartyId(relyingPartyId)
        self.challengeService = challengeService
        self.cloudStorage = cloudStorage
        self.backupKeyProvider = backupKeyProvider
        self.envelopeCryptography = envelopeCryptography
        self.isReleaseEnabled = isReleaseEnabled
        self.compensationTimeoutNanoseconds = compensationTimeoutNanoseconds
        self.createdAtMillisProvider = createdAtMillisProvider
    }

    func beginRegistration(
        walletId: String,
        accountName: String,
        displayName: String
    ) async throws -> PendingPasskeyBackupRegistration {
        try PasskeyBackupReleaseConfig.validateEnabled(isReleaseEnabled)
        let normalizedWalletId = try PasskeyBackupContract.validateWalletId(walletId)
        let selectedAccountName = try PasskeyBackupContract.validateAccountName(accountName)
        let challenge = try await challengeService.registrationChallenge(
            walletId: normalizedWalletId,
            accountName: selectedAccountName,
            displayName: displayName
        )
        _ = try PasskeyBackupContract.validateMatchingAccountName(
            expected: selectedAccountName,
            actual: challenge.userName
        )

        return try PendingPasskeyBackupRegistration(
            challenge: challenge,
            walletId: normalizedWalletId,
            accountName: selectedAccountName
        )
    }

    func finishRegistrationWithEncryptedRecord(
        pending: PendingPasskeyBackupRegistration,
        credentialResponseJSON: String,
        record: PasskeyBackupEncryptedRecord
    ) async throws -> PasskeyBackupEncryptedRecord {
        try PasskeyBackupReleaseConfig.validateEnabled(isReleaseEnabled)
        let expectedStorageKey = try PasskeyBackupContract.validateStorageKey(pending.storageKey)
        guard record.storageKey == expectedStorageKey else {
            throw PasskeyBackupError.mismatchedChallengeStorageKey
        }
        guard record.walletId == pending.walletId else {
            throw PasskeyBackupError.invalidWalletId
        }
        guard record.accountName == pending.accountName else {
            throw PasskeyBackupError.invalidUserName
        }
        try await requireAuthenticatedEnvelope(record)
        let credentialId = try registrationCredentialId(credentialResponseJSON)

        var completionConfirmed = false
        return try await withRegistrationCompensation(
            storageKey: expectedStorageKey,
            credentialId: credentialId,
            shouldCompensate: { error in
                completionConfirmed ||
                    error as? PasskeyBackupError == .registrationCompletionOutcomeUnknown
            }
        ) {
            let result = try await self.challengeService.completeRegistration(
                registrationId: pending.registrationId,
                credentialResponseJSON: credentialResponseJSON
            )
            completionConfirmed = true
            _ = try self.requireMatchingStorageKey(
                expected: expectedStorageKey,
                actual: result.storageKey
            )
            try await self.saveAndVerifyCloudBackup(record)
            return record
        }
    }

    @available(
        *,
        deprecated,
        message: "Opaque ciphertext cannot be authenticated without its original AAD metadata; use finishRegistrationWithPlaintext or finishRegistrationWithEncryptedRecord"
    )
    func finishRegistration(
        pending _: PendingPasskeyBackupRegistration,
        credentialResponseJSON _: String,
        encryptedPayload _: Data
    ) async throws -> PasskeyBackupEncryptedRecord {
        try PasskeyBackupReleaseConfig.validateEnabled(isReleaseEnabled)
        throw PasskeyBackupError.encryptedPayloadMetadataRequired
    }

    func finishRegistrationWithPlaintext(
        pending: PendingPasskeyBackupRegistration,
        credentialResponseJSON: String,
        plaintextBackup: Data
    ) async throws -> PasskeyBackupEncryptedRecord {
        try PasskeyBackupReleaseConfig.validateEnabled(isReleaseEnabled)
        let expectedStorageKey = try PasskeyBackupContract.validateStorageKey(pending.storageKey)
        let metadata = try PasskeyBackupEnvelopeMetadata(
            storageKey: expectedStorageKey,
            walletId: pending.walletId,
            accountName: pending.accountName,
            createdAtMillis: createdAtMillisProvider()
        )
        let envelope: Data
        do {
            var key = try await backupKeyProvider.backupKey(for: metadata)
            defer { key.resetBytes(in: 0 ..< key.count) }
            envelope = try envelopeCryptography.encrypt(
                plaintextBackup,
                metadata: metadata,
                key: key
            )
        }
        let record = try PasskeyBackupEncryptedRecord(
            storageKey: metadata.storageKey,
            walletId: metadata.walletId,
            accountName: metadata.accountName,
            createdAtMillis: metadata.createdAtMillis,
            encryptedPayload: envelope,
            schemaVersion: metadata.schemaVersion
        )
        let credentialId = try registrationCredentialId(credentialResponseJSON)

        var completionConfirmed = false
        return try await withRegistrationCompensation(
            storageKey: expectedStorageKey,
            credentialId: credentialId,
            shouldCompensate: { error in
                completionConfirmed ||
                    error as? PasskeyBackupError == .registrationCompletionOutcomeUnknown
            }
        ) {
            let result = try await self.challengeService.completeRegistration(
                registrationId: pending.registrationId,
                credentialResponseJSON: credentialResponseJSON
            )
            completionConfirmed = true
            _ = try self.requireMatchingStorageKey(
                expected: expectedStorageKey,
                actual: result.storageKey
            )
            try await self.saveAndVerifyCloudBackup(record)
            return record
        }
    }

    func beginRestore(storageKey: String) async throws -> PendingPasskeyBackupAssertion {
        try PasskeyBackupReleaseConfig.validateEnabled(isReleaseEnabled)
        let normalizedStorageKey = try PasskeyBackupContract.validateStorageKey(storageKey)
        let challenge = try await challengeService.assertionChallenge(storageKey: normalizedStorageKey)
        _ = try requireMatchingStorageKey(
            expected: normalizedStorageKey,
            actual: challenge.storageKey
        )

        return PendingPasskeyBackupAssertion(challenge: challenge)
    }

    func finishRestore(
        pending: PendingPasskeyBackupAssertion,
        credentialResponseJSON: String
    ) async throws -> PasskeyBackupEncryptedRecord {
        try PasskeyBackupReleaseConfig.validateEnabled(isReleaseEnabled)
        let result = try await challengeService.completeAssertion(
            assertionId: pending.assertionId,
            credentialResponseJSON: credentialResponseJSON
        )
        let storageKey = try requireMatchingStorageKey(
            expected: pending.storageKey,
            actual: result.storageKey
        )

        guard let record = try await cloudStorage.loadPasskeyBackup(storageKey: storageKey) else {
            throw PasskeyBackupError.missingCloudBackup
        }

        return record
    }

    func finishRestoreWithDecryption(
        pending: PendingPasskeyBackupAssertion,
        credentialResponseJSON: String
    ) async throws -> Data {
        let record = try await finishRestore(
            pending: pending,
            credentialResponseJSON: credentialResponseJSON
        )
        let metadata = try record.envelopeMetadata()
        var key = try await backupKeyProvider.backupKey(for: metadata)
        defer { key.resetBytes(in: 0 ..< key.count) }
        return try envelopeCryptography.decrypt(
            record.encryptedPayload,
            metadata: metadata,
            key: key
        )
    }

    func listCredentials(storageKey: String) async throws -> PasskeyBackupCredentialListResult {
        try PasskeyBackupReleaseConfig.validateEnabled(isReleaseEnabled)
        let normalizedStorageKey = try PasskeyBackupContract.validateStorageKey(storageKey)
        let result = try await challengeService.listCredentials(storageKey: normalizedStorageKey)
        _ = try requireMatchingStorageKey(
            expected: normalizedStorageKey,
            actual: result.storageKey
        )
        return result
    }

    func revokeCredential(
        storageKey: String,
        credentialId: String
    ) async throws -> PasskeyBackupCredentialRevokeResult {
        try PasskeyBackupReleaseConfig.validateEnabled(isReleaseEnabled)
        let normalizedStorageKey = try PasskeyBackupContract.validateStorageKey(storageKey)
        let normalizedCredentialId = try PasskeyBackupContract.validateCredentialId(credentialId)
        let result = try await challengeService.revokeCredential(
            storageKey: normalizedStorageKey,
            credentialId: normalizedCredentialId
        )
        _ = try requireMatchingStorageKey(
            expected: normalizedStorageKey,
            actual: result.storageKey
        )
        guard result.credentialId == normalizedCredentialId else {
            throw PasskeyBackupError.malformedChallengeServiceResponse
        }
        return result
    }

    func deleteBackup(storageKey: String) async throws {
        try PasskeyBackupReleaseConfig.validateEnabled(isReleaseEnabled)
        let normalizedStorageKey = try PasskeyBackupContract.validateStorageKey(storageKey)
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

    private func requireMatchingStorageKey(
        expected: String,
        actual: String
    ) throws -> String {
        let normalizedExpected = try PasskeyBackupContract.validateStorageKey(expected)
        let normalizedActual = try PasskeyBackupContract.validateStorageKey(actual)

        guard normalizedActual == normalizedExpected else {
            throw PasskeyBackupError.mismatchedChallengeStorageKey
        }

        return normalizedActual
    }

    private func registrationCredentialId(_ credentialResponseJSON: String) throws -> String {
        guard let data = credentialResponseJSON.data(using: .utf8),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let id = root["id"] as? String else {
            throw PasskeyBackupError.invalidCredentialResponse
        }
        return try PasskeyBackupContract.validateCredentialId(id)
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

    private func saveAndVerifyCloudBackup(_ record: PasskeyBackupEncryptedRecord) async throws {
        try await cloudStorage.savePasskeyBackup(record)
        guard let downloaded = try await cloudStorage.loadPasskeyBackup(storageKey: record.storageKey) else {
            throw PasskeyBackupError.missingCloudBackup
        }
        guard downloaded == record else {
            throw PasskeyBackupError.cloudBackupReadbackMismatch
        }
        try await requireAuthenticatedEnvelope(downloaded)
    }
}

private extension PasskeyBackupWorkflow {
    func withRegistrationCompensation<T>(
        storageKey: String,
        credentialId: String,
        shouldCompensate: (Error) -> Bool,
        operation: () async throws -> T
    ) async throws -> T {
        do {
            return try await operation()
        } catch {
            let operationError = error
            if shouldCompensate(operationError) {
                let outcome = await attemptRegistrationCompensation(
                    storageKey: storageKey,
                    credentialId: credentialId
                )
                switch outcome {
                case .succeeded:
                    break
                case let .revokeFailed(cleanupError):
                    throw PasskeyBackupRegistrationCompensationError(
                        primaryError: operationError,
                        failureKind: .revokeFailed,
                        cleanupError: cleanupError
                    )
                case .timedOut:
                    throw PasskeyBackupRegistrationCompensationError(
                        primaryError: operationError,
                        failureKind: .timedOut,
                        cleanupError: nil
                    )
                }
            }
            throw operationError
        }
    }

    func attemptRegistrationCompensation(
        storageKey: String,
        credentialId: String
    ) async -> PasskeyBackupRegistrationCompensationOutcome {
        let latch = PasskeyBackupCompensationLatch()
        let challengeService = challengeService
        let timeout = compensationTimeoutNanoseconds
        // Unstructured tasks have independent cancellation while retaining the
        // current actor context. This gives revoke a fresh opportunity without
        // an unsafe detached capture when the registration task is cancelled.
        let revokeTask = Task {
            do {
                let result = try await challengeService.revokeIncompleteRegistrationCredential(
                    storageKey: storageKey,
                    credentialId: credentialId
                )
                guard result.storageKey == storageKey,
                      result.credentialId == credentialId else {
                    throw PasskeyBackupError.malformedChallengeServiceResponse
                }
                await latch.finish(.succeeded)
            } catch {
                await latch.finish(.revokeFailed(error))
            }
        }
        let timeoutTask = Task {
            do {
                try await Task.sleep(nanoseconds: timeout)
            } catch {
                return
            }
            await latch.finish(.timedOut)
        }

        let outcome = await latch.wait()
        revokeTask.cancel()
        timeoutTask.cancel()
        return outcome
    }
}
