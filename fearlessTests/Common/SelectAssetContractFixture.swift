import BigInt
import SoraFoundation
import SSFModels
import UIKit
import XCTest
@testable import fearless

@MainActor
final class SelectAssetContractFixture {
    let wallet = AccountGenerator.generateMetaAccount()
    let view = SelectAssetContractView()
    let router = SelectAssetContractRouter()
    let interactor = SelectAssetContractInteractor()
    let output = SelectAssetContractOutput()
    let presenter: SelectAssetPresenter

    init(factory: SelectAssetViewModelFactoryProtocol? = nil, selected: String? = nil, context: Int? = 17) throws {
        presenter = SelectAssetPresenter(
            viewModelFactory: factory ?? SelectAssetViewModelFactory(
                assetBalanceFormatterFactory: AssetBalanceFormatterFactory()
            ), wallet: wallet, selectedAssetId: selected, searchTextsViewModel: nil,
            interactor: interactor, router: router, output: output,
            localizationManager: try XCTUnwrap(LocalizationManager(localization: "en")), contextTag: context
        )
        presenter.didLoad(view: view)
    }

    static func asset(_ symbol: String = "TOK", chain: String = "Alpha", id: String = "0") -> ChainAsset {
        SendPresenterFixture.chainAsset(chainId: chain, symbol: symbol, precision: 2, assetId: id)
    }

    func load(_ assets: [ChainAsset], test: XCTestCase) async {
        let reload = XCTestExpectation(description: "Asset rows published")
        var fulfilled = false
        view.onReload = { [weak self] in
            guard let self, !fulfilled, presenter.numberOfItems == assets.count else { return }
            let rows = (0 ..< presenter.numberOfItems).compactMap {
                self.presenter.item(at: $0) as? SelectAssetCellViewModel
            }
            guard rows.map(\.symbol).sorted() == assets.map { $0.asset.symbolUppercased }.sorted(),
                  assets.isEmpty || rows.contains(where: { $0.balanceDecimal == 100 }) else { return }
            fulfilled = true
            reload.fulfill()
        }
        presenter.didReceiveChainAssets(result: .success(assets))
        if let first = assets.first {
            presenter.didReceiveAccountInfo(result: .success(AccountInfo(ethBalance: 10000)), for: first)
        }
        await test.fulfillment(of: [reload], timeout: 2)
        view.onReload = nil
    }

    func symbols() -> [String] {
        (0 ..< presenter.numberOfItems).compactMap { (presenter.item(at: $0) as? SelectAssetCellViewModel)?.symbol }
    }
}

final class SelectAssetContractView: UIViewController, SelectAssetViewInput {
    var reloads = 0
    var bindings: [TextSearchViewModel?] = []
    var onReload: (() -> Void)?
    func didReload() { reloads += 1; onReload?() }
    func bind(viewModel: TextSearchViewModel?) { bindings.append(viewModel) }
}

final class SelectAssetContractRouter: SelectAssetRouterInput {
    var dismissals = 0
    var errors: [Error] = []
    func dismiss(view _: ControllerBackedProtocol?) { dismissals += 1 }
    func present(viewModel _: SheetAlertPresentableViewModel, from _: ControllerBackedProtocol?) {}
    func present(error: Error, from _: ControllerBackedProtocol?, locale _: Locale?) -> Bool {
        errors.append(error); return true
    }
}

final class SelectAssetContractInteractor: SelectAssetInteractorInput {
    weak var output: SelectAssetInteractorOutput?
    var setups = 0
    var updates: [[ChainAsset]] = []
    func setup(with output: SelectAssetInteractorOutput) { setups += 1; self.output = output }
    func update(with chainAssets: [ChainAsset]) { updates.append(chainAssets) }
}

final class SelectAssetContractOutput: SelectAssetModuleOutput {
    var selections: [(ChainAsset?, Int?)] = []
    func assetSelection(didCompleteWith chainAsset: ChainAsset?, contextTag: Int?) {
        selections.append((chainAsset, contextTag))
    }
}
