import UIKit

final class StartupRecoveryViewController: UIViewController, ControllerBackedProtocol {
    let model: StartupRecoveryViewModel
    private let handler: (StartupRecoveryViewModel.Action) -> Void

    init(model: StartupRecoveryViewModel, handler: @escaping (StartupRecoveryViewModel.Action) -> Void) {
        self.model = model
        self.handler = handler
        super.init(nibName: nil, bundle: nil)
        modalPresentationStyle = .fullScreen
        isModalInPresentation = true
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func loadView() {
        let layout = StartupRecoveryViewLayout()
        layout.bind(model: model) { [weak self] action in self?.perform(action) }
        view = layout
    }

    private func perform(_ action: StartupRecoveryViewModel.Action) {
        switch action {
        case .emergencyExport:
            RetainedDataRestoreRouter.shared.showEmergencyMaterial(from: self)
        case .previousData:
            RetainedDataRestoreRouter.shared.showPreviousData(from: self)
        case .help:
            if let url = model.helpURL {
                UIApplication.shared.open(url)
            }
        case .restoreWalletAccess:
            RetainedDataRestoreRouter.shared.authorizeRecovery(from: self) { [weak self] granted in
                guard granted, let self else { return }
                let alert = UIAlertController(
                    title: action.title,
                    message: RecoveryText.string("restore_access_warning"),
                    preferredStyle: .alert
                )
                alert.addAction(UIAlertAction(title: RecoveryText.string("close"), style: .cancel))
                alert
                    .addAction(UIAlertAction(title: RecoveryText.string("continue"), style: .default) { [weak self] _ in
                        self?.finish(action)
                    })
                self.present(alert, animated: true)
            }
        case .retry, .freshNetworkData, .continueInEnglish:
            finish(action)
        }
    }

    private func finish(_ action: StartupRecoveryViewModel.Action) {
        dismiss(animated: true) { [handler] in handler(action) }
    }
}

extension RootWireframeProtocol {
    func showStartupRecovery(
        from view: ControllerBackedProtocol?,
        model: StartupRecoveryViewModel,
        handler: @escaping (StartupRecoveryViewModel.Action) -> Void
    ) {
        view?.controller.present(StartupRecoveryViewController(model: model, handler: handler), animated: true)
    }
}
