import Foundation
import Web3
import Web3ContractABI

enum EthereumNftTransferServiceError: Error {
    case incorrectTokenId(tokenId: String)
    case missedSmartContract
    case missedTokenId
}

final class EthereumNftTransferService: BaseEthereumService, NftTransferService {
    private let privateKey: EthereumPrivateKey
    private let senderAddress: String
    private var feeSubscriptionId: String?
    private let logger: LoggerProtocol?
    private let pendingSends: PendingSendJournal<EvmPendingSendRecord>
    private let receiptReads: EvmReceiptReads

    /// - Parameter pendingSends: the sends from this account whose outcome is not known yet, shared with token
    ///   transfers and WalletConnect; see `EvmPendingSendGuard`.
    init(
        ws: Web3.Eth,
        privateKey: EthereumPrivateKey,
        senderAddress: String,
        logger: LoggerProtocol?,
        pendingSends: PendingSendJournal<EvmPendingSendRecord> = PendingSendJournals.evm,
        receiptReads: EvmReceiptReads = .standard
    ) {
        self.privateKey = privateKey
        self.senderAddress = senderAddress
        self.logger = logger
        self.pendingSends = pendingSends
        self.receiptReads = receiptReads

        super.init(ws: ws)
    }

    deinit {
        if let feeSubscriptionId = feeSubscriptionId {
            do {
                try ws.unsubscribe(subscriptionId: feeSubscriptionId) { [weak self] unsubscribed in
                    self?.logger?.debug("Subscription #\(feeSubscriptionId) unsubscribe success: \(unsubscribed)")
                }
            } catch {
                logger?.error("Subscription #\(feeSubscriptionId) unsubscribe success: \(false)")
            }
        }
    }

    func estimateFee(for transfer: NftTransfer) async throws -> BigUInt {
        let gasPrice = try await queryGasPrice()
        let transferGasLimitQuantity = try await transferGasLimitQuantity(for: transfer)
        return gasPrice.quantity * transferGasLimitQuantity
    }

    func estimateFee(for transfer: NftTransfer, baseFeePerGas: EthereumQuantity) async throws -> BigUInt {
        let maxPriorityFeePerGas = try await queryMaxPriorityFeePerGas()
        let transferGasLimitQuantity = try await transferGasLimitQuantity(for: transfer)
        return (maxPriorityFeePerGas.quantity + baseFeePerGas.quantity) * transferGasLimitQuantity
    }

    func subscribeForFee(transfer: NftTransfer, listener: TransferFeeEstimationListener) {
        do {
            try ws.subscribeToNewHeads(subscribed: {
                subscriptionId in
                self.feeSubscriptionId = subscriptionId.result
            }, onEvent: { [weak self, weak listener] result in
                if let blockObject = result.result, let listener = listener {
                    self?.handle(newHead: blockObject, listener: listener, transfer: transfer)
                } else if let error = result.error {
                    listener?.didReceiveFeeError(feeError: error)
                } else {
                    listener?.didReceiveFeeError(feeError: TransferServiceError.cannotEstimateFee(reason: "unexpected new block head response"))
                }
            })
        } catch {
            listener.didReceiveFeeError(feeError: error)
        }
    }

    func submit(transfer: NftTransfer) async throws -> String {
        try await transferERC(transfer: transfer)
    }

    private func transferGasLimitQuantity(for transfer: NftTransfer) async throws -> BigUInt {
        guard let smartContract = transfer.nft.smartContract else {
            throw EthereumNftTransferServiceError.missedSmartContract
        }

        guard let tokenIdValue = transfer.nft.tokenId else {
            throw EthereumNftTransferServiceError.missedTokenId
        }

        let tokenId = BigUInt(try Data(hexStringSSF: tokenIdValue))
        let ethSenderAddress = try EthereumAddress(rawAddress: senderAddress.hexToBytes())
        let receiverAddress = transfer.receiver.isEmpty ? senderAddress : transfer.receiver
        let address = try EthereumAddress(rawAddress: receiverAddress.hexToBytes())
        let contractAddress = try EthereumAddress(rawAddress: smartContract.hexToBytes())

        var transferSolidityInvocation: SolidityInvocation
        switch transfer.nft.tokenType {
        case .erc721, .none:
            let contract = ws.Contract(type: GenericERC721Contract.self, address: contractAddress)
            transferSolidityInvocation = contract.transferFrom(from: ethSenderAddress, to: address, tokenId: tokenId)
        case .erc1155:
            let contract = ws.Contract(type: GenericERC1155Contract.self, address: contractAddress)
            transferSolidityInvocation = contract.safeTransferFrom(from: ethSenderAddress, to: address, tokenId: tokenId, value: transfer.value, data: [])
        }

        let transferGasLimit = try await queryGasLimit(
            from: ethSenderAddress,
            amount: EthereumQuantity(quantity: BigUInt.zero),
            transfer: transferSolidityInvocation
        )
        return transferGasLimit.quantity
    }

    private func transferERC(transfer: NftTransfer) async throws -> String {
        guard let smartContract = transfer.nft.smartContract else {
            throw EthereumNftTransferServiceError.missedSmartContract
        }

        guard let tokenIdString = transfer.nft.tokenId else {
            throw EthereumNftTransferServiceError.missedTokenId
        }

        let tokenId = BigUInt(try Data(hexStringSSF: tokenIdString))
        guard let chainId = BigUInt(string: transfer.nft.chain.chainId) else {
            throw EthereumSignedTransaction.Error.chainIdNotSet(msg: "EIP1559 transactions need a chainId")
        }
        let chainIdValue = EthereumQuantity(quantity: chainId)
        let senderAddress = try EthereumAddress(rawAddress: self.senderAddress.hexToBytes())
        let address = try EthereumAddress(rawAddress: transfer.receiver.hexToBytes())
        let contractAddress = try EthereumAddress(rawAddress: smartContract.hexToBytes())

        var transferCall: SolidityInvocation
        switch transfer.nft.tokenType {
        case .erc721, .none:
            let contract = ws.Contract(type: GenericERC721Contract.self, address: contractAddress)
            transferCall = contract.transferFrom(from: senderAddress, to: address, tokenId: tokenId)
        case .erc1155:
            let contract = ws.Contract(type: GenericERC1155Contract.self, address: contractAddress)
            transferCall = contract.safeTransferFrom(from: senderAddress, to: address, tokenId: tokenId, value: 1, data: [])
        }
        guard let transferData = transferCall.encodeABI() else {
            throw TransferServiceError.transferFailed(reason: "Cannot create ERC20 transfer transaction")
        }
        let intent = EvmSendIntent(to: contractAddress.hex(eip55: false), value: "0", data: transferData.hex())

        // The same gate as token transfers: a retry after an unknown outcome is signed again at the recorded nonce,
        // so an ERC-1155 holder of several copies cannot send one more.
        let guardian = EvmPendingSendGuard(journal: pendingSends, lookup: self, receiptReads: receiptReads)
        let result = try await guardian.send(
            chainId: transfer.nft.chain.chainId,
            sender: senderAddress,
            intent: intent,
            sign: { requiredNonce in
                let nonce: EthereumQuantity
                if let requiredNonce {
                    nonce = EthereumQuantity(quantity: BigUInt(requiredNonce))
                } else {
                    nonce = try await self.queryNonce(ethereumAddress: senderAddress)
                }
                let gasPrice = try await self.queryGasPrice()
                let transferGasLimit = try await self.queryGasLimit(
                    from: senderAddress,
                    amount: EthereumQuantity(quantity: .zero),
                    transfer: transferCall
                )
                let transaction = EthereumTransaction(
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
                    transactionType: .eip1559
                )
                return try transaction.sign(with: self.privateKey, chainId: chainIdValue)
            },
            broadcast: { signed in
                try await withCheckedThrowingContinuation { continuation in
                    do {
                        try self.ws.sendRawTransaction(transaction: signed) { resp in
                            if let hash = resp.result {
                                continuation.resume(returning: hash)
                            } else {
                                // No hash and no error is still an answer without a hash: the outcome is unknown.
                                continuation.resume(throwing: resp.error ?? TransferServiceError.unexpected)
                            }
                        }
                    } catch {
                        continuation.resume(throwing: error)
                    }
                }
            }
        )

        return result.hex()
    }

    private func handle(
        newHead: EthereumBlockObject,
        listener: TransferFeeEstimationListener,
        transfer: NftTransfer
    ) {
        guard let baseFeePerGas = newHead.baseFeePerGas else {
            Task {
                let fee = try await estimateFee(for: transfer)
                listener.didReceiveFee(fee: fee)
            }

            return
        }

        Task {
            let fee = try await estimateFee(for: transfer, baseFeePerGas: baseFeePerGas)
            listener.didReceiveFee(fee: fee)
        }
    }

    override func queryGasLimit(from: EthereumAddress?, amount _: EthereumQuantity?, transfer: SolidityInvocation) async throws -> EthereumQuantity {
        try await withCheckedThrowingContinuation { continuation in
            transfer.estimateGas(from: from) { quantity, error in
                if let gas = quantity {
                    return continuation.resume(with: .success(gas))
                } else if let error = error {
                    return continuation.resume(with: .failure(error))
                } else {
                    continuation.resume(with: .failure(TransferServiceError.unexpected))
                }
            }
        }
    }
}

// MARK: - Cancel earlier payment

extension EthereumNftTransferService: EvmPendingSendCancelling {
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
