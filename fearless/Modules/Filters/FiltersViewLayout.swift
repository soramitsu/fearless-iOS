import UIKit

final class FiltersViewLayout: UIView {
    private let screenTitle: String?

    lazy var navigationBar: BaseNavigationBar = {
        let navBar = BaseNavigationBar()
        navBar.set(.present)
        return navBar
    }()

    let navigationTitleLabel: UILabel = {
        let label = UILabel()
        label.font = .h3Title
        label.textColor = R.color.colorWhite()
        return label
    }()

    let tableView: SelfSizingTableView = {
        let tableView = SelfSizingTableView()
        tableView.backgroundColor = .clear
        return tableView
    }()

    let applyButton: TriangularedButton = UIFactory.default.createMainActionButton()

    let resetButton: UIButton = {
        let button = UIButton(type: .custom)
        button.titleLabel?.font = .p0Paragraph
        button.setTitleColor(R.color.colorWhite(), for: .normal)
        return button
    }()

    var locale = Locale.current {
        didSet {
            if locale != oldValue {
                applyLocalization()
            }
        }
    }

    func applyLocalization() {
        resetButton.setTitle(R.string.localizable.commonReset(preferredLanguages: locale.rLanguages), for: .normal)
        if screenTitle == nil {
            navigationTitleLabel.text = R.string.localizable.walletFiltersTitle(preferredLanguages: locale.rLanguages)
        } else {
            navigationTitleLabel.text = screenTitle
        }
        applyButton.imageWithTitleView?.title = R.string.localizable.commonApply(preferredLanguages: locale.rLanguages)
    }

    init(screenTitle: String?) {
        self.screenTitle = screenTitle
        super.init(frame: .zero)

        backgroundColor = R.color.colorBlack19()

        setupLayout()
        applyLocalization()
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func setupLayout() {
        addSubview(navigationBar)
        addSubview(tableView)

        navigationBar.setCenterViews([navigationTitleLabel])
        navigationBar.setRightViews([resetButton])

        navigationBar.snp.makeConstraints { make in
            make.top.equalToSuperview()
            make.leading.trailing.equalTo(safeAreaLayoutGuide)
        }

        tableView.snp.makeConstraints { make in
            make.top.equalTo(navigationBar.snp.bottom).offset(UIConstants.defaultOffset)
            make.width.equalTo(safeAreaLayoutGuide)
            make.centerX.equalTo(safeAreaLayoutGuide)
            make.bottom.equalToSuperview().inset(UIConstants.hugeOffset)
        }
    }

    func bind(viewModel: FiltersViewModel) {
        switch viewModel.mode {
        case .multiSelection:
            resetButton.isHidden = false
            navigationBar.setRightViews([resetButton])
            addApplyButtonIfNeeded()
        case .singleSelection:
            if applyButton.superview != nil {
                applyButton.snp.removeConstraints()
                applyButton.removeFromSuperview()
                frame.size.height = max(0, frame.height - UIConstants.actionHeight - UIConstants.hugeOffset)
                tableView.snp.remakeConstraints { make in
                    make.top.equalTo(navigationBar.snp.bottom).offset(UIConstants.defaultOffset)
                    make.width.equalToSuperview()
                    make.centerX.equalToSuperview()
                    make.bottom.equalToSuperview().inset(UIConstants.hugeOffset)
                }
            }
            resetButton.isHidden = true
            navigationBar.setRightViews([navigationBar.backButton])
        }
    }

    private func addApplyButtonIfNeeded() {
        guard applyButton.superview == nil else {
            return
        }

        addSubview(applyButton)

        var currentFrame = frame
        currentFrame.size.height += UIConstants.actionHeight + UIConstants.hugeOffset
        frame = currentFrame
        layoutIfNeeded()

        applyButton.snp.makeConstraints { make in
            make.bottom.equalToSuperview().inset(UIConstants.bigOffset)
            make.width.equalTo(safeAreaLayoutGuide).inset(UIConstants.defaultOffset * 2)
            make.centerX.equalTo(safeAreaLayoutGuide)
            make.height.equalTo(UIConstants.actionHeight)
        }

        tableView.snp.remakeConstraints { make in
            make.top.equalTo(navigationBar.snp.bottom).offset(UIConstants.defaultOffset)
            make.width.equalToSuperview()
            make.centerX.equalToSuperview()
            make.bottom.equalToSuperview().inset(UIConstants.actionHeight + UIConstants.hugeOffset + UIConstants.bigOffset)
        }
    }
}
