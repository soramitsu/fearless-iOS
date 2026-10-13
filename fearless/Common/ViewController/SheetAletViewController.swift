import Foundation
import UIKit

final class SheetAletViewController: UIViewController, ViewHolder {
    typealias RootViewType = SheetAlertViewLayout

    var scrollableContent: Bool { viewModel.scrollableContent }

    private var dismissalStarted = false
    private let viewModel: SheetAlertPresentableViewModel

    init(viewModel: SheetAlertPresentableViewModel) {
        self.viewModel = viewModel
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func loadView() {
        view = SheetAlertViewLayout(viewModel: viewModel)
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        setup()
    }

    private func setup() {
        rootView.dismissAndHandle = { [weak self] handler in self?.dismissSheet(handler: handler) }
        rootView.closeButton.addTarget(self, action: #selector(dismissSelf), for: .touchUpInside)
    }

    @objc private func dismissSelf() {
        dismissSheet(handler: nil)
    }

    private func dismissSheet(handler: (() -> Void)?) {
        guard !dismissalStarted else { return }
        dismissalStarted = true
        let completion = viewModel.dismissCompletion
        dismiss(animated: true) {
            completion?()
            handler?()
        }
    }
}
