import BigInt
import Foundation
import TonSwift
import WalletCore

extension TonNode {
    static func validate(_ address: String, network: TonNetwork) -> RecipientValidation {
        // A link can also carry a comment, an amount or a token. Keeping only its address would lose the payment.
        guard !address.contains("/transfer/"), !address.lowercased().hasPrefix("ton:") else {
            return .invalid(reason: "Payment links are not supported. Paste the address here, and the link’s text into Comment (memo).")
        }
        guard !address.contains(":"), let parsed = try? TonTransferTransactionBuilder.tonConnectAddress(address) else {
            return .invalid(reason: "Enter a TON address with a valid checksum.")
        }
        guard network == .testnet || !parsed.testOnly else {
            return .wrongNetwork(reason: "This address is for TON Testnet only.")
        }
        return .valid(normalized: address)
    }

    struct Account: Decodable {
        let address, status: String
        let balance: UInt64
        let is_suspended, is_scam, memo_required: Bool?
        let interfaces: [String]?
    }

    func account(_ raw: String, maxAge: Duration = .zero) async throws -> Account {
        let account = try JSONDecoder().decode(Account.self, from: await fetch("accounts/" + raw, maxAge: maxAge))
        guard account.address == raw, ["active", "uninit", "nonexist", "frozen"].contains(account.status) else {
            throw WalletError.network("TonAPI returned an unexpected account.")
        }
        return account
    }

    func funds(_ address: String) async throws -> Funds {
        let owner = try TonTransferTransactionBuilder.tonConnectAddress(address)
        guard owner.testOnly == (network == .testnet) else { throw WalletError.unsupportedChain }
        // A zero from TI is checked with TonAPI: TI may not have seen the account yet.
        if let indexed = await indexed(owner.raw), let value = BigUInt(indexed.ton.balance), value > 0 {
            return Funds(free: value, total: value, transferable: value, minimum: 0, exists: true)
        }
        let info = try await account(owner.raw)
        let value = BigUInt(info.balance)
        return Funds(free: value, total: value, transferable: info.is_suspended == true || info.status == "frozen" ? 0 : value,
                     minimum: 0, exists: info.status != "nonexist")
    }

    struct Party: Decodable { let address: String }
    struct Message: Decodable {
        let hash, msg_type: String
        let source, destination: Party?
        let value: UInt64
        let bounce, bounced: Bool
        let fwd_fee: UInt64
        let op_code: String?
        let decoded_body: Lossy<Order>?
    }
    /// The part of a jetton order that says how much goes to whom.
    struct Order: Decodable { let amount: String; let destination: String? }
    struct Compute: Decodable { let skipped: Bool; let skip_reason: String? }
    struct Credit: Decodable { let credit: UInt64 }
    struct Transaction: Decodable {
        let account: Party
        let hash: String
        let lt, utime: Int64
        let success, aborted, destroyed: Bool
        let total_fees: UInt64
        let in_msg: Message?
        let out_msgs: [Message]
        let compute_phase: Compute?
        let credit_phase: Credit?
        let end_status: String?

        // Funding a new wallet credits the account even though there is no code to execute.
        var accepted: Bool {
            if success && !aborted { return true }
            guard let input = in_msg, input.msg_type == "int_msg", !input.bounce, !input.bounced,
                  !destroyed, end_status == "uninit", compute_phase?.skipped == true,
                  compute_phase?.skip_reason == "cskip_no_state", out_msgs.isEmpty else { return false }
            return input.value > 0 && credit_phase?.credit == input.value
        }
    }
    struct Trace: Decodable {
        let transaction: Transaction
        let emulated: Bool?
        let children: [Trace]?
    }

    /// The wallet's own transaction, which must have run this message and sent exactly one on.
    private func root(_ trace: Trace, sender: String, signedHash: String?) throws -> (transaction: Transaction, child: Trace) {
        let tx = trace.transaction
        guard (trace.emulated == true) == (signedHash == nil), tx.account.address == sender,
              let input = tx.in_msg, input.msg_type == "ext_in_msg", input.destination?.address == sender,
              signedHash == nil || input.hash == signedHash else {
            throw WalletError.network("The TON trace does not match this payment.")
        }
        guard tx.success, !tx.aborted, !tx.destroyed else {
            throw WalletError.transferRejected("The TON wallet could not execute this payment.")
        }
        // TonAPI removes messages from out_msgs when it includes their child transactions. It adds
        // emulated ones for what has not happened yet.
        guard trace.children?.count == 1, let child = trace.children?.first, let output = child.transaction.in_msg,
              signedHash == nil || child.emulated != true, output.msg_type == "int_msg",
              tx.out_msgs.isEmpty || (tx.out_msgs.count == 1 && tx.out_msgs.first?.hash == output.hash),
              output.source?.address == sender, output.destination?.address == child.transaction.account.address,
              !output.bounced, tx.total_fees > 0 else { throw WalletError.network("TON delivery could not be verified.") }
        return (tx, child)
    }

    /// An accepted external message alone does not prove that the wallet paid the recipient.
    func check(_ trace: Trace, sender: String, recipient: String, value: UInt64, bounce: Bool,
               signedHash: String?) throws -> TokenAmount {
        let (tx, delivery) = try root(trace, sender: sender, signedHash: signedHash), child = delivery.transaction
        guard let output = child.in_msg, output.destination?.address == recipient, output.value == value, output.bounce == bounce else {
            throw WalletError.network("TON delivery could not be verified.")
        }
        let returned = child.out_msgs.contains(where: { $0.bounced }) ||
            delivery.children?.contains(where: { $0.transaction.in_msg?.bounced == true }) == true
        if returned || (signedHash == nil && !child.accepted) {
            throw WalletError.transferRejected("The TON recipient did not accept the payment.")
        }
        // Without the bounce flag the value stays with a recipient whose code failed. With it,
        // the payment is returned, but only the returning message proves that.
        guard child.accepted || !output.bounce else { throw WalletError.network("TON delivery could not be verified.") }
        return try NetworkServices.amount(BigUInt(tx.total_fees) + BigUInt(output.fwd_fee), decimals: 9)
    }

    /// Follows a jetton payment (TEP-74): the wallet orders its jetton wallet to pay, that one credits the
    /// recipient's jetton wallet, and that one tells the recipient. Returns the TON that did not come back.
    func checkJetton(_ trace: Trace, sender: String, recipient: String, units: String, from wallet: String?,
                     signedHash: String?) throws -> TokenAmount {
        let (tx, order) = try root(trace, sender: sender, signedHash: signedHash)
        guard let message = order.transaction.in_msg, message.op_code == "0x0f8a7ea5", wallet == nil || message.destination?.address == wallet,
              message.decoded_body?.value?.amount == units, message.decoded_body?.value?.destination == recipient else {
            throw WalletError.network("The TON token payment could not be verified.")
        }
        guard order.transaction.success, !order.transaction.aborted else {
            throw WalletError.transferRejected("The token’s contract refused this payment. Nothing moved except the network fee.")
        }
        guard let credit = order.children?.first(where: { $0.transaction.in_msg?.op_code == "0x178d4519" }),
              signedHash == nil || credit.emulated != true, credit.transaction.in_msg?.decoded_body?.value?.amount == units else {
            throw WalletError.network("The TON token payment could not be verified.")
        }
        guard credit.transaction.success, !credit.transaction.aborted else {
            throw WalletError.transferRejected("The recipient’s token account refused this payment, so the tokens came back.")
        }
        guard credit.children?.contains(where: {
            $0.transaction.account.address == recipient && $0.transaction.in_msg?.op_code == "0x7362d09c" && (signedHash == nil || $0.emulated != true)
        }) == true else { throw WalletError.network("The TON token payment could not be verified.") }
        func returned(_ node: Trace) -> BigUInt {
            let input = node.transaction.in_msg
            let own = node.transaction.account.address == sender && input?.msg_type == "int_msg" ? BigUInt(input?.value ?? 0) : 0
            let kept = own > BigUInt(node.transaction.total_fees) ? own - BigUInt(node.transaction.total_fees) : 0
            return (node.children ?? []).reduce(kept) { $0 + returned($1) }
        }
        let paid = BigUInt(tx.total_fees) + BigUInt(message.fwd_fee) + BigUInt(message.value), back = returned(order)
        return try NetworkServices.amount(paid > back ? paid - back : 0, decimals: 9)
    }

    func finality(_ item: ActivityItem, sender: String) async throws -> FinalityRead {
        let found = try await follow(item, sender: sender)
        switch (found.trace, found.fee) {
        case let (.delivered, fee?): return .confirmed(fee)
        case (.returned, _): throw WalletError.transferRejected(found.refusal ?? "The TON recipient did not accept the payment.")
        // The network can run a failed message again until it expires or its number is used.
        case (.none, _), (.walletFailed, _), (.delivered, nil): return .waiting
        }
    }

    /// What became of a signed message. The fee is present once the delivery is verified too.
    func trace(of item: ActivityItem, sender: String?) async throws -> (HoldRule.TonTrace, TokenAmount?) {
        let found = try await follow(item, sender: sender)
        return (found.trace, found.fee)
    }

    private func follow(_ item: ActivityItem, sender: String?) async throws -> (trace: HoldRule.TonTrace, fee: TokenAmount?, refusal: String?) {
        guard let hash = item.hash, hash.count == 64, hash.allSatisfy(\.isHexDigit),
              let counterparty = item.counterparty,
              let value = item.assetID.isNative ? UInt64(item.amount.units) : 0 else {
            throw WalletError.network("Incomplete TON payment record.")
        }
        let recipient = try TonTransferTransactionBuilder.tonConnectAddress(counterparty)
        guard let reply = try await find("traces/" + hash) else { return (.none, nil, nil) }
        let trace = try JSONDecoder().decode(Trace.self, from: reply), tx = trace.transaction
        guard trace.emulated != true, sender == nil || tx.account.address == sender, let input = tx.in_msg,
              input.msg_type == "ext_in_msg", input.hash == hash else {
            throw WalletError.network("The TON trace does not match this payment.")
        }
        await gateway.forget()
        guard tx.success, !tx.aborted, !tx.destroyed else { return (.walletFailed, nil, nil) }
        do {
            if TonJetton.master(item.assetID) != nil {
                return try (.delivered, checkJetton(trace, sender: tx.account.address, recipient: recipient.raw, units: item.amount.units,
                                                    from: nil, signedHash: hash), nil)
            }
            return try (.delivered, check(trace, sender: tx.account.address, recipient: recipient.raw, value: value,
                                          bounce: recipient.bounce, signedHash: hash), nil)
        } catch let WalletError.transferRejected(reason) { return (.returned, nil, reason) }
        // The wallet has sent the value. Its delivery is still being indexed.
        catch { return (.delivered, nil, nil) }
    }

    /// The wallet's next sequence number; zero before its first payment.
    func sequence(of raw: String) async throws -> UInt32 {
        guard try await account(raw).status == "active" else { return 0 }
        return try await currentSequence(of: raw)
    }

    func currentSequence(of raw: String, maxAge: Duration = .zero) async throws -> UInt32 {
        struct Sequence: Decodable { let seqno: UInt32 }
        return try JSONDecoder().decode(Sequence.self, from: await fetch("wallet/" + raw + "/seqno", maxAge: maxAge)).seqno
    }
}
