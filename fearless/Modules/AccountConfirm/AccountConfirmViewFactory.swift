import Foundation
import SoraKeystore
import SoraFoundation
import IrohaCrypto
import RobinHood

final class AccountConfirmViewFactory: AccountConfirmViewFactoryProtocol {
    static func createViewForOnboarding(
        flow: AccountConfirmFlow
    ) -> AccountConfirmViewProtocol? {
        guard let interactor = createAccountConfirmInteractor(
            flow: flow
        ) else {
            return nil
        }

        let wireframe = AccountConfirmWireframe()
        if case .wallet = flow {
            return createView(for: interactor, wireframe: wireframe, proceedToFileBackup: { [weak interactor] view in
                guard let wallet = interactor?.savedWallet else { return }
                wireframe.showPin(from: view, backupWallet: wallet)
            })
        }
        return createView(for: interactor, wireframe: wireframe)
    }

    static func createViewForAdding(
        flow: AccountConfirmFlow
    ) -> AccountConfirmViewProtocol? {
        guard let interactor = createAddAccountConfirmInteractor(
            flow: flow
        ) else {
            return nil
        }

        let wireframe = AddAccount.AccountConfirmWireframe()

        return createView(for: interactor, wireframe: wireframe)
    }

    static func createViewForSwitch(
        flow: AccountConfirmFlow
    ) -> AccountConfirmViewProtocol? {
        guard let interactor = createAddAccountConfirmInteractor(
            flow: flow
        ) else {
            return nil
        }

        let wireframe = SwitchAccount.AccountConfirmWireframe()
        return createView(for: interactor, wireframe: wireframe)
    }

    private static func createView(
        for interactor: BaseAccountConfirmInteractor,
        wireframe: AccountConfirmWireframeProtocol,
        proceedToFileBackup: ((AccountConfirmViewProtocol?) -> Void)? = nil
    ) -> AccountConfirmViewProtocol? {
        let localizationManager = LocalizationManager.shared

        let view = AccountConfirmViewController(nib: R.nib.accountConfirmViewController)
        view.skipButtonTitle = LocalizableResource { locale in
            R.string.localizable.confirmationSkipAction(preferredLanguages: locale.rLanguages)
        }

        view.localizationManager = localizationManager

        let presenter = AccountConfirmPresenter(
            interactor: interactor,
            wireframe: wireframe,
            localizationManager: localizationManager,
            proceedToFileBackup: proceedToFileBackup
        )
        if proceedToFileBackup != nil {
            view.useEncryptedBackup = { [weak presenter] in presenter?.useEncryptedBackup() }
        }

        view.presenter = presenter
        interactor.presenter = presenter

        return view
    }

    private static func createAccountConfirmInteractor(
        flow: AccountConfirmFlow
    ) -> AccountConfirmInteractor? {
        let keychain = Keychain()
        let settings = SelectedWalletSettings.shared

        let accountOperationFactory = MetaAccountOperationFactory(keystore: keychain)
        let accountRepositoryFactory = AccountRepositoryFactory(storageFacade: UserDataStorageFacade.shared)
        let accountRepository = accountRepositoryFactory.createMetaAccountRepository(for: nil, sortDescriptors: [])

        let interactor = AccountConfirmInteractor(
            flow: flow,
            accountOperationFactory: accountOperationFactory,
            accountRepository: accountRepository,
            settings: settings,
            operationManager: OperationManagerFacade.sharedManager,
            eventCenter: EventCenter.shared
        )

        return interactor
    }

    private static func createAddAccountConfirmInteractor(
        flow: AccountConfirmFlow
    ) -> BaseAccountConfirmInteractor? {
        let keychain = Keychain()

        let accountOperationFactory = MetaAccountOperationFactory(keystore: keychain)
        let accountRepositoryFactory = AccountRepositoryFactory(storageFacade: UserDataStorageFacade.shared)
        let accountRepository = accountRepositoryFactory.createMetaAccountRepository(for: nil, sortDescriptors: [])

        let interactor = AddAccount
            .AccountConfirmInteractor(
                flow: flow,
                accountOperationFactory: accountOperationFactory,
                accountRepository: accountRepository,
                operationManager: OperationManagerFacade.sharedManager,
                settings: SelectedWalletSettings.shared,
                eventCenter: EventCenter.shared
            )

        return interactor
    }
}
