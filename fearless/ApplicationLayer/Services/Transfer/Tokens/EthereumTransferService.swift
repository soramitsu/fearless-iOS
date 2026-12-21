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
    private let pendingSends: PendingSendJournal<EvmPendingSendRecord>
    private let receiptReads: EvmReceiptReads
    private let feeLock = NSRecursiveLock()
    private var feeGeneration: UUID?
    private var feeSubscriptionId: String?
    private var feeQuoteTask: Task<Void, Never>?

    /// - Parameter pendingSends: the sends from this account whose outcome is not known yet; see
    ///   `EvmPendingSendGuard`.
    init(
        ws connection: Web3.Eth,
        privateKey: EthereumPrivateKey,
        senderAddress: String,
        pendingSends: PendingSendJournal<EvmPendingSendRecord> = PendingSendJournals.evm,
        receiptReads: EvmReceiptReads = .standard
    ) {
        self.privateKey = privateKey
        self.senderAddress = senderAddress
        self.pendingSends = pendingSends
        self.receiptReads = receiptReads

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

    // MARK: - WalletConnectEthereumTransferService

    func sign(quote: WalletConnectEthereumTransactionQuote) throws -> EthereumData {
        try signedTransaction(for: quote).rawTransaction()
    }

    /// Broadcasts a reviewed WalletConnect transaction through the same gate as the wallet's own EVM sends. The
    /// preparer already gave it the recorded nonce when it replaces an unresolved transaction; it is checked again
    /// here, right before the broadcast.
    func send(quote: WalletConnectEthereumTransactionQuote) async throws -> EthereumData {
        try Task.checkCancellation()
        let sender = try EthereumAddress(rawAddress: Array(quote.from))
        let intent = EvmSendIntent(
            to: quote.to.toHex(includePrefix: true),
            value: quote.value.description,
            data: quote.data.toHex(includePrefix: true)
        )

        return try await pendingSendGuard.send(
            chainId: quote.chainId.description,
            sender: sender,
            intent: intent,
            sign: { requiredNonce in
                guard requiredNonce.map({ BigUInt($0) == quote.nonce }) ?? true else {
                    // Reviewed at another nonce: the transaction it would replace is not this one.
                    throw PendingSendError.priorSendUnresolved(canReplace: false)
                }
                let signed = try self.signedTransaction(for: quote)
                try Task.checkCancellation()
                return signed
            },
            broadcast: { try await self.broadcast($0) }
        )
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

    private func capturedSender() throws -> EthereumAddress {
        try EthereumAddress(rawAddress: senderAddress.hexToBytes())
    }

    private var pendingSendGuard: EvmPendingSendGuard {
        EvmPendingSendGuard(journal: pendingSends, lookup: self, receiptReads: receiptReads)
    }

    /// Prices and signs `call` from the captured account at `requiredNonce`, or else at the next pending nonce.
    /// Only a transaction from the captured account is signed.
    private func signTransfer(
        _ call: EthereumCall,
        requiredNonce: UInt64?,
        chainId: EthereumQuantity,
        gasLimit: () async throws -> EthereumQuantity
    ) async throws -> EthereumSignedTransaction {
        let sender = try capturedSender()
        let nonce: EthereumQuantity
        if let requiredNonce {
            nonce = EthereumQuantity(quantity: BigUInt(requiredNonce))
        } else {
            nonce = try await queryNonce(ethereumAddress: sender)
        }
        try Task.checkCancellation()
        let gasPrice = try await queryGasPrice()
        try Task.checkCancellation()
        let gasLimit = try await gasLimit()
        try Task.checkCancellation()
        let priorityFee = try await querySupportedPriorityFee()
        try Task.checkCancellation()
        let transactionType: EthereumTransaction.TransactionType = priorityFee == nil ? .legacy : .eip1559
        let transaction = EthereumTransaction(
            nonce: nonce,
            gasPrice: gasPrice,
            maxFeePerGas: gasPrice,
            maxPriorityFeePerGas: priorityFee.map { EthereumQuantity(quantity: min($0.quantity, gasPrice.quantity)) },
            gasLimit: gasLimit,
            from: sender,
            to: call.to,
            value: call.value ?? EthereumQuantity(quantity: .zero),
            data: call.data ?? EthereumData([]),
            accessList: [:],
            transactionType: transactionType
        )
        try Task.checkCancellation()
        guard transaction.from?.rawAddress == privateKey.address.rawAddress else {
            throw TransferServiceError.transferFailed(reason: "The transfer is for another account")
        }
        return try transaction.sign(with: privateKey, chainId: chainId)
    }

    private func broadcast(_ signed: EthereumSignedTransaction) async throws -> EthereumData {
        try await withCheckedThrowingContinuation { continuation in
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

extension EthereumTransferService {
    func estimateFee(for transfer: Transfer) async throws -> BigUInt {
        switch transfer.chainAsset.asset.ethereumType {
        case .normal:
            let address = try EthereumAddress(rawAddress: transfer.receiver.hexToBytes())
            let senderAddress = try capturedSender()
            let call = EthereumCall(
                from: senderAddress,
                to: address,
                value: EthereumQuantity(quantity: transfer.amount)
            )

            let gasPrice = try await queryGasPrice()
            let gasLimit = try await queryGasLimit(call: call)
            return gasLimit.quantity * gasPrice.quantity
        case .erc20, .bep20:
            let address = try EthereumAddress(rawAddress: transfer.receiver.hexToBytes())
            let senderAddress = try capturedSender()
            let contractAddress = try EthereumAddress(rawAddress: transfer.chainAsset.asset.id.hexToBytes())
            let contract = ws.Contract(
                type: GenericERC20Contract.self,
                address: contractAddress
            )
            let transfer = contract.transfer(to: address, value: transfer.amount)

            let gasPrice = try await queryGasPrice()
            let transferGasLimit = try await queryGasLimit(
                from: senderAddress,
                amount: EthereumQuantity(quantity: BigUInt.zero),
                transfer: transfer
            )

            return gasPrice.quantity * transferGasLimit.quantity
        case .none:
            throw TransferServiceError.cannotEstimateFee(reason: "unknown asset")
        }
    }

    func estimateFee(for transfer: Transfer, baseFeePerGas: EthereumQuantity) async throws -> BigUInt {
        switch transfer.chainAsset.asset.ethereumType {
        case .normal:
            let address = try EthereumAddress(rawAddress: transfer.receiver.hexToBytes())
            let senderAddress = try capturedSender()
            let call = EthereumCall(
                from: senderAddress,
                to: address,
                value: EthereumQuantity(quantity: transfer.amount)
            )

            let maxPriorityFeePerGas = try await queryMaxPriorityFeePerGas()
            let gasLimit = try await queryGasLimit(call: call)
            return gasLimit.quantity * (baseFeePerGas.quantity + maxPriorityFeePerGas.quantity)
        case .erc20, .bep20:
            let address = try EthereumAddress(rawAddress: transfer.receiver.hexToBytes())
            let senderAddress = try capturedSender()
            let contractAddress = try EthereumAddress(rawAddress: transfer.chainAsset.asset.id.hexToBytes())
            let contract = ws.Contract(type: GenericERC20Contract.self, address: contractAddress)
            let transfer = contract.transfer(to: address, value: transfer.amount)
            let maxPriorityFeePerGas = try await queryMaxPriorityFeePerGas()
            let transferGasLimit = try await queryGasLimit(
                from: senderAddress,
                amount: EthereumQuantity(quantity: BigUInt.zero),
                transfer: transfer
            )

            return (maxPriorityFeePerGas.quantity + baseFeePerGas.quantity) * transferGasLimit.quantity
        case .none:
            throw TransferServiceError.cannotEstimateFee(reason: "unknown asset")
        }
    }
}

extension EthereumTransferService {
    func submit(transfer: Transfer) async throws -> String {
        try Task.checkCancellation()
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
        let receiverAddress = try EthereumAddress(rawAddress: transfer.receiver.hexToBytes())
        let senderAddress = try capturedSender()
        let quantity = EthereumQuantity(quantity: transfer.amount)
        let call = EthereumCall(from: senderAddress, to: receiverAddress, value: quantity)
        let intent = EvmSendIntent(
            to: receiverAddress.hex(eip55: false),
            value: transfer.amount.description,
            data: "0x"
        )

        let result = try await pendingSendGuard.send(
            chainId: transfer.chainAsset.chain.chainId,
            sender: senderAddress,
            intent: intent,
            sign: { requiredNonce in
                try await self.signTransfer(
                    call,
                    requiredNonce: requiredNonce,
                    chainId: EthereumQuantity(quantity: chainId),
                    gasLimit: { try await self.queryGasLimit(call: call) }
                )
            },
            broadcast: { try await self.broadcast($0) }
        )
        return result.hex()
    }

    private func transferERC20(transfer: Transfer) async throws -> String {
        guard let chainId = BigUInt(string: transfer.chainAsset.chain.chainId) else {
            throw EthereumSignedTransaction.Error.chainIdNotSet(msg: "EIP1559 transactions need a chainId")
        }
        let senderAddress = try capturedSender()
        let address = try EthereumAddress(rawAddress: transfer.receiver.hexToBytes())
        let contractAddress = try EthereumAddress(rawAddress: transfer.chainAsset.asset.id.hexToBytes())
        let contract = ws.Contract(type: GenericERC20Contract.self, address: contractAddress)
        let transferCall = contract.transfer(to: address, value: transfer.amount)
        guard let transferData = transferCall.encodeABI() else {
            throw TransferServiceError.transferFailed(reason: "Cannot create ERC20 transfer transaction")
        }
        let intent = EvmSendIntent(to: contractAddress.hex(eip55: false), value: "0", data: transferData.hex())

        let result = try await pendingSendGuard.send(
            chainId: transfer.chainAsset.chain.chainId,
            sender: senderAddress,
            intent: intent,
            sign: { requiredNonce in
                try await self.signTransfer(
                    EthereumCall(
                        from: senderAddress,
                        to: contractAddress,
                        value: EthereumQuantity(quantity: BigUInt.zero),
                        data: transferData
                    ),
                    requiredNonce: requiredNonce,
                    chainId: EthereumQuantity(quantity: chainId),
                    gasLimit: {
                        try await self.queryGasLimit(
                            from: senderAddress,
                            amount: EthereumQuantity(quantity: .zero),
                            transfer: transferCall
                        )
                    }
                )
            },
            broadcast: { try await self.broadcast($0) }
        )
        return result.hex()
    }
}

// MARK: - Cancel earlier payment

extension EthereumTransferService: EvmPendingSendCancelling {
    func quoteEarlierPaymentCancel(chainId: String) async throws -> EvmCancelQuote {
        try await canceller.quote(chainId: chainId)
    }

    func cancelEarlierPayment(chainId: String, confirmedMaximumFee: BigUInt) async throws -> String {
        try await canceller.cancel(chainId: chainId, confirmedMaximumFee: confirmedMaximumFee)
    }

    private var canceller: EvmPendingSendCanceller {
        EvmPendingSendCanceller(
            service: self,
            privateKey: privateKey,
            senderAddress: senderAddress,
            journal: pendingSends,
            receiptReads: receiptReads
        )
    }
}
