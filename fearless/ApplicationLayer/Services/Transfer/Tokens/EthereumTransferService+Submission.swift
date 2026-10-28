import Foundation
import OrderedCollections
import Web3
import SSFModels
import Web3ContractABI
import Web3PromiseKit
import SSFUtils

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
        let chainIdValue = EthereumQuantity(quantity: chainId)
        let receiverAddress = try EthereumAddress(rawAddress: transfer.receiver.hexToBytes())
        let senderAddress = try capturedSender()
        let quantity = EthereumQuantity(quantity: transfer.amount)

        let call = EthereumCall(from: senderAddress, to: receiverAddress, value: quantity)
        let nonce = try await queryNonce(ethereumAddress: senderAddress)
        try Task.checkCancellation()
        let gasPrice = try await queryGasPrice()
        try Task.checkCancellation()
        let gasLimit = try await queryGasLimit(call: call)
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
            from: senderAddress,
            to: receiverAddress,
            value: quantity,
            accessList: [:],
            transactionType: transactionType
        )

        let result = try await signAndBroadcast(transaction: transaction, chainId: chainIdValue)
        return result.hex()
    }

    private func transferERC20(transfer: Transfer) async throws -> String {
        guard let chainId = BigUInt(string: transfer.chainAsset.chain.chainId) else {
            throw EthereumSignedTransaction.Error.chainIdNotSet(msg: "EIP1559 transactions need a chainId")
        }
        let chainIdValue = EthereumQuantity(quantity: chainId)
        let senderAddress = try capturedSender()
        let address = try EthereumAddress(rawAddress: transfer.receiver.hexToBytes())
        let contractAddress = try EthereumAddress(rawAddress: transfer.chainAsset.asset.id.hexToBytes())
        let contract = ws.Contract(type: GenericERC20Contract.self, address: contractAddress)
        let transferCall = contract.transfer(to: address, value: transfer.amount)
        let nonce = try await queryNonce(ethereumAddress: senderAddress)
        try Task.checkCancellation()
        let gasPrice = try await queryGasPrice()
        try Task.checkCancellation()
        let transferGasLimit = try await queryGasLimit(
            from: senderAddress,
            amount: EthereumQuantity(quantity: .zero),
            transfer: transferCall
        )
        try Task.checkCancellation()
        let priorityFee = try await querySupportedPriorityFee()
        try Task.checkCancellation()
        let transactionType: EthereumTransaction.TransactionType = priorityFee == nil ? .legacy : .eip1559

        guard let transferData = transferCall.encodeABI() else {
            throw TransferServiceError.transferFailed(reason: "Cannot create ERC20 transfer transaction")
        }

        let transaction = EthereumTransaction(
            nonce: nonce,
            gasPrice: gasPrice,
            maxFeePerGas: gasPrice,
            maxPriorityFeePerGas: priorityFee.map { EthereumQuantity(quantity: min($0.quantity, gasPrice.quantity)) },
            gasLimit: transferGasLimit,
            from: senderAddress,
            to: contractAddress,
            value: EthereumQuantity(quantity: BigUInt.zero),
            data: transferData,
            accessList: [:],
            transactionType: transactionType
        )

        let result = try await signAndBroadcast(transaction: transaction, chainId: chainIdValue)
        return result.hex()
    }
}
