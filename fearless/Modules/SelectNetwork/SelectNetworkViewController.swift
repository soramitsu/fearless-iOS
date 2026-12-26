import UIKit
import SoraFoundation

final class SelectNetworkViewController: SelectableListViewController<SelectionIconDetailsTableViewCell> {
    private enum Constants {
        static let cellHeight: CGFloat = 50.0
    }

    // MARK: Private properties

    private let output: SelectNetworkViewOutput

    // MARK: - Constructor

    init(
        output: SelectNetworkViewOutput,
        localizationManager: LocalizationManagerProtocol?
    ) {
        self.output = output
        super.init(listPresenter: output)
        self.localizationManager = localizationManager
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    // MARK: - Life cycle

    override func viewDidLoad() {
        super.viewDidLoad()
        output.didLoad(view: self)
        setupTableView()
        setupLayout()
        configure()
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        // A temporary cover or a cancelled swipe leaves the picker active.
        guard isBeingDismissed || isMovingFromParent || navigationController?.isBeingDismissed == true else { return }
        output.willDisappear()
    }

    // MARK: - Private methods

    private func setupTableView() {
        rootView.tableView.rowHeight = Constants.cellHeight
        rootView.tableView.backgroundColor = .clear
        rootView.tableView.separatorStyle = .none
    }

    private func setupLayout() {
        rootView.tableView.snp.makeConstraints { make in
            // An iPad card is bounded by its window; the list scrolls in the room it has.
            let height = make.height.equalTo(AdaptiveLayout.appWindowHeight)
            if AdaptiveLayout.sheetHeightsGiveWay {
                height.priority(.high)
            }
        }
    }

    private func configure() {
        rootView.backgroundColor = R.color.colorAlmostBlack()
        rootView.titleLabel.text = R.string.localizable
            .commonSelectNetwork(preferredLanguages: selectedLocale.rLanguages)
    }
}

// MARK: - SelectNetworkViewInput

extension SelectNetworkViewController: SelectNetworkViewInput {}

// MARK: - Localizable

extension SelectNetworkViewController: Localizable {
    func applyLocalization() {
        rootView.locale = selectedLocale
    }
}
