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

public struct MacWalletRecoveryFile: Codable, Sendable {
    public let format: String
    public let name: String
    public let addresses: WalletAddressPreview
    public let material: WalletFileMaterial

    public init(name: String, addresses: WalletAddressPreview, material: WalletFileMaterial) {
        format = "fearless-mac-wallet-v1"
        self.name = name
        self.addresses = addresses
        self.material = material
    }

    public func matches(_ derived: WalletAddressPreview) -> Bool {
        var expected = derived
        // The first v1 phrase backups predate Bitcoin. Check every address that version could record.
        if case .phrase = material, addresses.bitcoin == nil {
            expected.bitcoin = nil
        }
        return addresses == expected
    }

    public static func decode(_ data: Data) throws -> Self {
        guard let file = try? JSONDecoder().decode(Self.self, from: data),
              file.format == "fearless-mac-wallet-v1" else {
            throw WalletError.storage("Choose an encrypted backup created by Fearless for Mac.")
        }
        return file
    }
}
