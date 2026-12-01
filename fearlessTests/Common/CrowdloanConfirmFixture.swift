import BigInt
import SoraFoundation
import SSFModels
import SSFUtils
import UIKit
import XCTest
@testable import fearless

@MainActor
final class CrowdloanConfirmFixture {
    let wallet = AccountGenerator.generateMetaAccount()
    let asset = SendPresenterFixture.chainAsset(chainId: "crowdloan", symbol: "DOT", precision: 2)
    let interactor = CrowdloanConfirmInteractorProbe()
    let router = CrowdloanConfirmRouterProbe()
    let view = CrowdloanConfirmViewProbe()
    let validator: CrowdloanConfirmValidatorProbe
    let presenter: CrowdloanContributionConfirmPresenter
    let amount: Decimal

    init(amount: Decimal = Decimal(string: "12.34") ?? 0, bonus: Decimal? = nil) throws {
        self.amount = amount
        let info = asset.asset.displayInfo(with: asset.chain.icon)
        validator = CrowdloanConfirmValidatorProbe(router: router, assetInfo: info)
        presenter = try CrowdloanContributionConfirmPresenter(
            interactor: interactor, wireframe: router,
            balanceViewModelFactory: BalanceViewModelFactory(targetAssetInfo: info, selectedMetaAccount: wallet),
            contributionViewModelFactory: CrowdloanContributionViewModelFactory(
                assetInfo: info, chainDateCalculator: ChainDateCalculator(), iconGenerator: UniversalIconGenerator()
            ), dataValidatingFactory: validator, inputAmount: amount, bonusRate: bonus, assetInfo: info,
            localizationManager: XCTUnwrap(LocalizationManager(localization: "en")),
            chainAsset: asset, selectedCurrency: wallet.selectedCurrency
        )
        validator.real.view = view
        presenter.view = view
    }

    func complete(result: Result<String, Error>) {
        presenter.didSubmitContribution(result: result, requestId: interactor.submissionIds.last ?? UUID())
    }

    func ready(balance: BigUInt = 10000, fee: BigUInt? = 100) throws {
        presenter.didReceiveMinimumBalance(result: .success(10))
        presenter.didReceiveMinimumContribution(result: .success(100))
        presenter.didReceiveAccountInfo(result: .success(AccountInfo(ethBalance: balance)))
        if let fee = fee {
            presenter.didReceiveFee(result: .success(RuntimeDispatchInfo(feeValue: fee)))
        }
        try presenter.didReceiveCrowdloan(result: .success(fund()))
        presenter.didReceiveBlockNumber(result: .success(100))
        presenter.didReceiveBlockDuration(result: .success(6000))
        presenter.didReceiveLeasingPeriod(result: .success(100))
        presenter.didReceiveLeasingOffset(result: .success(0))
        try presenter.didReceiveDisplayAddress(result: .success(address()))
    }

    func address(name: String = "Alice") throws -> DisplayAddress {
        try DisplayAddress(address: XCTUnwrap(UniversalWalletAccountAddressResolver.address(
            for: asset.chain, wallet: wallet
        )), username: name)
    }

    func fund(
        raised: UInt64 = 100,
        cap: UInt64 = 100_000,
        end: UInt32 = 200,
        verifier: Bool = false
    ) throws -> Crowdloan {
        let fields: [String: Any] = [
            "depositor": Data(repeating: 1, count: 32).base64EncodedString(),
            "deposit": "0", "raised": String(raised), "end": String(end), "cap": String(cap),
            "lastContribution": ["Never"], "firstPeriod": "2", "lastPeriod": "3", "trieIndex": "1"
        ]
        var fund = try JSONDecoder().decode(
            CrowdloanFunds.self, from: JSONSerialization.data(withJSONObject: fields)
        )
        if verifier {
            fund.verifier = .sr25519(Data(repeating: 2, count: 32))
        }
        return Crowdloan(paraId: 2000, fundInfo: fund)
    }

    func display(rate: Decimal? = 2, disabled: Bool? = nil) -> CrowdloanDisplayInfo {
        CrowdloanDisplayInfo(
            paraid: "2000", name: "Project", token: "PRJ", description: "Description",
            website: "https://example.invalid", icon: "https://example.invalid/icon.png", rewardRate: rate,
            endingBlock: nil, disabled: disabled, flow: nil
        )
    }
}

final class CrowdloanConfirmInteractorProbe: CrowdloanContributionConfirmInteractorInputProtocol {
    var setups = 0
    var fees: [BigUInt] = []
    var submissions: [BigUInt] = []
    var submissionIds: [UUID] = []
    func setup() {
        setups += 1
    }

    func estimateFee(for contribution: BigUInt) {
        fees.append(contribution)
    }

    func estimateFee(for amount: BigUInt, bonusService _: CrowdloanBonusServiceProtocol?) {
        fees.append(amount)
    }

    func submit(contribution: BigUInt, requestId: UUID) {
        submissions.append(contribution)
        submissionIds.append(requestId)
    }
}

final class CrowdloanConfirmViewProbe: UIViewController, CrowdloanContributionConfirmViewProtocol {
    var assets: [AssetBalanceViewModelProtocol] = []
    var fees: [BalanceViewModelProtocol?] = []
    var crowdloans: [CrowdloanContributeConfirmViewModel] = []
    var rewards: [String?] = []
    var bonuses: [String?] = []
    var starts = 0
    var stops = 0
    func didReceiveAsset(viewModel: AssetBalanceViewModelProtocol) {
        assets.append(viewModel)
    }

    func didReceiveFee(viewModel: BalanceViewModelProtocol?) {
        fees.append(viewModel)
    }

    func didReceiveCrowdloan(viewModel: CrowdloanContributeConfirmViewModel) {
        crowdloans.append(viewModel)
    }

    func didReceiveEstimatedReward(viewModel: String?) {
        rewards.append(viewModel)
    }

    func didReceiveBonus(viewModel: String?) {
        bonuses.append(viewModel)
    }

    func didStartLoading() {
        starts += 1
    }

    func didStopLoading() {
        stops += 1
    }

    func applyLocalization() {}
}
