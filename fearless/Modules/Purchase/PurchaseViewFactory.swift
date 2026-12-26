import UIKit
import SoraFoundation

final class PurchaseViewFactory: PurchaseViewFactoryProtocol {
    static func createView(
        for action: PurchaseAction
    ) -> PurchaseViewProtocol? {
        guard action.availability() != .unavailable else { return nil }
        let view = PurchaseViewController(url: action.url)

        let presenter = PurchasePresenter(action: action)
        let interactor = PurchaseInteractor(eventCenter: EventCenter.shared)
        let wireframe = PurchaseWireframe(
            localizationManager: LocalizationManager.shared
        )

        view.presenter = presenter
        presenter.view = view
        presenter.interactor = interactor
        presenter.wireframe = wireframe
        interactor.presenter = presenter

        return view
    }

    /// The first screen of a purchase: the provider's page, or before it a sheet with the address
    /// that page will ask for. `host` presents the page once the sheet has gone.
    static func createFirstController(
        for action: PurchaseAction,
        host: UIViewController,
        locale: Locale,
        pasteboard: PasteboardStringAccessing = UIPasteboard.general
    ) -> UIViewController? {
        let availability = action.availability()
        guard availability != .unavailable else { return nil }
        guard let requested = action.requestedAddress else {
            return createView(for: action)?.controller
        }
        var message = String(
            format: PortfolioStrings.text("purchase.address.message", locale: locale),
            action.title, requested.symbol, requested.address
        )
        if case let .notice(key) = availability {
            message = PortfolioStrings.text(key, locale: locale) + "\n\n" + message
        }
        let copyAndOpen = SheetAlertPresentableAction(
            title: PortfolioStrings.text("purchase.address.copy_continue", locale: locale),
            style: .pinkBackgroundWhiteText,
            handlerAfterDismissal: true
        ) { [weak host] in
            guard let host, host.presentedViewController == nil,
                  let page = createView(for: action)?.controller else { return }
            pasteboard.string = requested.address
            host.present(page, animated: true)
        }
        let sheet = SheetAletViewController(viewModel: SheetAlertPresentableViewModel(
            title: String(
                format: PortfolioStrings.text("purchase.address.title", locale: locale),
                requested.symbol, action.title
            ),
            message: message,
            actions: [copyAndOpen],
            closeAction: nil,
            icon: action.icon
        ))
        sheet.modalPresentationStyle = .custom
        sheet.modalTransitioningFactory = ModalSheetBlurPresentationFactory(configuration: .fearlessBlur)
        return sheet
    }
}
