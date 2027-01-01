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

    /// For a refreshed legacy payment, only the recent blockhash may change.
    static func samePayment(_ quoted: Data, _ current: Data) -> Bool {
        guard quoted.count >= 4, current.count == quoted.count else { return false }
        let offset = 4 + Int(quoted[3]) * 32
        return offset + 32 < quoted.count && quoted.prefix(offset) == current.prefix(offset) &&
            quoted.dropFirst(offset + 32) == current.dropFirst(offset + 32)
    }

    private static func isCheckedTokenPayment(_ message: Data) -> Bool {
        guard message.starts(with: [1, 0]), message[2] == 2 || message[2] == 5 else { return false }
        let create = message[2] == 5
        let count = Int(message[3]) - (create ? 7 : 4)
        let envelope = Data([1]) + Data(repeating: 0, count: 64) + message
        guard (1 ... SolanaTokenPlan.limit).contains(count),
              let parsed = try? SolanaCompiledTransaction(base64: envelope.base64EncodedString()),
              parsed.instructions.count == count + (create ? 1 : 0) else { return false }
        let target = count + 1
        let mint = target + 1
        let program = target + 2
        guard SolanaPrograms.isToken(parsed.keys[program]), let last = parsed.instructions.last?.data else { return false }
        // Token-2022 can name the fee that its mint withholds: a longer form of the same payment.
        let withFee = last.starts(with: [26, 1])
        guard !withFee || parsed.keys[program] == SolanaPrograms.token2022 else { return false }
        let tag = withFee ? Data([26, 1]) : Data([12]), length = withFee ? 19 : 10, precision = tag.count + 8
        if create {
            let first = parsed.instructions[0]
            guard parsed.keys[program + 2] == SolanaPrograms.system,
                  parsed.keys[program + 3] == SolanaPrograms.associated,
                  first.program == program + 3, first.data == Data([1]),
                  first.accounts == [0, target, program + 1, mint, program + 2, program] else { return false }
        }
        return parsed.instructions.suffix(count).enumerated().allSatisfy { index, instruction in
            let data = Data(instruction.data)
            return instruction.program == program && instruction.accounts == [index + 1, mint, target, 0] &&
                data.count == length && data.starts(with: tag) && data[tag.count ..< precision].contains(where: { $0 != 0 }) &&
                data[precision] == Data(last)[precision]
        }
    }

    static func transaction(message: Data, signature: Data) throws -> Data {
        guard signature.count == 64, message.count >= 36, message.count + 65 <= 1232,
              message.starts(with: [1, 0, 1]) || isCheckedTokenPayment(message),
              let payer = try? Curve25519.Signing.PublicKey(rawRepresentation: message.dropFirst(4).prefix(32)),
              payer.isValidSignature(signature, for: message) else {
            throw WalletError.transferRejected("The signature does not match the reviewed Solana transfer.")
        }
        return Data([1]) + signature + message
    }
}
