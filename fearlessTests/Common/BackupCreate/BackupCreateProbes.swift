import Foundation
import RobinHood
import SoraKeystore
import SSFCloudStorage
import SSFModels
import XCTest
@testable import fearless

enum BackupCreateFixtureError: Error { case cloud, repository, export }

final class BackupCreateKeychain: KeystoreProtocol {
    var values: [String: Data] = [:]
    var reads: [String] = []
    var failures: [String: Error] = [:]
    func addKey(_ key: Data, with identifier: String) throws {
        values[identifier] = key
    }

    func updateKey(_ key: Data, with identifier: String) throws {
        values[identifier] = key
    }

    func fetchKey(for identifier: String) throws -> Data {
        reads.append(identifier)
        if let failure = failures[identifier] {
            throw failure
        }
        guard let value = values[identifier] else { throw KeystoreError.noKeyFound }
        return value
    }

    func checkKey(for identifier: String) throws -> Bool {
        values[identifier] != nil
    }

    func deleteKey(for identifier: String) throws {
        values.removeValue(forKey: identifier)
    }
}

final class BackupCreateSecretProbe: SecretStoreManagerProtocol {
    var available = false
    var requested: [String] = []
    func checkSecret(for identifier: String) -> Bool {
        requested.append(identifier)
        return available
    }

    func loadSecret(
        for _: String, completionQueue: DispatchQueue,
        completionBlock: @escaping (SecretDataRepresentable?) -> Void
    ) {
        completionQueue.async { completionBlock(nil) }
    }

    func saveSecret(
        _: SecretDataRepresentable, for _: String, completionQueue: DispatchQueue,
        completionBlock: @escaping (Bool) -> Void
    ) {
        completionQueue.async { completionBlock(true) }
    }

    func removeSecret(
        for _: String, completionQueue: DispatchQueue, completionBlock: @escaping (Bool) -> Void
    ) {
        completionQueue.async { completionBlock(true) }
    }

    func checkSecret(
        for identifier: String, completionQueue: DispatchQueue, completionBlock: @escaping (Bool) -> Void
    ) {
        let value = checkSecret(for: identifier)
        completionQueue.async { completionBlock(value) }
    }
}

final class BackupCreateCloudProbe: CloudStorageServiceProtocol {
    struct Call { let account: OpenBackupAccount; let password: String }
    private let lock = NSLock()
    private var recorded: [Call] = []
    private var held: [(OpenBackupAccount, CheckedContinuation<OpenBackupAccount, Error>)] = []
    private var closed = false
    var isUserAuthorized = true
    var hold = false
    private var storedFailure: Error?
    var failure: Error? {
        get { lock.withLock { storedFailure } }
        set { lock.withLock { storedFailure = newValue } }
    }

    var changeReadback: (inout OpenBackupAccount) -> Void = { _ in }
    var onCall: (() -> Void)?
    var calls: [Call] {
        lock.withLock { recorded }
    }

    func signInIfNeeded() async throws -> CloudStorageAccountState {
        .authorized
    }

    func getBackupAccounts() async throws -> [OpenBackupAccount] {
        []
    }

    func saveBackup(account _: OpenBackupAccount, password _: String) async throws {
        throw BackupCreateFixtureError.cloud
    }

    func saveBackupAndImport(account: OpenBackupAccount, password: String) async throws -> OpenBackupAccount {
        guard !lock.withLock({ closed }) else { throw CancellationError() }
        lock.withLock { recorded.append(Call(account: account, password: password)) }
        if hold {
            return try await withCheckedThrowingContinuation { continuation in
                let rejected = lock.withLock {
                    if closed {
                        return true
                    }
                    held.append((account, continuation))
                    return false
                }
                if rejected {
                    continuation.resume(throwing: CancellationError())
                } else {
                    onCall?()
                }
            }
        }
        onCall?()
        if let failure {
            throw failure
        }
        var copy = account
        changeReadback(&copy)
        return copy
    }

    func release() {
        let pending = lock.withLock { () -> [(OpenBackupAccount, CheckedContinuation<OpenBackupAccount, Error>)] in
            defer { held.removeAll() }
            return held
        }
        for (account, continuation) in pending {
            if let failure {
                continuation.resume(throwing: failure)
            } else {
                var copy = account
                changeReadback(&copy)
                continuation.resume(returning: copy)
            }
        }
    }

    func close() {
        lock.withLock { closed = true }
        failure = CancellationError()
        release()
    }

    func importBackup(account: OpenBackupAccount, password _: String) async throws -> OpenBackupAccount {
        account
    }

    func deleteBackup(account _: OpenBackupAccount) async throws {}
    func disconnect() {}
}

final class BackupCreateExportProbe: KeystoreExportWrapperProtocol {
    struct Call {
        let account: fearless.ChainAccountResponse
        let password: String?
        let address: String
        let metaId: String
        let accountId: Data?
        let genesis: String?
    }

    var calls: [Call] = []
    var failIndex: Int?
    var invalidIndex: Int?
    // This test witness must match the six-argument KeystoreExportWrapperProtocol API.
    // swiftlint:disable:next function_parameter_count
    func export(
        chainAccount: fearless.ChainAccountResponse, password: String?, address: String,
        metaId: String, accountId: Data?, genesisHash: String?
    ) throws -> Data {
        let index = calls.count
        calls.append(Call(
            account: chainAccount,
            password: password,
            address: address,
            metaId: metaId,
            accountId: accountId,
            genesis: genesisHash
        ))
        if failIndex == index {
            throw BackupCreateFixtureError.export
        }
        if invalidIndex == index {
            return Data([0xFF])
        }
        return Data((chainAccount.isEthereumBased ? "synthetic-ethereum-json" : "synthetic-substrate-json").utf8)
    }
}

final class BackupCreateOutput: BackupCreatePasswordInteractorOutput {
    func didComplete(accountsNotRestored _: [ChainAccountModel]) { didComplete() }

    let terminal = XCTestExpectation(description: "Backup terminal outcome")
    var errors: [Error] = []
    var completions = 0
    var mainThreadFlags: [Bool] = []
    func didReceive(error: Error) {
        errors.append(error)
        mainThreadFlags.append(Thread.isMainThread)
        terminal.fulfill()
    }

    func didComplete() {
        completions += 1
        mainThreadFlags.append(Thread.isMainThread)
        terminal.fulfill()
    }
}

final class BackupCreateOperations: OperationManagerProtocol {
    let queue = OperationQueue()
    private let lock = NSLock()
    private var recorded: [[Operation]] = []
    private var closed = false
    var recordOnly = false
    var batches: [[Operation]] {
        lock.withLock { recorded }
    }

    init() {
        queue.maxConcurrentOperationCount = 1
    }

    func enqueue(operations: [Operation], in _: OperationMode) {
        let rejected = lock.withLock {
            if closed {
                return true
            }
            recorded.append(operations)
            if !recordOnly {
                queue.addOperations(operations, waitUntilFinished: false)
            }
            return false
        }
        if rejected {
            for operation in operations {
                operation.completionBlock = nil
                operation.cancel()
            }
            return
        }
    }

    func close() {
        lock.withLock { closed = true }
        queue.cancelAllOperations()
        queue.waitUntilAllOperationsAreFinished()
        for operation in batches.flatMap({ $0 }) {
            operation.completionBlock = nil
            operation.cancel()
        }
        lock.withLock { recorded.removeAll() }
    }
}
