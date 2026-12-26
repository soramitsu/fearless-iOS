import Foundation
import Security

/// One synchronizable generic password per encrypted file. Access always uses the app's own access group.
public struct WalletBackupPassphraseStore: Sendable {
    let service: String

    public init(service: String = "jp.co.soramitsu.fearlesswallet.file-backup-passphrase.v1") {
        self.service = service
    }

    private func query(salt: Data) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecUseDataProtectionKeychain as String: true,
            kSecAttrService as String: service,
            kSecAttrAccount as String: salt.base64EncodedString(),
            kSecAttrSynchronizable as String: true
        ]
    }

    public func save(_ passphrase: String, salt: Data) throws {
        var item = query(salt: salt)
        item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlocked
        item[kSecValueData as String] = Data(passphrase.utf8)
        let status = SecItemAdd(item as CFDictionary, nil)
        guard status == errSecSuccess || status == errSecDuplicateItem,
              try read(salt: salt) == passphrase else { throw WalletBackupFileError.keychain }
    }

    public func read(salt: Data) throws -> String {
        var item = query(salt: salt)
        item[kSecReturnData as String] = true
        var result: CFTypeRef?
        guard SecItemCopyMatching(item as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data, let passphrase = String(data: data, encoding: .utf8) else {
            throw WalletBackupFileError.keychain
        }
        return passphrase
    }
}
