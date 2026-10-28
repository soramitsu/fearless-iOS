import BigInt
import SoraFoundation
import SSFModels
import UIKit
@testable import fearless

final class CrowdloanConfirmRouterProbe: CrowdloanContributionConfirmWireframeProtocol {
    var completions = 0
    var errors: [Error] = []
    var fallbackErrors = 0
    var handlesErrors = false
    var alerts: [SheetAlertPresentableViewModel] = []
    var accounts: [(address: String, chain: String)] = []
    var validationErrors: [String] = []
    var depositWarnings: [() -> Void] = []
    func complete(on _: CrowdloanContributionConfirmViewProtocol?) { completions += 1 }
    func present(error: Error, from _: ControllerBackedProtocol?, locale _: Locale?) -> Bool {
        errors.append(error); return handlesErrors
    }

    func present(viewModel: SheetAlertPresentableViewModel, from _: ControllerBackedProtocol?) {
        alerts.append(viewModel)
    }

    func presentAccountOptions(
        from _: ControllerBackedProtocol,
        address: String,
        chain: ChainModel,
        locale _: Locale,
        exportClosure _: (() -> Void)?
    ) {
        accounts.append((address, chain.chainId))
    }

    func presentExtrinsicFailed(from _: ControllerBackedProtocol, locale _: Locale?) { fallbackErrors += 1 }
    func presentFeeNotReceived(from _: ControllerBackedProtocol, locale _: Locale?) { validationErrors.append("fee") }
    func presentAmountTooHigh(from _: ControllerBackedProtocol, locale _: Locale?) { validationErrors.append("balance")
    }

    func presentMinimalBalanceContributionError(_: String, from _: ControllerBackedProtocol, locale _: Locale?) {
        validationErrors.append("minimum")
    }

    func presentCapReachedError(from _: ControllerBackedProtocol, locale _: Locale?) { validationErrors.append("cap") }
    func presentAmountExceedsCapError(_: String, from _: ControllerBackedProtocol, locale _: Locale?) {
        validationErrors.append("cap")
    }

    func presentCrowdloanEnded(from _: ControllerBackedProtocol, locale _: Locale?) { validationErrors.append("ended") }
    func presentCrowdloanPrivateNotSupported(from _: ControllerBackedProtocol, locale _: Locale?) {
        validationErrors.append("private")
    }

    func presentExistentialDepositError(
        existentianDepositValue _: String,
        from _: ControllerBackedProtocol,
        locale _: Locale?
    ) {
        validationErrors.append("deposit")
    }

    func presentExistentialDepositWarning(
        existentianDepositValue _: String,
        from _: ControllerBackedProtocol,
        action: @escaping () -> Void,
        locale _: Locale?
    ) {
        depositWarnings.append(action)
    }
}

final class CrowdloanConfirmValidatorProbe: CrowdloanDataValidatorFactoryProtocol {
    let real: CrowdloanDataValidatingFactory
    var holdsValidation = false
    var delegates: [DataValidatingDelegate] = []
    var view: (ControllerBackedProtocol & Localizable)? { real.view }
    var basePresentable: BaseErrorPresentable { real.basePresentable }
    init(router: CrowdloanConfirmRouterProbe, assetInfo: AssetBalanceDisplayInfo) {
        real = CrowdloanDataValidatingFactory(presentable: router, assetInfo: assetInfo)
    }

    func crowdloanIsNotPrivate(crowdloan: Crowdloan?, locale: Locale) -> DataValidating {
        guard holdsValidation else { return real.crowdloanIsNotPrivate(crowdloan: crowdloan, locale: locale) }
        return WarningConditionViolation(
            onWarning: { [weak self] in self?.delegates.append($0) },
            preservesCondition: { false }
        )
    }

    func contributesAtLeastMinContribution(
        contribution: BigUInt?,
        minimumBalance: BigUInt?,
        locale: Locale
    ) -> DataValidating {
        real.contributesAtLeastMinContribution(
            contribution: contribution,
            minimumBalance: minimumBalance,
            locale: locale
        )
    }

    func capNotExceeding(contribution: BigUInt?, raised: BigUInt?, cap: BigUInt?, locale: Locale) -> DataValidating {
        real.capNotExceeding(contribution: contribution, raised: raised, cap: cap, locale: locale)
    }

    func crowdloanIsNotCompleted(
        crowdloan: Crowdloan?,
        metadata: CrowdloanMetadata?,
        displayInfo: CrowdloanDisplayInfo?,
        locale: Locale
    ) -> DataValidating {
        real.crowdloanIsNotCompleted(crowdloan: crowdloan, metadata: metadata, displayInfo: displayInfo, locale: locale)
    }
}
