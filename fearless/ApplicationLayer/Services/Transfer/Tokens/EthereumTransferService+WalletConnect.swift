import Foundation
import OrderedCollections
import Web3
import SSFModels
import Web3ContractABI
import Web3PromiseKit
import SSFUtils

extension EthereumTransferService {
    func send(
        transaction: EthereumTransaction,
        chain: ChainModel
    ) async throws -> EthereumData {
        try Task.checkCancellation()
        let senderAddress = try validatedSender(transaction.from)
        guard let receiverAddress = transaction.to else {
            throw TransferServiceError.transferFailed(reason: "Wallet connect invalid params")
        }
        guard let chainId = BigUInt(string: chain.chainId) else {
            throw EthereumSignedTransaction.Error.chainIdNotSet(msg: "Transactions need a decimal chainId")
        }
        let quantity = transaction.value ?? EthereumQuantity(quantity: .zero)

        let call = EthereumCall(
            from: senderAddress,
            to: receiverAddress,
            gas: transaction.gasLimit,
            gasPrice: transaction.gasPrice,
            value: transaction.value,
            data: transaction.data
        )
        let nonce = try await queryNonce(ethereumAddress: senderAddress)
        try Task.checkCancellation()
        let gasPrice = try await queryGasPrice()
        try Task.checkCancellation()
        let gasLimit = try await queryWalletConnectGasLimit(call: call, accessList: transaction.accessList)
        try Task.checkCancellation()
        let priorityFee = try await querySupportedPriorityFee()
        try Task.checkCancellation()
        guard priorityFee != nil || transaction.accessList.isEmpty else {
            throw TransferServiceError.transferFailed(reason: "Cannot preserve access list on a legacy transaction")
        }
        let preparedTransaction = EthereumTransaction(
            nonce: nonce,
            gasPrice: gasPrice,
            maxFeePerGas: gasPrice,
            maxPriorityFeePerGas: priorityFee.map { EthereumQuantity(quantity: min($0.quantity, gasPrice.quantity)) },
            gasLimit: gasLimit,
            from: senderAddress,
            to: receiverAddress,
            value: quantity,
            data: transaction.data,
            accessList: transaction.accessList,
            transactionType: priorityFee == nil ? .legacy : .eip1559
        )
        let chainIdValue = EthereumQuantity(quantity: chainId)
        return try await signAndBroadcast(transaction: preparedTransaction, chainId: chainIdValue)
    }

    private func queryWalletConnectGasLimit(
        call: EthereumCall,
        accessList: OrderedDictionary<EthereumAddress, [EthereumData]>
    ) async throws -> EthereumQuantity {
        guard !accessList.isEmpty else { return try await queryGasLimit(call: call) }
        let parameter = EthereumAccessListGasCall(
            from: call.from, receiver: call.to, gas: call.gas, gasPrice: call.gasPrice,
            value: call.value, data: call.data,
            accessList: accessList.map { .init(address: $0.key, storageKeys: $0.value) }
        )
        let request = RPCRequest(
            id: ws.properties.rpcId,
            jsonrpc: Web3.jsonrpc,
            method: "eth_estimateGas",
            params: [parameter]
        )
        return try await withCheckedThrowingContinuation { continuation in
            ws.properties.provider.send(request: request) { (response: Web3Response<EthereumQuantity>) in
                if let gas = response.result {
                    continuation.resume(returning: gas)
                } else {
                    continuation.resume(throwing: response.error ?? TransferServiceError.unexpected)
                }
            }
        }
    }
}

private struct EthereumAccessListGasCall: Codable {
    struct Entry: Codable {
        let address: EthereumAddress
        let storageKeys: [EthereumData]
    }

    private enum CodingKeys: String, CodingKey {
        case from, gas, gasPrice, value, data, accessList
        case receiver = "to"
    }

    let from: EthereumAddress?
    let receiver: EthereumAddress
    let gas: EthereumQuantity?
    let gasPrice: EthereumQuantity?
    let value: EthereumQuantity?
    let data: EthereumData?
    let accessList: [Entry]
}
