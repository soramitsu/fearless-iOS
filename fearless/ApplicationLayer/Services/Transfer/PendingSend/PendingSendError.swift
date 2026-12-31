import FearlessWalletConnect
import Foundation
import UIKit

/// Why a send ended without the wallet knowing it failed, or was not sent because an earlier one may still land.
enum PendingSendError: Error, Equatable, ErrorContentConvertible, CustomStringConvertible {
    /// The node may have accepted the transaction `hash`. It is kept until its outcome is known, and the next send
    /// from the account first checks it.
    case outcomeUnknown(hash: String)
    /// An earlier send from the account went through, so this one was not sent.
    case priorSendSucceeded(hash: String)
    /// An earlier send from the account can't go through any more, but what the network answers does not tell whether
    /// it did, so this one was not sent. Once the user has seen that, the next send goes.
    case priorSendUnverified(hash: String)
    /// An earlier send from the account may still go through, so this one was not sent. With `canReplace`, sending
    /// exactly the earlier transfer again replaces it at its nonce.
    case priorSendUnresolved(canReplace: Bool)
    /// An earlier send from the account could not be checked, so this one was not sent.
    case priorSendCheckFailed
    /// The record that keeps the send from being paid twice could not be written, so nothing was sent.
    case recordUnavailable
    /// A cancel of an earlier send went through, so that send was not made; nothing else was sent.
    case priorSendCancelled(hash: String)
    /// Nothing unresolved is recorded for the account, so there is nothing to cancel; nothing was signed.
    case nothingToCancel
    /// The cancel could not be priced (a lookup failed, or the node gave a recorded transaction without its fees);
    /// nothing was signed.
    case cancelUnavailable
    /// The cancel's fee rose above the one the person confirmed; nothing was signed.
    case cancelFeeRose
    /// A Substrate extrinsic would have had no mortal era, so it could never expire and would hold the account until
    /// it was included; nothing was recorded, signed or sent.
    case mortalEraUnavailable

    /// The case alone: error logs never carry the hash.
    var description: String {
        switch self {
        case .outcomeUnknown:
            return "PendingSendError.outcomeUnknown"
        case .priorSendSucceeded:
            return "PendingSendError.priorSendSucceeded"
        case .priorSendUnverified:
            return "PendingSendError.priorSendUnverified"
        case let .priorSendUnresolved(canReplace):
            return "PendingSendError.priorSendUnresolved(canReplace: \(canReplace))"
        case .priorSendCheckFailed:
            return "PendingSendError.priorSendCheckFailed"
        case .recordUnavailable:
            return "PendingSendError.recordUnavailable"
        case .priorSendCancelled:
            return "PendingSendError.priorSendCancelled"
        case .nothingToCancel:
            return "PendingSendError.nothingToCancel"
        case .cancelUnavailable:
            return "PendingSendError.cancelUnavailable"
        case .cancelFeeRose:
            return "PendingSendError.cancelFeeRose"
        case .mortalEraUnavailable:
            return "PendingSendError.mortalEraUnavailable"
        }
    }

    /// The hash shown to the person, when there is one.
    var hash: String? {
        switch self {
        case let .outcomeUnknown(hash), let .priorSendSucceeded(hash), let .priorSendUnverified(hash),
             let .priorSendCancelled(hash):
            return hash
        case .priorSendUnresolved, .priorSendCheckFailed, .recordUnavailable, .nothingToCancel, .cancelUnavailable,
             .cancelFeeRose, .mortalEraUnavailable:
            return nil
        }
    }

    /// The earlier send whose result this error tells. Its record stays until the user has seen it.
    var settledHash: String? {
        switch self {
        case let .priorSendSucceeded(hash), let .priorSendUnverified(hash), let .priorSendCancelled(hash):
            return hash
        case .outcomeUnknown, .priorSendUnresolved, .priorSendCheckFailed, .recordUnavailable, .nothingToCancel,
             .cancelUnavailable, .cancelFeeRose, .mortalEraUnavailable:
            return nil
        }
    }

    /// Whether this send certainly did not leave the app. Only a lost answer leaves that open.
    var provesNothingWasSent: Bool {
        if case .outcomeUnknown = self {
            return false
        }
        return true
    }

    /// The answer a dApp gets: fixed text that names no transaction, account or amount.
    var walletConnectError: FearlessWalletConnect.JSONRPCError {
        switch self {
        case .outcomeUnknown:
            return FearlessWalletConnect.JSONRPCError(
                code: -32603,
                message: "The transaction outcome is unknown"
            )
        case .priorSendSucceeded:
            return FearlessWalletConnect.JSONRPCError(
                code: -32003,
                message: "An earlier transaction from this account went through"
            )
        case .priorSendCancelled:
            return FearlessWalletConnect.JSONRPCError(
                code: -32003,
                message: "An earlier transaction from this account was cancelled"
            )
        case .priorSendUnverified, .priorSendUnresolved, .priorSendCheckFailed, .recordUnavailable, .nothingToCancel,
             .cancelUnavailable, .cancelFeeRose, .mortalEraUnavailable:
            return FearlessWalletConnect.JSONRPCError(
                code: -32003,
                message: "An earlier transaction from this account is unresolved"
            )
        }
    }

    func title(locale: Locale) -> String {
        switch self {
        case .outcomeUnknown:
            return Self.localized("transfer.pending.unknown.title", "Transfer status is unknown", locale)
        case .priorSendSucceeded:
            return Self.localized("transfer.pending.prior_sent.title", "Your earlier transfer went through", locale)
        case .priorSendUnverified:
            return Self.localized(
                "transfer.pending.prior_unverified.title",
                "Your earlier transfer could not be verified",
                locale
            )
        case .priorSendUnresolved, .priorSendCheckFailed, .recordUnavailable:
            return Self.localized(
                "transfer.pending.prior_unresolved.title",
                "An earlier transfer is unresolved",
                locale
            )
        case .priorSendCancelled:
            return Self.localized(
                "transfer.pending.cancelled.title",
                "Your earlier payment was cancelled",
                locale
            )
        case .nothingToCancel, .cancelUnavailable, .cancelFeeRose:
            return Self.localized("transfer.pending.cancel.failed.title", "Cancellation not sent", locale)
        case .mortalEraUnavailable:
            return Self.localized("transfer.pending.mortal_era.title", "Transfer not sent", locale)
        }
    }

    func message(locale: Locale) -> String {
        switch self {
        case let .outcomeUnknown(hash):
            let template = Self.localized(
                "transfer.pending.unknown.message",
                "The network may have accepted this transfer. Don't send it again from another app or wallet: " +
                    "Fearless checks it before your next transfer from this account.\n%@",
                locale
            )
            return String(format: template, locale: locale, hash)
        case let .priorSendSucceeded(hash):
            let template = Self.localized(
                "transfer.pending.prior_sent.message",
                "Your earlier transfer reached the network, so this one was not sent. " +
                    "Check the balance before you send again.\n%@",
                locale
            )
            return String(format: template, locale: locale, hash)
        case let .priorSendUnverified(hash):
            let template = Self.localized(
                "transfer.pending.prior_unverified.message",
                "Fearless could not confirm whether your earlier transfer went through, so this one was not sent. " +
                    "Check your balance and the transaction history. If it did not go through, confirm this " +
                    "transfer again.\n%@",
                locale
            )
            return String(format: template, locale: locale, hash)
        case let .priorSendUnresolved(canReplace):
            guard canReplace else {
                return Self.localized(
                    "transfer.pending.prior_unresolved.message",
                    "An earlier transfer from this account may still go through, so this one was not sent. " +
                        "Wait a few minutes, then try again.",
                    locale
                )
            }
            return Self.localized(
                "transfer.pending.prior_unresolved.replace_message",
                "An earlier transfer from this account may still go through, so this one was not sent. " +
                    "Wait until it settles, or send exactly the same transfer again to replace it.",
                locale
            )
        case .priorSendCheckFailed:
            return Self.localized(
                "transfer.pending.check_failed.message",
                "Fearless couldn't check an earlier transfer from this account, so this one was not sent. " +
                    "Check your connection and try again.",
                locale
            )
        case .recordUnavailable:
            return Self.localized(
                "transfer.pending.record_failed.message",
                "Fearless couldn't save this transfer before sending it, so it was not sent.",
                locale
            )
        case let .priorSendCancelled(hash):
            let template = Self.localized(
                "transfer.pending.cancelled.message",
                "The cancellation went through, so the earlier payment was not made. Nothing else was sent; " +
                    "you can send again now.\n%@",
                locale
            )
            return String(format: template, locale: locale, hash)
        case .nothingToCancel:
            return Self.localized(
                "transfer.pending.cancel.nothing.message",
                "Fearless has no unresolved payment from this account to cancel. You can send again now.",
                locale
            )
        case .cancelUnavailable:
            return Self.localized(
                "transfer.pending.cancel.unavailable.message",
                "Fearless couldn't price the cancellation, so nothing was sent. " +
                    "Check your connection and try again.",
                locale
            )
        case .cancelFeeRose:
            return Self.localized(
                "transfer.pending.cancel.fee_rose.message",
                "The network fee rose above the amount you confirmed, so nothing was sent. " +
                    "Try again to see the new fee.",
                locale
            )
        case .mortalEraUnavailable:
            return Self.localized(
                "transfer.pending.mortal_era.message",
                "A mortal transaction era is unavailable, so nothing was signed or sent. Try again in a moment.",
                locale
            )
        }
    }

    /// The text error sheets and the WalletConnect screens show.
    func toErrorContent(for locale: Locale?) -> ErrorContent {
        let locale = locale ?? Locale.current
        return ErrorContent(title: title(locale: locale), message: message(locale: locale))
    }

    /// The sheet the send screens show. A hash comes with an action that copies it; `leadingActions` come first.
    /// Closing a sheet that tells the result of an earlier send settles that send; a sheet that something else
    /// dismissed, the lock screen for one, comes again with the next send.
    func sheetViewModel(
        locale: Locale,
        pasteboard: PasteboardStringAccessing = UIPasteboard.general,
        leadingActions: [SheetAlertPresentableAction] = [],
        supportCode: String? = nil,
        dismissCompletion: (() -> Void)? = nil,
        externalDismissalCompletion: (() -> Void)? = nil,
        markSeen: @escaping (String) -> Void = { PendingSendReceipts.seen(hash: $0) }
    ) -> SheetAlertPresentableViewModel {
        let actions: [SheetAlertPresentableAction] = leadingActions + (hash.map { hash in
            [Self.copyHashAction(hash: hash, locale: locale, pasteboard: pasteboard)]
        } ?? [])

        return SheetAlertPresentableViewModel(
            title: title(locale: locale),
            message: message(locale: locale) + (supportCode.map { "\n\n" + $0 } ?? ""),
            actions: actions,
            closeAction: R.string.localizable.commonClose(preferredLanguages: locale.rLanguages),
            dismissCompletion: settledHash.map { hash in
                {
                    markSeen(hash)
                    dismissCompletion?()
                }
            } ?? dismissCompletion,
            externalDismissalCompletion: externalDismissalCompletion,
            icon: R.image.iconWarningBig(),
            scrollableContent: supportCode != nil
        )
    }

    static func copyHashAction(
        hash: String,
        locale: Locale,
        pasteboard: PasteboardStringAccessing
    ) -> SheetAlertPresentableAction {
        SheetAlertPresentableAction(
            title: localized("transfer.pending.copy_hash", "Copy transaction hash", locale)
        ) {
            pasteboard.string = hash
        }
    }

    static func localized(_ key: String, _ fallback: String, _ locale: Locale) -> String {
        Bundle.localizationBundle(for: locale).localizedString(forKey: key, value: fallback, table: "Localizable")
    }
}

extension PendingSendReceipts {
    /// A message that goes by itself is about to say, where `view` is, that `hash` was sent. It counts as seen only
    /// while `view` is still on screen with the app in front: it does not wait for a user who comes back later.
    static func seenBriefly(hash: String, over view: ControllerBackedProtocol?) {
        if VisibleReceipt.isOnScreen(view?.controller) {
            seen(hash: hash)
        }
    }

    /// The user closed a screen's own message about `error`, which may have told the result of an earlier send.
    static func closedMessage(about error: Error) {
        (error as? PendingSendError)?.settledHash.map { seen(hash: $0) }
    }
}

/// How every screen that submits an extrinsic of the app's own, a swap, a liquidity change or a staking operation,
/// shows what the pending-send gate says about it: with the sheets the transfers use.
extension SheetAlertPresentable {
    /// Shows the sheet of a `PendingSendError`; returns false, and shows nothing, for any other error.
    ///
    /// An unknown outcome ends the confirmation: when the sheet goes, `leave` takes the person out of it, so that no
    /// idle confirm button invites the same operation again. Every other case sent nothing and leaves the screen as
    /// it is; a new attempt passes the same gate.
    /// - Parameter leave: takes the person out of a pushed confirmation. It must not dismiss anything: it also runs
    ///   when the lock screen has dismissed the sheet and is about to be presented. By default the modal flow is
    ///   dismissed, and a pushed one goes back to the root of its stack.
    @discardableResult
    func presentPendingSend(
        _ error: Error,
        from view: ControllerBackedProtocol?,
        locale: Locale?,
        supportCode: String? = nil,
        leave: (() -> Void)? = nil
    ) -> Bool {
        guard let error = error as? PendingSendError else {
            return false
        }
        var dismissCompletion: (() -> Void)?
        var externalDismissalCompletion: (() -> Void)?
        if !error.provesNothingWasSent {
            dismissCompletion = leave ?? { [weak view] in view?.leaveConfirmation() }
            externalDismissalCompletion = leave ?? { [weak view] in view?.popConfirmation(animated: false) }
        }
        present(
            viewModel: error.sheetViewModel(
                locale: locale ?? Locale.current,
                supportCode: supportCode,
                dismissCompletion: dismissCompletion,
                externalDismissalCompletion: externalDismissalCompletion
            ),
            from: view
        )
        return true
    }
}

extension ControllerBackedProtocol {
    /// Leaves a confirmation: the modal flow it belongs to is dismissed, a pushed one goes back to the root of its
    /// stack.
    func leaveConfirmation() {
        guard let navigationController = controller.navigationController,
              navigationController.presentingViewController == nil else {
            (controller.navigationController ?? controller).dismiss(animated: true)
            return
        }
        popConfirmation(animated: true)
    }

    /// Only the stack changes: whatever dismissed the sheet, such as the lock screen, also dismissed a modal flow.
    fileprivate func popConfirmation(animated: Bool) {
        guard let navigationController = controller.navigationController,
              navigationController.presentingViewController == nil else {
            return
        }
        navigationController.popToRootViewController(animated: animated)
    }
}
