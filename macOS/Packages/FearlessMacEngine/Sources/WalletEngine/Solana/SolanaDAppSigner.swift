import Foundation
import IrohaCrypto
import WalletCore

/// Read the exact bytes a site submitted. Only sign instructions the confirmation can explain in full.
private struct ReviewedSolanaBytes {
    let message: Data
    let review: SolanaDAppReview

    init(_ payload: SolanaDAppPayload, address: String) throws {
        switch payload {
        case let .message(encoded):
            let invalid = WalletError.transferRejected("This site requested a message that cannot be displayed as plain text.")
            guard !encoded.isEmpty, encoded.utf8.count <= 2800,
                  encoded.utf8.allSatisfy({ $0 != 0 && $0 < 128 }) else { throw invalid }
            let bytes = NSData(base58String: encoded) as Data
            // A packet-sized transaction has fewer than 32 signers. Exclude its header,
            // control/format characters and non-UTF8 version prefixes from text signing.
            guard let first = bytes.first, first >= 32, bytes.count <= 2048,
                  SolanaWire.base58(bytes) == encoded, let text = String(data: bytes, encoding: .utf8),
                  text.unicodeScalars.allSatisfy({ $0 == "\n" || !CharacterSet.controlCharacters.contains($0) }),
                  !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw invalid }
            message = bytes
            review = .message(text)
        case let .transaction(encoded):
            let invalid = WalletError.transferRejected("This wallet can review single native SOL transfers. The site requested a different transaction.")
            guard encoded.utf8.count <= 1644, let wire = Data(base64Encoded: encoded),
                  wire.count <= 1232, wire.count > 65, wire.first == 1 else { throw invalid }
            let bytes = Data(wire.dropFirst(65))
            let versioned = bytes.first == 0x80
            let legacy = versioned ? Data(bytes.dropFirst().dropLast()) : bytes
            guard !versioned || bytes.last == 0, legacy.count >= 4, legacy.starts(with: [1, 0, 1]) else { throw invalid }
            let count = Int(legacy[3])
            let endKeys = 4 + 32 * count
            guard count == 2 || count == 3, legacy.count == endKeys + 32 + 18 else { throw invalid }
            let recipient = count == 2 ? address : SolanaWire.base58(legacy.subdata(in: 36..<68))
            let hash = SolanaWire.base58(legacy.subdata(in: endKeys..<(endKeys + 32)))
            let lamports = legacy.suffix(8).reversed().reduce(UInt64(0)) { ($0 << 8) | UInt64($1) }
            // Byte-for-byte reconstruction also checks the fee payer, signer, program,
            // account ordering, instruction count, data and absence of trailing instructions.
            guard try SolanaWire.transferMessage(sender: address, recipient: recipient, lamports: lamports, blockhash: hash) == legacy else { throw invalid }
            message = bytes
            review = .transfer(recipient: recipient, lamports: lamports)
        }
    }
}

extension EngineStore: SolanaDAppSigning {
    nonisolated func review(_ payload: SolanaDAppPayload, address: String) throws -> SolanaDAppReview {
        try ReviewedSolanaBytes(payload, address: address).review
    }

    func sign(_ payload: SolanaDAppPayload, address: String, walletID: WalletID, approval: UserApproval) async throws -> SolanaDAppSignature {
        guard try self.address(of: walletID, on: .solanaMainnet) == address else {
            throw WalletError.transferRejected("This wallet does not own the account approved for the website.")
        }
        let reviewed = try ReviewedSolanaBytes(payload, address: address)
        let signature = try await sign(reviewed.message, walletID: walletID, ecosystem: .solana, approval: approval)
        var transaction: String?
        if case .transfer = reviewed.review {
            transaction = (Data([1]) + signature + reviewed.message).base64EncodedString()
        }
        return SolanaDAppSignature(signature: SolanaWire.base58(signature), transaction: transaction)
    }
}
