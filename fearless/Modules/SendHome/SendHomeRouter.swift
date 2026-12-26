import SSFModels
import UIKit

protocol SendHomeRouterProtocol: AnyObject {
    func showSend(from host: UIViewController, wallet: MetaAccountModel, initialData: SendFlowInitialData)
    func showScanner(from host: UIViewController, output: ScanQRModuleOutput)
    func showReceivePicker(from host: UIViewController, wallet: MetaAccountModel, output: SelectAssetModuleOutput)
    func showReceive(from host: UIViewController, wallet: MetaAccountModel, chainAsset: ChainAsset)
    func showNetworkTransfers(from host: UIViewController, wallet: MetaAccountModel)
    func showMessage(_ message: String, from host: UIViewController, locale: Locale)
}

final class SendHomeRouter: SendHomeRouterProtocol {
    func showSend(from host: UIViewController, wallet: MetaAccountModel, initialData: SendFlowInitialData) {
        guard let controller = SendAssembly.configureModule(
            wallet: wallet, initialData: initialData
        )?.view.controller else { return }
        present(FearlessNavigationController(rootViewController: controller), from: host)
    }

    func showScanner(from host: UIViewController, output: ScanQRModuleOutput) {
        guard let controller = ScanQRAssembly.configureModule(moduleOutput: output)?.view.controller else { return }
        present(FearlessNavigationController(rootViewController: controller), from: host)
    }

    func showReceivePicker(from host: UIViewController, wallet: MetaAccountModel, output: SelectAssetModuleOutput) {
        guard let controller = SelectAssetAssembly.configureModule(
            wallet: wallet, selectedAssetId: nil, chainAssets: nil, searchTextsViewModel: .searchAssetPlaceholder,
            output: output
        )?.view.controller else { return }
        present(controller, from: host)
    }

    func showReceive(from host: UIViewController, wallet: MetaAccountModel, chainAsset: ChainAsset) {
        guard let controller = ReceiveAndRequestAssetAssembly.configureModule(
            wallet: wallet, chainAsset: chainAsset
        )?.view.controller else { return }
        present(controller, from: host)
    }

    func showNetworkTransfers(from host: UIViewController, wallet: MetaAccountModel) {
        host.navigationController?.pushViewController(CrossChainRootViewController(wallet: wallet), animated: true)
    }

    func showMessage(_ message: String, from host: UIViewController, locale: Locale) {
        let alert = UIAlertController(title: nil, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: PortfolioStrings.text("common.close", locale: locale), style: .default))
        present(alert, from: host)
    }

    /// Presents once a sheet that is still leaving (the scanner, the asset picker) has gone.
    private func present(_ controller: UIViewController, from host: UIViewController) {
        guard let presented = host.presentedViewController else {
            host.present(controller, animated: true)
            return
        }
        guard presented.isBeingDismissed else { return }
        guard let coordinator = presented.transitionCoordinator else {
            DispatchQueue.main.async { [weak host] in
                guard let host, host.presentedViewController == nil else { return }
                host.present(controller, animated: true)
            }
            return
        }
        coordinator.animate(alongsideTransition: nil) { [weak host] _ in
            host?.present(controller, animated: true)
        }
    }
}
