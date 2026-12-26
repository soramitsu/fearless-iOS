import BigInt
import Foundation
import Web3

/// A cancel priced for the person to confirm: the nonce it replaces and the fees it would be signed with.
struct EvmCancelQuote: Equatable {
    let nonce: UInt64
    let fees: EvmCancelFees<BigUInt>

    var maximumFee: BigUInt {
        fees.maximumFee
    }
}

/// What the node says for pricing a cancel.
protocol EvmCancelPricingLookup {
    /// The fees of a recorded transaction (`eth_getTransactionByHash`): `.unknown` when the node does not know it.
    func copyFees(of hash: String) async throws -> EvmCopyFeeLookup<BigUInt>
    /// The current price, read as the wallet's own sends read it.
    func cancelFeeEstimate() async throws -> EvmFeeEstimate<BigUInt>
    /// `eth_estimateGas` for a 0-value transaction from `sender` to itself with no data.
    func cancelGasEstimate(sender: EthereumAddress) async throws -> BigUInt
}

/// The fee fields of `eth_getTransactionByHash`; the pinned web3 object has no EIP-1559 fees.
private struct EvmTransactionFeeFields: Codable {
    let gasPrice: EthereumQuantity?
    let maxFeePerGas: EthereumQuantity?
    let maxPriorityFeePerGas: EthereumQuantity?
}

extension BaseEthereumService: EvmCancelPricingLookup {
    func copyFees(of hash: String) async throws -> EvmCopyFeeLookup<BigUInt> {
        let transactionHash = try EthereumData(Array(Data(hexStringSSF: hash)))
        let request = BasicRPCRequest(
            id: ws.properties.rpcId,
            jsonrpc: Web3.jsonrpc,
            method: "eth_getTransactionByHash",
            params: [transactionHash]
        )
        let fields: EvmTransactionFeeFields? = try await withCheckedThrowingContinuation { continuation in
            ws.properties.provider.send(request: request) { (response: Web3Response<EvmTransactionFeeFields?>) in
                switch response.status {
                case let .success(fields):
                    continuation.resume(returning: fields)
                case let .failure(error):
                    if case .emptyResponse? = error as? Web3Response<EvmTransactionFeeFields?>.Error {
                        // A `null` result: the node does not know the transaction.
                        continuation.resume(returning: nil)
                    } else {
                        continuation.resume(throwing: error)
                    }
                }
            }
        }
        guard let fields else {
            return .unknown
        }
        return .known(
            gasPrice: fields.gasPrice?.quantity,
            maxFeePerGas: fields.maxFeePerGas?.quantity,
            maxPriorityFeePerGas: fields.maxPriorityFeePerGas?.quantity
        )
    }

    func cancelFeeEstimate() async throws -> EvmFeeEstimate<BigUInt> {
        let gasPrice = try await queryGasPrice()
        try Task.checkCancellation()
        let priorityFee = try await querySupportedPriorityFee()
        return EvmFeeEstimate(gasPrice: gasPrice.quantity, priorityFee: priorityFee?.quantity)
    }

    func cancelGasEstimate(sender: EthereumAddress) async throws -> BigUInt {
        let call = EthereumCall(from: sender, to: sender, value: EthereumQuantity(quantity: .zero))
        return try await queryGasLimit(call: call).quantity
    }

    /// Hands a signed transaction to the node and returns the hash it reports.
    func sendSigned(_ signed: EthereumSignedTransaction) async throws -> EthereumData {
        try await withCheckedThrowingContinuation { continuation in
            do {
                try Task.checkCancellation()
                try ws.sendRawTransaction(transaction: signed) { response in
                    if let hash = response.result {
                        continuation.resume(returning: hash)
                    } else {
                        // No hash and no error is still an answer without a hash: the outcome is unknown.
                        continuation.resume(throwing: response.error ?? TransferServiceError.unexpected)
                    }
                }
            } catch {
                continuation.resume(throwing: error)
            }
        }
    }
}

extension EvmPendingSendGuard {
    /// Prices a cancel of the account's unresolved send on the chain for the person to confirm. Nothing is signed.
    /// Throws when nothing is recorded, when the send has settled (reported as the next send would report it), or
    /// when the cancel cannot be priced.
    func quoteCancel(
        chainId: String,
        sender: EthereumAddress,
        pricing: EvmCancelPricingLookup
    ) async throws -> EvmCancelQuote {
        let scope = PendingSendJournals.evmScope(chainId: chainId, sender: sender.hex(eip55: false))
        guard PendingSendScopeRegistry.shared.begin(scope) else {
            throw PendingSendError.priorSendUnresolved(canReplace: false)
        }
        defer { PendingSendScopeRegistry.shared.end(scope) }

        return try await prepareCancel(scope: scope, sender: sender, pricing: pricing).quote
    }

    /// Prices the cancel again, signs it at the recorded nonce when its maximum fee is not above the one the person
    /// confirmed, records its hash beside the transfer's and broadcasts it. Returns the cancel's hash.
    ///
    /// The record stays after a returned hash: the next send learns from the receipts whether the cancel or the
    /// transfer was mined. A node refusal forgets only a hash this call added; any other failure keeps both and is
    /// reported as `outcomeUnknown` with the cancel's hash.
    func cancel(
        chainId: String,
        sender: EthereumAddress,
        confirmedMaximumFee: BigUInt,
        pricing: EvmCancelPricingLookup,
        sign: (EvmCancelQuote) async throws -> EthereumSignedTransaction,
        broadcast: (EthereumSignedTransaction) async throws -> EthereumData
    ) async throws -> String {
        let scope = PendingSendJournals.evmScope(chainId: chainId, sender: sender.hex(eip55: false))
        guard PendingSendScopeRegistry.shared.begin(scope) else {
            throw PendingSendError.priorSendUnresolved(canReplace: false)
        }
        defer { PendingSendScopeRegistry.shared.end(scope) }

        let (record, quote) = try await prepareCancel(scope: scope, sender: sender, pricing: pricing)
        guard !EvmCancelPricing.exceedsConfirmed(quote.fees, confirmedMaximumFee: confirmedMaximumFee) else {
            throw PendingSendError.cancelFeeRose
        }

        let signed = try await sign(quote)
        try Task.checkCancellation()
        guard UInt64(exactly: signed.nonce.quantity) == quote.nonce,
              Self.intent(of: signed) == EvmSendIntent.cancel(sender: sender.hex(eip55: false)),
              signed.gasLimit.quantity * Self.maxFeePerGas(of: signed) <= confirmedMaximumFee else {
            // Not the cancel that was decided on: it is not sent.
            throw PendingSendError.cancelUnavailable
        }

        let hash = try Self.hash(of: signed)
        let isNew = !record.allHashes.contains(hash)
        if isNew {
            do {
                try journal.save(record.addingCancel(hash), for: scope, now: now())
            } catch {
                throw PendingSendError.recordUnavailable
            }
        }

        do {
            _ = try await broadcast(signed)
            return hash
        } catch {
            guard EvmBroadcastFailure.isDefiniteRefusal(error) else {
                throw PendingSendError.outcomeUnknown(hash: hash)
            }
            if isNew {
                // The refused cancel is in no pool; whatever was recorded before stays, earlier cancels included.
                try? journal.save(record, for: scope, now: now())
            }
            throw error
        }
    }

    /// Settles the scope's record for a cancel and prices it.
    private func prepareCancel(
        scope: String,
        sender: EthereumAddress,
        pricing: EvmCancelPricingLookup
    ) async throws -> (record: EvmPendingSendRecord, quote: EvmCancelQuote) {
        let stored: EvmPendingSendRecord?
        do {
            stored = try journal.record(for: scope, now: now())
        } catch {
            throw PendingSendError.priorSendCheckFailed
        }
        guard let record = stored else {
            throw PendingSendError.nothingToCancel
        }

        let (latestNonce, receipt) = await settlement(of: record, sender: sender)
        let decision = EvmPendingSendGate.decideCancel(
            record: record,
            latestNonce: latestNonce,
            receipt: receipt,
            now: now()
        )
        if decision.clearsRecord {
            journal.remove(scope: scope, now: now()) { $0.hash == record.hash }
        }

        switch decision {
        case .noRecord, .nothingToCancel:
            throw PendingSendError.nothingToCancel
        case let .priorSendSucceeded(hash):
            throw PendingSendError.priorSendSucceeded(hash: hash)
        case let .priorSendCancelled(hash):
            throw PendingSendError.priorSendCancelled(hash: hash)
        case let .priorSendUnverified(hash):
            throw PendingSendError.priorSendUnverified(hash: hash)
        case .refuseLookupFailed:
            throw PendingSendError.priorSendCheckFailed
        case let .cancel(nonce):
            let fees = try await price(record: record, sender: sender, pricing: pricing)
            return (record, EvmCancelQuote(nonce: nonce, fees: fees))
        }
    }

    private func price(
        record: EvmPendingSendRecord,
        sender: EthereumAddress,
        pricing: EvmCancelPricingLookup
    ) async throws -> EvmCancelFees<BigUInt> {
        var copies: [EvmCopyFeeLookup<BigUInt>] = []
        for hash in record.allHashes {
            do {
                copies.append(try await pricing.copyFees(of: hash))
            } catch {
                throw PendingSendError.cancelUnavailable
            }
        }

        let estimate: EvmFeeEstimate<BigUInt>
        do {
            estimate = try await pricing.cancelFeeEstimate()
        } catch {
            throw PendingSendError.cancelUnavailable
        }

        let gasEstimate: EvmGasEstimateLookup<BigUInt>
        do {
            gasEstimate = try .value(await pricing.cancelGasEstimate(sender: sender))
        } catch {
            gasEstimate = .failed
        }

        guard case let .sign(fees) = EvmCancelPricing.decide(
            copies: copies,
            estimate: estimate,
            gasEstimate: gasEstimate
        ) else {
            throw PendingSendError.cancelUnavailable
        }
        return fees
    }

    private static func maxFeePerGas(of transaction: EthereumSignedTransaction) -> BigUInt {
        switch transaction.transactionType {
        case .legacy:
            return transaction.gasPrice.quantity
        case .eip1559:
            return transaction.maxFeePerGas?.quantity ?? transaction.gasPrice.quantity
        }
    }
}

/// A send service's way to cancel the account's unresolved EVM payment on a chain. It takes no hash or transaction
/// from outside: it cancels what the account's record holds, and nothing when there is no record.
protocol EvmPendingSendCancelling: AnyObject {
    func quoteEarlierPaymentCancel(chainId: String) async throws -> EvmCancelQuote
    /// Returns the cancel's hash.
    func cancelEarlierPayment(chainId: String, confirmedMaximumFee: BigUInt) async throws -> String
}

/// Signs and sends cancels with a send service's key and node: the signing path of the account's own EVM sends.
struct EvmPendingSendCanceller {
    let service: BaseEthereumService
    let privateKey: EthereumPrivateKey
    let senderAddress: String
    let journal: PendingSendJournal<EvmPendingSendRecord>
    let receiptReads: EvmReceiptReads

    func quote(chainId: String) async throws -> EvmCancelQuote {
        try await pendingSendGuard.quoteCancel(chainId: chainId, sender: sender(), pricing: service)
    }

    func cancel(chainId: String, confirmedMaximumFee: BigUInt) async throws -> String {
        guard let chainIdValue = BigUInt(string: chainId) else {
            throw EthereumSignedTransaction.Error.chainIdNotSet(msg: "EIP1559 transactions need a chainId")
        }
        let sender = try sender()
        // Only the key of the account the record belongs to may sign.
        guard privateKey.address.rawAddress == sender.rawAddress else {
            throw TransferServiceError.transferFailed(reason: "The cancel is for another account")
        }
        let privateKey = privateKey
        let service = service

        return try await pendingSendGuard.cancel(
            chainId: chainId,
            sender: sender,
            confirmedMaximumFee: confirmedMaximumFee,
            pricing: service,
            sign: { quote in
                try Self.transaction(quote: quote, sender: sender).sign(
                    with: privateKey,
                    chainId: EthereumQuantity(quantity: chainIdValue)
                )
            },
            broadcast: { try await service.sendSigned($0) }
        )
    }

    /// A 0-value transaction from the sender to itself with no data, at the quoted nonce and fees.
    static func transaction(quote: EvmCancelQuote, sender: EthereumAddress) -> EthereumTransaction {
        let fees = quote.fees
        return EthereumTransaction(
            nonce: EthereumQuantity(quantity: BigUInt(quote.nonce)),
            gasPrice: EthereumQuantity(quantity: fees.maxFeePerGas),
            maxFeePerGas: EthereumQuantity(quantity: fees.maxFeePerGas),
            maxPriorityFeePerGas: fees.maxPriorityFeePerGas.map { EthereumQuantity(quantity: $0) },
            gasLimit: EthereumQuantity(quantity: fees.gasLimit),
            from: sender,
            to: sender,
            value: EthereumQuantity(quantity: .zero),
            data: EthereumData([]),
            accessList: [:],
            transactionType: fees.isLegacy ? .legacy : .eip1559
        )
    }

    private func sender() throws -> EthereumAddress {
        try EthereumAddress(rawAddress: senderAddress.hexToBytes())
    }

    private var pendingSendGuard: EvmPendingSendGuard {
        EvmPendingSendGuard(journal: journal, lookup: service, receiptReads: receiptReads)
    }
}

/// The send confirm screens' access to "Cancel earlier payment". Completions run on the main queue.
protocol EvmEarlierPaymentCancelInteracting: AnyObject {
    func quoteEarlierPaymentCancel(completion: @escaping (Result<EvmCancelQuote, Error>) -> Void)
    /// Reports the cancel's hash.
    func cancelEarlierPayment(confirmedMaximumFee: BigUInt, completion: @escaping (Result<String, Error>) -> Void)
}
