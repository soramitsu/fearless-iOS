import CryptoKit
import Foundation
import SSFCrypto

/// The first universal wallet account at m/44'/coin_type'/0'/0'.
enum HardenedEd25519 {
    static func derive(mnemonic: String, passphrase: String, coinType: UInt32) throws -> Curve25519.Signing.PrivateKey {
        let seed = try BIP32SeedFactory().deriveSeed(from: mnemonic, password: passphrase).seed
        var node = Data(HMAC<SHA512>.authenticationCode(
            for: seed, using: SymmetricKey(data: Data("ed25519 seed".utf8))
        ))
        for child: UInt32 in [44, coinType, 0, 0] {
            var index = (child | 0x8000_0000).bigEndian
            var input = Data([0]) + node.prefix(32)
            withUnsafeBytes(of: &index) { input.append(contentsOf: $0) }
            node = Data(HMAC<SHA512>.authenticationCode(for: input, using: SymmetricKey(data: node.suffix(32))))
        }
        return try Curve25519.Signing.PrivateKey(rawRepresentation: node.prefix(32))
    }
}
