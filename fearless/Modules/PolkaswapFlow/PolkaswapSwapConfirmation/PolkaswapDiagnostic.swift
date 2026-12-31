import Foundation
import SoraKeystore
import enum SSFExtrinsicKit.ExtrinsicGenesisHashError
import enum SSFExtrinsicKit.ExtrinsicSubmissionTrackingError
import SSFUtils

/// Only a known reason and the public route number enter the error sheet. In particular,
/// a node's free-form error, signed bytes and wallet identifiers are never display text.
struct PolkaswapDiagnostic: LocalizedError, ErrorContentConvertible {
    enum Issue: String, CaseIterable {
        case expired, checkpoint, network, account, signer, storage, quote, fee, xor, balance, assets
        case disabled, disclaimer, status, check, unknown, rejected, dispatch, sign, slippage, pool, position
        case balanceRead = "balance-read"
        case walletRecovery = "wallet-recovery"
    }

    let issue: Issue
    let dex: UInt32?

    init(_ issue: Issue, dex: UInt32? = nil) {
        self.issue = issue
        self.dex = dex
    }

    var code: String {
        "SORA-\(issue.rawValue.uppercased())" + (dex.map { " · DEX \($0)" } ?? "")
    }

    var errorDescription: String? {
        toErrorContent(for: nil).message
    }

    func toErrorContent(for locale: Locale?) -> ErrorContent {
        let locale = locale ?? .current
        let bundle = Bundle.localizationBundle(for: locale)
        let message = bundle.localizedString(
            forKey: "polkaswap.error." + issue.rawValue,
            value: R.string.localizable.operationErrorMessage(preferredLanguages: locale.rLanguages),
            table: "Localizable"
        )
        return ErrorContent(
            title: issue == .disabled
                ? bundle.localizedString(
                    forKey: "polkaswap.actions.paused.title", value: "Polkaswap", table: "Localizable"
                )
                : R.string.localizable.commonErrorGeneralTitle(preferredLanguages: locale.rLanguages),
            message: message + "\n\n" + code
        )
    }

    static func estimateIssue(_ error: Error) -> Issue {
        switch error {
        case let failure as ReviewedPolkaswapPoolSubmissionError:
            return failure.issue
        case ExtrinsicSubmissionTrackingError.unreadableHeader, ExtrinsicSubmissionTrackingError.mortalEraUnavailable:
            return .checkpoint
        case is ExtrinsicGenesisHashError, is ChainRegistryError:
            return .network
        default:
            return .fee
        }
    }

    static func submission(_ error: Error, dex: UInt32? = nil) -> PolkaswapDiagnostic {
        let issue: Issue
        switch error {
        case let failure as PolkaswapSubmissionError:
            issue = failure.issue
        case let failure as ReviewedPolkaswapPoolSubmissionError:
            issue = failure.issue
        case let pending as PendingSendError:
            issue = pending.polkaswapIssue
        case ExtrinsicSubmissionTrackingError.mortalEraUnavailable, ExtrinsicSubmissionTrackingError.unreadableHeader:
            issue = .checkpoint
        case JSONRPCEngineError.submissionOutcomeUnknown:
            issue = .unknown
        case is JSONRPCEngineError, is ExtrinsicGenesisHashError, is URLError, is ChainRegistryError:
            issue = .network
        case let rpc as SSFUtils.JSONRPCError:
            issue = SubstrateSubmissionFailure.isDefiniteRefusal(rpc) ? .rejected : .network
        case is KeystoreError:
            issue = .sign
        case is MutationAuthorizationError:
            issue = .disabled
        default:
            issue = dex == nil ? .pool : .check
        }
        return PolkaswapDiagnostic(issue, dex: dex)
    }
}

private extension PendingSendError {
    var polkaswapIssue: PolkaswapDiagnostic.Issue {
        switch self {
        case .mortalEraUnavailable: return .checkpoint
        case .recordUnavailable: return .storage
        case .outcomeUnknown, .priorSendUnverified, .priorSendUnresolved: return .unknown
        default: return .status
        }
    }
}

private extension PolkaswapSubmissionError {
    var issue: PolkaswapDiagnostic.Issue {
        switch self {
        case .actionsPaused: return .disabled
        case .disclaimerRequired: return .disclaimer
        case .selectedWalletChanged: return .account
        case .soraRuntimeUnavailable: return .network
        case .accountUnavailable, .watchOnly: return .signer
        case .unregisteredAsset: return .assets
        case .invalidAmount: return .quote
        case .feeUnavailable: return .fee
        case .balanceUnavailable: return .balanceRead
        case .insufficientInputBalance: return .balance
        case .insufficientFeeBalance: return .xor
        }
    }
}

private extension ReviewedPolkaswapPoolSubmissionError {
    var issue: PolkaswapDiagnostic.Issue {
        switch self {
        case .actionsPaused: return .disabled
        case .disclaimerRequired: return .disclaimer
        case .selectedWalletChanged: return .account
        case .runtimeUnavailable, .runtimeCallUnavailable: return .network
        case .signerUnavailable: return .signer
        case .invalidPair: return .assets
        case .invalidAmount, .poolUnavailable: return .pool
        case .positionUnavailable, .insufficientPosition: return .position
        case .balanceUnavailable: return .balanceRead
        case .insufficientAsset: return .balance
        case .feeUnavailable: return .fee
        case .insufficientFee: return .xor
        }
    }
}

extension SheetAlertPresentable {
    func presentPolkaswapFailure(
        _ error: Error,
        from view: ControllerBackedProtocol?,
        locale: Locale,
        dex: UInt32? = nil,
        leave: (() -> Void)? = nil
    ) {
        let diagnostic = PolkaswapDiagnostic.submission(error, dex: dex)
        // The original receipt owns its hash, copy button and dismissal callbacks. Never replace
        // it with a generic failure or acknowledge the receipt merely by formatting a message.
        if let pending = error as? PendingSendError, pending != .mortalEraUnavailable {
            let code = pending.settledHash == nil || diagnostic.issue == .unknown ? diagnostic.code : nil
            presentPendingSend(pending, from: view, locale: locale, supportCode: code, leave: leave)
        } else {
            present(error: diagnostic, from: view, locale: locale)
        }
    }
}
