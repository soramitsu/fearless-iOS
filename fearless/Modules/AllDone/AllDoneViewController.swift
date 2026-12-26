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
        VisibleReceipt.whenOnScreen(self) { [weak output] in output?.receiptWasSeen() }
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

/// Tells when a screen that shows what became of a send can really be read.
enum VisibleReceipt {
    /// Whether the user can read `screen` now: it is in a window, and the app is in front and unlocked. An inactive app
    /// may be on its way out, with the phone being locked or a call coming in.
    static func isOnScreen(
        _ screen: UIViewController?,
        state: UIApplication.State = UIApplication.shared.applicationState,
        isLocked: Bool = ApplicationLockState.shared.isLocked
    ) -> Bool {
        state == .active && !isLocked && screen?.viewIfLoaded?.window != nil
    }

    /// Runs `work` now, or once the user is back in the app and past its PIN with `screen` still there. The lock closes
    /// the screens that are open over the app: a receipt that is gone by then, or an app that was closed, never runs
    /// it, because nobody saw the receipt.
    static func whenOnScreen(
        _ screen: UIViewController,
        state: @escaping () -> UIApplication.State = { UIApplication.shared.applicationState },
        lock: ApplicationLockState = .shared,
        center: NotificationCenter = .default,
        _ work: @escaping () -> Void
    ) {
        guard !isOnScreen(screen, state: state(), isLocked: lock.isLocked) else {
            work()
            return
        }
        var observers: [NSObjectProtocol] = []
        let look: (UIApplication.State) -> Void = { [weak screen] state in
            let isSeen = isOnScreen(screen, state: state, isLocked: lock.isLocked)
            guard !observers.isEmpty, isSeen || screen?.viewIfLoaded?.window == nil else { return }
            observers.forEach { center.removeObserver($0) }
            observers = []
            if isSeen {
                work()
            }
        }
        observers = [
            center.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { _ in
                look(.active)
            },
            center.addObserver(forName: ApplicationLockState.didChangeNotification, object: lock, queue: .main) { _ in
                look(state())
            }
        ]
    }
}
