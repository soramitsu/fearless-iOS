import UIKit
import SnapKit

final class AssetManagementViewLayout: UIView {
    var locale: Locale = .current {
        didSet {
            applyLocalization()
        }
    }

    var keyboardAdoptableConstraint: Constraint?

    let navigationBar: BaseNavigationBar = {
        let bar = BaseNavigationBar(backButtonAlignment: .clear)
        bar.backgroundColor = R.color.colorBlack19()
        return bar
    }()

    let doneButton: UIButton = {
        let button = UIButton()
        button.setTitleColor(R.color.colorPink(), for: .normal)
        button.titleLabel?.font = .p0Paragraph
        button.titleLabel?.adjustsFontForContentSizeCategory = true
        button.contentEdgeInsets = UIEdgeInsets(top: 8, left: 0, bottom: 8, right: 0)
        button.setContentCompressionResistancePriority(.required, for: .vertical)
        return button
    }()

    let filterNetworksButton: SelectedNetworkButton = {
        let button = SelectedNetworkButton()
        button.accessibilityLabel = NSLocalizedString("ux.choose_network", value: "Choose network", comment: "")
        return button
    }()

    let searchTextField: SearchTextField = {
        let searchTextField = SearchTextField()
        searchTextField.triangularedView?.cornerCut = [.bottomRight, .topLeft]
        searchTextField.triangularedView?.strokeWidth = UIConstants.separatorHeight
        searchTextField.triangularedView?.strokeColor = R.color.colorStrokeGray() ?? .lightGray
        searchTextField.triangularedView?.fillColor = R.color.colorWhite8()!
        searchTextField.triangularedView?.highlightedFillColor = R.color.colorWhite8()!
        searchTextField.triangularedView?.shadowOpacity = 0
        searchTextField.backgroundColor = R.color.colorBlack19()
        return searchTextField
    }()

    let visibilityFilterScrollView = UIScrollView()
    let visibilityFilterStack = UIStackView()
    let resetOrderButton: PortfolioActionButton = {
        let button = PortfolioActionButton()
        button.isHidden = true
        return button
    }()

    let visibilityFilterButtons: [(ManageAssetsFilter, UIButton)] = ManageAssetsFilter.allCases.map { filter in
        let button = UIButton(type: .custom)
        button.titleLabel?.font = .p2Paragraph
        button.titleLabel?.adjustsFontForContentSizeCategory = true
        button.contentEdgeInsets = UIEdgeInsets(top: 8, left: 12, bottom: 8, right: 12)
        button.layer.cornerRadius = 12
        button.setContentCompressionResistancePriority(.required, for: .horizontal)
        return (filter, button)
    }

    private var pendingVisibleFilter: ManageAssetsFilter?

    func setVisibilityFilter(_ filter: ManageAssetsFilter) {
        pendingVisibleFilter = filter
        setNeedsLayout()
        for (item, button) in visibilityFilterButtons {
            button.isSelected = item == filter
            button.accessibilityTraits = item == filter ? [.button, .selected] : [.button]
            button.backgroundColor = item == filter ? R.color.colorWhite8() : .clear
            button.setTitleColor(R.color.colorWhite(), for: .normal)
            button.setTitleColor(R.color.colorPink(), for: .selected)
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard let filter = pendingVisibleFilter,
              let button = visibilityFilterButtons.first(where: { $0.0 == filter })?.1,
              button.bounds.width > 0, visibilityFilterScrollView.bounds.width > 0 else { return }
        visibilityFilterScrollView.scrollRectToVisible(button.convert(button.bounds, to: visibilityFilterScrollView), animated: false)
        pendingVisibleFilter = nil
    }

    let manageAssetStubLabel: UILabel = {
        let label = UILabel()
        label.font = .h5Title
        label.adjustsFontForContentSizeCategory = true
        label.numberOfLines = 0
        label.setContentCompressionResistancePriority(.required, for: .vertical)
        return label
    }()

    let container = UIView()
    let tableView: UITableView = {
        let tableView = UITableView(frame: .zero, style: .grouped)
        tableView.separatorStyle = .none
        tableView.backgroundColor = R.color.colorBlack19()
        tableView.tableFooterView = UIView()
        tableView.refreshControl = UIRefreshControl()
        return tableView
    }()

    let addAssetButton: TriangularedButton = {
        UIFactory.default.createMainActionButton()
    }()

    override init(frame: CGRect) {
        super.init(frame: frame)
        setupLayout()
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func setAddAssetButton(visible: Bool) {
        addAssetButton.isHidden = visible
    }

    func setFilter(title: String) {
        filterNetworksButton.set(text: title, image: nil)
        filterNetworksButton.accessibilityValue = title
    }

    // MARK: - Private methods

    private func setupLayout() {
        backgroundColor = R.color.colorBlack19()
        [
            navigationBar,
            searchTextField,
            visibilityFilterScrollView,
            manageAssetStubLabel,
            container,
            addAssetButton
        ].forEach { addSubview($0) }
        container.addSubview(tableView)
        navigationBar.setLeftViews([doneButton])
        navigationBar.setRightViews([filterNetworksButton])
        ([doneButton, filterNetworksButton] as [UIControl]).forEach { button in
            button.snp.makeConstraints { make in make.height.greaterThanOrEqualTo(44) }
        }

        navigationBar.snp.makeConstraints { make in
            make.top.equalToSuperview()
            make.leading.trailing.equalToSuperview()
            make.height.greaterThanOrEqualTo(68)
        }

        searchTextField.snp.makeConstraints { make in
            make.top.equalTo(navigationBar.snp.bottom)
            make.leading.trailing.equalToSuperview().inset(UIConstants.bigOffset)
        }

        visibilityFilterScrollView.showsHorizontalScrollIndicator = false
        visibilityFilterScrollView.addSubview(visibilityFilterStack)
        visibilityFilterStack.axis = .horizontal
        visibilityFilterStack.spacing = 8
        for (_, button) in visibilityFilterButtons {
            visibilityFilterStack.addArrangedSubview(button)
            button.snp.makeConstraints { $0.height.greaterThanOrEqualTo(44); $0.width.greaterThanOrEqualTo(44) }
        }
        visibilityFilterStack.addArrangedSubview(resetOrderButton)
        resetOrderButton.snp.makeConstraints { make in
            make.height.greaterThanOrEqualTo(44)
            make.width.greaterThanOrEqualTo(44).priority(999)
            make.width.lessThanOrEqualTo(visibilityFilterScrollView.frameLayoutGuide)
        }
        visibilityFilterScrollView.snp.makeConstraints { make in
            make.top.equalTo(searchTextField.snp.bottom).offset(8)
            make.leading.trailing.equalToSuperview().inset(UIConstants.bigOffset)
        }
        visibilityFilterStack.snp.makeConstraints { make in
            make.edges.equalTo(visibilityFilterScrollView.contentLayoutGuide)
            make.height.equalTo(visibilityFilterScrollView.frameLayoutGuide)
        }

        manageAssetStubLabel.snp.makeConstraints { make in
            make.top.equalTo(visibilityFilterScrollView.snp.bottom).offset(UIConstants.bigOffset)
            make.leading.trailing.equalToSuperview().inset(UIConstants.bigOffset)
        }

        container.snp.makeConstraints { make in
            make.top.equalTo(manageAssetStubLabel.snp.bottom).offset(UIConstants.bigOffset)
            make.leading.trailing.equalToSuperview()
            keyboardAdoptableConstraint = make.bottom.equalToSuperview().constraint
        }

        tableView.snp.makeConstraints { make in
            make.edges.equalToSuperview()
        }

        addAssetButton.snp.makeConstraints { make in
            make.leading.trailing.bottom.equalToSuperview().inset(UIConstants.bigOffset)
            make.height.equalTo(UIConstants.actionHeight)
        }
    }

    private func applyLocalization() {
        resetOrderButton.setTitle(PortfolioStrings.text("manage_assets.reset_order", locale: locale), for: .normal)
        for (filter, button) in visibilityFilterButtons {
            button.setTitle(PortfolioStrings.text("manage_assets." + filter.rawValue, locale: locale), for: .normal)
        }
        manageAssetStubLabel.text = R.string.localizable.walletManageAssets(preferredLanguages: locale.rLanguages)
        tableView.accessibilityLabel = manageAssetStubLabel.text
        doneButton.setTitle(R.string.localizable.commonDone(preferredLanguages: locale.rLanguages), for: .normal)
        searchTextField.textField.placeholder = R.string.localizable.commonSearch(preferredLanguages: locale.rLanguages)
    }
}
