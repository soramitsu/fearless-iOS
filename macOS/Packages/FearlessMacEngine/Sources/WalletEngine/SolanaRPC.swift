import BigInt
import CoreFoundation
import Foundation
import WalletCore

struct SolanaBlockhashValidity: Codable {
    let slot: UInt64
    let lastValidBlockHeight: UInt64
    let sender: String?
    var accountDeposit: UInt64? = nil
    /// Token units that a Token-2022 mint withholds from the recipient.
    var tokenFee: UInt64? = nil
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

    func solanaMessageQuote(_ chain: ChainID, sender: String, deposit: UInt64, tokenFee: UInt64? = nil, build: (String) throws -> Data) async throws -> Quote {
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
                                                 accountDeposit: deposit == 0 ? nil : deposit, tokenFee: tokenFee)
        let (total, overflow) = try Self.solanaInteger(response?["value"]).addingReportingOverflow(deposit)
        guard !overflow else { throw WalletError.network("Invalid Solana account deposit.") }
        return .solana(message: message, fee: total, validity: validity)
    }

    /// Runs the payment on a node without sending it. Only the app's own nodes are asked.
    func simulateSolana(_ message: Data, on chain: ChainID) async throws {
        let unsigned = Data([1]) + Data(count: 64) + message
        let options: [String: Any] = ["encoding": "base64", "sigVerify": false, "replaceRecentBlockhash": true, "commitment": "confirmed"]
        let result = try await rpc(chain, "simulateTransaction", [unsigned.base64EncodedString(), options]) as? [String: Any]
        guard let value = result?["value"] as? [String: Any], let fault = value["err"] else {
            throw WalletError.network("The test run of this transfer gave no result.")
        }
        guard fault is NSNull else {
            let logs = value["logs"] as? [String] ?? []
            let detail = logs.last { $0.hasPrefix("Program log: Error") }?.dropFirst("Program log: ".count)
            throw TransferRefusal("A test run of this transfer failed, so nothing was sent. " + (detail.map(String.init) ?? "Check the recipient and the amount."))
        }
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

    func submitSolana(_ bytes: Data, hash: String, on chain: ChainID, beforeWrite: (@Sendable () async throws -> Void)? = nil) async throws {
        let options: [String: Any] = ["encoding": "base64", "skipPreflight": false, "preflightCommitment": "confirmed"]
        do {
            let signature = try await rpc(chain, "sendTransaction", [bytes.base64EncodedString(), options], write: true, beforeWrite: beforeWrite)
            guard signature as? String == hash else {
                throw WalletError.network("Unexpected Solana signature. Check Activity before retrying.")
            }
        } catch let fault as RPCFault {
            // Only a definite signature or preflight failure establishes rejection.
            // Transport and node errors leave the locally signed transaction pending.
            switch SubmissionRefusal.solana(code: fault.code, message: fault.message) {
            case .accepted: return
            case .refused: throw WalletError.transferRejected(fault.message)
            case .unknown: throw WalletError.network(fault.message)
            }
        }
    }

    func solanaFinality(_ signature: String, on chain: ChainID, validity: SolanaBlockhashValidity? = nil,
                        age: TimeInterval = 0) async throws -> FinalityRead {
        let result = try await rpc(chain, "getSignatureStatuses", [[signature], ["searchTransactionHistory": true]]) as? [String: Any]
        guard let values = result?["value"] as? [Any], values.count == 1 else { return .waiting }
        if values[0] is NSNull, let validity {
            // A missing signature can still land until the blockhash expires.
            let epoch = try await rpc(chain, "getEpochInfo", [["commitment": "finalized"]]) as? [String: Any]
            guard try Self.solanaInteger(epoch?["blockHeight"]) > validity.lastValidBlockHeight else { return .waiting }
            let answers = await solanaAnswers(signature, on: chain, since: validity.slot).map(\.answer)
            if HoldRule.solana(lastValidBlockHeight: validity.lastValidBlockHeight, answers: answers, age: age) == .nothingMoved {
                throw WalletError.transferRejected("The Solana transaction expired before confirmation.")
            }
            return .waiting
        }
        guard let status = values[0] as? [String: Any], status["confirmationStatus"] as? String == "finalized",
              let error = status["err"] else { return .waiting }
        guard error is NSNull else { throw WalletError.transferRejected("The Solana transaction failed on chain.") }
        return .confirmed(nil)
    }

    /// What each distinct host answers about a signature. One server can lag
    /// behind or have lost its history, so its "not found" alone proves nothing.
    func solanaAnswers(_ signature: String, on chain: ChainID, since slot: UInt64?) async
        -> [(answer: HoldRule.SolanaAnswer, finalized: Bool)] {
        let hosts = await distinctHosts(chain)
        return await withTaskGroup(of: (HoldRule.SolanaAnswer, Bool).self) { group in
            for host in hosts {
                group.addTask { (try? await self.solanaAnswer(signature, from: host, chain: chain, since: slot)) ?? (.unavailable, false) }
            }
            var answers: [(answer: HoldRule.SolanaAnswer, finalized: Bool)] = []
            for await (answer, finalized) in group { answers.append((answer, finalized)) }
            return answers
        }
    }

    private func solanaAnswer(_ signature: String, from host: URL, chain: ChainID, since: UInt64?) async throws -> (HoldRule.SolanaAnswer, Bool) {
        // The height comes first. A status from an older state than that height
        // could miss a payment that landed in between.
        let epoch = try await ask(host, chain, "getEpochInfo", [["commitment": "finalized"]]) as? [String: Any]
        let height = try Self.solanaInteger(epoch?["blockHeight"]), finalizedSlot = try Self.solanaInteger(epoch?["absoluteSlot"])
        let result = try await ask(host, chain, "getSignatureStatuses", [[signature], ["searchTransactionHistory": true]]) as? [String: Any]
        guard let values = result?["value"] as? [Any], values.count == 1 else { throw WalletError.network("Invalid Solana status.") }
        if let status = values[0] as? [String: Any], let error = status["err"] {
            let level = status["confirmationStatus"] as? String
            guard error is NSNull else { return (.failed(finalized: level == "finalized"), false) }
            return level == "confirmed" || level == "finalized" ? (.succeeded, level == "finalized") : (.processing, false)
        }
        let context = result?["context"] as? [String: Any]
        guard values[0] is NSNull, try Self.solanaInteger(context?["slot"]) >= finalizedSlot else { return (.unavailable, false) }
        var hasHistory = false
        if let since { hasHistory = try await Self.solanaInteger(ask(host, chain, "getFirstAvailableBlock")) <= since }
        return (.absent(height: height, hasHistory: hasHistory), false)
    }
}
