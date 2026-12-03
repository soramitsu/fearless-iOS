import BigInt
import SoraFoundation
import SSFModels
import UIKit
import XCTest
@testable import fearless

@MainActor
final class PoolCreateConfirmContractFixture {
    let authorizer = CovDSubmissionAuthorizerStub()
    let input = PoolCreateConfirmContractInput()
    let router = PoolCreateConfirmContractRouter()
    let view = PoolCreateConfirmContractView()
    let factory: PoolCreateConfirmContractFactory
    let presenter: StakingPoolCreateConfirmPresenter

    init(createData: StakingPoolCreateData, funding: fearless.MetaAccountModel) throws {
        factory = PoolCreateConfirmContractFactory(chainAsset: createData.chainAsset)
        presenter = try StakingPoolCreateConfirmPresenter(
            interactor: input, router: router,
            localizationManager: XCTUnwrap(LocalizationManager(localization: "en")),
            viewModelFactory: factory, createData: createData,
            balanceViewModelFactory: BalanceViewModelFactory(
                targetAssetInfo: createData.chainAsset.assetDisplayInfo, selectedMetaAccount: funding
            ), logger: HistoryInteractorLogger(), submissionAuthorizer: authorizer
        )
        presenter.didLoad(view: view)
    }

    func member(poolId: UInt32 = 18) throws -> StakingPoolMember {
        let object: [String: Any] = ["poolId": String(poolId), "points": "1000", "unbondingEras": []]
        return try JSONDecoder()
            .decode(StakingPoolMember.self, from: JSONSerialization.data(withJSONObject: object))
    }
}

final class PoolCreateConfirmContractInput: StakingPoolCreateConfirmInteractorInput {
    weak var output: StakingPoolCreateConfirmInteractorOutput?
    var estimates = 0
    var submissions = 0
    func setup(with output: StakingPoolCreateConfirmInteractorOutput) {
        self.output = output
    }

    func estimateFee() {
        estimates += 1
    }

    func submit() {
        submissions += 1
    }
}

final class PoolCreateConfirmContractView: UIViewController, StakingPoolCreateConfirmViewInput {
    var models: [StakingPoolCreateConfirmViewModel] = []
    var fees: [BalanceViewModelProtocol?] = []
    var starts = 0
    var stops = 0
    func didReceive(feeViewModel: BalanceViewModelProtocol?) {
        fees.append(feeViewModel)
    }

    func didReceive(confirmViewModel: StakingPoolCreateConfirmViewModel) {
        models.append(confirmViewModel)
    }

    func didStartLoading() {
        starts += 1
    }

    func didStopLoading() {
        stops += 1
    }
}

final class PoolCreateConfirmContractFactory: StakingPoolCreateConfirmViewModelFactoryProtocol {
    let real: StakingPoolCreateConfirmViewModelFactory
    var inputs: [CreatePoolConfirmData] = []
    init(chainAsset: ChainAsset) {
        real = StakingPoolCreateConfirmViewModelFactory(
            chainAsset: chainAsset, assetBalanceFormatterFactory: AssetBalanceFormatterFactory()
        )
    }

    func buildViewModel(data: CreatePoolConfirmData, locale: Locale) -> StakingPoolCreateConfirmViewModel {
        inputs.append(data)
        return real.buildViewModel(data: data, locale: locale)
    }
}

final class PoolCreateConfirmContractRouter: StakingPoolCreateConfirmRouterInput {
    var completions: [(String, (() -> Void)?)] = []
    var completionObserver: (() -> Void)?
    struct Route {
        let poolId: UInt32
        let state: InitiatedBonding
        let wallet: fearless.MetaAccountModel
    }

    var routes: [Route] = []
    var errors: [Error] = []
    var dismissals = 0
    func finish(view _: ControllerBackedProtocol?) {}
    func complete(
        on _: ControllerBackedProtocol?, chainAsset _: ChainAsset, extrinsicHash: String, text _: String,
        closure: (() -> Void)?
    ) {
        completions.append((extrinsicHash, closure))
        completionObserver?()
    }

    func proceedToSelectValidatorsStart(
        from _: ControllerBackedProtocol?, poolId: UInt32, state: InitiatedBonding,
        chainAsset _: ChainAsset, wallet: fearless.MetaAccountModel
    ) {
        routes.append(Route(poolId: poolId, state: state, wallet: wallet))
    }

    func present(error: Error, from _: ControllerBackedProtocol?, locale _: Locale?) -> Bool {
        errors.append(error)
        return true
    }

    func dismiss(view _: ControllerBackedProtocol?) {
        dismissals += 1
    }
}
