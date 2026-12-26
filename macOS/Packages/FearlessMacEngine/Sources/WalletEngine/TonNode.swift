import BigInt
import Foundation
import TonSwift
import WalletCore

extension TonNode {
    static func validate(_ address: String, network: TonNetwork) -> RecipientValidation {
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

    func account(_ raw: String) async throws -> Account {
        let account = try JSONDecoder().decode(Account.self, from: await fetch("accounts/" + raw))
        guard account.address == raw, ["active", "uninit", "nonexist", "frozen"].contains(account.status) else {
            throw WalletError.network("TonAPI returned an unexpected account.")
        }
        return account
    }

    func funds(_ address: String) async throws -> Funds {
        let owner = try TonTransferTransactionBuilder.tonConnectAddress(address)
        guard owner.testOnly == (network == .testnet) else { throw WalletError.unsupportedChain }
        let info = try await account(owner.raw)
        let value = BigUInt(info.balance)
        return Funds(free: value, total: value, transferable: info.is_suspended == true || info.status == "frozen" ? 0 : value,
                     minimum: 0, exists: info.status != "nonexist")
    }

    struct Party: Decodable { let address: String }
    struct Message: Decodable {
        struct InitialState: Decodable { let boc: String }
        let hash, msg_type: String
        let source, destination: Party?
        let value: UInt64
        let bounce, bounced: Bool
        let fwd_fee: UInt64
        let import_fee: UInt64?
        let raw_body: String?
        let `init`: InitialState?
    }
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

    private static func traceCell(_ hex: String) throws -> Cell {
        let limit = TonTransferTransactionBuilder.maximumTonConnectBocBytes
        guard hex.utf8.count <= limit * 2, hex.utf8.count.isMultiple(of: 2),
              hex.allSatisfy({ $0.isASCII && $0.isHexDigit }), let data = Data(hex: hex) else {
            throw TonTransferTransactionBuilderError.serializationFailed
        }
        return try TonTransferTransactionBuilder.parseBoundedBoc(data, maximumBytes: limit)
    }

    /// Testnet TonAPI may index the TEP-467 normalized external message. Verify both
    /// representations against the same wallet and body before accepting that trace.
    private func matches(_ input: Message, transaction: Transaction, signedHash: String) -> Bool {
        if input.hash == signedHash { return true }
        let sender = transaction.account.address
        guard network == .testnet, input.msg_type == "ext_in_msg", input.destination?.address == sender,
              input.source == nil, input.value == 0, !input.bounce, !input.bounced,
              input.fwd_fee == 0, input.import_fee ?? 0 == 0, let rawBody = input.raw_body,
              transaction.hash.count == 64, transaction.hash.allSatisfy(\.isHexDigit),
              sender.utf8.count == 66, sender.hasPrefix("0:") else { return false }
        do {
            let address = try TonSwift.Address.parse(raw: sender)
            guard address.hash.count == 32, address.toRaw() == sender else { return false }
            let body = try Self.traceCell(rawBody)
            let state = try input.`init`.map { initial -> StateInit in
                let cell = try Self.traceCell(initial.boc)
                guard cell.hash() == address.hash else { throw TonTransferTransactionBuilderError.serializationFailed }
                let slice = try cell.beginParse()
                let state = try StateInit.loadFrom(slice: slice)
                try slice.endParse()
                return state
            }
            let original = TonSwift.Message.external(to: address, stateInit: state, body: body)
            guard try Builder().store(original).endCell().hash().tonHexString == signedHash else { return false }
            // Normalization omits StateInit and always stores the body by reference.
            let normalized = try Builder().store(original.info).store(bit: false)
                .store(bit: true).store(ref: body).endCell()
            return normalized.hash().tonHexString == input.hash
        } catch { return false }
    }

    /// An accepted external message alone does not prove that the wallet paid the recipient.
    func check(_ trace: Trace, sender: String, recipient: String, value: UInt64, bounce: Bool,
               signedHash: String?) throws -> TokenAmount {
        let tx = trace.transaction
        guard (trace.emulated == true) == (signedHash == nil), tx.account.address == sender,
              let input = tx.in_msg, input.msg_type == "ext_in_msg", input.destination?.address == sender,
              signedHash.map({ matches(input, transaction: tx, signedHash: $0) }) ?? true else {
            throw WalletError.network("The TON trace does not match this payment.")
        }
        guard tx.success, !tx.aborted, !tx.destroyed else {
            throw WalletError.transferRejected("The TON wallet could not execute this payment.")
        }
        // TonAPI removes messages from out_msgs when it includes their child transactions.
        guard trace.children?.count == 1, let child = trace.children?.first?.transaction,
              let output = child.in_msg, output.msg_type == "int_msg",
              tx.out_msgs.isEmpty || (tx.out_msgs.count == 1 && tx.out_msgs.first?.hash == output.hash),
              output.source?.address == sender, output.destination?.address == recipient, !output.bounced,
              output.value == value, output.bounce == bounce, tx.total_fees > 0,
              child.account.address == recipient else {
            throw WalletError.network("TON delivery could not be verified.")
        }
        let returned = child.out_msgs.contains(where: { $0.bounced }) ||
            trace.children?.first?.children?.contains(where: { $0.transaction.in_msg?.bounced == true }) == true
        if returned || (signedHash == nil && !child.accepted) {
            throw WalletError.transferRejected("The TON recipient did not accept the payment.")
        }
        // Without the bounce flag the value stays with a recipient whose code failed. With it,
        // the payment is returned, but only the returning message proves that.
        guard child.accepted || !output.bounce else { throw WalletError.network("TON delivery could not be verified.") }
        return try NetworkServices.amount(BigUInt(tx.total_fees) + BigUInt(output.fwd_fee), decimals: 9)
    }

    func finality(_ item: ActivityItem, sender: String) async throws -> FinalityRead {
        switch try await trace(of: item, sender: sender) {
        case let (.delivered, fee?): return .confirmed(fee)
        case (.returned, _): throw WalletError.transferRejected("The TON recipient did not accept the payment.")
        // The network can run a failed message again until it expires or its number is used.
        case (.none, _), (.walletFailed, _), (.delivered, nil): return .waiting
        }
    }

    /// What became of a signed message. The fee is present once the delivery is verified too.
    func trace(of item: ActivityItem, sender: String?) async throws -> (HoldRule.TonTrace, TokenAmount?) {
        guard let hash = item.hash, hash.count == 64, hash.allSatisfy(\.isHexDigit),
              let counterparty = item.counterparty, let value = UInt64(item.amount.units) else {
            throw WalletError.network("Incomplete TON payment record.")
        }
        let recipient = try TonTransferTransactionBuilder.tonConnectAddress(counterparty)
        guard let reply = try await find("traces/" + hash) else { return (.none, nil) }
        let trace = try JSONDecoder().decode(Trace.self, from: reply), tx = trace.transaction
        guard trace.emulated != true, sender == nil || tx.account.address == sender, let input = tx.in_msg,
              input.msg_type == "ext_in_msg", matches(input, transaction: tx, signedHash: hash) else {
            throw WalletError.network("The TON trace does not match this payment.")
        }
        guard tx.success, !tx.aborted, !tx.destroyed else { return (.walletFailed, nil) }
        do {
            return try (.delivered, check(trace, sender: tx.account.address, recipient: recipient.raw, value: value,
                                          bounce: recipient.bounce, signedHash: hash))
        } catch WalletError.transferRejected { return (.returned, nil) }
        // The wallet has sent the value. Its delivery is still being indexed.
        catch { return (.delivered, nil) }
    }

    /// The wallet's next sequence number; zero before its first payment.
    func sequence(of raw: String) async throws -> UInt32 {
        struct Sequence: Decodable { let seqno: UInt32 }
        guard try await account(raw).status == "active" else { return 0 }
        return try JSONDecoder().decode(Sequence.self, from: await fetch("wallet/" + raw + "/seqno")).seqno
    }

    func history(_ chain: Catalog.Network, wallet: WalletID, address: String, after: HistoryBoundary?,
                 limit: Int) async throws -> HistoryBatch {
        struct Page: Decodable { let transactions: [Transaction] }
        let raw = try TonTransferTransactionBuilder.tonConnectAddress(address).raw
        let count = min(50, max(1, limit))
        var query = [URLQueryItem(name: "limit", value: String(count + 1))]
        var before = Int64.max
        if let after, let lt = after.block, lt > 0, lt < Int64.max {
            // An empty position id means this network's head was deferred by the merged page.
            before = after.id.isEmpty ? lt + 1 : lt
            query.append(URLQueryItem(name: "before_lt", value: String(before)))
        }
        let page = try JSONDecoder().decode(Page.self, from: await fetch("blockchain/accounts/" + raw + "/transactions", query: query))
        let rows = try page.transactions.prefix(count).map { tx -> HistoryRow in
            guard tx.account.address == raw, tx.lt > 0, tx.lt < before, tx.utime > 0,
                  tx.hash.count == 64, tx.hash.allSatisfy(\.isHexDigit) else {
                throw WalletError.network("TonAPI returned inconsistent transaction history.")
            }
            before = tx.lt
            let key = HistoryBoundary(timestamp: tx.utime, id: tx.hash, block: tx.lt)
            guard let input = tx.in_msg, input.destination?.address == raw else { return HistoryRow(key: key, item: nil) }
            let sent = input.msg_type == "ext_in_msg"
            let messages = sent ? tx.out_msgs.filter { $0.msg_type == "int_msg" && $0.source?.address == raw } : [input]
            guard !messages.isEmpty, sent || input.msg_type == "int_msg" else { return HistoryRow(key: key, item: nil) }
            let peer = sent ? messages.first?.destination : input.source
            let other = try peer.map { try TonSwift.Address.parse(raw: $0.address).toString(testOnly: network == .testnet, bounceable: false) }
            // Multi-message wallet transactions occupy one logical time. Show the aggregate without attributing it to one recipient.
            let amount = messages.reduce(BigUInt(0)) { $0 + BigUInt($1.value) }
            let fees = tx.out_msgs.reduce(BigUInt(tx.total_fees)) { $0 + BigUInt($1.fwd_fee) }
            let hash = sent ? input.hash : tx.hash
            guard hash.count == 64, hash.allSatisfy(\.isHexDigit) else { throw WalletError.network("Invalid TON message hash.") }
            let item = try ActivityItem(id: chain.id.rawValue + "/" + hash, walletID: wallet, assetID: .native(chain.id),
                direction: sent ? .outgoing : .incoming, counterparty: messages.count == 1 ? other : nil,
                amount: NetworkServices.amount(amount, decimals: 9), fee: NetworkServices.amount(fees, decimals: 9),
                timestamp: Date(timeIntervalSince1970: TimeInterval(tx.utime)), status: tx.accepted ? .success : .failed,
                hash: hash, explorerURL: chain.explorer?.transactionURL(hash: tx.hash), title: input.bounced ? "TON refund" : nil)
            return HistoryRow(key: key, item: item)
        }
        return HistoryBatch(rows: rows, hasMore: page.transactions.count > count)
    }
}
