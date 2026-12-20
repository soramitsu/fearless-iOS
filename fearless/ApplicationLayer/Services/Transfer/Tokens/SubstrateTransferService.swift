import Foundation
import SSFModels
import SSFExtrinsicKit
import SSFSigner
import SSFUtils
import BigInt

final class SubstrateTransferService: TransferServiceProtocol {
    private let extrinsicService: SSFExtrinsicKit.ExtrinsicServiceProtocol
    private let callFactory: SubstrateCallFactoryProtocol
    private let signer: TransactionSignerProtocol
    private let walletId: String?
    private let chainId: ChainModel.Id?
    private let pendingSends: PendingSendJournal<SubstratePendingSendRecord>

    /// - Parameters:
    ///   - walletId: the wallet the sender belongs to.
    ///   - chainId: the chain the extrinsic service signs for. With the wallet and the sender it scopes the record of
    ///     a transfer whose outcome is unknown; a `Transfer` names its chain itself, a `XorlessTransfer` does not.
    init(
        extrinsicService: SSFExtrinsicKit.ExtrinsicServiceProtocol,
        callFactory: SubstrateCallFactoryProtocol,
        signer: TransactionSignerProtocol,
        walletId: String? = nil,
        chainId: ChainModel.Id? = nil,
        pendingSends: PendingSendJournal<SubstratePendingSendRecord> = PendingSendJournals.substrate
    ) {
        self.extrinsicService = extrinsicService
        self.callFactory = callFactory
        self.signer = signer
        self.walletId = walletId
        self.chainId = chainId
        self.pendingSends = pendingSends
    }

    func subscribeForFee(transfer: Transfer, listener: TransferFeeEstimationListener) {
        func accountId(from address: String?, chain: ChainModel) -> AccountId {
            guard let address = address,
                  let accountId = try? AddressFactory.accountId(from: address, chain: chain)
            else {
                return AddressFactory.randomAccountId(for: chain)
            }

            return accountId
        }

        let accountId = accountId(from: transfer.receiver, chain: transfer.chainAsset.chain)
        let call = callFactory.transfer(
            to: accountId,
            amount: transfer.amount,
            chainAsset: transfer.chainAsset
        )

        let extrinsicBuilderClosure: ExtrinsicBuilderClosure = { builder in
            var resultBuilder = builder
            resultBuilder = try builder.adding(call: call)

            if let tip = transfer.tip {
                resultBuilder = resultBuilder.with(tip: tip)
            }

            // appId support was removed from SSFExtrinsicKit; no-op if provided

            return resultBuilder
        }

        extrinsicService.estimateFee(extrinsicBuilderClosure, runningIn: .main) { feeResult in
            switch feeResult {
            case let .success(runtimeDispatchInfo):
                listener.didReceiveFee(fee: runtimeDispatchInfo.feeValue)
            case let .failure(error):
                listener.didReceiveFeeError(feeError: error)
            }
        }
    }

    func estimateFee(for transfer: Transfer) async throws -> BigUInt {
        func accountId(from address: String?, chain: ChainModel) -> AccountId {
            guard let address = address,
                  let accountId = try? AddressFactory.accountId(from: address, chain: chain)
            else {
                return AddressFactory.randomAccountId(for: chain)
            }

            return accountId
        }

        let accountId = accountId(from: transfer.receiver, chain: transfer.chainAsset.chain)
        let call = callFactory.transfer(
            to: accountId,
            amount: transfer.amount,
            chainAsset: transfer.chainAsset
        )

        let extrinsicBuilderClosure: ExtrinsicBuilderClosure = { builder in
            var resultBuilder = builder
            resultBuilder = try builder.adding(call: call)

            if let tip = transfer.tip {
                resultBuilder = resultBuilder.with(tip: tip)
            }

            // appId support was removed from SSFExtrinsicKit; no-op if provided

            return resultBuilder
        }

        let feeResult = try await withCheckedThrowingContinuation { continuation in
            extrinsicService.estimateFee(
                extrinsicBuilderClosure,
                runningIn: .main
            ) { result in
                switch result {
                case let .success(fee):
                    continuation.resume(with: .success(fee.feeValue))
                case let .failure(error):
                    continuation.resume(with: .failure(error))
                }
            }
        }

        return feeResult
    }

    func submit(transfer: Transfer) async throws -> String {
        let accountId = try AddressFactory.accountId(from: transfer.receiver, chain: transfer.chainAsset.chain)
        let call = callFactory.transfer(
            to: accountId,
            amount: transfer.amount,
            chainAsset: transfer.chainAsset
        )

        let extrinsicBuilderClosure: ExtrinsicBuilderClosure = { builder in
            var resultBuilder = builder
            resultBuilder = try builder.adding(call: call)

            if let tip = transfer.tip {
                resultBuilder = resultBuilder.with(tip: tip)
            }

            // appId support was removed from SSFExtrinsicKit; no-op if provided

            return resultBuilder
        }

        return try await submitTracked(extrinsicBuilderClosure, chainId: transfer.chainAsset.chain.chainId)
    }

    func unsubscribe() {}

    /// Submits through the pending-send gate: an earlier transfer from the sender whose outcome is unknown is
    /// resolved first, and this one is recorded before it leaves the app. `author_submitExtrinsic` gives up after
    /// ten seconds, so a transfer the node accepted can end in a timeout; it is then reported with its hash instead
    /// of as a failure, and the next transfer waits until the chain shows what became of it.
    private func submitTracked(
        _ closure: @escaping ExtrinsicBuilderClosure,
        chainId: ChainModel.Id
    ) async throws -> String {
        guard let sender = extrinsicService.senderAccountId else {
            throw ExtrinsicSubmissionTrackingError.unsupported
        }
        let pendingSendGuard = SubstratePendingSendGuard(
            journal: pendingSends,
            lookup: SubstrateExtrinsicPendingSendLookup(service: extrinsicService)
        )
        let scope = PendingSendJournals.substrateScope(walletId: walletId, chainId: chainId, sender: sender)
        let extrinsicService = extrinsicService
        let signer = signer
        return try await pendingSendGuard.send(scope: scope) { beforeSubmission in
            try await withCheckedThrowingContinuation { continuation in
                extrinsicService.submit(
                    closure,
                    signer: signer,
                    runningIn: .main,
                    beforeSubmission: beforeSubmission
                ) { result in
                    continuation.resume(with: result)
                }
            }
        }
    }
}

extension SubstrateTransferService {
    func estimateFee(for transfer: XorlessTransfer) async throws -> BigUInt {
        let call = callFactory.xorlessTransfer(transfer)

        let extrinsicBuilderClosure: ExtrinsicBuilderClosure = { builder in
            var resultBuilder = builder
            resultBuilder = try builder.adding(call: call)
            return resultBuilder
        }

        let feeResult = try await withCheckedThrowingContinuation { continuation in
            extrinsicService.estimateFee(
                extrinsicBuilderClosure,
                runningIn: .main
            ) { result in
                switch result {
                case let .success(fee):
                    continuation.resume(with: .success(fee.feeValue))
                case let .failure(error):
                    continuation.resume(with: .failure(error))
                }
            }
        }

        return feeResult
    }

    func submit(transfer: XorlessTransfer) async throws -> String {
        let call = callFactory.xorlessTransfer(transfer)

        let extrinsicBuilderClosure: ExtrinsicBuilderClosure = { builder in
            var resultBuilder = builder
            resultBuilder = try builder.adding(call: call)
            return resultBuilder
        }

        return try await submitTracked(extrinsicBuilderClosure, chainId: chainId ?? "")
    }
}
