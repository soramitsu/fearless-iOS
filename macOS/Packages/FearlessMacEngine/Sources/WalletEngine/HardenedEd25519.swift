import CryptoKit
import Foundation
import SSFCrypto

/// Derives a SLIP-0010 Ed25519 private key along the ecosystem’s hardened BIP44 path.
enum HardenedEd25519 {
    static func derive(mnemonic: String, passphrase: String, children: [UInt32]) throws -> Curve25519.Signing.PrivateKey {
        let seed = try BIP32SeedFactory().deriveSeed(from: mnemonic, password: passphrase).seed
        var node = Data(HMAC<SHA512>.authenticationCode(
            for: seed, using: SymmetricKey(data: Data("ed25519 seed".utf8))
        ))
        for child in children {
            var index = (child | 0x8000_0000).bigEndian
            var input = Data([0]) + node.prefix(32)
            withUnsafeBytes(of: &index) { input.append(contentsOf: $0) }
            node = Data(HMAC<SHA512>.authenticationCode(for: input, using: SymmetricKey(data: node.suffix(32))))
        }
        return try Curve25519.Signing.PrivateKey(rawRepresentation: node.prefix(32))
    }
}
