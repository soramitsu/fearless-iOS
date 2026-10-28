import Foundation
import SoraFoundation
import BigInt

protocol CrowdloanContributionConfirmViewProtocol: ControllerBackedProtocol, Localizable, LoadableViewProtocol {
    func didReceiveAsset(viewModel: AssetBalanceViewModelProtocol)
    func didReceiveFee(viewModel: BalanceViewModelProtocol?)
    func didReceiveCrowdloan(viewModel: CrowdloanContributeConfirmViewModel)
    func didReceiveEstimatedReward(viewModel: String?)
    func didReceiveBonus(viewModel: String?)
}

protocol CrowdloanContributionConfirmPresenterProtocol: AnyObject {
    func setup()
    func confirm()
    func presentAccountOptions()
}

protocol CrowdloanContributionConfirmInteractorInputProtocol: CrowdloanContributionInteractorInputProtocol {
    func estimateFee(for contribution: BigUInt)
    func submit(contribution: BigUInt, requestId: UUID)
}

protocol CrowdloanContributionConfirmInteractorOutputProtocol: CrowdloanContributionInteractorOutputProtocol {
    func didSubmitContribution(result: Result<String, Error>, requestId: UUID)
    func didReceiveDisplayAddress(result: Result<DisplayAddress, Error>)
}

protocol CrowdloanContributionConfirmWireframeProtocol: SheetAlertPresentable, ErrorPresentable,
    CrowdloanErrorPresentable, AddressOptionsPresentable {
    func complete(on view: CrowdloanContributionConfirmViewProtocol?)
}
