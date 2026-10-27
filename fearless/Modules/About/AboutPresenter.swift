import Foundation
import SoraFoundation

final class AboutPresenter {
    private weak var view: AboutViewProtocol?
    private let wireframe: AboutWireframeProtocol
    private let aboutViewModelFactory: AboutViewModelFactoryProtocol

    init(
        wireframe: AboutWireframeProtocol,
        aboutViewModelFactory: AboutViewModelFactoryProtocol,
        localizationManager: LocalizationManagerProtocol
    ) {
        self.wireframe = wireframe
        self.aboutViewModelFactory = aboutViewModelFactory
        self.localizationManager = localizationManager
    }

    private func show(url: URL) {
        if let view = view {
            wireframe.showWeb(url: url, from: view, style: .automatic)
        }
    }
}

extension AboutPresenter: AboutPresenterProtocol {
    func didLoad(view: AboutViewProtocol) {
        self.view = view

        let aboutItemViewModels = aboutViewModelFactory.createAboutItemViewModels(locale: selectedLocale)
        let state = AboutViewState.loaded(aboutItemViewModels)

        view.didReceive(state: state)
        view.didReceive(locale: selectedLocale)
    }

    func activate(url: URL) {
        show(url: url)
    }
}

extension AboutPresenter: Localizable {
    func applyLocalization() {
        view?.didReceive(locale: selectedLocale)
        let aboutItemViewModels = aboutViewModelFactory.createAboutItemViewModels(locale: selectedLocale)
        let state = AboutViewState.loaded(aboutItemViewModels)
        view?.didReceive(state: state)
    }
}
