import SSFModels
import UIKit
@testable import fearless

final class ReceiveRequestViewProbe: ReceiveAndRequestAssetViewInput {
    func didStartQRGeneration() {}

    let presentationController = ReceiveRequestControllerProbe()
    var controller: UIViewController {
        presentationController
    }

    var isSetup: Bool {
        true
    }

    var models: [ReceiveAssetViewModel] = []
    var images: [UIImage] = []
    var balances: [AssetBalanceViewModelProtocol?] = []
    var inputs: [IAmountInputViewModel?] = []
    var onImage: (() -> Void)?
    func didReceive(viewModel: ReceiveAssetViewModel) {
        models.append(viewModel)
    }

    func didReceive(image: UIImage) {
        images.append(image); onImage?()
    }

    func didReceive(assetBalanceViewModel: AssetBalanceViewModelProtocol?) {
        balances.append(assetBalanceViewModel)
    }

    func didReceive(amountInputViewModel: IAmountInputViewModel?) {
        inputs.append(amountInputViewModel)
    }
}

final class ReceiveRequestInteractorProbe: ReceiveAndRequestAssetInteractorInput {
    weak var output: ReceiveAndRequestAssetInteractorOutput?
    var setups = 0
    func setup(with output: ReceiveAndRequestAssetInteractorOutput) {
        setups += 1; self.output = output
    }
}

final class ReceiveRequestShareProbe: AccountShareFactoryProtocol {
    struct Request {
        let address: String; let image: UIImage; let symbol: String; let network: String; let locale: Locale
    }

    var requests: [Request] = []
    let sources: [Any] = ["reviewed-share-source"]
    func createSources(
        accountAddress: String,
        qrImage: UIImage,
        assetSymbol: String,
        chainName: String,
        locale: Locale
    ) -> [Any] {
        requests
            .append(Request(
                address: accountAddress,
                image: qrImage,
                symbol: assetSymbol,
                network: chainName,
                locale: locale
            ))
        return sources
    }
}

final class ReceiveRequestRouterProbe: ReceiveAndRequestAssetRouterInput {
    struct Selection { let wallet: MetaAccountModel; let selected: String?; let assets: [ChainAsset]? }
    var selections: [Selection] = []
    var options: [(String, ChainModel)] = []
    var shared: [[Any]] = []
    var dismissals = 0
    var errors: [Error] = []
    var onError: (() -> Void)?
    func showSelectAsset(
        from _: ControllerBackedProtocol?,
        wallet: MetaAccountModel,
        selectedAssetId: AssetModel.Id?,
        chainAssets: [ChainAsset]?,
        output _: SelectAssetModuleOutput
    ) {
        selections.append(Selection(wallet: wallet, selected: selectedAssetId, assets: chainAssets))
    }

    func dismiss(view _: ControllerBackedProtocol?) {
        dismissals += 1
    }

    func share(sources: [Any], from _: ControllerBackedProtocol?, with _: SharingCompletionHandler?) {
        shared.append(sources)
    }

    func presentAccountOptions(
        from _: ControllerBackedProtocol,
        address: String,
        chain: ChainModel,
        locale _: Locale,
        exportClosure _: (() -> Void)?
    ) {
        options.append((address, chain))
    }

    func present(viewModel _: SheetAlertPresentableViewModel, from _: ControllerBackedProtocol?) {}
    func present(error: Error, from _: ControllerBackedProtocol?, locale _: Locale?) -> Bool {
        errors.append(error); onError?(); return true
    }
}

final class ReceiveRequestControllerProbe: UIViewController {
    private(set) var presentations: [UIViewController] = []
    override func present(
        _ viewControllerToPresent: UIViewController, animated _: Bool, completion: (() -> Void)? = nil
    ) {
        presentations.append(viewControllerToPresent)
        completion?()
    }
}
