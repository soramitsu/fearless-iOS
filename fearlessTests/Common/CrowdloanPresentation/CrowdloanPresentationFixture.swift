import BigInt
import SoraFoundation
import SSFModels
import SSFUtils
import UIKit
import XCTest
@testable import fearless

@MainActor
final class CrowdloanPresentationFixture {
    let view = CrowdloanPresentationView()
    let interactor = CrowdloanPresentationInteractor()
    let router = CrowdloanPresentationRouter()
    let factory = CrowdloanPresentationFactory()
    let selector = CrowdloanPresentationSelector()
    let presenter: CrowdloanListPresenter
    let chain = SendPresenterFixture.chainAsset(chainId: "relay", symbol: "DOT", precision: 2).chain
    let wiki = URL(string: "https://wiki.invalid/crowdloans")!

    init() throws {
        presenter = try CrowdloanListPresenter(
            interactor: interactor,
            wireframe: router,
            viewModelFactory: factory,
            localizationManager: XCTUnwrap(LocalizationManager(localization: "en")),
            crowdloanWiki: wiki
        )
        presenter.view = view
    }

    func supplyMetadata(except omitted: String? = nil) {
        if omitted != "display" {
            presenter.didReceiveDisplayInfo(result: .success([:]))
        }
        if omitted != "block" {
            presenter.didReceiveBlockNumber(result: .success(100))
        }
        if omitted != "duration" {
            presenter.didReceiveBlockDuration(result: .success(6000))
        }
        if omitted != "period" {
            presenter.didReceiveLeasingPeriod(result: .success(100))
        }
        if omitted != "offset" {
            presenter.didReceiveLeasingOffset(result: .success(0))
        }
        if omitted != "contributions" {
            presenter.didReceiveContributions(result: .success([:]))
        }
        if omitted != "lease" {
            presenter.didReceiveLeaseInfo(result: .success([:]))
        }
    }

    func load(_ funds: [Crowdloan]? = nil) throws {
        presenter.didReceiveSelectedChain(result: .success(chain))
        supplyMetadata()
        try presenter.didReceiveCrowdloans(result: .success(funds ?? [Self.fund(1)]))
    }

    static func fund(_ id: UInt32, end: UInt32 = 200) throws -> Crowdloan {
        let fields: [String: Any] = ["depositor": Data(repeating: UInt8(id), count: 32).base64EncodedString(),
                                     "deposit": "0", "raised": "100", "end": String(end), "cap": "1000",
                                     "lastContribution": ["Never"], "firstPeriod": "1", "lastPeriod": "2", "trieIndex": String(id)]
        return try Crowdloan(paraId: id, fundInfo: JSONDecoder().decode(
            CrowdloanFunds.self,
            from: JSONSerialization.data(withJSONObject: fields)
        ))
    }

    func loaded() throws -> CrowdloansViewModel {
        guard case let .loaded(model)? = view.states.last else { throw CrowdloanPresentationError.notLoaded }
        return model
    }
}

enum CrowdloanPresentationError: Error { case unavailable, notLoaded }

final class CrowdloanPresentationFactory: CrowdloansViewModelFactoryProtocol {
    let production = CrowdloansViewModelFactory(amountFormatterFactory: AssetBalanceFormatterFactory(), iconGenerator: nil)
    var balances: [BigUInt?] = []
    var infos: [CrowdloansViewInfo] = []
    func createChainViewModel(from chain: ChainModel, asset: AssetModel, balance: BigUInt?, locale: Locale) -> CrowdloansChainViewModel {
        balances.append(balance)
        return production.createChainViewModel(from: chain, asset: asset, balance: balance, locale: locale)
    }

    func createViewModel(from crowdloans: [Crowdloan], viewInfo: CrowdloansViewInfo, chainAsset: ChainAssetDisplayInfo, locale: Locale) -> CrowdloansViewModel {
        infos.append(viewInfo)
        return production.createViewModel(from: crowdloans, viewInfo: viewInfo, chainAsset: chainAsset, locale: locale)
    }
}

final class CrowdloanPresentationView: CrowdloanListViewProtocol {
    let controller = UIViewController()
    var isSetup = true
    var states: [CrowdloanListState] = []
    var chains: [CrowdloansChainViewModel] = []
    var wikis: [LearnMoreViewModel] = []
    func didReceive(chainInfo: CrowdloansChainViewModel, wikiCrowdloan: LearnMoreViewModel) {
        chains.append(chainInfo); wikis.append(wikiCrowdloan)
    }

    func didReceive(listState: CrowdloanListState) {
        states.append(listState)
    }

    var lastState: String? {
        guard let state = states.last else { return nil }
        switch state { case .loading: return "loading"; case .loaded: return "loaded"; case .error: return "error"; case .empty: return "empty" }
    }
}

final class CrowdloanPresentationInteractor: CrowdloanListInteractorInputProtocol {
    var setups = 0; var refreshes = 0; var online = 0; var offline = 0
    var saved: [ChainModel] = []
    func setup() {
        setups += 1
    }

    func refresh() {
        refreshes += 1
    }

    func becomeOnline() {
        online += 1
    }

    func putOffline() {
        offline += 1
    }

    func saveSelected(chainModel: ChainModel) {
        saved.append(chainModel)
    }
}

final class CrowdloanPresentationRouter: CrowdloanListWireframeProtocol {
    var contributions: [ParaId] = []; var selected: [ChainModel.Id?] = []; var urls: [URL] = []
    weak var delegate: ChainSelectionDelegate?
    func presentContributionSetup(from _: CrowdloanListViewProtocol?, paraId: ParaId) {
        contributions.append(paraId)
    }

    func selectChain(from _: CrowdloanListViewProtocol?, delegate: ChainSelectionDelegate, selectedChainId: ChainModel.Id?) {
        self.delegate = delegate; selected.append(selectedChainId)
    }

    func showWeb(url: URL, from _: ControllerBackedProtocol, style _: WebPresentableStyle) {
        urls.append(url)
    }
}

final class CrowdloanPresentationSelector: ChainSelectionViewProtocol {
    let controller = UIViewController(); var isSetup = true
    func didReload() {}
    func bind(viewModel _: TextSearchViewModel?) {}
}
