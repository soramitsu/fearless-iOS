import Foundation
import SoraUI
import UIKit

protocol StakingErrorPresentable: BaseErrorPresentable, WarningPresentable, AnyDismissable {
    func presentAmountTooLow(value: String, from view: ControllerBackedProtocol, locale: Locale?)

    func presentMissingController(
        from view: ControllerBackedProtocol,
        address: AccountAddress,
        locale: Locale?
    )

    func presentMissingStash(
        from view: ControllerBackedProtocol,
        address: AccountAddress,
        locale: Locale?
    )

    func presentUnbondingTooHigh(from view: ControllerBackedProtocol, locale: Locale?)
    func presentRebondingTooHigh(from view: ControllerBackedProtocol, locale: Locale?)

    func presentRewardIsLessThanFee(
        from view: ControllerBackedProtocol,
        action: @escaping () -> Void,
        locale: Locale?
    )

    func presentControllerBalanceIsZero(
        from view: ControllerBackedProtocol,
        action: @escaping () -> Void,
        locale: Locale?
    )

    func presentStashKilledAfterUnbond(
        from view: ControllerBackedProtocol,
        action: @escaping () -> Void,
        locale: Locale?
    )

    func presentUnbondingLimitReached(from view: ControllerBackedProtocol?, locale: Locale?)
    func presentNoRedeemables(from view: ControllerBackedProtocol?, locale: Locale?)
    func presentControllerIsAlreadyUsed(from view: ControllerBackedProtocol?, locale: Locale?)

    func presentDeselectValidatorsWarning(
        from view: ControllerBackedProtocol,
        action: @escaping () -> Void,
        locale: Locale?
    )

    func presentMaxNumberOfNominatorsReached(from view: ControllerBackedProtocol?, locale: Locale?)
    func presentMissingMinNominatorBond(from view: ControllerBackedProtocol?, locale: Locale?)
    func presentMissingPoolName(from view: ControllerBackedProtocol?, locale: Locale?)
    func presentPoolRootUnbondingTooHigh(
        minimalBond: String,
        from view: ControllerBackedProtocol,
        locale: Locale?
    )
    func presentMaximumPoolsCountReached(from view: ControllerBackedProtocol?, locale: Locale?)
}

extension StakingErrorPresentable where Self: SheetAlertPresentable & ErrorPresentable {
    func presentAmountTooLow(value: String, from view: ControllerBackedProtocol, locale: Locale?) {
        let message = R.string.localizable.stakingSetupAmountTooLow(value)
        let title = R.string.localizable.commonErrorGeneralTitle(preferredLanguages: locale?.rLanguages)
        let closeAction = R.string.localizable.commonClose(preferredLanguages: locale?.rLanguages)

        present(message: message, title: title, closeAction: closeAction, from: view)
    }

    func presentMissingController(
        from view: ControllerBackedProtocol,
        address: AccountAddress,
        locale: Locale?
    ) {
        let message = R.string.localizable
            .stakingAddController(address, preferredLanguages: locale?.rLanguages)
        let title = R.string.localizable.commonErrorGeneralTitle(preferredLanguages: locale?.rLanguages)
        let closeAction = R.string.localizable.commonClose(preferredLanguages: locale?.rLanguages)

        present(message: message, title: title, closeAction: closeAction, from: view)
    }

    func presentMissingStash(
        from view: ControllerBackedProtocol,
        address: AccountAddress,
        locale: Locale?
    ) {
        let message = R.string.localizable
            .stakingStashMissingMessage(address, preferredLanguages: locale?.rLanguages)
        let title = R.string.localizable.commonErrorGeneralTitle(preferredLanguages: locale?.rLanguages)
        let closeAction = R.string.localizable.commonClose(preferredLanguages: locale?.rLanguages)

        present(message: message, title: title, closeAction: closeAction, from: view)
    }

    func presentUnbondingTooHigh(from view: ControllerBackedProtocol, locale: Locale?) {
        let message = R.string.localizable
            .stakingRedeemNoTokensMessage(preferredLanguages: locale?.rLanguages)
        let title = R.string.localizable
            .stakingErrorInsufficientBalanceTitle(preferredLanguages: locale?.rLanguages)
        let closeAction = R.string.localizable.commonClose(preferredLanguages: locale?.rLanguages)

        present(message: message, title: title, closeAction: closeAction, from: view)
    }

    func presentRebondingTooHigh(from view: ControllerBackedProtocol, locale: Locale?) {
        let message = R.string.localizable
            .stakingRebondInsufficientBondings(preferredLanguages: locale?.rLanguages)
        let title = R.string.localizable
            .stakingErrorInsufficientBalanceTitle(preferredLanguages: locale?.rLanguages)
        let closeAction = R.string.localizable.commonClose(preferredLanguages: locale?.rLanguages)

        present(message: message, title: title, closeAction: closeAction, from: view)
    }

    func presentRewardIsLessThanFee(
        from view: ControllerBackedProtocol,
        action: @escaping () -> Void,
        locale: Locale?
    ) {
        let title = R.string.localizable
            .commonConfirmationTitle(preferredLanguages: locale?.rLanguages)
        let message = R.string.localizable
            .stakingWarningTinyPayout(preferredLanguages: locale?.rLanguages)

        presentWarning(
            for: title,
            message: message,
            action: action,
            view: view,
            locale: locale
        )
    }

    func presentControllerBalanceIsZero(
        from view: ControllerBackedProtocol,
        action: @escaping () -> Void,
        locale: Locale?
    ) {
        let title = R.string.localizable
            .commonConfirmationTitle(preferredLanguages: locale?.rLanguages)
        let message = R.string.localizable
            .stakingControllerAccountZeroBalance(preferredLanguages: locale?.rLanguages)

        presentWarning(
            for: title,
            message: message,
            action: action,
            view: view,
            locale: locale
        )
    }

    func presentStashKilledAfterUnbond(
        from view: ControllerBackedProtocol,
        action: @escaping () -> Void,
        locale: Locale?
    ) {
        let title = R.string.localizable
            .stakingUnbondingAllTitle(preferredLanguages: locale?.rLanguages)
        let message = R.string.localizable
            .stakingUnbondingAllMessage(preferredLanguages: locale?.rLanguages)

        presentWarning(for: title, message: message, action: action, view: view, locale: locale)
    }

    func presentUnbondingLimitReached(from view: ControllerBackedProtocol?, locale: Locale?) {
        let message = R.string.localizable.stakingUnbondingLimitReachedTitle(preferredLanguages: locale?.rLanguages)
        let title = R.string.localizable.commonErrorGeneralTitle(preferredLanguages: locale?.rLanguages)
        let closeAction = R.string.localizable.commonClose(preferredLanguages: locale?.rLanguages)

        present(message: message, title: title, closeAction: closeAction, from: view)
    }

    func presentNoRedeemables(from view: ControllerBackedProtocol?, locale: Locale?) {
        let message = R.string.localizable
            .stakingRedeemNoTokensMessage(preferredLanguages: locale?.rLanguages)
        let title = R.string.localizable.commonErrorGeneralTitle(preferredLanguages: locale?.rLanguages)
        let closeAction = R.string.localizable.commonClose(preferredLanguages: locale?.rLanguages)

        present(message: message, title: title, closeAction: closeAction, from: view)
    }

    func presentControllerIsAlreadyUsed(from view: ControllerBackedProtocol?, locale: Locale?) {
        let message = R.string.localizable.stakingAccountIsUsedAsController(preferredLanguages: locale?.rLanguages)
        let title = R.string.localizable.commonErrorGeneralTitle(preferredLanguages: locale?.rLanguages)
        let closeAction = R.string.localizable.commonClose(preferredLanguages: locale?.rLanguages)

        present(message: message, title: title, closeAction: closeAction, from: view)
    }

    func presentDeselectValidatorsWarning(
        from view: ControllerBackedProtocol,
        action: @escaping () -> Void,
        locale: Locale?
    ) {
        let title = R.string.localizable
            .commonConfirmationTitle(preferredLanguages: locale?.rLanguages)
        let message = R.string.localizable
            .stakingCustomDeselectWarning(preferredLanguages: locale?.rLanguages)

        presentWarning(
            for: title,
            message: message,
            action: action,
            view: view,
            locale: locale
        )
    }

    func presentMaxNumberOfNominatorsReached(from view: ControllerBackedProtocol?, locale: Locale?) {
        let message = R.string.localizable.stakingMaxNominatorsReachedMessage(
            preferredLanguages: locale?.rLanguages
        )

        let title = R.string.localizable.stakingMaxNominatorsReachedTitle(
            preferredLanguages: locale?.rLanguages
        )
        let closeAction = R.string.localizable.commonClose(preferredLanguages: locale?.rLanguages)

        present(message: message, title: title, closeAction: closeAction, from: view)
    }

    func presentMissingMinNominatorBond(from view: ControllerBackedProtocol?, locale: Locale?) {
        let message = R.string.localizable.minStakingCalculatingText(
            preferredLanguages: locale?.rLanguages
        )

        let title = R.string.localizable.stakingMaxNominatorsReachedTitle(
            preferredLanguages: locale?.rLanguages
        )
        let closeAction = R.string.localizable.commonClose(preferredLanguages: locale?.rLanguages)

        present(message: message, title: title, closeAction: closeAction, from: view)
    }

    func presentMissingPoolName(from view: ControllerBackedProtocol?, locale: Locale?) {
        let title = R.string.localizable.stakingPoolCreateMissingNameTitle(
            preferredLanguages: locale?.rLanguages
        )
        let message = R.string.localizable.stakingPoolCreateMissingNameDescription(
            preferredLanguages: locale?.rLanguages
        )

        let closeAction = R.string.localizable.commonClose(preferredLanguages: locale?.rLanguages)

        present(message: message, title: title, closeAction: closeAction, from: view)
    }

    func presentPoolRootUnbondingTooHigh(
        minimalBond: String,
        from view: ControllerBackedProtocol,
        locale: Locale?
    ) {
        let title = R.string.localizable.poolRootUnbondTooHighTitle(
            preferredLanguages: locale?.rLanguages
        )
        let message = R.string.localizable.poolRootUnbondTooHighText(
            minimalBond,
            preferredLanguages: locale?.rLanguages
        )
        // The alert used to link polkadotjs.plus over cleartext HTTP; that domain no
        // longer resolves and anyone could register it, so the link was removed.
        let closeAction = R.string.localizable.commonClose(preferredLanguages: locale?.rLanguages)

        present(message: message, title: title, closeAction: closeAction, from: view)
    }

    func presentMaximumPoolsCountReached(from view: ControllerBackedProtocol?, locale: Locale?) {
        let title = R.string.localizable.poolsLimitHasReachedErrorTitle(
            preferredLanguages: locale?.rLanguages
        )
        let message = R.string.localizable.poolsLimitHasReachedErrorMessage(
            preferredLanguages: locale?.rLanguages
        )

        let closeAction = R.string.localizable.commonClose(preferredLanguages: locale?.rLanguages)

        present(message: message, title: title, closeAction: closeAction, from: view)
    }
}

/// A staking screen left without any enabled network that offers staking to the wallet closes, with the
/// screens and flows it opened, and says why from whatever is on top then.
protocol MissingStakingNetworkPresentable {
    func presentMissingStakingNetwork(from view: ControllerBackedProtocol?, locale: Locale?)
    /// The screen moved on from a network it had to leave (withdrawn by the catalog, say) to another one: it
    /// stays, and the screens and flows it opened for the network it left close, with a word on why.
    func presentLeftStakingNetwork(from view: ControllerBackedProtocol?, locale: Locale?)
}

/// Which staking screen presented which modal flow, so that a screen closed for a missing network takes the
/// flows it opened with it, and nothing else. Main thread only.
enum StakingModalFlows {
    private static let owners = NSMapTable<UIViewController, UIViewController>.weakToWeakObjects()

    /// Presents `flow` from `owner`, the staking screen that opens it.
    static func present(_ flow: UIViewController, from owner: UIViewController?, animated: Bool = true) {
        guard let owner else {
            return
        }

        owners.setObject(owner, forKey: flow)
        owner.present(flow, animated: animated)
    }

    /// The lowest flow presented above `base` that one of `screens`, or a controller inside one of them (a
    /// page of the analytics screen, say), opened. What is presented above it was opened from within it.
    static func lowestFlow(openedByAnyOf screens: [UIViewController], above base: UIViewController) -> UIViewController? {
        var presented = base.presentedViewController

        while let flow = presented {
            if let owner = owners.object(forKey: flow), screens.contains(where: { owner.isWithin($0) }) {
                return flow
            }

            presented = flow.presentedViewController
        }

        return nil
    }
}

private extension UIViewController {
    func isWithin(_ screen: UIViewController) -> Bool {
        var controller: UIViewController? = self

        while let candidate = controller {
            if candidate === screen {
                return true
            }

            controller = candidate.parent
        }

        return false
    }
}

extension MissingStakingNetworkPresentable {
    func presentMissingStakingNetwork(from view: ControllerBackedProtocol?, locale: Locale?) {
        guard
            let controller = view?.controller,
            let navigationController = controller.navigationController,
            let index = navigationController.viewControllers.firstIndex(of: controller),
            index > 0
        else {
            return
        }

        close(screenAt: index, keepingIt: false, in: navigationController, locale: locale)
    }

    func presentLeftStakingNetwork(from view: ControllerBackedProtocol?, locale: Locale?) {
        guard
            let controller = view?.controller,
            let navigationController = controller.navigationController,
            let index = navigationController.viewControllers.firstIndex(of: controller)
        else {
            return
        }

        close(screenAt: index, keepingIt: true, in: navigationController, locale: locale)
    }

    /// Closes the staking screen at `index`, or keeping it only what it opened: the screens above it up to
    /// another staking screen, and the flows these presented. Then says why, unless a kept screen had
    /// nothing open.
    private func close(
        screenAt index: Int,
        keepingIt: Bool,
        in navigationController: UINavigationController,
        locale: Locale?
    ) {
        // Closed first, so the screens go however the message is dismissed. Another staking screen above, and
        // what that one opened, stay.
        let stack = navigationController.viewControllers
        let end = stack[(index + 1)...].firstIndex { $0 is StakingMainViewProtocol || $0 is StakingPoolMainViewInput }
            ?? stack.endIndex
        // So do the flows the closed screens presented (a bonding flow, say), with what was opened from within
        // them. Flows they did not open stay.
        let flow = StakingModalFlows.lowestFlow(openedByAnyOf: Array(stack[index ..< end]), above: navigationController)
        let start = keepingIt ? index + 1 : index

        guard start < end || flow != nil else {
            return
        }

        // Animated only where it is seen: on screen, with nothing presented over it.
        let isSeen = navigationController.viewIfLoaded?.window != nil && navigationController.presentedViewController == nil
        navigationController.setViewControllers(
            Array(stack[..<start] + stack[end...]),
            animated: isSeen && end == stack.endIndex
        )

        let viewModel = SheetAlertPresentableViewModel(
            title: R.string.localizable.networkIssueNetworkUnavailible(preferredLanguages: locale?.rLanguages),
            message: R.string.localizable.networkIssueUnavailable(preferredLanguages: locale?.rLanguages),
            actions: [],
            closeAction: R.string.localizable.commonClose(preferredLanguages: locale?.rLanguages)
        )

        let sheetController = SheetAletViewController(viewModel: viewModel)
        sheetController.modalPresentationStyle = .custom
        sheetController.modalTransitioningFactory = ModalSheetBlurPresentationFactory(configuration: .fearlessBlur)

        guard let flow else {
            presentWhenSettled(sheetController, over: navigationController)
            return
        }

        dismissWhenSettled(flow) {
            self.presentWhenSettled(sheetController, over: navigationController)
        }
    }

    /// Presents over the topmost presented controller (a flow another screen opened, say), after any
    /// transition still running: the pop above, or a picker that is being dismissed. Every try first checks
    /// that the navigation stack is on screen: in a tab out of sight there is nobody to tell, and the hub
    /// explains when staking is opened again.
    private func presentWhenSettled(_ sheetController: UIViewController, over base: UIViewController) {
        guard base.viewIfLoaded?.window != nil else {
            return
        }

        var top = base
        while let presented = top.presentedViewController, !presented.isBeingDismissed {
            top = presented
        }

        guard let coordinator = top.transitionCoordinator else {
            top.present(sheetController, animated: true)
            return
        }

        coordinator.animate(alongsideTransition: nil) { _ in
            // On the next turn of the main queue, once the transition has finished for good.
            DispatchQueue.main.async {
                self.presentWhenSettled(sheetController, over: base)
            }
        }
    }

    /// Dismisses `flow` and what was presented from it, after any transition still running; `completion`
    /// runs once it is gone. Only `flow` is ever asked to go: dismissing from a controller that presents
    /// nothing would dismiss that controller itself.
    private func dismissWhenSettled(_ flow: UIViewController, completion: @escaping () -> Void) {
        guard let presenting = flow.presentingViewController, presenting.presentedViewController === flow else {
            completion()
            return
        }

        if let coordinator = presenting.transitionCoordinator ?? flow.transitionCoordinator {
            coordinator.animate(alongsideTransition: nil) { _ in
                DispatchQueue.main.async {
                    self.dismissWhenSettled(flow, completion: completion)
                }
            }
            return
        }

        presenting.dismiss(animated: flow.viewIfLoaded?.window != nil, completion: completion)
    }
}
