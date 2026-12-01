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

    // MARK: - WalletConnectEthereumTransferService

    func sign(quote: WalletConnectEthereumTransactionQuote) throws -> EthereumData {
        try signedTransaction(for: quote).rawTransaction()
    }

    func send(quote: WalletConnectEthereumTransactionQuote) async throws -> EthereumData {
        let signedTransaction = try signedTransaction(for: quote)

        return try await withCheckedThrowingContinuation { continuation in
            do {
                try ws.sendRawTransaction(transaction: signedTransaction) { resp in
                    if let hash = resp.result {
                        continuation.resume(with: .success(hash))
                    } else if let error = resp.error {
                        continuation.resume(with: .failure(error))
                    } else {
                        continuation.resume(with: .failure(TransferServiceError.unexpected))
                    }
                }
            } catch {
                continuation.resume(throwing: error)
            }
        }
    }

    private func signedTransaction(
        for quote: WalletConnectEthereumTransactionQuote
    ) throws -> EthereumSignedTransaction {
        // Only the key of the account the confirmation showed may sign.
        guard privateKey.address.rawAddress == Array(quote.from) else {
            throw TransferServiceError.transferFailed(reason: "The quote is for another account")
        }

        return try quote.makeTransaction().sign(
            with: privateKey,
            chainId: EthereumQuantity(quantity: quote.chainId)
        )
    }

    // MARK: Transfers

    func submit(transfer: Transfer) async throws -> String {
        switch transfer.chainAsset.asset.ethereumType {
        case .normal:
            return try await transferNative(transfer: transfer)
        case .erc20, .bep20:
            return try await transferERC20(transfer: transfer)
        case .none:
            throw TransferServiceError.transferFailed(reason: "unknown asset")
        }
    }

    private func transferNative(transfer: Transfer) async throws -> String {
        guard let chainId = BigUInt(string: transfer.chainAsset.chain.chainId) else {
            throw EthereumSignedTransaction.Error.chainIdNotSet(msg: "EIP1559 transactions need a chainId")
        }
        let chainIdValue = EthereumQuantity(quantity: chainId)
        let receiverAddress = try EthereumAddress(rawAddress: transfer.receiver.hexToBytes())
        let senderAddress = try EthereumAddress(rawAddress: self.senderAddress.hexToBytes())
        let quantity = EthereumQuantity(quantity: transfer.amount)

        let call = EthereumCall(from: senderAddress, to: receiverAddress, value: quantity)
        let nonce = try await queryNonce(ethereumAddress: senderAddress)
        let gasPrice = try await queryGasPrice()
        let gasLimit = try await queryGasLimit(call: call)
        let supportsEip1559 = await checkChainSupportEip1559()
        let transactionType: EthereumTransaction.TransactionType = supportsEip1559 ? .eip1559 : .legacy
        let tx = EthereumTransaction(
            nonce: nonce,
            gasPrice: gasPrice,
            maxFeePerGas: gasPrice,
            maxPriorityFeePerGas: gasPrice,
            gasLimit: gasLimit,
            from: senderAddress,
            to: receiverAddress,
            value: quantity,
            accessList: [:],
            transactionType: transactionType
        )

        let rawTransaction = try tx.sign(with: privateKey, chainId: chainIdValue)

        let result = try await withCheckedThrowingContinuation { continuation in
            do {
                try ws.sendRawTransaction(transaction: rawTransaction) { resp in
                    if let hash = resp.result {
                        continuation.resume(with: .success(hash))
                    } else if let error = resp.error {
                        continuation.resume(with: .failure(error))
                    }
                }
            } catch {
                continuation.resume(with: .failure(error))
            }
        }

        return result.hex()
    }

    private func transferERC20(transfer: Transfer) async throws -> String {
        guard let chainId = BigUInt(string: transfer.chainAsset.chain.chainId) else {
            throw EthereumSignedTransaction.Error.chainIdNotSet(msg: "EIP1559 transactions need a chainId")
        }
        let chainIdValue = EthereumQuantity(quantity: chainId)
        let senderAddress = try EthereumAddress(rawAddress: self.senderAddress.hexToBytes())
        let address = try EthereumAddress(rawAddress: transfer.receiver.hexToBytes())
        let contractAddress = try EthereumAddress(rawAddress: transfer.chainAsset.asset.id.hexToBytes())
        let contract = ws.Contract(type: GenericERC20Contract.self, address: contractAddress)
        let transferCall = contract.transfer(to: address, value: transfer.amount)
        let nonce = try await queryNonce(ethereumAddress: senderAddress)
        let gasPrice = try await queryGasPrice()
        let transferGasLimit = try await queryGasLimit(from: senderAddress, amount: EthereumQuantity(quantity: .zero), transfer: transferCall)
        let supportsEip1559 = await checkChainSupportEip1559()
        let transactionType: EthereumTransaction.TransactionType = supportsEip1559 ? .eip1559 : .legacy

        guard let transferData = transferCall.encodeABI() else {
            throw TransferServiceError.transferFailed(reason: "Cannot create ERC20 transfer transaction")
        }

        let tx = EthereumTransaction(
            nonce: nonce,
            gasPrice: gasPrice,
            maxFeePerGas: gasPrice,
            maxPriorityFeePerGas: gasPrice,
            gasLimit: transferGasLimit,
            from: senderAddress,
            to: contractAddress,
            value: EthereumQuantity(quantity: BigUInt.zero),
            data: transferData,
            accessList: [:],
            transactionType: transactionType
        )

        let rawTransaction = try tx.sign(with: privateKey, chainId: chainIdValue)

        let result = try await withCheckedThrowingContinuation { continuation in
            do {
                try ws.sendRawTransaction(transaction: rawTransaction) { resp in
                    if let hash = resp.result {
                        continuation.resume(with: .success(hash))
                    } else if let error = resp.error {
                        continuation.resume(with: .failure(error))
                    }
                }
            } catch {
                continuation.resume(with: .failure(error))
            }
        }

        return result.hex()
    }
}
