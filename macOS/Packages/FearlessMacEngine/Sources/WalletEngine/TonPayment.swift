import BigInt
import Foundation
import SSFUtils
import TonSwift
import WalletCore

struct TonPayment: Equatable {
    let request: TonTransferTransactionRequest
    let fee: TokenAmount
    /// TON sent along with a token payment to pay for it.
    var attached: UInt64? = nil
    var comment: String? = nil

    /// Storage rent is charged by the second, so the fee grows a little while the user reads the review.
    /// This is the most it may grow to. Everything else has to stay as it was reviewed.
    static func ceiling(_ fee: UInt64) -> UInt64 {
        let (sum, overflow) = fee.addingReportingOverflow(fee / 100)
        return overflow ? .max : sum
    }

    static func accepts(_ fee: UInt64, reviewed: UInt64) -> Bool { fee <= ceiling(reviewed) }
}

/// A token payment (TEP-74). The amount attached to it is TON for gas and has nothing to do
/// with the token or its decimals.
enum TonJettonPayment {
    /// What is not used comes back. A wallet with little TON can try the smaller one: a test run decides before anything is signed.
    static let attachments: [UInt64] = [100_000_000, 50_000_000]
    /// Kept aside for the wallet's own transaction.
    static let reserve: UInt64 = 5_000_000

    static func attachment(balance: UInt64) -> UInt64? { attachments.first { balance >= $0 + reserve } }

    static func request(master: String, wallet: String, publicKey: Data, sender: String, recipient: String, units: String, attached: UInt64,
                        comment: String?, sequence: UInt32, includeStateInit: Bool, validUntil: UInt64) throws -> TonTransferTransactionRequest {
        let details = try TonJettonTransferDetails(masterAddress: master, recipientAddress: recipient, amount: units)
        guard let amount = try Coins(rawValue: TonTransferTransactionBuilder.parseAmount(units)), let notice = Coins(rawValue: BigUInt(1)) else {
            throw WalletError.unsupportedAsset
        }
        let order = try Builder()
            .store(uint: 0x0F8A_7EA5, bits: 32).store(uint: 0, bits: 64)
            .store(amount)
            .store(TonSwift.Address.parse(raw: details.recipientAddress))
            .store(TonSwift.Address.parse(raw: sender)) // What is left of the attached TON returns here.
            .store(bit: false)
            .store(notice) // One nanoton makes the recipient's wallet see the payment.
        if let comment {
            _ = try order.store(bit: true).store(ref: Builder().store(int: 0, bits: 32).writeSnakeData(Data(comment.utf8)).endCell())
        } else { _ = try order.store(bit: false) }
        let body = try order.endCell()
        // The shared builder of the iOS app must agree on every bit of the order.
        guard try body.hash().tonHexString == TonTransferTransactionBuilder.messageBodyHashHex(comment: comment, jetton: details, senderAddress: sender) else {
            throw TonTransferTransactionBuilderError.serializationFailed
        }
        let message = try TonConnectTransferMessage(recipientAddress: wallet, amountNanotons: String(attached),
                                                    payloadBocBase64: TonCanonicalBoc.serialize(root: body).base64EncodedString())
        let envelope = try TonConnectTransferRequest(publicKey: publicKey, senderAddress: sender, network: .mainnet, validUntil: validUntil,
                                                     replayIdentifier: "jetton-transfer", messages: [message])
        return TonTransferTransactionRequest(asset: .tonConnect, network: .mainnet, senderAddress: sender, recipientAddress: message.recipientAddress,
                                             amountNanotons: envelope.amountNanotons, sequenceNumber: UInt64(sequence), includeStateInit: includeStateInit,
                                             validUntil: validUntil, bounce: message.bounce, comment: nil, tonConnect: envelope)
    }
}

extension NetworkServices {
    /// The comment as it is sent, or nil without one. It has to fit in one cell, as every service reads it.
    static func tonComment(_ text: String?) throws -> String? {
        guard let text = text?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
        let comment = text.precomposedStringWithCanonicalMapping
        guard comment.utf8.count <= 123 else { throw TonTransferTransactionBuilderError.invalidComment }
        _ = try TonTransferTransactionBuilder.messageBodyHashHex(comment: comment)
        return comment
    }

    func evaluateTon(_ req: TransferRequest, network: TonNetwork, review: FeeReview?) async throws
        -> (TransferPreparation, Result<Quote, WalletError>) {
        let master = TonJetton.master(req.assetID)
        guard req.assetID == .native(network.chainID) || master != nil, let requested = BigUInt(req.amount.units),
              master != nil || requested <= BigUInt(Int64.max) else { throw WalletError.unsupportedAsset }
        let owner = try await store.tonAccount(for: req.walletID)
        let decimals = master == nil ? 9 : try await token(req.assetID, of: store.address(of: req.walletID, on: network.chainID)).decimals
        guard req.amount.decimals == decimals else { throw WalletError.unsupportedAsset }
        let node = tonNode(network)
        // A draft is quoted at every pause in typing. What it reads may be some seconds old; a payment reads everything again.
        let maxAge: Duration = review == nil ? .seconds(20) : .zero
        var result = TransferPreparation(request: req, fee: nil, issues: [], maxSendable: nil)
        let invalid: Result<Quote, WalletError> = .failure(.transferRejected("Review the TON payment details."))
        guard case let .valid(address) = validateRecipient(req.recipient, on: req.assetID.chainID) else {
            result.issues.append(.invalidRecipient("Enter a valid TON address for this network."))
            return (result, invalid)
        }
        let message = try TonTransferTransactionBuilder.tonConnectAddress(address)
        if message.raw == owner.rawAddress { result.issues.append(.recipientIsSender) }
        guard result.issues.isEmpty else { return (result, invalid) }
        let comment: String?
        do { comment = try Self.tonComment(req.comment) } catch {
            result.issues.append(.comment("Use one line of at most 123 letters or digits. Other characters count for up to four, and invisible ones cannot be sent."))
            comment = nil
        }
        let sender = try await node.account(owner.rawAddress, maxAge: maxAge)
        guard sender.is_suspended != true, sender.status == "uninit" ||
              (sender.status == "active" && sender.interfaces?.contains("wallet_v4r2") == true) ||
              sender.status == "nonexist" else { throw WalletError.transferRejected("Unsupported TON wallet state.") }
        if requested == 0 { result.issues.append(.amountIsZero) }
        let destination = try await node.account(message.raw, maxAge: maxAge)
        guard destination.is_scam != true else { throw WalletError.invalidAddress("This address is reported as fraudulent.") }
        guard destination.status != "frozen", destination.is_suspended != true,
              master != nil || !message.bounce || destination.status == "active" else {
            throw WalletError.invalidAddress("Check the TON recipient. It may require a non-bounceable address.")
        }
        // Tokens sent to a token's own contracts are lost.
        guard master == nil || destination.interfaces?.contains(where: { $0.hasPrefix("jetton_") }) != true else {
            throw WalletError.invalidAddress("This is the address of a token contract, not of a wallet.")
        }
        if destination.memo_required == true, comment == nil, !result.issues.contains(where: { if case .comment = $0 { true } else { false } }) {
            result.issues.append(.comment("This recipient needs a comment (memo). Without it the payment can be lost. Copy it from where you got the address."))
        }
        let previous: TonPayment?
        if case let .ton(payment)? = review?.quote { previous = payment } else { previous = nil }
        let now = UInt64(Date().timeIntervalSince1970), validUntil = previous?.request.validUntil ?? now + 300
        let publicKey = try Data(hexStringSSF: owner.publicKey), isActive = sender.status == "active"
        func run(_ request: TonTransferTransactionRequest) async throws -> TonNode.Trace {
            let unsigned = try TonTransferTransactionBuilder.buildForFeeEstimation(request: request, publicKey: publicKey, now: now)
            return try await JSONDecoder().decode(TonNode.Trace.self, from: node.fetch("traces/emulate", boc: unsigned.bocBase64, simulation: true))
        }
        func sequence() async throws -> UInt32 { isActive ? try await node.currentSequence(of: owner.rawAddress, maxAge: maxAge) : 0 }
        func reviewed(_ payment: TonPayment) throws -> TonPayment {
            guard review != nil else { return payment }
            guard let previous, previous.request == payment.request, let old = UInt64(previous.fee.units), let new = UInt64(payment.fee.units),
                  TonPayment.accepts(new, reviewed: old) else {
                throw WalletError.transferRejected("The TON payment or fee changed. Review it again.")
            }
            return previous
        }

        if let master {
            let holding = try await node.holding(owner.rawAddress, master: master, maxAge: maxAge)
            let held = BigUInt(holding?.balance ?? "0") ?? 0
            guard holding == nil || holding?.jetton.decimals == decimals else { throw WalletError.unsupportedAsset }
            let available = try Self.amount(held, decimals: decimals)
            result.maxSendable = available
            if requested > held { result.issues.append(.insufficientBalance(available: available)) }
            guard let holding, held > 0 else { return (result, invalid) }
            guard let attached = TonJettonPayment.attachment(balance: sender.balance) else {
                let least = (TonJettonPayment.attachments.last ?? 0) + TonJettonPayment.reserve
                result.issues.append(.insufficientBalanceForFee(fee: try Self.amount(BigUInt(least), decimals: 9)))
                return (result, invalid)
            }
            let wallet = try await node.jettonWallet(of: owner.rawAddress, master: master, maxAge: maxAge)
            guard wallet == holding.wallet_address.address, message.raw != wallet, message.raw != master else {
                throw WalletError.transferRejected("This token is not held where its contract says. It cannot be sent safely.")
            }
            let units = String(requested == 0 || requested > held ? held : requested)
            let request = try await TonJettonPayment.request(master: master, wallet: wallet, publicKey: publicKey, sender: owner.rawAddress,
                                                             recipient: message.raw, units: units, attached: attached, comment: comment,
                                                             sequence: sequence(), includeStateInit: !isActive, validUntil: validUntil)
            let fee = try await node.checkJetton(run(request), sender: owner.rawAddress, recipient: message.raw, units: units, from: wallet, signedHash: nil)
            let payment = try reviewed(TonPayment(request: request, fee: fee, attached: attached, comment: comment))
            result.fee = FeeEstimate(assetID: .native(network.chainID), amount: payment.fee)
            result.fee?.attached = try Self.amount(BigUInt(attached), decimals: 9)
            return (result, result.canSubmit ? .success(.ton(payment)) : invalid)
        }

        if requested > BigUInt(sender.balance) {
            result.issues.append(.insufficientBalance(available: try Self.amount(BigUInt(sender.balance), decimals: 9)))
        }
        guard sender.balance > 0 else {
            result.maxSendable = .zero(decimals: 9)
            return (result, invalid)
        }
        // Max can be requested before the amount is entered. Estimate with an unsigned
        // draft, then require a new simulation for the actual amount the user reviews.
        let estimatingMaximum = !result.issues.isEmpty
        let value = requested == 0 || requested > BigUInt(sender.balance) ? max(1, sender.balance / 2) : UInt64(requested)
        let request = try await TonTransferTransactionRequest(network: network == .testnet ? .testnet : .mainnet,
            senderAddress: owner.rawAddress, recipientAddress: address, amountNanotons: String(value),
            sequenceNumber: UInt64(sequence()), includeStateInit: !isActive, validUntil: validUntil, bounce: message.bounce, comment: comment)
        let fee = try await node.check(run(request), sender: owner.rawAddress, recipient: message.raw,
                                       value: value, bounce: message.bounce, signedHash: nil)
        let payment = try reviewed(TonPayment(request: request, fee: fee, comment: comment))
        guard let current = UInt64(fee.units), let cost = UInt64(payment.fee.units) else { throw WalletError.unsupportedAsset }
        result.fee = FeeEstimate(assetID: req.assetID, amount: payment.fee)
        // Room for the rent of the time that the review takes.
        let room = TonPayment.ceiling(cost)
        result.maxSendable = try Self.amount(BigUInt(sender.balance > room ? sender.balance - room : 0), decimals: 9)
        if estimatingMaximum { return (result, invalid) }
        if sender.balance - value < (review == nil ? room : current) { result.issues.append(.insufficientBalanceForFee(fee: payment.fee)) }
        return (result, .success(.ton(payment)))
    }
}
