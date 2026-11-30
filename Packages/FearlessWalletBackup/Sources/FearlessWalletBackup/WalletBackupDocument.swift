import Foundation

public enum WalletBackupDocument {
    /// Read a bounded amount even if the file provider changes the file after selection.
    public static func read(_ url: URL) throws -> Data {
        let scoped = url.startAccessingSecurityScopedResource()
        defer {
            if scoped {
                url.stopAccessingSecurityScopedResource()
            }
        }
        var coordinationError: NSError?
        var result: Result<Data, Error>?
        NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &coordinationError) { file in
            result = Result {
                guard try file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
                    throw WalletBackupFileError.invalidFile
                }
                let handle = try FileHandle(forReadingFrom: file)
                defer { try? handle.close() }
                var bytes = Data()
                while let chunk = try handle.read(upToCount: min(65536, WalletBackupFile.maxSize + 1 - bytes.count)),
                      !chunk.isEmpty {
                    bytes.append(chunk)
                    guard bytes.count <= WalletBackupFile.maxSize else { throw WalletBackupFileError.invalidFile }
                }
                return bytes
            }
        }
        if let coordinationError {
            throw coordinationError
        }
        guard let result else { throw WalletBackupFileError.invalidFile }
        return try result.get()
    }

    public static func writeVerified(_ ciphertext: Data, to url: URL) throws {
        let scoped = url.startAccessingSecurityScopedResource()
        defer {
            if scoped {
                url.stopAccessingSecurityScopedResource()
            }
        }
        try ciphertext.write(to: url, options: [.atomic])
        guard try read(url) == ciphertext else { throw WalletBackupFileError.invalidFile }
    }

    static func stage(_ ciphertext: Data) throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
            UUID().uuidString,
            isDirectory: true
        )
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        let file = directory.appendingPathComponent("Fearless Wallet.fearlessbackup")
        do {
            try ciphertext.write(to: file, options: [.atomic, .completeFileProtection])
            return file
        } catch {
            try? FileManager.default.removeItem(at: directory)
            throw error
        }
    }
}
