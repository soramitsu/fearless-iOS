import UIKit
import SoraFoundation
import SoraUI
import SSFModels

final class AllDoneViewController: UIViewController, ViewHolder, UIAdaptivePresentationControllerDelegate {
    typealias RootViewType = AllDoneViewLayout

    // MARK: Private properties

    private let output: AllDoneViewOutput
    private let celebration: FWTransferCelebration?
    private let feedback: FWFeedbackPlaying
    private var celebrated = false

    // MARK: - Constructor

    init(
        output: AllDoneViewOutput,
        localizationManager: LocalizationManagerProtocol?,
        celebration: FWTransferCelebration? = nil,
        feedback: FWFeedbackPlaying = FWFeedback.shared
    ) {
        self.output = output
        self.celebration = celebration
        self.feedback = feedback
        super.init(nibName: nil, bundle: nil)
        self.localizationManager = localizationManager
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    // MARK: - Life cycle

    override func loadView() {
        view = AllDoneViewLayout()
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        if celebration == .send {
            rootView.reserveSolarGeometryRoom()
        }
        output.didLoad(view: self)
        setup()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        // An accepted transfer: the send sound and touch, with the solar geometry igniting around the mark.
        guard celebration == .send, !celebrated else { return }
        celebrated = true
        feedback.play(.send)
        rootView.igniteSolarGeometry()
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        output.presentationControllerWillDismiss()
    }

    // MARK: - Private methods

    private func setup() {
        rootView.closeButton.addTarget(self, action: #selector(dismissSelf), for: .touchUpInside)
        rootView.copyOnTap = { [weak self] in
            self?.output.didCopyTapped()
        }
        rootView.subscanButton.addTarget(self, action: #selector(handleSubscanTapped), for: .touchUpInside)
        rootView.shareButton.addTarget(self, action: #selector(handleShareTapped), for: .touchUpInside)
        rootView.mainCloseButton.addTarget(self, action: #selector(dismissSelf), for: .touchUpInside)
    }

    // MARK: - Private actions

    @objc private func dismissSelf() {
        output.dismiss()
    }

    @objc private func handleSubscanTapped() {
        output.explorerButtonDidTapped()
    }

    @objc private func handleShareTapped() {
        output.shareButtonDidTapped()
    }
}

// MARK: - AllDoneViewInput

extension AllDoneViewController: AllDoneViewInput {
    func didReceive(viewModel: AllDoneViewModel) {
        rootView.bind(viewModel)
    }

    func didReceive(explorer: ChainModel.ExternalApiExplorer?) {
        rootView.updateState(for: explorer)
    }
}

// MARK: - Localizable

extension AllDoneViewController: Localizable {
    func applyLocalization() {
        rootView.locale = selectedLocale
    }
}

/// Tells when a receipt that was presented can really be seen.
enum VisibleReceipt {
    /// Runs `work` now, or, when the app is in the background, once the user is back in it. An app
    /// that is closed before that never runs it: nobody saw the receipt.
    static func whenOnScreen(
        state: UIApplication.State = UIApplication.shared.applicationState,
        center: NotificationCenter = .default,
        _ work: @escaping () -> Void
    ) {
        guard state == .background else {
            work()
            return
        }
        var observer: NSObjectProtocol?
        observer = center.addObserver(
            forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main
        ) { _ in
            guard let current = observer else { return }
            center.removeObserver(current)
            observer = nil
            work()
        }
    }
}
