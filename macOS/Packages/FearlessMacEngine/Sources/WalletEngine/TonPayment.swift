import BigInt
import Foundation
import SSFUtils
import WalletCore

struct TonPayment: Equatable {
    let request: TonTransferTransactionRequest
    let fee: TokenAmount
}

extension NetworkServices {
    func evaluateTon(_ req: TransferRequest, network: TonNetwork, review: FeeReview?) async throws
        -> (TransferPreparation, Result<Quote, WalletError>) {
        guard req.assetID == .native(network.chainID), req.amount.decimals == 9,
              let requested = UInt64(req.amount.units), requested <= Int64.max else { throw WalletError.unsupportedAsset }
        let owner = try await store.tonAccount(for: req.walletID)
        let node = TonNode(network: network, session: session)
        var result = TransferPreparation(request: req, fee: nil, issues: [], maxSendable: nil)
        let invalid: Result<Quote, WalletError> = .failure(.transferRejected("Review the TON payment details."))
        guard case let .valid(address) = validateRecipient(req.recipient, on: req.assetID.chainID) else {
            result.issues.append(.invalidRecipient("Enter a valid TON address for this network."))
            return (result, invalid)
        }
        let message = try TonTransferTransactionBuilder.tonConnectAddress(address)
        if message.raw == owner.rawAddress { result.issues.append(.recipientIsSender) }
        guard result.issues.isEmpty else { return (result, invalid) }
        let sender = try await node.account(owner.rawAddress)
        guard sender.is_suspended != true, sender.status == "uninit" ||
              (sender.status == "active" && sender.interfaces?.contains("wallet_v4r2") == true) ||
              sender.status == "nonexist" else { throw WalletError.transferRejected("Unsupported TON wallet state.") }
        if requested == 0 { result.issues.append(.amountIsZero) }
        if requested > sender.balance {
            result.issues.append(.insufficientBalance(available: try Self.amount(BigUInt(sender.balance), decimals: 9)))
        }
        guard sender.balance > 0 else {
            result.maxSendable = .zero(decimals: 9)
            return (result, invalid)
        }
        // Max can be requested before the amount is entered. Estimate with an unsigned
        // draft, then require a new simulation for the actual amount the user reviews.
        let estimatingMaximum = !result.issues.isEmpty
        let value = estimatingMaximum ? max(1, sender.balance / 2) : requested
        let destination = try await node.account(message.raw)
        guard destination.status != "frozen", destination.is_suspended != true, destination.is_scam != true,
              destination.memo_required != true, !message.bounce || destination.status == "active" else {
            throw WalletError.invalidAddress("Check the TON recipient. It may require a memo or a non-bounceable address.")
        }
        struct Sequence: Decodable { let seqno: UInt32 }
        let sequence = sender.status == "active"
            ? try JSONDecoder().decode(Sequence.self, from: await node.fetch("wallet/" + owner.rawAddress + "/seqno")).seqno : 0
        let now = UInt64(Date().timeIntervalSince1970)
        let previous: TonPayment?
        if case let .ton(payment)? = review?.quote { previous = payment } else { previous = nil }
        let request = TonTransferTransactionRequest(network: network == .testnet ? .testnet : .mainnet,
            senderAddress: owner.rawAddress, recipientAddress: address, amountNanotons: String(value),
            sequenceNumber: UInt64(sequence), includeStateInit: sender.status != "active",
            validUntil: previous?.request.validUntil ?? now + 300, bounce: message.bounce, comment: nil)
        let unsigned = try TonTransferTransactionBuilder.buildForFeeEstimation(request: request,
            publicKey: Data(hexStringSSF: owner.publicKey), now: now)
        let trace = try JSONDecoder().decode(TonNode.Trace.self,
            from: await node.fetch("traces/emulate", boc: unsigned.bocBase64, simulation: true))
        let fee = try node.check(trace, sender: owner.rawAddress, recipient: message.raw,
                                 value: value, bounce: message.bounce, signedHash: nil)
        let payment = TonPayment(request: request, fee: fee)
        guard review == nil || previous == payment, let cost = UInt64(fee.units) else {
            throw WalletError.transferRejected("The TON payment or fee changed. Review it again.")
        }
        result.fee = FeeEstimate(assetID: req.assetID, amount: fee)
        result.maxSendable = try Self.amount(BigUInt(sender.balance > cost ? sender.balance - cost : 0), decimals: 9)
        if estimatingMaximum { return (result, invalid) }
        if sender.balance - value < cost { result.issues.append(.insufficientBalanceForFee(fee: fee)) }
        return (result, .success(.ton(payment)))
    }
}
