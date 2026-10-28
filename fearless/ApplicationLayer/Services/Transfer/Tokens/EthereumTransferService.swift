import Foundation
import OrderedCollections
import Web3
import SSFModels
import Web3ContractABI
import Web3PromiseKit
import SSFUtils

final class EthereumTransferService: BaseEthereumService, TransferServiceProtocol,
    WalletConnectEthereumTransferService {
    private let privateKey: EthereumPrivateKey
    private let senderAddress: String
    private let feeLock = NSRecursiveLock()
    private var feeGeneration: UUID?
    private var feeSubscriptionId: String?
    private var feeQuoteTask: Task<Void, Never>?

    init(
        ws connection: Web3.Eth,
        privateKey: EthereumPrivateKey,
        senderAddress: String
    ) {
        self.privateKey = privateKey
        self.senderAddress = senderAddress

        super.init(ws: connection)
    }

    deinit {
        unsubscribe()
    }

    func subscribeForFee(transfer: Transfer, listener: TransferFeeEstimationListener) {
        unsubscribe()
        let generation = UUID()
        feeLock.withLock { feeGeneration = generation }
        let connection = ws

        do {
            try connection.subscribeToNewHeads(subscribed: { [weak self, weak listener] response in
                guard let subscriptionId = response.result else {
                    if let error = response.error {
                        self?.deliverFeeEvent(generation: generation) {
                            listener?.didReceiveFeeError(feeError: error)
                        }
                    }
                    return
                }
                guard let self else {
                    try? connection.unsubscribe(subscriptionId: subscriptionId, completion: { _ in })
                    return
                }
                let accepted = self.feeLock.withLock {
                    guard self.feeGeneration == generation else { return false }
                    self.feeSubscriptionId = subscriptionId
                    return true
                }
                if !accepted {
                    try? connection.unsubscribe(subscriptionId: subscriptionId, completion: { _ in })
                }
            }, onEvent: { [weak self, weak listener] result in
                guard let self, let listener else { return }
                if let blockObject = result.result {
                    self.handle(newHead: blockObject, listener: listener, transfer: transfer, generation: generation)
                } else if let error = result.error {
                    self.deliverFeeEvent(generation: generation) {
                        listener.didReceiveFeeError(feeError: error)
                    }
                } else {
                    let error = TransferServiceError.cannotEstimateFee(reason: "unexpected new block head response")
                    self.deliverFeeEvent(generation: generation) { listener.didReceiveFeeError(feeError: error) }
                }
            })
        } catch {
            startFeeEstimate(transfer: transfer, listener: listener, generation: generation, baseFee: nil)
        }
    }

    nonisolated func unsubscribe() {
        let previous = feeLock.withLock {
            let previous = (feeSubscriptionId, feeQuoteTask)
            feeGeneration = nil
            feeSubscriptionId = nil
            feeQuoteTask = nil
            return previous
        }
        previous.1?.cancel()
        if let subscriptionId = previous.0 {
            try? ws.unsubscribe(subscriptionId: subscriptionId, completion: { _ in })
        }
    }

    private func deliverFeeEvent(generation: UUID, _ delivery: () -> Void) {
        // Delivery and cancellation share one lock; callbacks may synchronously unsubscribe.
        feeLock.withLock {
            guard feeGeneration == generation, !Task.isCancelled else { return }
            delivery()
        }
    }

    private func handle(
        newHead: EthereumBlockObject,
        listener: TransferFeeEstimationListener,
        transfer: Transfer,
        generation: UUID
    ) {
        guard let baseFeePerGas = newHead.baseFeePerGas else {
            let error = TransferServiceError.cannotEstimateFee(reason: "unexpected new block head response")
            deliverFeeEvent(generation: generation) { listener.didReceiveFeeError(feeError: error) }
            return
        }
        startFeeEstimate(transfer: transfer, listener: listener, generation: generation, baseFee: baseFeePerGas)
    }

    private func startFeeEstimate(
        transfer: Transfer,
        listener: TransferFeeEstimationListener,
        generation: UUID,
        baseFee: EthereumQuantity?
    ) {
        feeLock.withLock {
            guard feeGeneration == generation else { return }
            feeQuoteTask?.cancel()
            feeQuoteTask = Task { [weak self, weak listener] in
                guard let self, let listener else { return }
                do {
                    try Task.checkCancellation()
                    let fee: BigUInt
                    if let baseFee {
                        fee = try await self.estimateFee(for: transfer, baseFeePerGas: baseFee)
                    } else {
                        fee = try await self.estimateFee(for: transfer)
                    }
                    try Task.checkCancellation()
                    self.deliverFeeEvent(generation: generation) { listener.didReceiveFee(fee: fee) }
                } catch {
                    self.deliverFeeEvent(generation: generation) { listener.didReceiveFeeError(feeError: error) }
                }
            }
        }
    }

    func sign(
        transaction: EthereumTransaction,
        chain: ChainModel
    ) throws -> EthereumData {
        _ = try validatedSender(transaction.from)
        guard let identifier = BigUInt(string: chain.chainId) else {
            throw EthereumSignedTransaction.Error.chainIdNotSet(msg: "Transactions need a decimal chainId")
        }
        let chainId = EthereumQuantity(quantity: identifier)
        let signed = try transaction.sign(with: privateKey, chainId: chainId)

        return try signed.rawTransaction()
    }

    func capturedSender() throws -> EthereumAddress {
        try EthereumAddress(rawAddress: senderAddress.hexToBytes())
    }

    func validatedSender(_ requested: EthereumAddress?) throws -> EthereumAddress {
        guard let requested else {
            throw TransferServiceError.transferFailed(reason: "Wallet connect invalid params")
        }
        let captured = try capturedSender()
        guard requested == captured, requested == privateKey.address else {
            throw TransferServiceError
                .transferFailed(reason: "Wallet connect sender does not match the selected account")
        }
        return captured
    }

    func signAndBroadcast(
        transaction: EthereumTransaction,
        chainId: EthereumQuantity
    ) async throws -> EthereumData {
        try Task.checkCancellation()
        let signed = try transaction.sign(with: privateKey, chainId: chainId)
        return try await withCheckedThrowingContinuation { continuation in
            do {
                try Task.checkCancellation()
                try ws.sendRawTransaction(transaction: signed) { response in
                    if let hash = response.result {
                        continuation.resume(returning: hash)
                    } else {
                        continuation.resume(throwing: response.error ?? TransferServiceError.unexpected)
                    }
                }
            } catch {
                continuation.resume(throwing: error)
            }
        }
    }
}
