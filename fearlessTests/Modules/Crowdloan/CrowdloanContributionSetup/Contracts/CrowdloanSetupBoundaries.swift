import BigInt
import SoraFoundation
import SSFUtils
import UIKit
import XCTest
@testable import fearless

final class CrowdloanSetupView: UIViewController, CrowdloanContributionSetupViewProtocol {
    var assets: [AssetBalanceViewModelProtocol] = []
    var fees: [BalanceViewModelProtocol?] = []
    var inputs: [IAmountInputViewModel] = []
    var funds: [CrowdloanContributionSetupViewModel] = []
    var rewards: [String?] = []
    var bonuses: [String?] = []
    func didReceiveAsset(viewModel: AssetBalanceViewModelProtocol) { assets.append(viewModel) }
    func didReceiveFee(viewModel: BalanceViewModelProtocol?) { fees.append(viewModel) }
    func didReceiveInput(viewModel: IAmountInputViewModel) { inputs.append(viewModel) }
    func didReceiveCrowdloan(viewModel: CrowdloanContributionSetupViewModel) { funds.append(viewModel) }
    func didReceiveEstimatedReward(viewModel: String?) { rewards.append(viewModel) }
    func didReceiveBonus(viewModel: String?) { bonuses.append(viewModel) }
    func applyLocalization() {}
}

final class CrowdloanSetupInput: CrowdloanContributionSetupInteractorInputProtocol {
    struct Request {
        let amount: BigUInt
        let bonus: CrowdloanBonusServiceProtocol?
    }

    var setups = 0
    var fees: [Request] = []
    func setup() { setups += 1 }
    func estimateFee(for amount: BigUInt, bonusService: CrowdloanBonusServiceProtocol?) {
        fees.append(Request(amount: amount, bonus: bonusService))
    }
}

final class CrowdloanSetupRouter: CrowdloanContributionSetupWireframeProtocol {
    struct Route {
        let view: CrowdloanContributionSetupViewProtocol?
        let paraId: ParaId
        let amount: Decimal
        let bonus: CrowdloanBonusServiceProtocol?
    }

    struct BonusRoute {
        let info: CrowdloanDisplayInfo
        let amount: Decimal
        let existing: CrowdloanBonusServiceProtocol?
    }

    var routes: [Route] = []
    var bonusRoutes: [BonusRoute] = []
    weak var bonusDelegate: CustomCrowdloanDelegate?
    var urls: [URL] = []
    func showConfirmation(
        from view: CrowdloanContributionSetupViewProtocol?,
        paraId: ParaId,
        inputAmount: Decimal,
        bonusService: CrowdloanBonusServiceProtocol?
    ) {
        routes.append(Route(view: view, paraId: paraId, amount: inputAmount, bonus: bonusService))
    }

    func showAdditionalBonus(
        from _: CrowdloanContributionSetupViewProtocol?,
        for displayInfo: CrowdloanDisplayInfo,
        inputAmount: Decimal,
        delegate: CustomCrowdloanDelegate,
        existingService: CrowdloanBonusServiceProtocol?
    ) {
        bonusRoutes.append(BonusRoute(info: displayInfo, amount: inputAmount, existing: existingService))
        bonusDelegate = delegate
    }

    func showWeb(url: URL, from _: ControllerBackedProtocol, style _: WebPresentableStyle) { urls.append(url)
    }
}

final class CrowdloanSetupBonus: CrowdloanBonusServiceProtocol {
    let bonusRate: Decimal = 0.1
    let termsURL: URL? = nil
    let referralCode: String? = nil
    var amounts: [BigUInt?] = []
    var failure: Error?
    func save(referralCode _: String, completion _: @escaping (Result<Void, Error>) -> Void) {
        XCTFail("No referral persistence in setup contracts")
    }

    func applyOffchainBonusForContribution(
        amount _: BigUInt?,
        with _: @escaping (Result<Void, Error>) -> Void
    ) { XCTFail("No submission in setup contracts") }
    func applyOnchainBonusForContribution(
        amount: BigUInt?,
        using builder: ExtrinsicBuilderProtocol
    ) throws -> ExtrinsicBuilderProtocol {
        amounts.append(amount)
        if let failure { throw failure }
        return try builder.adding(call: RuntimeCall(moduleName: "contract", callName: "bonus"))
    }
}
