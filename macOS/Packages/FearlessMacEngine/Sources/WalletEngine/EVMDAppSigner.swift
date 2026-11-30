import Foundation
import SSFModels
import WalletCore

extension EngineStore: EVMDAppSigning {
    nonisolated func review(message: String) throws -> String {
        let invalid = WalletError.transferRejected("This website requested a message that cannot be displayed as plain text.")
        let hex = message.utf8.dropFirst(2)
        guard message.hasPrefix("0x"), (2...8192).contains(hex.count), hex.count.isMultiple(of: 2),
              hex.allSatisfy({ (48...57).contains($0) || (65...70).contains($0) || (97...102).contains($0) }),
              let bytes = try? Data(hexStringSSF: message), let text = String(data: bytes, encoding: .utf8),
              text.utf8.elementsEqual(bytes),
              text.unicodeScalars.allSatisfy({ $0 == "\n" || !CharacterSet.controlCharacters.contains($0) }),
              !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw invalid }
        return text
    }

    func sign(message: String, address: String, walletID: WalletID, approval: UserApproval) async throws -> String {
        let owner = try self.address(of: walletID, on: "eip155:1")
        guard address.utf8.count == owner.utf8.count, owner.lowercased() == address.lowercased() else {
            throw WalletError.transferRejected("This wallet does not own the account approved for the website.")
        }
        let reviewed = try review(message: message)
        // The existing EVM signer hashes the preimage with Keccak-256. EIP-191 counts UTF-8 bytes.
        let prefix = Data("\u{19}Ethereum Signed Message:\n\(reviewed.utf8.count)".utf8)
        var signature = try await sign(prefix + Data(reviewed.utf8), walletID: walletID, ecosystem: .evm, approval: approval)
        guard signature.count == 65, let parity = signature.last, parity <= 1 else {
            throw WalletError.transferRejected("Invalid Ethereum signature.")
        }
        signature[64] = 27 + parity
        return signature.toHex(includePrefix: true)
    }
}
