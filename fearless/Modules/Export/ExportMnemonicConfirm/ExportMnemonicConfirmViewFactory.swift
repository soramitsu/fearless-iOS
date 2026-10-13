import Foundation
import IrohaCrypto
import SoraFoundation

final class ExportMnemonicConfirmViewFactory: ExportMnemonicConfirmViewFactoryProtocol {
    static func createViewForMnemonic(
        _ mnemonic: IRMnemonicProtocol,
        wallet: MetaAccountModel
    ) -> AccountConfirmViewProtocol? {
        let view = AccountConfirmViewController(nib: R.nib.accountConfirmViewController)
        view.nextButtonTitle = LocalizableResource { locale in
            R.string.localizable.commonConfirm(preferredLanguages: locale.rLanguages)
        }

        let localizationManager = LocalizationManager.shared
        let interactor = ExportMnemonicConfirmInteractor(
            mnemonic: mnemonic,
            settings: SelectedWalletSettings.shared,
            wallet: wallet,
            eventCenter: EventCenter.shared,
            // Phrase confirmation currently has no verified account/derivation coverage proof.
            // It must not turn a single or incomplete phrase export into a whole-wallet backup.
            recordsWholeWalletBackup: false
        )
        let wireframe = ExportMnemonicConfirmWireframe(localizationManager: localizationManager)

        let presenter = AccountConfirmPresenter(
            interactor: interactor,
            wireframe: wireframe,
            localizationManager: localizationManager
        )

        view.presenter = presenter
        presenter.view = view
        interactor.presenter = presenter

        view.localizationManager = localizationManager

        return view
    }
}
