import Foundation

/// The encrypted file records an import recipe, including the original password rule and exact paths.
public enum WalletFileMaterial: Codable, Sendable {
    case phrase(words: [String], options: DerivationOptions)
    case seed(hex: String, ecosystem: Ecosystem, options: DerivationOptions)
    case keystore(data: Data, password: String)

    public var source: WalletImportSource {
        switch self {
        case let .phrase(words, options): return .mnemonic(words: words, options: options)
        case let .seed(hex, ecosystem, options): return .seed(hex: hex, ecosystem: ecosystem, options: options)
        case let .keystore(data, password): return .json(data: data, password: password)
        }
    }
}

public extension WalletServicing {
    func backupMaterial(_ id: WalletID, approval: UserApproval) async throws -> WalletFileMaterial {
        let backup = try await exportMnemonic(id, approval: approval)
        return .phrase(words: backup.words, options: backup.options)
    }
}
