import Foundation

final class ExportSeedWireframe: ExportSeedWireframeProtocol {
    func back(view: ExportGenericViewProtocol?) {
        view?.controller.navigationController?.popViewController(animated: true)
    }

    func showJsonExport(flow: ExportFlow, from view: ExportGenericViewProtocol?) {
        guard let passwordView = AccountExportPasswordViewFactory.createView(flow: flow) else {
            return
        }

        view?.controller.navigationController?.pushViewController(passwordView.controller, animated: true)
    }
}
