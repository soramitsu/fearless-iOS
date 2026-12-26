import Foundation
import Web3
import Web3ContractABI

class BaseEthereumService {
    // Preserve the inherited name used by the NFT service; this repair keeps that API unchanged.
    // swiftlint:disable:next identifier_name
    let ws: Web3.Eth

    init(
        ws connection: Web3.Eth
    ) {
        ws = connection
    }

    func queryGasLimit(call: EthereumCall) async throws -> EthereumQuantity {
        try await withCheckedThrowingContinuation { continuation in
            ws.estimateGas(call: call) { resp in
                if let limit = resp.result {
                    continuation.resume(with: .success(limit))
                } else if let error = resp.error {
                    continuation.resume(with: .failure(error))
                } else {
                    continuation.resume(with: .failure(TransferServiceError.unexpected))
                }
            }
        }
    }

    func queryGasLimit(
        from: EthereumAddress?,
        amount: EthereumQuantity?,
        transfer: SolidityInvocation
    ) async throws -> EthereumQuantity {
        try await withCheckedThrowingContinuation { continuation in
            transfer.estimateGas(from: from, value: amount) { quantity, error in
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

    func queryGasPrice() async throws -> EthereumQuantity {
        try await withCheckedThrowingContinuation { continuation in
            var nillableContinuation: CheckedContinuation<EthereumQuantity, Error>? = continuation

            ws.gasPrice { resp in
                guard let unwrapedContinuation = nillableContinuation else {
                    return
                }

                if let price = resp.result {
                    unwrapedContinuation.resume(with: .success(price))
                    nillableContinuation = nil
                } else if let error = resp.error {
                    unwrapedContinuation.resume(with: .failure(error))
                    nillableContinuation = nil
                } else {
                    unwrapedContinuation.resume(with: .failure(TransferServiceError.unexpected))
                    nillableContinuation = nil
                }
            }
        }
    }

    func queryMaxPriorityFeePerGas() async throws -> EthereumQuantity {
        try await withCheckedThrowingContinuation { continuation in
            var nillableContinuation: CheckedContinuation<EthereumQuantity, Error>? = continuation
            ws.maxPriorityFeePerGas { resp in
                guard let unwrapedContinuation = nillableContinuation else {
                    return
                }
                if let fee = resp.result {
                    unwrapedContinuation.resume(with: .success(fee))
                    nillableContinuation = nil
                } else if let error = resp.error {
                    unwrapedContinuation.resume(with: .failure(error))
                    nillableContinuation = nil
                } else {
                    unwrapedContinuation.resume(with: .failure(TransferServiceError.unexpected))
                    nillableContinuation = nil
                }
            }
        }
    }

    func queryNonce(ethereumAddress: EthereumAddress) async throws -> EthereumQuantity {
        try await withCheckedThrowingContinuation { continuation in
            ws.getTransactionCount(address: ethereumAddress, block: .pending) { resp in
                if let nonce = resp.result {
                    continuation.resume(with: .success(nonce))
                } else if let error = resp.error {
                    continuation.resume(with: .failure(error))
                }
            }
        }
    }

    func checkChainSupportEip1559() async -> Bool {
        (try? await querySupportedPriorityFee()) != nil
    }

    func querySupportedPriorityFee() async throws -> EthereumQuantity? {
        try Task.checkCancellation()
        do {
            let priorityFee = try await queryMaxPriorityFeePerGas()
            try Task.checkCancellation()
            return priorityFee
        } catch {
            try Task.checkCancellation()
            if error is CancellationError { throw error }
            return nil
        }
    }
}
