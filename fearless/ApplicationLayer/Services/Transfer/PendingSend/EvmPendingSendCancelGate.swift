import Foundation

// The pure decisions behind "Cancel earlier payment": whether a recorded EVM send can still be cancelled, and how the
// cancel is priced. A cancel is a 0-value transaction from the sender to itself with no data, signed at the recorded
// nonce: at most one of the recorded copies and the cancel can be mined. Amounts are generic so that the decision
// table can be recorded without the app's big-integer type.

extension EvmSendIntent {
    /// What a cancel does: nothing but use the nonce.
    static func cancel(sender: String) -> EvmSendIntent {
        EvmSendIntent(to: sender, value: "0", data: "0x")
    }
}

enum EvmCancelDecision: Equatable {
    /// Nothing is recorded for the account on the chain: there is nothing to cancel, and nothing is signed.
    case noRecord
    /// A copy of the transfer was mined and succeeded: reported as gone through, and cleared once the user has seen
    /// that; nothing is signed.
    case priorSendSucceeded(hash: String)
    /// A recorded cancel was mined and succeeded: reported as cancelled, and cleared once the user has seen that;
    /// nothing is signed.
    case priorSendCancelled(hash: String)
    /// The nonce is used and no recorded transaction shows a receipt: it is too late to cancel, and whether the
    /// transfer or a recorded cancel was mined is unknown. Reported with the transfer's hash, and cleared once the user
    /// has seen that; nothing is signed.
    case priorSendUnverified(hash: String)
    /// The recorded transaction reverted: cleared; nothing is left to cancel.
    case nothingToCancel
    /// Still unresolved: a cancel is priced and, once the person confirms its fee, signed at `nonce`.
    case cancel(nonce: UInt64)
    /// The nonce or a receipt could not be read: nothing is signed; the record stays.
    case refuseLookupFailed

    var clearsRecord: Bool {
        switch self {
        case .nothingToCancel:
            return true
        case .noRecord, .priorSendSucceeded, .priorSendCancelled, .priorSendUnverified, .cancel, .refuseLookupFailed:
            return false
        }
    }
}

extension EvmPendingSendGate {
    /// Decides whether the record's send can still be cancelled. As for `decide`, the nonce is read before the
    /// receipts of every recorded hash, the cancels included.
    static func decideCancel(
        record: EvmPendingSendRecord?,
        latestNonce: EvmNonceLookup,
        receipt: EvmReceiptLookup,
        now: Date = Date()
    ) -> EvmCancelDecision {
        guard let record else {
            return .noRecord
        }
        guard case let .value(mined) = latestNonce else {
            return .refuseLookupFailed
        }

        switch receipt {
        case .failed:
            return .refuseLookupFailed
        case let .found(hash, succeeded):
            guard succeeded else {
                return .nothingToCancel
            }
            if record.cancelHashes.contains(hash) {
                return .priorSendCancelled(hash: hash)
            }
            return .priorSendSucceeded(hash: hash)
        case .notFound:
            return nonceIsSpent(record: record, mined: mined, now: now)
                ? .priorSendUnverified(hash: record.hash)
                : .cancel(nonce: record.nonce)
        }
    }
}

/// What the node says about one recorded transaction (`eth_getTransactionByHash`).
enum EvmCopyFeeLookup<Amount: UnsignedInteger>: Equatable {
    /// The node does not know the transaction.
    case unknown
    /// The node knows it; a fee field it did not answer is nil.
    case known(gasPrice: Amount?, maxFeePerGas: Amount?, maxPriorityFeePerGas: Amount?)
    /// The lookup failed.
    case failed
}

/// The current price, read as the wallet's own sends read it.
struct EvmFeeEstimate<Amount: UnsignedInteger>: Equatable {
    /// `eth_gasPrice`: the max fee per gas of an EIP-1559 send, the gas price of a legacy one.
    let gasPrice: Amount
    /// `eth_maxPriorityFeePerGas`; nil where the chain has no EIP-1559 fees, and the cancel is a legacy transaction.
    let priorityFee: Amount?
}

/// `eth_estimateGas` for the cancel itself.
enum EvmGasEstimateLookup<Amount: UnsignedInteger>: Equatable {
    case value(Amount)
    case failed
}

/// The fees a cancel is signed with.
struct EvmCancelFees<Amount: UnsignedInteger>: Equatable {
    /// The max fee per gas, or the gas price of a legacy cancel.
    let maxFeePerGas: Amount
    /// Nil for a legacy cancel.
    let maxPriorityFeePerGas: Amount?
    let gasLimit: Amount

    var isLegacy: Bool {
        maxPriorityFeePerGas == nil
    }

    /// The most the cancel can cost: what the person confirms.
    var maximumFee: Amount {
        maxFeePerGas * gasLimit
    }
}

enum EvmCancelPricingDecision<Amount: UnsignedInteger>: Equatable {
    case sign(EvmCancelFees<Amount>)
    /// A recorded transaction could not be looked up: nothing is signed.
    case refuseCopyLookupFailed
    /// The node knows a recorded transaction but did not give its fees: nothing is signed.
    case refuseCopyWithoutFees
    /// The cancel's gas could not be estimated: nothing is signed.
    case refuseGasEstimateFailed
}

enum EvmCancelPricing {
    /// The gas of a plain transfer.
    static let transferGas = 21000

    /// 10% more, rounded up: the least a node accepts in place of a pooled transaction.
    static func bumped<Amount: UnsignedInteger>(_ value: Amount) -> Amount {
        (value * 110 + 99) / 100
    }

    /// The cancel's gas limit. Rollups such as Arbitrum count L1 data in gas and refuse a 21000-gas transfer, so an
    /// estimate above 21000 gets 20% more, rounded up.
    static func gasLimit<Amount: UnsignedInteger>(estimate: Amount) -> Amount {
        estimate <= Amount(transferGas) ? Amount(transferGas) : (estimate * 12 + 9) / 10
    }

    /// Prices the cancel. When the node knows recorded copies, each fee is at least 10% above the highest known one,
    /// and never below the current estimate; when it knows none, the cancel takes the current estimate.
    static func decide<Amount: UnsignedInteger>(
        copies: [EvmCopyFeeLookup<Amount>],
        estimate: EvmFeeEstimate<Amount>,
        gasEstimate: EvmGasEstimateLookup<Amount>
    ) -> EvmCancelPricingDecision<Amount> {
        var highestFeeCap: Amount?
        var highestTipCap: Amount?
        for copy in copies {
            switch copy {
            case .failed:
                return .refuseCopyLookupFailed
            case .unknown:
                continue
            case let .known(gasPrice, maxFeePerGas, maxPriorityFeePerGas):
                // A legacy transaction's gas price is both its fee cap and its tip.
                guard let feeCap = maxFeePerGas ?? gasPrice, let tipCap = maxPriorityFeePerGas ?? gasPrice else {
                    return .refuseCopyWithoutFees
                }
                highestFeeCap = max(highestFeeCap ?? 0, feeCap)
                highestTipCap = max(highestTipCap ?? 0, tipCap)
            }
        }

        guard case let .value(estimatedGas) = gasEstimate else {
            return .refuseGasEstimateFailed
        }
        let gas = gasLimit(estimate: estimatedGas)

        guard let priorityFee = estimate.priorityFee else {
            var gasPrice = estimate.gasPrice
            if let feeCap = highestFeeCap, let tipCap = highestTipCap {
                gasPrice = max(gasPrice, bumped(max(feeCap, tipCap)))
            }
            return .sign(EvmCancelFees(maxFeePerGas: gasPrice, maxPriorityFeePerGas: nil, gasLimit: gas))
        }

        var maxFee = estimate.gasPrice
        var tip = min(priorityFee, estimate.gasPrice)
        if let feeCap = highestFeeCap {
            maxFee = max(maxFee, bumped(feeCap))
        }
        if let tipCap = highestTipCap {
            tip = max(tip, bumped(tipCap))
        }
        return .sign(EvmCancelFees(maxFeePerGas: max(maxFee, tip), maxPriorityFeePerGas: tip, gasLimit: gas))
    }

    /// The fee rose above what the person confirmed: nothing is signed.
    static func exceedsConfirmed<Amount: UnsignedInteger>(
        _ fees: EvmCancelFees<Amount>,
        confirmedMaximumFee: Amount
    ) -> Bool {
        fees.maximumFee > confirmedMaximumFee
    }
}
