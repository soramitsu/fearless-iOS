import Foundation
import SoraFoundation
import SSFModels

extension ChainAccountPresenter: ChainAccountPresenterProtocol {
    func didPullToRefresh() {
        interactor.updateData()
    }

    func addressDidCopied() {
        wireframe.presentStatus(
            with: AddressCopiedEvent(locale: selectedLocale),
            animated: true
        )
    }

    func setup() {
        interactor.setup()
        provideViewModel()
    }

    func didTapBackButton() {
        wireframe.close(view: view)
    }

    func didTapSendButton() {
        guard !UniversalWalletChainAccountSupport.chainId(
            chainAsset.chain.chainId,
            matches: UniversalWalletRegistry.taira.chainId
        ), !UniversalWalletChainAccountSupport.chainId(
            chainAsset.chain.chainId,
            matches: UniversalWalletRegistry.nexus.chainId
        ) else {
            return
        }

        wireframe.presentSendFlow(
            from: view,
            chainAsset: chainAsset,
            wallet: wallet
        )
    }

    func didTapReceiveButton() {
        wireframe.presentReceiveFlow(
            from: view,
            asset: chainAsset.asset,
            chain: chainAsset.chain,
            wallet: wallet
        )
    }

    func didTapBuyButton() {
        wireframe.presentBuyFlow(
            from: view,
            items: getPurchaseActions(),
            delegate: self
        )
    }

    func didTapCrossChainButton() {
        wireframe.presentCrossChainFlow(
            from: view,
            chainAsset: chainAsset,
            wallet: wallet
        )
    }

    func didTapOptionsButton() {
        guard let address = wallet.fetch(for: chainAsset.chain.accountRequest())?.toAddress() else {
            return
        }
        interactor.getAvailableExportOptions(for: address)
    }

    func didTapSelectNetwork() {
        let selectedChainId: ChainModel.Id? = mode == .simple ? nil : chainAsset.chain.chainId
        wireframe.showSelectNetwork(
            from: view,
            wallet: wallet,
            selectedChainId: selectedChainId,
            chainModels: interactor.availableChainAssets.map(\.chain).withoutDuplicates(),
            delegate: self
        )
    }

    func didTapPolkaswapButton() {
        wireframe.showPolkaswap(
            from: view,
            chainAsset: chainAsset,
            wallet: wallet
        )
    }

    func didTapLockedInfoButton() {
        wireframe.presentLockedInfo(
            from: view,
            chainAsset: chainAsset,
            wallet: wallet
        )
    }
}

extension ChainAccountPresenter {
    static func baseActions(for chain: ChainModel) -> [ChainAction] {
        if UniversalWalletChainAccountSupport.isUniversalWalletChain(chain.chainId) {
            return []
        }

        var actions: [ChainAction] = [.export]
        if !chain.isEthereum {
            actions.append(.switchNode)
        }
        actions.append(.replace)
        return actions
    }
}

extension ChainAccountPresenter: Localizable {
    func applyLocalization() {
        provideViewModel()
    }
}

extension ChainAccountPresenter: ModalPickerViewControllerDelegate {
    func modalPickerDidSelectModelAtIndex(_ index: Int, context _: AnyObject?) {
        wireframe.presentPurchaseWebView(from: view, action: getPurchaseActions()[index])
    }
}

extension ChainAccountPresenter: SelectNetworkDelegate {
    func chainSelection(
        view _: SelectNetworkViewInput,
        didCompleteWith chain: ChainModel?,
        contextTag _: Int?
    ) {
        guard let chain = chain else {
            return
        }

        switch mode {
        case .simple:
            let chainAsset = ChainAsset(chain: chain, asset: self.chainAsset.asset)
            wireframe.showDetails(from: view, chainAsset: chainAsset, wallet: wallet)
        case .extended:
            interactor.update(chain: chain)
        }
    }
}
