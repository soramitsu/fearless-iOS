import BigInt
import CoreFoundation
import Foundation
import WalletCore

struct SolanaBlockhashValidity: Codable {
    let slot: UInt64
    let lastValidBlockHeight: UInt64
    let sender: String?
    var accountDeposit: UInt64? = nil
}

struct SolanaRPCAccount {
    let lamports: UInt64
    let owner: String
    let space: UInt64
    let executable: Bool

    var canTransferSOL: Bool {
        owner == "11111111111111111111111111111111" && !executable && space == 0
    }
}

extension NetworkServices {
    static let solanaMainnetGenesis = "5eykt4UsFv8P8NJdTREpY1vzqKqZKvdpKuc147dw2N9d"

    // JSONSerialization bridges booleans to NSNumber as well. Only an unsigned
    // integer is meaningful for lamports, including values above 2^53.
    static func solanaInteger(_ value: Any?) throws -> UInt64 {
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(),
              let integer = UInt64(number.stringValue) else {
            throw WalletError.network("Invalid integer in the Solana RPC response.")
        }
        return integer
    }

    func solanaQuote(_ chain: ChainID, sender: String, recipient: String, lamports: UInt64) async throws -> Quote {
        try await solanaMessageQuote(chain, sender: sender, deposit: 0) { hash in
            try SolanaWire.transferMessage(sender: sender, recipient: recipient, lamports: lamports, blockhash: hash)
        }
    }

    func solanaMessageQuote(_ chain: ChainID, sender: String, deposit: UInt64, build: (String) throws -> Data) async throws -> Quote {
        let commitment = ["commitment": "confirmed"]
        let latest = try await rpc(chain, "getLatestBlockhash", [commitment]) as? [String: Any]
        guard let value = latest?["value"] as? [String: Any], let hash = value["blockhash"] as? String else {
            throw WalletError.network("Missing Solana blockhash.")
        }
        let message = try build(hash)
        let response = try await rpc(chain, "getFeeForMessage", [message.base64EncodedString(), commitment]) as? [String: Any]
        let context = latest?["context"] as? [String: Any]
        let validity = try SolanaBlockhashValidity(slot: Self.solanaInteger(context?["slot"]),
                                                 lastValidBlockHeight: Self.solanaInteger(value["lastValidBlockHeight"]), sender: sender,
                                                 accountDeposit: deposit == 0 ? nil : deposit)
        let (total, overflow) = try Self.solanaInteger(response?["value"]).addingReportingOverflow(deposit)
        guard !overflow else { throw WalletError.network("Invalid Solana account deposit.") }
        return .solana(message: message, fee: total, validity: validity)
    }

    func solanaAccount(_ address: String, on chain: ChainID) async throws -> SolanaRPCAccount? {
        let options: [String: Any] = ["encoding": "base64", "commitment": "confirmed", "dataSlice": ["offset": 0, "length": 0]]
        let result = try await rpc(chain, "getAccountInfo", [address, options]) as? [String: Any]
        if result?["value"] is NSNull { return nil }
        guard let account = result?["value"] as? [String: Any], let executable = account["executable"] as? Bool,
              let owner = account["owner"] as? String, SolanaWire.decode(owner) != nil else {
            throw WalletError.network("Invalid Solana account information.")
        }
        return try SolanaRPCAccount(lamports: Self.solanaInteger(account["lamports"]), owner: owner,
                                    space: Self.solanaInteger(account["space"]), executable: executable)
    }

    func solanaRecipientBalance(_ address: String, on chain: ChainID) async throws -> BigUInt {
        guard let account = try await solanaAccount(address, on: chain) else { return 0 }
        guard !account.executable, account.owner != "TokenkegQfeZyiNwAJbNbGKPFXCWuBvf9Ss623VQ5DA",
              account.owner != "TokenzQdBNbLqP5VEhdkAS6EPFLC1PHnBqCXEpPxuEb" else {
            throw WalletError.invalidAddress("Enter the recipient’s Solana wallet address. This address belongs to a program or token account.")
        }
        return BigUInt(account.lamports)
    }

    func submitSolana(_ bytes: Data, hash: String, on chain: ChainID) async throws {
        let options: [String: Any] = ["encoding": "base64", "skipPreflight": false, "preflightCommitment": "confirmed"]
        do {
            let signature = try await rpc(chain, "sendTransaction", [bytes.base64EncodedString(), options], write: true)
            guard signature as? String == hash else {
                throw WalletError.network("Unexpected Solana signature. Check Activity before retrying.")
            }
        } catch let fault as RPCFault {
            // Only a definite signature or preflight failure establishes rejection.
            // Transport and node errors leave the locally signed transaction pending.
            if fault.code == -32002 || fault.code == -32003 {
                if fault.message.localizedCaseInsensitiveContains("already been processed") { return }
                throw WalletError.transferRejected(fault.message)
            }
            throw WalletError.network(fault.message)
        }
    }

    func solanaFinality(_ signature: String, on chain: ChainID, validity: SolanaBlockhashValidity? = nil) async throws -> FinalityRead {
        let result = try await rpc(chain, "getSignatureStatuses", [[signature], ["searchTransactionHistory": true]]) as? [String: Any]
        guard let values = result?["value"] as? [Any], values.count == 1 else { return .waiting }
        if values[0] is NSNull, let validity {
            // A missing signature can still land until the blockhash expires. A
            // lagging or pruned node cannot establish that the payment expired.
            let epoch = try await rpc(chain, "getEpochInfo", [["commitment": "finalized"]]) as? [String: Any]
            guard try Self.solanaInteger(epoch?["blockHeight"]) > validity.lastValidBlockHeight,
                  try await Self.solanaInteger(rpc(chain, "getFirstAvailableBlock")) <= validity.slot else { return .waiting }
            let latest = try await rpc(chain, "getSignatureStatuses", [[signature], ["searchTransactionHistory": true]]) as? [String: Any]
            let context = latest?["context"] as? [String: Any]
            if try Self.solanaInteger(context?["slot"]) >= Self.solanaInteger(epoch?["absoluteSlot"]),
               let statuses = latest?["value"] as? [Any], statuses.count == 1, statuses[0] is NSNull {
                throw WalletError.transferRejected("The Solana transaction expired before confirmation.")
            }
        }
        guard let status = values[0] as? [String: Any], status["confirmationStatus"] as? String == "finalized",
              let error = status["err"] else { return .waiting }
        guard error is NSNull else { throw WalletError.transferRejected("The Solana transaction failed on chain.") }
        return .confirmed(nil)
    }
}
