import CryptoKit
import Darwin
import Foundation

/// App-private, append-only retention of public signed payment bytes. A completed local
/// write is acknowledged only after both the file and its directory have been synchronized.
/// Partial/corrupt histories are retained and block the affected scope; they are never truncated.
final class SolanaPendingBroadcastJournal {
    enum Boundary { case afterWrite, afterFileSync }
    private static let processLock = NSLock()
    private static let directoryName = "solana-pending-v1"
    private static let maximumBytes = 64 * 1024 * 1024
    private let directoryURL: URL
    private let directoryFD: Int32
    private let lockFD: Int32
    private let fileSync: (Int32) -> Int32
    private let directorySync: (Int32) -> Int32
    private let boundaryHook: (Boundary) throws -> Void

    static func applicationSupport() throws -> SolanaPendingBroadcastJournal {
        let parent = try FileManager.default.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: parent.path)
        // A newly created Application Support directory must also have an acknowledged name.
        let ancestor = Darwin.open(parent.deletingLastPathComponent().path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
        guard ancestor >= 0 else { throw SolanaPendingBroadcastStoreError.notPersisted }
        defer { _ = Darwin.close(ancestor) }
        guard Darwin.fsync(ancestor) == 0 else { throw SolanaPendingBroadcastStoreError.notPersisted }
        return try SolanaPendingBroadcastJournal(parentDirectoryURL: parent)
    }

    init(
        parentDirectoryURL: URL,
        parentSync: (Int32) -> Int32 = { Darwin.fsync($0) },
        fileSync: @escaping (Int32) -> Int32 = { Darwin.fsync($0) },
        directorySync: @escaping (Int32) -> Int32 = { Darwin.fsync($0) },
        boundaryHook: @escaping (Boundary) throws -> Void = { _ in }
    ) throws {
        let parent = Darwin.open(parentDirectoryURL.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
        guard parent >= 0 else { throw SolanaPendingBroadcastStoreError.notPersisted }
        defer { _ = Darwin.close(parent) }
        try Self.requireDirectory(parent)
        guard Darwin.mkdirat(parent, Self.directoryName, mode_t(S_IRWXU)) == 0 || errno == EEXIST else {
            throw SolanaPendingBroadcastStoreError.notPersisted
        }
        let directory = Darwin.openat(parent, Self.directoryName, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
        guard directory >= 0 else { throw SolanaPendingBroadcastStoreError.notPersisted }
        do {
            try Self.requireDirectory(directory)
            var url = parentDirectoryURL.appendingPathComponent(Self.directoryName, isDirectory: true)
            var values = URLResourceValues(); values.isExcludedFromBackup = true
            try url.setResourceValues(values)
            try FileManager.default.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: url.path)
            let lock = Darwin.openat(directory, ".lock", O_RDWR | O_CREAT | O_NOFOLLOW, mode_t(S_IRUSR | S_IWUSR))
            guard lock >= 0 else { throw SolanaPendingBroadcastStoreError.notPersisted }
            do {
                try Self.requireFile(lock, maximum: 0)
                guard directorySync(directory) == 0, parentSync(parent) == 0 else {
                    throw SolanaPendingBroadcastStoreError.notPersisted
                }
            } catch { _ = Darwin.close(lock); throw error }
            directoryURL = url
            directoryFD = directory; lockFD = lock
            self.fileSync = fileSync; self.directorySync = directorySync; self.boundaryHook = boundaryHook
        } catch { _ = Darwin.close(directory); throw error }
    }

    deinit {
        Self.processLock.lock(); defer { Self.processLock.unlock() }
        _ = Darwin.close(lockFD); _ = Darwin.close(directoryFD)
    }

    /// All reads/CAS/migration remain under the same process and file lock. No RPC await is allowed here.
    func withState<T>(for scope: SolanaPendingBroadcastScope, _ action: (State) throws -> T) throws -> T {
        Self.processLock.lock(); defer { Self.processLock.unlock() }
        try setFileLock(type: Int16(F_WRLCK), command: F_SETLKW)
        defer { try? setFileLock(type: Int16(F_UNLCK), command: F_SETLK) }
        try requireDirectoryIdentity()
        try Self.requireFile(lockFD, maximum: 0)
        let scopeBytes = try JSONSerialization.data(withJSONObject: [scope.walletId, scope.chainId])
        let name = Self.digest(scopeBytes) + ".journal"
        let file = Darwin.openat(
            directoryFD,
            name,
            O_RDWR | O_CREAT | O_APPEND | O_NOFOLLOW | O_NONBLOCK,
            mode_t(S_IRUSR | S_IWUSR)
        )
        guard file >= 0 else { throw SolanaPendingBroadcastStoreError.notPersisted }
        defer { _ = Darwin.close(file) }
        try Self.requireFile(file, maximum: Self.maximumBytes)
        let state = try State(file: file, scope: scope, journal: self)
        defer { state.isOpen = false }
        // Reopening a complete-looking write after an uncertain acknowledgement must not
        // bypass the barrier. This also acknowledges the name of a newly created empty file.
        try synchronize(file)
        return try action(state)
    }

    private func requireDirectoryIdentity() throws {
        var path = stat(); var descriptor = stat()
        guard Darwin.lstat(directoryURL.path, &path) == 0, Darwin.fstat(directoryFD, &descriptor) == 0,
              path.st_mode & S_IFMT == S_IFDIR, path.st_dev == descriptor.st_dev, path.st_ino == descriptor.st_ino else {
            throw SolanaPendingBroadcastStoreError.notPersisted
        }
        try Self.requireDirectory(directoryFD)
    }

    private func setFileLock(type: Int16, command: Int32) throws {
        var request = flock()
        request.l_type = type; request.l_whence = Int16(SEEK_SET)
        while Darwin.fcntl(lockFD, command, &request) != 0 {
            if errno != EINTR {
                throw SolanaPendingBroadcastStoreError.notPersisted
            }
        }
    }

    private func synchronize(_ file: Int32) throws {
        guard fileSync(file) == 0, directorySync(directoryFD) == 0 else {
            throw SolanaPendingBroadcastStoreError.notPersisted
        }
    }

    final class State {
        private let file: Int32
        private let scope: SolanaPendingBroadcastScope
        private unowned let journal: SolanaPendingBroadcastJournal
        private(set) var bytes: Data?
        private(set) var revision = ""
        private var sequence = 0
        private var byteCount = 0
        fileprivate var isOpen = true

        fileprivate init(
            file: Int32,
            scope: SolanaPendingBroadcastScope,
            journal: SolanaPendingBroadcastJournal
        ) throws {
            self.file = file; self.scope = scope; self.journal = journal
            guard Darwin.lseek(file, 0, SEEK_SET) == 0 else { throw SolanaPendingBroadcastStoreError.notPersisted }
            var data = Data(); var buffer = [UInt8](repeating: 0, count: 16384)
            while true {
                let count = Darwin.read(file, &buffer, buffer.count)
                if count < 0, errno == EINTR {
                    continue
                }
                guard count >= 0 else { throw SolanaPendingBroadcastStoreError.notPersisted }
                if count == 0 {
                    break
                }
                data.append(contentsOf: buffer.prefix(count))
                guard data.count <= SolanaPendingBroadcastJournal.maximumBytes else {
                    throw SolanaPendingBroadcastStoreError.unreadableRecord
                }
            }
            byteCount = data.count
            guard data.isEmpty || data.last == 0x0A else { throw SolanaPendingBroadcastStoreError.unreadableRecord }
            for line in data.split(separator: 0x0A, omittingEmptySubsequences: false).dropLast() {
                guard line.count > 65, line[line.startIndex + 64] == 0x20 else {
                    throw SolanaPendingBroadcastStoreError.unreadableRecord
                }
                let payload = Data(line.dropFirst(65))
                let hash = String(decoding: line.prefix(64), as: UTF8.self)
                guard hash == SolanaPendingBroadcastJournal.digest(payload) else {
                    throw SolanaPendingBroadcastStoreError.unreadableRecord
                }
                let entry = try JSONDecoder().decode(Entry.self, from: payload)
                guard entry.version == 1, entry.walletId == scope.walletId, entry.chainId == scope.chainId,
                      entry.sequence == sequence + 1, entry.previous == revision else {
                    throw SolanaPendingBroadcastStoreError.unreadableRecord
                }
                bytes = entry.record; sequence = entry.sequence; revision = hash
            }
        }

        func append(_ value: Data?) throws {
            guard isOpen else { throw SolanaPendingBroadcastStoreError.notPersisted }
            let entry = Entry(
                version: 1,
                walletId: scope.walletId,
                chainId: scope.chainId,
                sequence: sequence + 1,
                previous: revision,
                record: value
            )
            let encoder = JSONEncoder(); encoder.outputFormatting = .sortedKeys
            let payload = try encoder.encode(entry)
            let hash = SolanaPendingBroadcastJournal.digest(payload)
            var frame = Data((hash + " ").utf8); frame.append(payload); frame.append(0x0A)
            guard frame.count <= 65536, byteCount + frame.count <= SolanaPendingBroadcastJournal.maximumBytes else {
                throw SolanaPendingBroadcastStoreError.notPersisted
            }
            try frame.withUnsafeBytes { pointer in
                var offset = 0
                while offset < pointer.count {
                    let count = Darwin.write(file, pointer.baseAddress!.advanced(by: offset), pointer.count - offset)
                    if count < 0, errno == EINTR {
                        continue
                    }
                    guard count > 0 else { throw SolanaPendingBroadcastStoreError.notPersisted }
                    offset += count
                }
            }
            try journal.boundaryHook(.afterWrite)
            guard journal.fileSync(file) == 0 else { throw SolanaPendingBroadcastStoreError.notPersisted }
            try journal.boundaryHook(.afterFileSync)
            guard journal.directorySync(journal.directoryFD) == 0 else {
                throw SolanaPendingBroadcastStoreError.notPersisted
            }
            bytes = value; sequence = entry.sequence; revision = hash; byteCount += frame.count
        }
    }

    private struct Entry: Codable {
        let version: Int
        let walletId: String
        let chainId: String
        let sequence: Int
        let previous: String
        let record: Data?
    }

    private static func digest(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private static func requireDirectory(_ file: Int32) throws {
        var status = stat()
        guard Darwin.fstat(file, &status) == 0, status.st_mode & S_IFMT == S_IFDIR,
              status.st_mode & 0o077 == 0, status.st_uid == getuid() else {
            throw SolanaPendingBroadcastStoreError.notPersisted
        }
    }

    private static func requireFile(_ file: Int32, maximum: Int) throws {
        var status = stat()
        guard Darwin.fstat(file, &status) == 0, status.st_mode & S_IFMT == S_IFREG,
              status.st_mode & 0o077 == 0, status.st_uid == getuid(), status.st_nlink == 1,
              status.st_size >= 0, status.st_size <= off_t(maximum) else {
            throw SolanaPendingBroadcastStoreError.unreadableRecord
        }
    }
}
