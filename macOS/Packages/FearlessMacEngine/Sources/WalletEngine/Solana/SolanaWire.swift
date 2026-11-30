import CryptoKit
import Foundation
import IrohaCrypto
import WalletCore

enum SolanaWire {
    private static let systemProgram = Data(repeating: 0, count: 32)

    static func base58(_ data: Data) -> String {
        (data as NSData).toBase58()
    }

    /// The native Base58 decoder accepts valid prefixes. Require an exact, bounded round trip.
    static func decode(_ value: String, byteCount: Int = 32) -> Data? {
        guard byteCount == 32 || byteCount == 64,
              (byteCount ... (byteCount * 138 / 100 + 1)).contains(value.utf8.count) else { return nil }
        let bytes = NSData(base58String: value) as Data
        return bytes.count == byteCount && base58(bytes) == value ? bytes : nil
    }

    static func transferMessage(sender: String, recipient: String, lamports: UInt64, blockhash: String) throws -> Data {
        guard let from = decode(sender), from != systemProgram else { throw WalletError.invalidAddress("Invalid Solana sender.") }
        guard let to = decode(recipient), to != systemProgram else {
            throw WalletError.invalidAddress("Enter a valid Solana recipient account.")
        }
        guard let hash = decode(blockhash) else { throw WalletError.network("Invalid recent Solana blockhash.") }
        // An empty send draft obtains a network fee for a zero-lamport self-transfer.
        // Solana compiles repeated instruction accounts to one key and two matching indices.
        let sameAccount = from == to
        let systemProgramIndex: UInt8 = sameAccount ? 1 : 2
        let recipientIndex: UInt8 = sameAccount ? 0 : 1
        var message = Data([1, 0, 1, systemProgramIndex + 1])
        message.append(from)
        if !sameAccount {
            message.append(to)
        }
        message.append(systemProgram)
        message.append(hash)
        message.append(contentsOf: [1, systemProgramIndex, 2, 0, recipientIndex, 12, 2, 0, 0, 0])
        var amount = lamports.littleEndian
        withUnsafeBytes(of: &amount) { message.append(contentsOf: $0) }
        return message
    }

    static func transaction(message: Data, signature: Data) throws -> Data {
        guard signature.count == 64, message.count >= 36, message.starts(with: [1, 0, 1]),
              let payer = try? Curve25519.Signing.PublicKey(rawRepresentation: message.dropFirst(4).prefix(32)),
              payer.isValidSignature(signature, for: message) else {
            throw WalletError.transferRejected("The signature does not match the reviewed Solana transfer.")
        }
        return Data([1]) + signature + message
    }
}
