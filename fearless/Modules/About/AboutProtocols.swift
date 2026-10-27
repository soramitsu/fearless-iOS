import Foundation

protocol AboutViewProtocol: ControllerBackedProtocol {
    func didReceive(state: AboutViewState)
    func didReceive(locale: Locale)
}

protocol AboutPresenterProtocol: AnyObject {
    func didLoad(view: AboutViewProtocol)

    func activate(url: URL)
}

protocol AboutWireframeProtocol: WebPresentable {}

protocol AboutViewFactoryProtocol: AnyObject {
    static func createView() -> AboutViewProtocol?
}
