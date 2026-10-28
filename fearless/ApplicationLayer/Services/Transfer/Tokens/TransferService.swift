import Foundation
import SSFModels
import SSFExtrinsicKit
import SSFUtils
import BigInt
import TonSwift

protocol TransferFeeEstimationListener: AnyObject {
    func didReceiveFee(fee: BigUInt)
    func didReceiveFeeError(feeError: Error)
}

protocol TonTransferFeePresentationListener: TransferFeeEstimationListener {
    func didReceiveTonFee(fee: BigUInt, presentationID: String)
}

enum TransferServiceError: Error {
    case cannotEstimateFee(reason: String)
    case transferFailed(reason: String)
    case tonProductionSendDisabled
    case tonPriorTransferConfirmed(identity: TonTransferIntentIdentity, messageHashHex: String)
    case tonBroadcastOutcomeUnknown(messageHashHex: String)
    case unexpected
}

struct Transfer {
    let chainAsset: ChainAsset
    let amount: BigUInt
    let receiver: String
    let tip: BigUInt?
    let appId: BigUInt?
}

protocol TransferServiceProtocol {
    func estimateFee(for transfer: Transfer) async throws -> BigUInt
    func submit(transfer: Transfer) async throws -> String
    func subscribeForFee(transfer: Transfer, listener: TransferFeeEstimationListener)
    func unsubscribe()
    func confirmFeePresentation(id: String, fee: BigUInt) async -> Bool
    func acknowledgeSubmittedTransfer(hash: String, transfer: Transfer) async -> Bool
    func acknowledgeRecoveredTransfer(
        hash: String,
        identity: TonTransferIntentIdentity
    ) async -> Bool

    func estimateFee(for transfer: XorlessTransfer) async throws -> BigUInt
    func submit(transfer: XorlessTransfer) async throws -> String
}

extension TransferServiceProtocol {
    func estimateFee(for _: XorlessTransfer) async throws -> BigUInt {
        .zero
    }

    func submit(transfer _: XorlessTransfer) async throws -> String {
        ""
    }

    func confirmFeePresentation(id _: String, fee _: BigUInt) async -> Bool {
        true
    }

    func acknowledgeSubmittedTransfer(hash _: String, transfer _: Transfer) async -> Bool {
        true
    }

    func acknowledgeRecoveredTransfer(
        hash _: String,
        identity _: TonTransferIntentIdentity
    ) async -> Bool {
        true
    }
}

extension String {
    var nonEmpty: String? {
        let normalized = trimmingCharacters(in: .whitespacesAndNewlines)
        return normalized.isEmpty ? nil : normalized
    }
}
