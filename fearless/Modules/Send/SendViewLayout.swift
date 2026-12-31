import UIKit
import SnapKit

final class SendViewLayout: UIView {
    enum LayoutConstants {
        static let stackActionHeight: CGFloat = 32
        static let stackViewSpacing: CGFloat = 12
        static let stackSubviewHeight: CGFloat = 64
    }

    let navigationBar: BaseNavigationBar = {
        let view = BaseNavigationBar()
        view.backgroundColor = .clear
        return view
    }()

    let navigationTitleLabel: UILabel = {
        let label = UILabel()
        label.font = .h4Title
        label.textColor = R.color.colorWhite()
        return label
    }()

    let contentView: ScrollableContainerView = {
        let view = ScrollableContainerView()
        view.stackView.isLayoutMarginsRelativeArrangement = true
        view.stackView.layoutMargins = UIEdgeInsets(top: 24.0, left: 0.0, bottom: 0.0, right: 0.0)
        view.stackView.spacing = LayoutConstants.stackViewSpacing
        return view
    }()

    let crossNetworkButton: UIButton = {
        let button = UIButton(type: .system)
        button.setTitle(NSLocalizedString("ux.transfer_networks", value: "Transfer between networks →", comment: ""), for: .normal)
        button.titleLabel?.font = .p1Paragraph
        button.titleLabel?.adjustsFontForContentSizeCategory = true
        button.titleLabel?.numberOfLines = 0
        button.contentHorizontalAlignment = .leading
        button.tintColor = R.color.colorPink()
        button.accessibilityIdentifier = "send.transferNetworks"
        return button
    }()

    let amountView = SelectableAmountInputView(type: .send)
    let selectNetworkView = UIFactory.default.createNetworkView(selectable: true)
    let scamWarningView: ScamWarningExpandableView = {
        let view = ScamWarningExpandableView()
        view.isHidden = true
        return view
    }()

    let feeView: NetworkFeeView = {
        let view = UIFactory.default.createNetworkFeeView()
        view.borderView.isHidden = true
        return view
    }()

    let tipView: NetworkFeeView = {
        let view = UIFactory.default.createNetworkFeeView()
        view.borderView.isHidden = true
        view.isHidden = true
        return view
    }()

    let actionButton: TriangularedButton = {
        let button = TriangularedButton()
        button.applyDisabledStyle()
        return button
    }()

    private let bottomContainer: UIView = {
        let view = UIView()
        view.backgroundColor = .clear
        return view
    }()

    let optionsStackView: UIStackView = {
        let view = UIStackView()
        view.axis = .horizontal
        view.distribution = .fillProportionally
        view.spacing = 12
        view.isUserInteractionEnabled = true
        return view
    }()

    let scanButton: TriangularedButton = {
        let button = TriangularedButton()
        button.applyStackButtonStyle()
        button.imageWithTitleView?.iconImage = R.image.iconScanQr()
        return button
    }()

    let historyButton: TriangularedButton = {
        let button = TriangularedButton()
        button.applyStackButtonStyle()
        button.imageWithTitleView?.iconImage = R.image.iconHistory()
        return button
    }()

    let searchView = SearchTriangularedView(withPasteButton: true)
    let memoView: SendMemoView = {
        let view = SendMemoView()
        view.isHidden = true
        return view
    }()

    let sendAllContainerView: UIView = {
        let view = UIView()
        view.backgroundColor = .clear
        view.isHidden = true
        return view
    }()

    let sendAllLabel: UILabel = {
        let label = UILabel()
        label.textColor = R.color.colorWhite()
        label.font = .p1Paragraph
        label.numberOfLines = 0
        return label
    }()

    let sendAllSwitch: UISwitch = {
        let switchView = SendAllSwitch()
        switchView.onTintColor = R.color.colorPink()
        return switchView
    }()

    override func layoutSubviews() {
        super.layoutSubviews()
        if FWAppearance.sendPresentationRestyled {
            navigationBar.configureSendTitle(navigationTitleLabel, in: contentView.stackView, traits: traitCollection)
        }
    }

    var locale = Locale.current {
        didSet {
            if locale != oldValue || FWAppearance.sendPresentationRestyled {
                applyLocalization()
            }
        }
    }

    var keyboardAdoptableConstraint: Constraint?

    override init(frame: CGRect) {
        super.init(frame: frame)

        backgroundColor = R.color.colorBlack19()
        FWSunlitBackgroundView.install(in: self)

        setupLayout()
        applyCardGlow()
        if FWAppearance.sendPresentationRestyled { setupAdaptiveLayout() }
        applyLocalization()
        if #available(iOS 17.0, *) {
            registerForTraitChanges(
                [UITraitPreferredContentSizeCategory.self, UITraitLegibilityWeight.self]
            ) { (view: SendViewLayout, _: UITraitCollection) in
                view.updateTypography()
            }
        }
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        if #available(iOS 17.0, *) { return }
        updateTypography()
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func bind(assetViewModel: AssetBalanceViewModelProtocol?) {
        amountView.bind(viewModel: assetViewModel)
    }

    func bind(selectNetworkviewModel: SelectNetworkViewModel) {
        selectNetworkView.subtitle = selectNetworkviewModel.chainName
        selectNetworkviewModel.iconViewModel?.cancel(on: selectNetworkView.iconView)
        selectNetworkView.iconView.image = nil
        selectNetworkviewModel.iconViewModel?.loadAmountInputIcon(on: selectNetworkView.iconView, animated: true)
        selectNetworkView.actionView.isHidden = !selectNetworkviewModel.canEdit
    }

    func bind(feeViewModel: BalanceViewModelProtocol?) {
        feeView.bind(viewModel: feeViewModel)
    }

    func bind(tipViewModel: TipViewModel?) {
        tipView.bind(viewModel: tipViewModel?.balanceViewModel)
        tipView.isHidden =
            !(tipViewModel?.tipRequired == true && tipViewModel?.balanceViewModel != nil)
    }

    func bind(scamInfo: ScamInfo?) {
        guard let scamInfo = scamInfo else {
            scamWarningView.isHidden = true
            return
        }
        scamWarningView.isHidden = false

        scamWarningView.bind(scamInfo: scamInfo, assetName: amountView.symbol ?? "")
    }

    func bind(recipientAddress: String) {
        searchView.bind(address: recipientAddress)
    }

    func bind(memo: String?) {
        memoView.isHidden = memo == nil
        if memoView.textField.text != memo { memoView.textField.text = memo }
    }

    func bind(viewModel: RecipientViewModel) {
        searchView.textField.text = viewModel.address
        searchView.updateState(icon: viewModel.icon, clearButtonIsHidden: !viewModel.canEditing)
    }

    func switchEnableSendAllVisibility(isVisible: Bool) {
        sendAllContainerView.isHidden = !isVisible
    }
}

private extension SendViewLayout {
    /// Kit v3 design pass: the recipient, amount and network cards wear the lit rim, as the web and Android send
    /// screens' cards do. The rim lies inside each card, so the scroll view cannot clip it.
    func applyCardGlow() {
        searchView.backgroundView.fwLitRim = true
        memoView.backgroundView.fwLitRim = true
        amountView.triangularedBackgroundView.fwLitRim = true
        selectNetworkView.triangularedBackgroundView?.fwLitRim = true
    }

    func setupAdaptiveLayout() {
        bottomContainer.removeFromSuperview()
        contentView.stackView.addArrangedSubview(bottomContainer)
        bottomContainer.snp.remakeConstraints {
            $0.width.equalTo(safeAreaLayoutGuide).offset(-2 * UIConstants.bigOffset)
        }
        contentView.snp.remakeConstraints { make in
            make.leading.trailing.equalToSuperview()
            make.top.equalTo(navigationBar.snp.bottom)
            keyboardAdoptableConstraint = make.bottom.equalTo(safeAreaLayoutGuide).constraint
        }
        contentView.stackView.layoutMargins.bottom = UIConstants.bigOffset
        for item in [searchView as UIView, memoView, amountView, selectNetworkView, feeView, tipView] {
            item.snp.remakeConstraints { $0.width.equalTo(safeAreaLayoutGuide).offset(-2 * UIConstants.bigOffset) }
        }
        sendAllContainerView.snp.remakeConstraints { make in
            make.leading.trailing.top.equalToSuperview()
            make.height.greaterThanOrEqualTo(46)
        }
        sendAllLabel.snp.remakeConstraints { make in
            make.leading.top.bottom.equalToSuperview()
            make.trailing.equalTo(sendAllSwitch.snp.leading).offset(-12)
        }
        sendAllSwitch.snp.remakeConstraints { make in
            make.trailing.equalToSuperview().offset(-max(0, sendAllSwitch.alignmentRectInsets.right))
            make.centerY.equalToSuperview()
            make.width.equalTo(max(44, sendAllSwitch.intrinsicContentSize.width))
            make.top.greaterThanOrEqualToSuperview()
            make.bottom.lessThanOrEqualToSuperview()
        }
        optionsStackView.removeArrangedSubview(scanButton)
        searchView.addSendAction(scanButton)
        selectNetworkView.iconView.clipsToBounds = true
        selectNetworkView.iconView.layer.cornerRadius = 10
        optionsStackView.axis = .vertical
        optionsStackView.distribution = .fill
        optionsStackView.snp.remakeConstraints { make in
            make.leading.trailing.equalToSuperview()
            make.top.equalTo(sendAllContainerView.snp.bottom).offset(12)
        }
        actionButton.snp.remakeConstraints { make in
            make.leading.trailing.bottom.equalToSuperview()
            make.top.equalTo(optionsStackView.snp.bottom).offset(12)
        }
        navigationTitleLabel.numberOfLines = 0
        navigationTitleLabel.textAlignment = .center
        updateTypography()
    }

    func setupLayout() {
        addSubview(navigationBar)
        addSubview(contentView)
        addSubview(bottomContainer)

        navigationBar.setCenterViews([navigationTitleLabel])
        navigationBar.snp.makeConstraints { make in
            make.top.equalToSuperview()
            make.leading.trailing.equalTo(safeAreaLayoutGuide)
        }

        contentView.snp.makeConstraints { make in
            make.leading.trailing.equalTo(safeAreaLayoutGuide)
            make.top.equalTo(navigationBar.snp.bottom)
            make.bottom.equalTo(bottomContainer.snp.top).offset(-UIConstants.bigOffset)
        }

        let viewOffset = -2.0 * UIConstants.horizontalInset

        contentView.stackView.addArrangedSubview(crossNetworkButton)
        crossNetworkButton.snp.makeConstraints { make in
            make.width.equalTo(safeAreaLayoutGuide).offset(viewOffset)
            make.height.greaterThanOrEqualTo(44)
        }
        contentView.stackView.addArrangedSubview(searchView)
        searchView.snp.makeConstraints { make in
            make.width.equalTo(safeAreaLayoutGuide).offset(viewOffset)
            make.height.equalTo(LayoutConstants.stackSubviewHeight)
        }

        contentView.stackView.addArrangedSubview(memoView)
        memoView.snp.makeConstraints { make in
            make.width.equalTo(safeAreaLayoutGuide).offset(viewOffset)
        }

        contentView.stackView.addArrangedSubview(amountView)
        amountView.snp.makeConstraints { make in
            make.width.equalTo(safeAreaLayoutGuide).offset(viewOffset)
            make.height.equalTo(UIConstants.amountViewV2Height)
        }

        contentView.stackView.addArrangedSubview(selectNetworkView)
        selectNetworkView.snp.makeConstraints { make in
            make.width.equalTo(safeAreaLayoutGuide).offset(viewOffset)
            make.height.equalTo(LayoutConstants.stackSubviewHeight)
        }

        contentView.stackView.addArrangedSubview(scamWarningView)
        scamWarningView.snp.makeConstraints { make in
            make.width.equalTo(safeAreaLayoutGuide).offset(viewOffset)
        }

        contentView.stackView.addArrangedSubview(feeView) { make in
            make.height.equalTo(UIConstants.cellHeight)
            make.width.equalTo(safeAreaLayoutGuide).offset(viewOffset)
        }

        contentView.stackView.addArrangedSubview(tipView) { make in
            make.height.equalTo(UIConstants.cellHeight)
            make.width.equalTo(safeAreaLayoutGuide).offset(viewOffset)
        }

        bottomContainer.snp.makeConstraints { make in
            make.leading.equalTo(safeAreaLayoutGuide).offset(UIConstants.bigOffset)
            make.trailing.equalTo(safeAreaLayoutGuide).inset(UIConstants.bigOffset)
            keyboardAdoptableConstraint =
                make.bottom.equalTo(safeAreaLayoutGuide).inset(UIConstants.bigOffset).constraint
        }

        bottomContainer.addSubview(actionButton)
        actionButton.snp.makeConstraints { make in
            make.leading.trailing.bottom.equalToSuperview()
            make.height.equalTo(UIConstants.actionHeight)
        }

        optionsStackView.addArrangedSubview(scanButton)
        optionsStackView.addArrangedSubview(historyButton)

        bottomContainer.addSubview(optionsStackView)
        optionsStackView.snp.makeConstraints { make in
            make.leading.trailing.equalToSuperview()
            make.bottom.equalTo(actionButton.snp.top).offset(-UIConstants.bigOffset)
            make.height.equalTo(LayoutConstants.stackActionHeight)
        }

        sendAllContainerView.addSubview(sendAllLabel)
        sendAllLabel.snp.makeConstraints { make in
            make.leading.equalToSuperview()
            make.top.bottom.equalToSuperview().inset(4)
        }
        sendAllContainerView.addSubview(sendAllSwitch)
        sendAllSwitch.snp.makeConstraints { make in
            make.leading.greaterThanOrEqualTo(sendAllLabel.snp.trailing).offset(4)
            make.trailing.equalToSuperview().offset(-max(0, sendAllSwitch.alignmentRectInsets.right))
            make.width.equalTo(sendAllSwitch.intrinsicContentSize.width)
            make.centerY.equalToSuperview()
        }
        bottomContainer.addSubview(sendAllContainerView)
        sendAllContainerView.snp.makeConstraints { make in
            make.leading.trailing.equalToSuperview()
            make.height.greaterThanOrEqualTo(46)
            make.bottom.equalTo(optionsStackView.snp.top).offset(-UIConstants.bigOffset)
            make.top.equalToSuperview()
        }
    }

    func applyLocalization() {
        feeView.locale = locale
        amountView.locale = locale
        scamWarningView.locale = locale
        searchView.locale = locale
        memoView.locale = locale

        searchView.textField.attributedPlaceholder = NSAttributedString(
            string: R.string.localizable.searchTextfieldPlaceholder(
                preferredLanguages: locale.rLanguages
            ),
            attributes: [.foregroundColor: R.color.colorAlmostWhite()!]
        )
        searchView.titleLabel.text = R.string.localizable.searchViewTitle(
            preferredLanguages: locale.rLanguages
        )

        actionButton.imageWithTitleView?.title = R.string.localizable
            .commonContinue(preferredLanguages: locale.rLanguages)

        tipView.titleLabel.text = R.string.localizable.walletSendTipTitle(preferredLanguages: locale.rLanguages)

        scanButton.imageWithTitleView?.title = R.string.localizable.scanQrTitle(
            preferredLanguages: locale.rLanguages
        ).uppercased()

        historyButton.imageWithTitleView?.title = R.string.localizable.walletHistoryTitle_v190(
            preferredLanguages: locale.rLanguages
        ).uppercased()

        navigationTitleLabel.text = R.string.localizable
            .sendFundTitle(preferredLanguages: locale.rLanguages)

        selectNetworkView.title = R.string.localizable.commonNetwork(preferredLanguages: locale.rLanguages)

        sendAllLabel.text = R.string.localizable.sendAllTitle(preferredLanguages: locale.rLanguages)
        if FWAppearance.sendPresentationRestyled {
            crossNetworkButton.setTitle(PortfolioStrings.text("ux.transfer_networks", locale: locale), for: .normal)
            scanButton.imageWithTitleView?.title = PortfolioStrings.text("send.home.scan", locale: locale)
            historyButton.imageWithTitleView?.title = R.string.localizable.walletHistoryTitle_v190(
                preferredLanguages: locale.rLanguages
            )
            updateTypography()
        }
    }
}
