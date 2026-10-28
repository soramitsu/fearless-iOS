import AuthenticationServices
import CloudKit
import CryptoKit
import Foundation

struct PasskeyBackupEncryptedRecord: Equatable {
    let storageKey: String
    let walletId: String
    let accountName: String
    let createdAtMillis: Int64
    let encryptedPayload: Data
    let schemaVersion: Int

    init(
        storageKey: String,
        walletId: String,
        accountName: String,
        createdAtMillis: Int64,
        encryptedPayload: Data,
        schemaVersion: Int = PasskeyBackupContract.schemaVersion
    ) throws {
        self.storageKey = try PasskeyBackupContract.validateStorageKey(storageKey)
        self.walletId = try PasskeyBackupContract.validateWalletId(walletId)
        self.accountName = try PasskeyBackupContract.validateAccountName(accountName)
        self.createdAtMillis = try PasskeyBackupContract.validateCreatedAtMillis(
            createdAtMillis
        )

        guard !encryptedPayload.isEmpty else {
            throw PasskeyBackupError.emptyEncryptedPayload
        }

        try PasskeyBackupEnvelopeV1Format.validateCanonicalEnvelope(encryptedPayload)

        guard schemaVersion == PasskeyBackupContract.schemaVersion else {
            throw PasskeyBackupError.unsupportedSchemaVersion(schemaVersion)
        }

        self.encryptedPayload = encryptedPayload
        self.schemaVersion = schemaVersion
    }

    func cloudKitRecordID() throws -> CKRecord.ID {
        try CKRecord.ID(recordName: PasskeyBackupContract.validateStorageKey(storageKey))
    }

    func envelopeMetadata() throws -> PasskeyBackupEnvelopeMetadata {
        try PasskeyBackupEnvelopeMetadata(
            storageKey: storageKey,
            walletId: walletId,
            accountName: accountName,
            createdAtMillis: createdAtMillis,
            schemaVersion: schemaVersion
        )
    }
}

protocol PasskeyBackupCloudStorage {
    func savePasskeyBackup(_ record: PasskeyBackupEncryptedRecord) async throws
    func loadPasskeyBackup(storageKey: String) async throws -> PasskeyBackupEncryptedRecord?
    func deletePasskeyBackup(storageKey: String) async throws
}

protocol PasskeyBackupCloudKitDatabase {
    func saveRecord(_ record: CKRecord) async throws
    func fetchRecord(recordID: CKRecord.ID) async throws -> CKRecord?
    func deleteRecord(recordID: CKRecord.ID) async throws
}

protocol PasskeyBackupCloudKitAccountStatusProvider {
    func accountStatus() async throws -> CKAccountStatus
}

final class UnavailablePasskeyBackupCloudStorage: PasskeyBackupCloudStorage {
    func savePasskeyBackup(_: PasskeyBackupEncryptedRecord) async throws {
        throw PasskeyBackupError.unavailableCloudStorage
    }

    func loadPasskeyBackup(storageKey _: String) async throws -> PasskeyBackupEncryptedRecord? {
        throw PasskeyBackupError.unavailableCloudStorage
    }

    func deletePasskeyBackup(storageKey _: String) async throws {
        throw PasskeyBackupError.unavailableCloudStorage
    }
}

final class SystemPasskeyBackupCloudKitDatabase: PasskeyBackupCloudKitDatabase {
    private let database: CKDatabase

    init(database: CKDatabase = CKContainer.default().privateCloudDatabase) {
        self.database = database
    }

    func saveRecord(_ record: CKRecord) async throws {
        _ = try await database.save(record)
    }

    func fetchRecord(recordID: CKRecord.ID) async throws -> CKRecord? {
        do {
            return try await database.record(for: recordID)
        } catch let error as CKError where error.code == .unknownItem {
            return nil
        }
    }

    func deleteRecord(recordID: CKRecord.ID) async throws {
        do {
            _ = try await database.deleteRecord(withID: recordID)
        } catch let error as CKError where error.code == .unknownItem {
            return
        }
    }
}

final class SystemPasskeyBackupCloudKitAccountStatusProvider: PasskeyBackupCloudKitAccountStatusProvider {
    private let container: CKContainer

    init(container: CKContainer = CKContainer.default()) {
        self.container = container
    }

    func accountStatus() async throws -> CKAccountStatus {
        try await withCheckedThrowingContinuation { continuation in
            container.accountStatus { status, error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume(returning: status)
                }
            }
        }
    }
}

final class CloudKitPasskeyBackupCloudStorage: PasskeyBackupCloudStorage {
    static let recordType = "FearlessPasskeyBackup"
    static let storageKeyField = "storageKey"
    static let walletIdField = "walletId"
    static let accountNameField = "accountName"
    static let createdAtMillisField = "createdAtMillis"
    static let encryptedPayloadField = "encryptedPayload"
    static let schemaVersionField = "schemaVersion"
    static let updatedAtField = "updatedAt"

    private let database: PasskeyBackupCloudKitDatabase
    private let accountStatusProvider: PasskeyBackupCloudKitAccountStatusProvider

    init(
        database: PasskeyBackupCloudKitDatabase = SystemPasskeyBackupCloudKitDatabase(),
        accountStatusProvider: PasskeyBackupCloudKitAccountStatusProvider =
            SystemPasskeyBackupCloudKitAccountStatusProvider()
    ) {
        self.database = database
        self.accountStatusProvider = accountStatusProvider
    }

    func savePasskeyBackup(_ record: PasskeyBackupEncryptedRecord) async throws {
        try await requireAvailableCloudKitAccount()

        let cloudRecord = try CKRecord(
            recordType: Self.recordType,
            recordID: record.cloudKitRecordID()
        )
        cloudRecord[Self.storageKeyField] = record.storageKey as NSString
        cloudRecord[Self.walletIdField] = record.walletId as NSString
        cloudRecord[Self.accountNameField] = record.accountName as NSString
        cloudRecord[Self.createdAtMillisField] = NSNumber(value: record.createdAtMillis)
        cloudRecord[Self.encryptedPayloadField] = record.encryptedPayload as NSData
        cloudRecord[Self.schemaVersionField] = NSNumber(value: record.schemaVersion)
        cloudRecord[Self.updatedAtField] = Date() as NSDate

        try await database.saveRecord(cloudRecord)
    }

    func loadPasskeyBackup(storageKey: String) async throws -> PasskeyBackupEncryptedRecord? {
        let normalizedStorageKey = try PasskeyBackupContract.validateStorageKey(storageKey)
        try await requireAvailableCloudKitAccount()
        let recordID = CKRecord.ID(recordName: normalizedStorageKey)

        guard let cloudRecord = try await database.fetchRecord(recordID: recordID) else {
            return nil
        }

        guard cloudRecord.recordType == Self.recordType else {
            throw PasskeyBackupError.invalidCloudKitRecordType(cloudRecord.recordType)
        }

        guard let encryptedPayload = encryptedPayload(from: cloudRecord) else {
            throw PasskeyBackupError.missingCloudKitEncryptedPayload
        }

        let metadataStorageKey = try PasskeyBackupContract.validateStorageKey(
            stringField(Self.storageKeyField, from: cloudRecord)
        )
        guard metadataStorageKey == normalizedStorageKey else {
            throw PasskeyBackupError.invalidStorageKey
        }
        let walletId = try PasskeyBackupContract.validateWalletId(
            stringField(Self.walletIdField, from: cloudRecord)
        )
        let accountName = try PasskeyBackupContract.validateAccountName(
            stringField(Self.accountNameField, from: cloudRecord)
        )
        let createdAtMillis = try PasskeyBackupContract.validateCreatedAtMillis(
            int64Field(Self.createdAtMillisField, from: cloudRecord)
        )
        let schemaVersion = (cloudRecord[Self.schemaVersionField] as? NSNumber)?.intValue ??
            PasskeyBackupContract.schemaVersion

        return try PasskeyBackupEncryptedRecord(
            storageKey: normalizedStorageKey,
            walletId: walletId,
            accountName: accountName,
            createdAtMillis: createdAtMillis,
            encryptedPayload: encryptedPayload,
            schemaVersion: schemaVersion
        )
    }

    func deletePasskeyBackup(storageKey: String) async throws {
        let normalizedStorageKey = try PasskeyBackupContract.validateStorageKey(storageKey)
        try await requireAvailableCloudKitAccount()
        try await database.deleteRecord(recordID: CKRecord.ID(recordName: normalizedStorageKey))
    }

    private func requireAvailableCloudKitAccount() async throws {
        guard try await accountStatusProvider.accountStatus() == .available else {
            throw PasskeyBackupError.unavailableCloudKitAccount
        }
    }

    private func encryptedPayload(from record: CKRecord) -> Data? {
        if let payload = record[Self.encryptedPayloadField] as? Data {
            return payload
        }

        if let payload = record[Self.encryptedPayloadField] as? NSData {
            return payload as Data
        }

        return nil
    }

    private func stringField(_ field: String, from record: CKRecord) throws -> String {
        let rawValue: String?
        if let value = record[field] as? String {
            rawValue = value
        } else if let value = record[field] as? NSString {
            rawValue = value as String
        } else {
            rawValue = nil
        }

        guard let value = rawValue,
              !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw PasskeyBackupError.malformedChallengeServiceResponse
        }

        return value
    }

    private func int64Field(_ field: String, from record: CKRecord) throws -> Int64 {
        guard let value = record[field] as? NSNumber else {
            throw PasskeyBackupError.malformedChallengeServiceResponse
        }

        return value.int64Value
    }
}
