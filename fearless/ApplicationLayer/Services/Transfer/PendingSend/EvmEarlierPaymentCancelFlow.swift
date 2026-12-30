import BigInt
import Foundation
import UIKit

/// "Cancel earlier payment" on the send confirm screens, offered where an EVM send was stopped because an earlier one
/// is unresolved: the cancel is priced, the person confirms its maximum fee, authorizes as for any send, and the
/// cancel is signed and broadcast only if its fee did not rise above the one they confirmed.
final class EvmEarlierPaymentCancelFlow {
    /// How the screen shows the flow. Every closure is called on the main queue.
    struct Presentation {
        let view: () -> ControllerBackedProtocol?
        let present: (SheetAlertPresentableViewModel) -> Void
        /// An error that is not a `PendingSendError`.
        let presentError: (Error) -> Void
        let setLoading: (Bool) -> Void
        let formatFee: (BigUInt) -> String
    }

    private let canceller: EvmEarlierPaymentCancelInteracting
    private let authorizer: SubmissionAuthorizing
    private let pasteboard: PasteboardStringAccessing
    private var isRunning = false

    init(
        canceller: EvmEarlierPaymentCancelInteracting,
        authorizer: SubmissionAuthorizing,
        pasteboard: PasteboardStringAccessing
    ) {
        self.canceller = canceller
        self.authorizer = authorizer
        self.pasteboard = pasteboard
    }

    /// The action on the "earlier transfer is unresolved" sheet. `choose` runs when it is tapped; start the flow once
    /// the sheet has closed.
    static func offerAction(locale: Locale, choose: @escaping () -> Void) -> SheetAlertPresentableAction {
        SheetAlertPresentableAction(
            title: PendingSendError.localized("transfer.pending.cancel.action", "Cancel earlier payment", locale),
            style: .pinkBackgroundWhiteText,
            handler: choose
        )
    }

    func start(locale: Locale, presentation: Presentation) {
        guard !isRunning else { return }
        isRunning = true
        presentation.setLoading(true)
        canceller.quoteEarlierPaymentCancel { [weak self] result in
            guard let self else { return }
            presentation.setLoading(false)
            switch result {
            case let .success(quote):
                presentConfirmation(quote: quote, locale: locale, presentation: presentation)
            case let .failure(error):
                isRunning = false
                presentFailure(error, locale: locale, presentation: presentation)
            }
        }
    }

    private func presentConfirmation(quote: EvmCancelQuote, locale: Locale, presentation: Presentation) {
        var confirmed = false
        let confirmAction = SheetAlertPresentableAction(
            title: PendingSendError.localized("transfer.pending.cancel.confirm.action", "Send cancellation", locale),
            style: .pinkBackgroundWhiteText
        ) {
            confirmed = true
        }
        let template = PendingSendError.localized(
            "transfer.pending.cancel.confirm.message",
            "Fearless sends a zero-value transaction from this account to itself in place of the earlier payment. " +
                "It costs a network fee of up to %@ and only works if the earlier payment has not gone through.",
            locale
        )
        let viewModel = SheetAlertPresentableViewModel(
            title: PendingSendError.localized(
                "transfer.pending.cancel.confirm.title",
                "Cancel earlier payment?",
                locale
            ),
            message: String(format: template, locale: locale, presentation.formatFee(quote.maximumFee)),
            actions: [confirmAction],
            closeAction: R.string.localizable.commonClose(preferredLanguages: locale.rLanguages),
            dismissCompletion: { [weak self] in
                guard let self else { return }
                guard confirmed else {
                    isRunning = false
                    return
                }
                authorizeAndCancel(quote: quote, locale: locale, presentation: presentation)
            },
            icon: R.image.iconWarningBig()
        )
        presentation.present(viewModel)
    }

    private func authorizeAndCancel(quote: EvmCancelQuote, locale: Locale, presentation: Presentation) {
        // The PIN, or a trusted biometric, as before any send is signed.
        authorizer.authorizeSubmission(from: presentation.view()) { [weak self] accepted in
            guard let self else { return }
            guard accepted else {
                isRunning = false
                return
            }
            presentation.setLoading(true)
            canceller.cancelEarlierPayment(confirmedMaximumFee: quote.maximumFee) { [weak self] result in
                guard let self else { return }
                presentation.setLoading(false)
                isRunning = false
                switch result {
                case let .success(hash):
                    presentSent(hash: hash, locale: locale, presentation: presentation)
                case let .failure(error):
                    presentFailure(error, locale: locale, presentation: presentation)
                }
            }
        }
    }

    private func presentSent(hash: String, locale: Locale, presentation: Presentation) {
        let template = PendingSendError.localized(
            "transfer.pending.cancel.sent.message",
            "If the cancellation goes through first, the earlier payment is not made. Fearless checks which one " +
                "went through before your next transfer from this account.\n%@",
            locale
        )
        presentation.present(SheetAlertPresentableViewModel(
            title: PendingSendError.localized("transfer.pending.cancel.sent.title", "Cancellation sent", locale),
            message: String(format: template, locale: locale, hash),
            actions: [PendingSendError.copyHashAction(hash: hash, locale: locale, pasteboard: pasteboard)],
            closeAction: R.string.localizable.commonClose(preferredLanguages: locale.rLanguages),
            icon: R.image.iconWarningBig()
        ))
    }

    private func presentFailure(_ error: Error, locale: Locale, presentation: Presentation) {
        if let pendingSendError = error as? PendingSendError {
            presentation.present(pendingSendError.sheetViewModel(locale: locale, pasteboard: pasteboard))
        } else {
            presentation.presentError(error)
        }
    }
}
