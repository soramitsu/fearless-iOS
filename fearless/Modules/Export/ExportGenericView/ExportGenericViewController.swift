import SoraFoundation
import SoraUI
import SSFModels
import UIKit

final class ExportGenericViewController: UIViewController, ImportantViewProtocol {
    private enum Constants {
        static let verticalSpacing: CGFloat = 16.0
        static let topInset: CGFloat = 12.0
    }

    var presenter: ExportGenericPresenterProtocol!

    let accessoryOptionTitle: LocalizableResource<String>?
    let mainOptionTitle: LocalizableResource<String>?
    let binder: ExportGenericViewModelBinding
    let uiFactory: UIFactoryProtocol

    private var buttonsStackView: UIStackView = {
        let stackView = UIFactory.default.createVerticalStackView(spacing: UIConstants.defaultOffset)
        stackView.distribution = .equalSpacing
        return stackView
    }()

    private var mainActionButton: TriangularedButton?
    private var secondaryActionButton: TriangularedButton?
    private var accessoryActionButton: TriangularedButton?
    private var exportSubstrateButton: TriangularedButton?
    private var exportEthereumButton: TriangularedButton?

    private var containerView: ScrollableContainerView!
    private var sourceTypeView: DetailsTriangularedView!
    private var networkView: DetailsTriangularedView?
    private var expandableControl: ExpandableActionControl!
    private var separatorView: UIView?
    private var advancedContainerViews: [UIView]?
    private var advancedContainer: UIStackView?
    private var optionViews: [UIView]?
    private var alreadyDisplayedMnemonics: [[String]]?

    private var viewModel: MultipleExportGenericViewModelProtocol?
    private var adaptiveLayout: ExportGenericAdaptiveLayout?
    private var backupFailureView: UIView?
    private lazy var captureGuard = SecretCaptureGuard(
        owner: self,
        languages: { [weak self] in self?.selectedLocale.rLanguages }
    )

    private var shouldShowAdvanced: Bool {
        guard let option = viewModel?.option, let flow = viewModel?.flow else {
            return true
        }
        switch (option, flow) {
        case (.mnemonic, _):
            return true
        case let (.seed, flow):
            if case let .single(chain, _, _) = flow, chain.isEthereumBased {
                return false
            }
            return true
        case (.keystore, _):
            return false
        }
    }

    var advancedAppearanceAnimator = TransitionAnimator(
        type: .push,
        duration: 0.35,
        subtype: .fromBottom,
        curve: .easeOut
    )

    var advancedDismissalAnimator = TransitionAnimator(
        type: .push,
        duration: 0.35,
        subtype: .fromTop,
        curve: .easeIn
    )

    init(
        uiFactory: UIFactoryProtocol,
        binder: ExportGenericViewModelBinding,
        mainTitle: LocalizableResource<String>?,
        accessoryTitle: LocalizableResource<String>?
    ) {
        self.uiFactory = uiFactory
        self.binder = binder
        mainOptionTitle = mainTitle
        accessoryOptionTitle = accessoryTitle

        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func loadView() {
        view = UIView()
        view.backgroundColor = R.color.colorBlack19()

        setupContainerView()
        setupButtonsContainerView()

        if case let .single(chain, _, _) = presenter.flow {
            let networkView = setupNetworkView(
                chain: chain,
                locale: selectedLocale
            )
            self.networkView = networkView
        }
        setupSourceTypeView()
        setupExpandableActionView()
        setupAnimatingView()
        if FWAppearance.exportGenericRestyled {
            adaptiveLayout = ExportGenericAdaptiveLayout(
                root: view, container: containerView, buttons: buttonsStackView, expandable: expandableControl
            )
            navigationItem.titleView = UIView()
        }
    }

    override func viewDidLoad() {
        super.viewDidLoad()

        setupLocalization()

        presenter.setup()

        setupBackButton()
        setAdvancedContainer(visibility: shouldShowAdvanced)
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)

        captureGuard.start()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)

        presenter.didLoadView()
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)

        captureGuard.stop()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        if isBeingDismissed || navigationController?.isBeingDismissed == true {
            if let transitionCoordinator {
                transitionCoordinator.animate(alongsideTransition: nil) { [weak self] context in
                    if !context.isCancelled {
                        self?.presenter.didLeaveView()
                    }
                }
            } else {
                presenter.didLeaveView()
            }
        }
    }

    override func didMove(toParent parent: UIViewController?) {
        super.didMove(toParent: parent)
        if parent == nil, isViewLoaded {
            presenter.didLeaveView()
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        adaptiveLayout?.updateWidth()
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        guard isViewLoaded,
              previousTraitCollection?.preferredContentSizeCategory != traitCollection.preferredContentSizeCategory
              || previousTraitCollection?.legibilityWeight != traitCollection.legibilityWeight else { return }
        refreshAdaptiveLayout()
    }

    private func refreshAdaptiveLayout() {
        adaptiveLayout?.refresh(title: title, locale: selectedLocale, traits: traitCollection)
    }

    private func setupLocalization() {
        guard let locale = localizationManager?.selectedLocale else {
            return
        }
        switch presenter.flow {
        case .single:
            title = R.string.localizable.commonExport(preferredLanguages: locale.rLanguages)
        case .multiple:
            title = R.string.localizable.exportWallet(preferredLanguages: locale.rLanguages)
        }
        sourceTypeView.title = R.string.localizable
            .importSourcePickerTitle(preferredLanguages: locale.rLanguages)
        if adaptiveLayout != nil {
            networkView?.title = R.string.localizable.commonNetwork(preferredLanguages: locale.rLanguages)
        }
        expandableControl.titleLabel.text = R.string.localizable
            .commonAdvanced(preferredLanguages: locale.rLanguages)

        mainActionButton?.imageWithTitleView?.title = mainOptionTitle?.value(for: locale)
        accessoryActionButton?.imageWithTitleView?.title = accessoryOptionTitle?.value(for: locale)

        updateFromViewModel(locale)
        refreshAdaptiveLayout()
    }

    private func updateFromViewModel(_ locale: Locale) {
        alreadyDisplayedMnemonics = nil

        guard let viewModel = viewModel else {
            return
        }

        [mainActionButton, accessoryActionButton, exportSubstrateButton, exportEthereumButton]
            .compactMap { $0 }.forEach { button in
                button.removeTarget(self, action: nil, for: .touchUpInside)
                buttonsStackView.removeArrangedSubview(button)
                button.removeFromSuperview()
            }
        mainActionButton = nil
        accessoryActionButton = nil
        exportSubstrateButton = nil
        exportEthereumButton = nil

        optionViews?.forEach { view in
            containerView.stackView.removeArrangedSubview(view)
            view.removeFromSuperview()
        }

        advancedContainerViews?.forEach { view in
            containerView.stackView.removeArrangedSubview(view)
            view.removeFromSuperview()
        }

        sourceTypeView.subtitle = viewModel.option.titleForLocale(locale, ethereumBased: nil)
        var views: [UIView] = []
        for exportViewModel in viewModel.viewModels {
            if let view = setupExportDataView(exportViewModel, after: views.last ?? sourceTypeView) {
                views.append(view)
            }

            if viewModel.option == .keystore {
                if exportViewModel.ethereumBased {
                    setupExportEthereumButton()
                } else {
                    setupExportSubstrateButton()
                }
            } else if mainOptionTitle != nil {
                setupMainActionButton()
            }
        }

        if accessoryOptionTitle != nil {
            setupAccessoryButton()
        }

        if shouldShowAdvanced {
            setupAdvancedContainerView(with: viewModel, locale: locale)
        }

        optionViews = views
        // A recovery phrase, raw seed or private key; a JSON keystore is encrypted.
        let showsSecret = viewModel.option == .mnemonic || viewModel.option == .seed
        captureGuard.protect(showsSecret ? views : [])

        advancedContainerViews?.forEach { view in
            view.isHidden = !expandableControl.isActivated
        }
        setAdvancedContainer(visibility: shouldShowAdvanced)
        refreshAdaptiveLayout()
    }

    @objc private func actionMain() {
        presenter.activateExport()
    }

    @objc private func actionAccessory() {
        presenter.activateAccessoryOption()
    }

    @objc private func actionToggleExpandableControl() {
        advancedContainerViews?.forEach { advancedContainerView in
            containerView.stackView.sendSubviewToBack(advancedContainerView)

            advancedContainerView.isHidden = !expandableControl.isActivated

            if expandableControl.isActivated {
                advancedAppearanceAnimator.animate(view: advancedContainerView, completionBlock: nil)
            } else {
                advancedDismissalAnimator.animate(view: advancedContainerView, completionBlock: nil)
            }
        }
    }

    @objc private func exportSubstrateButtonClicked() {
        presenter.didTapExportSubstrateButton()
    }

    @objc private func exportEthereumButtonClicked() {
        presenter.didTapExportEthereumButton()
    }

    @objc private func backButtonClicked() {
        navigationController?.popToRootViewController(animated: true)
    }

    @objc private func exportGestureHandler(_ sender: UITapGestureRecognizer) {
        if let view = sender.view as? MultilineTriangularedView {
            presenter.didTapStringExport(view.subtitleLabel.text)
        }
    }
}

extension ExportGenericViewController {
    private func setupBackButton() {
        let backButton = UIBarButtonItem(
            image: R.image.iconBack(),
            style: .plain,
            target: self,
            action: #selector(backButtonClicked)
        )
        navigationItem.leftBarButtonItem = backButton
    }

    private func setupButtonsContainerView() {
        if FWAppearance.exportGenericRestyled {
            containerView.stackView.addArrangedSubview(buttonsStackView)
            buttonsStackView.widthAnchor.constraint(
                equalTo: view.safeAreaLayoutGuide.widthAnchor, constant: -2 * UIConstants.horizontalInset
            ).isActive = true
            containerView.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor).isActive = true
            containerView.scrollView.contentInset.bottom = 24
            return
        }
        view.addSubview(buttonsStackView)

        buttonsStackView.snp.makeConstraints { make in
            make.bottom.equalTo(view.safeAreaLayoutGuide).inset(UIConstants.bigOffset)
            make.trailing.equalTo(view.safeAreaLayoutGuide).inset(UIConstants.bigOffset)
            make.leading.equalTo(view.safeAreaLayoutGuide).offset(UIConstants.bigOffset)
            make.top.equalTo(containerView.snp.bottom).offset(UIConstants.bigOffset)
        }
    }

    private func setupMainActionButton() {
        if let mainActionButton = mainActionButton {
            buttonsStackView.removeArrangedSubview(mainActionButton)
            mainActionButton.removeFromSuperview()
        }

        let button = uiFactory.createMainActionButton()
        buttonsStackView.addArrangedSubview(button)

        button.snp.makeConstraints { make in
            make.height.equalTo(UIConstants.actionHeight)
        }

        button.addTarget(
            self,
            action: #selector(actionMain),
            for: .touchUpInside
        )

        button.imageWithTitleView?.title = mainOptionTitle?.value(for: selectedLocale)

        mainActionButton = button
    }

    private func setupExportSubstrateButton() {
        if let exportSubstrateButton = exportSubstrateButton {
            buttonsStackView.removeArrangedSubview(exportSubstrateButton)
            exportSubstrateButton.removeFromSuperview()
        }

        let button = uiFactory.createMainActionButton()
        buttonsStackView.addArrangedSubview(button)

        button.snp.makeConstraints { make in
            make.height.equalTo(UIConstants.actionHeight)
        }

        button.addTarget(
            self,
            action: #selector(exportSubstrateButtonClicked),
            for: .touchUpInside
        )

        button.imageWithTitleView?.title = R.string.localizable
            .exportSubstrateTitle(preferredLanguages: selectedLocale.rLanguages)

        exportSubstrateButton = button
    }

    private func setupExportEthereumButton() {
        if let exportEthereumButton = exportEthereumButton {
            buttonsStackView.removeArrangedSubview(exportEthereumButton)
            exportEthereumButton.removeFromSuperview()
        }

        let button = uiFactory.createMainActionButton()
        buttonsStackView.addArrangedSubview(button)

        button.snp.makeConstraints { make in
            make.height.equalTo(UIConstants.actionHeight)
        }

        button.addTarget(
            self,
            action: #selector(exportEthereumButtonClicked),
            for: .touchUpInside
        )

        button.imageWithTitleView?.title = R.string.localizable
            .exportEthereumTitle(preferredLanguages: selectedLocale.rLanguages)

        exportEthereumButton = button
    }

    private func setupAnimatingView() {
        let view = UIView()
        view.translatesAutoresizingMaskIntoConstraints = false
        view.backgroundColor = R.color.colorBlack19()
        containerView.stackView.insertSubview(view, at: 0)

        view.leadingAnchor.constraint(equalTo: containerView.stackView.leadingAnchor).isActive = true
        view.trailingAnchor.constraint(equalTo: containerView.stackView.trailingAnchor).isActive = true
        view.topAnchor.constraint(equalTo: sourceTypeView.topAnchor).isActive = true
        view.bottomAnchor.constraint(equalTo: expandableControl.bottomAnchor).isActive = true
    }

    private func setupAccessoryButton() {
        if let accessoryActionButton = accessoryActionButton {
            buttonsStackView.removeArrangedSubview(accessoryActionButton)
            accessoryActionButton.removeFromSuperview()
        }

        let button = uiFactory.createAccessoryButton()
        buttonsStackView.addArrangedSubview(button)
        button.snp.makeConstraints { make in
            make.height.equalTo(UIConstants.actionHeight)
        }

        button.addTarget(
            self,
            action: #selector(actionAccessory),
            for: .touchUpInside
        )

        accessoryActionButton = button

        button.imageWithTitleView?.title = accessoryOptionTitle?.value(for: selectedLocale)
    }

    private func setupExportDataView(_ exportViewModel: ExportGenericViewModelProtocol, after previousView: UIView) -> UIView? {
        if let mnemonicViewModel = exportViewModel as? ExportMnemonicViewModel {
            if alreadyDisplayedMnemonics?.contains(mnemonicViewModel.mnemonic) == true {
                return nil
            } else {
                if alreadyDisplayedMnemonics == nil {
                    alreadyDisplayedMnemonics = []
                }

                alreadyDisplayedMnemonics?.append(mnemonicViewModel.mnemonic)
            }
        }

        let newOptionView = exportViewModel.accept(binder: binder, locale: selectedLocale)
        if let exactView = newOptionView as? ExactMnemonicExportView {
            exactView.copyRequested = { [weak self] phrase in
                (self?.presenter as? ExactMnemonicExportCopying)?.copyExactMnemonic(phrase) == true
            }
        }
        newOptionView.backgroundColor = R.color.colorBlack19()!
        newOptionView.translatesAutoresizingMaskIntoConstraints = false

        #if DEBUG
            if let _ = exportViewModel as? ExportStringViewModel {
                let gesture = UITapGestureRecognizer(target: self, action: #selector(exportGestureHandler(_:)))
                newOptionView.addGestureRecognizer(gesture)
            }
        #endif

        insert(subview: newOptionView, after: previousView)

        newOptionView.widthAnchor.constraint(
            equalTo: view.safeAreaLayoutGuide.widthAnchor,
            constant: -2.0 * UIConstants.horizontalInset
        ).isActive = true

        return newOptionView
    }

    private func setupContainerView() {
        containerView = ScrollableContainerView()
        containerView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(containerView)

        containerView.stackView.spacing = Constants.verticalSpacing

        containerView.snp.makeConstraints { make in
            make.top.equalToSuperview()
            make.leading.trailing.equalTo(view.safeAreaLayoutGuide)
        }

        var inset = containerView.scrollView.contentInset
        inset.top = Constants.topInset
        containerView.scrollView.contentInset = inset
    }

    private func setupSourceTypeView() {
        let view = uiFactory.createDetailsView(with: .smallIconTitleSubtitle, filled: true)
        view.backgroundColor = R.color.colorBlack19()!
        view.translatesAutoresizingMaskIntoConstraints = false
        containerView.stackView.addArrangedSubview(view)
        containerView.stackView.setCustomSpacing(Constants.verticalSpacing, after: view)

        view.widthAnchor.constraint(
            equalTo: self.view.safeAreaLayoutGuide.widthAnchor,
            constant: -2.0 * UIConstants.horizontalInset
        ).isActive = true

        view.heightAnchor.constraint(equalToConstant: UIConstants.triangularedViewHeight).isActive = true

        sourceTypeView = view
    }

    private func setupExpandableActionView() {
        let view = uiFactory.createExpandableActionControl()
        view.backgroundColor = R.color.colorBlack19()
        view.translatesAutoresizingMaskIntoConstraints = false
        containerView.stackView.addArrangedSubview(view)

        containerView.stackView.setCustomSpacing(0.0, after: view)

        view.widthAnchor.constraint(
            equalTo: self.view.safeAreaLayoutGuide.widthAnchor,
            constant: -2.0 * UIConstants.horizontalInset
        ).isActive = true

        view.heightAnchor.constraint(equalToConstant: UIConstants.expandableViewHeight).isActive = true

        view.addTarget(
            self,
            action: #selector(actionToggleExpandableControl),
            for: .touchUpInside
        )

        expandableControl = view

        let bottomSeparator = uiFactory.createSeparatorView()
        bottomSeparator.translatesAutoresizingMaskIntoConstraints = false
        containerView.stackView.addArrangedSubview(bottomSeparator)

        bottomSeparator.widthAnchor.constraint(
            equalTo: self.view.safeAreaLayoutGuide.widthAnchor,
            constant: -2.0 * UIConstants.horizontalInset
        ).isActive = true
        bottomSeparator.heightAnchor.constraint(equalToConstant: UIConstants.formSeparatorWidth).isActive = true
        separatorView = bottomSeparator
    }

    private func setupAdvancedContainerView(
        with viewModel: MultipleExportGenericViewModelProtocol,
        locale: Locale
    ) {
        var views: [UIView] = []

        for exportViewModel in viewModel.viewModels {
            let containerView = uiFactory.createVerticalStackView(spacing: 8)

            self.containerView.stackView.addArrangedSubview(containerView)

            containerView.widthAnchor.constraint(
                equalTo: view.safeAreaLayoutGuide.widthAnchor,
                constant: -2.0 * UIConstants.horizontalInset
            ).isActive = true

            var subviews: [UIView] = []

            if let cryptoType = exportViewModel.cryptoType {
                let cryptoTypeView = setupCryptoTypeView(
                    cryptoType: cryptoType,
                    advancedContainerView: containerView,
                    locale: locale,
                    isEthereum: exportViewModel.ethereumBased
                )
                subviews.append(cryptoTypeView)
            }

            if let derivationPath = exportViewModel.derivationPath {
                let derivationPathView = setupDerivationView(
                    derivationPath,
                    advancedContainerView: containerView,
                    locale: locale,
                    isEthereum: exportViewModel.ethereumBased
                )
                subviews.append(derivationPathView)
            }

            _ = subviews.reduce(nil) { (_: UIView?, subview: UIView) in
                subview.heightAnchor
                    .constraint(equalToConstant: UIConstants.triangularedViewHeight).isActive = true
                return subview
            }

            views.append(containerView)
        }

        advancedContainerViews = views
        expandableControl.isHidden = advancedContainerViews?.isEmpty == true
    }

    private func setupCryptoTypeView(
        cryptoType: CryptoType,
        advancedContainerView: UIStackView,
        locale: Locale,
        isEthereum: Bool
    ) -> UIView {
        let cryptoView = uiFactory.createDetailsView(with: .largeIconTitleSubtitle, filled: true)
        cryptoView.translatesAutoresizingMaskIntoConstraints = false
        advancedContainerView.addArrangedSubview(cryptoView)

        cryptoView.title = isEthereum
            ? R.string.localizable.ethereumCryptoType(preferredLanguages: locale.rLanguages)
            : R.string.localizable.substrateCryptoType(preferredLanguages: locale.rLanguages)

        cryptoView.subtitle = cryptoType.titleForLocale(locale) + " | " + cryptoType.subtitleForLocale(locale)

        return cryptoView
    }

    private func setupDerivationView(
        _ path: String,
        advancedContainerView: UIStackView,
        locale: Locale,
        isEthereum: Bool
    ) -> UIView {
        let derivationPathView = uiFactory.createDetailsView(with: .largeIconTitleSubtitle, filled: true)
        derivationPathView.translatesAutoresizingMaskIntoConstraints = false
        advancedContainerView.addArrangedSubview(derivationPathView)

        derivationPathView.title = isEthereum
            ? R.string.localizable.ethereumSecretDerivationPath(preferredLanguages: locale.rLanguages)
            : R.string.localizable.substrateSecretDerivationPath(preferredLanguages: locale.rLanguages)
        derivationPathView.subtitle = path

        return derivationPathView
    }

    private func setupNetworkView(
        chain: ChainModel,
        locale: Locale
    ) -> DetailsTriangularedView {
        let networkView = uiFactory.createDetailsView(with: .smallIconTitleSubtitle, filled: true)
        networkView.translatesAutoresizingMaskIntoConstraints = false
        containerView.stackView.addArrangedSubview(networkView)

        networkView.title = R.string.localizable
            .commonNetwork(preferredLanguages: locale.rLanguages)
        networkView.subtitle = chain.name
        if let iconUrl = chain.icon {
            let remoteImage = RemoteImageViewModel(url: iconUrl)
            remoteImage.loadBalanceListIcon(
                on: networkView.iconView,
                animated: false
            )
        }

        networkView.widthAnchor.constraint(
            equalTo: view.safeAreaLayoutGuide.widthAnchor,
            constant: -2.0 * UIConstants.horizontalInset
        ).isActive = true

        networkView.heightAnchor.constraint(equalToConstant: UIConstants.triangularedViewHeight).isActive = true
        return networkView
    }

    private func insert(subview: UIView, after view: UIView) {
        guard let index = containerView.stackView.arrangedSubviews
            .firstIndex(where: { $0 === view })
        else {
            return
        }

        containerView.stackView.insertArrangedSubview(subview, at: index + 1)
    }

    private func setAdvancedContainer(visibility: Bool) {
        advancedContainer?.isHidden = !visibility
        let hasAdvancedDetails = visibility && advancedContainerViews?.isEmpty == false
        expandableControl.isHidden = !hasAdvancedDetails
        separatorView?.isHidden = !hasAdvancedDetails
    }
}

extension ExportGenericViewController: Localizable {
    func applyLocalization() {
        if isViewLoaded {
            setupLocalization()
            view.setNeedsLayout()
        }
    }
}

extension ExportGenericViewController: ExportGenericViewProtocol {
    func showBackupStatusFailure(retry: @escaping () -> Void) {
        backupFailureView?.removeFromSuperview()
        let status = UIStackView()
        status.axis = .vertical
        status.spacing = 12
        let message = UILabel()
        message.text = R.string.localizable.backupStatusSaveFailed(preferredLanguages: selectedLocale.rLanguages)
        message.font = UIFont.preferredFont(forTextStyle: .body, compatibleWith: traitCollection)
        message.adjustsFontForContentSizeCategory = true
        message.textColor = R.color.colorWhite()
        message.numberOfLines = 0
        message.lineBreakMode = .byWordWrapping
        message.setContentCompressionResistancePriority(.required, for: .vertical)
        message.accessibilityIdentifier = "BackupStatusFailure"
        status.addArrangedSubview(message)
        for (title, identifier, action) in [
            (
                R.string.localizable.commonRetry(preferredLanguages: selectedLocale.rLanguages),
                "BackupStatusRetry", Optional(retry)
            ),
            (
                R.string.localizable.commonCancel(preferredLanguages: selectedLocale.rLanguages),
                "BackupStatusCancel", nil
            )
        ] {
            let button = UIButton(type: .system)
            var configuration = UIButton.Configuration.filled()
            configuration.title = title
            configuration.baseBackgroundColor = R.color.colorPink()
            configuration.baseForegroundColor = R.color.colorWhite()
            configuration.contentInsets = NSDirectionalEdgeInsets(top: 12, leading: 12, bottom: 12, trailing: 12)
            button.configuration = configuration
            button.titleLabel?.numberOfLines = 0
            button.accessibilityIdentifier = identifier
            button.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
            button.addAction(UIAction { [weak self, weak status] _ in
                status?.removeFromSuperview()
                self?.backupFailureView = nil
                action?()
            }, for: .touchUpInside)
            status.addArrangedSubview(button)
        }
        containerView.stackView.addArrangedSubview(status)
        status.widthAnchor.constraint(equalTo: containerView.stackView.widthAnchor).isActive = true
        backupFailureView = status
        revealBackupFailure(message)
    }

    private func revealBackupFailure(_ message: UILabel) {
        view.layoutIfNeeded()
        let scroll = containerView.scrollView
        let top = message.convert(message.bounds, to: scroll).minY - scroll.adjustedContentInset.top
        let bottom = max(
            -scroll.adjustedContentInset.top,
            scroll.contentSize.height - scroll.bounds.height + scroll.adjustedContentInset.bottom
        )
        scroll.setContentOffset(CGPoint(x: 0, y: min(top, bottom)), animated: false)
        UIAccessibility.post(notification: .layoutChanged, argument: message)
    }

    func set(viewModel: MultipleExportGenericViewModelProtocol) {
        self.viewModel = viewModel

        guard let locale = localizationManager?.selectedLocale else {
            return
        }

        updateFromViewModel(locale)
    }
}

/// Keeps a recovery phrase, raw seed or private key out of screen recordings and mirrored
/// displays, and warns after a screenshot. A screen that shows a secret owns one guard,
/// passes it the views that hold the secret after every rebuild, and runs it while visible.
/// Covers exist only while the screen is captured, so the normal layout is never changed.
final class SecretCaptureGuard: SheetAlertPresentable {
    private struct Secret {
        weak var view: UIView?
    }

    private weak var owner: ControllerBackedProtocol?
    private let languages: () -> [String]?
    private let notificationCenter: NotificationCenter
    private let isCaptured: (UIViewController) -> Bool
    private var secrets: [Secret] = []
    private var covers: [UIView] = []
    private var observers: [NSObjectProtocol] = []

    init(
        owner: ControllerBackedProtocol,
        languages: @escaping () -> [String]?,
        notificationCenter: NotificationCenter = .default,
        isCaptured: @escaping (UIViewController) -> Bool = SecretCaptureGuard.isScreenCaptured
    ) {
        self.owner = owner
        self.languages = languages
        self.notificationCenter = notificationCenter
        self.isCaptured = isCaptured
    }

    deinit {
        observers.forEach { notificationCenter.removeObserver($0) }
    }

    /// True while the screen is recorded, mirrored or sent over AirPlay.
    static func isScreenCaptured(_ controller: UIViewController) -> Bool {
        controller.viewIfLoaded?.window?.windowScene?.screen.isCaptured ?? UIScreen.main.isCaptured
    }

    /// Replaces the protected views; call it whenever the screen rebuilds them.
    func protect(_ views: [UIView]) {
        removeCovers()
        secrets = views.map { Secret(view: $0) }
        update()
    }

    func start() {
        if observers.isEmpty {
            observers = [
                notificationCenter.addObserver(
                    forName: UIScreen.capturedDidChangeNotification,
                    object: nil,
                    queue: nil
                ) { [weak self] _ in
                    guard Thread.isMainThread else {
                        DispatchQueue.main.async { self?.update() }
                        return
                    }
                    self?.update()
                },
                notificationCenter.addObserver(
                    forName: UIApplication.userDidTakeScreenshotNotification,
                    object: nil,
                    queue: nil
                ) { [weak self] _ in
                    DispatchQueue.main.async { self?.warnAfterScreenshot() }
                }
            ]
        }
        update()
    }

    func stop() {
        observers.forEach { notificationCenter.removeObserver($0) }
        observers.removeAll()
    }

    /// Covers every protected view while the screen is captured and removes the covers after.
    func update() {
        removeCovers()
        guard let controller = owner?.controller, isCaptured(controller) else {
            return
        }
        let note = R.string.localizable.secretCaptureHidden(preferredLanguages: languages())
        for secret in secrets {
            guard let view = secret.view, let host = view.superview else {
                continue
            }
            let cover = SecretCaptureCover(note: note)
            host.addSubview(cover)
            NSLayoutConstraint.activate([
                cover.leadingAnchor.constraint(equalTo: view.leadingAnchor),
                cover.trailingAnchor.constraint(equalTo: view.trailingAnchor),
                cover.topAnchor.constraint(equalTo: view.topAnchor),
                cover.bottomAnchor.constraint(equalTo: view.bottomAnchor)
            ])
            // Nothing under the cover is read aloud into the recording either, and typing
            // stops: key previews would show what goes on under the cover.
            view.accessibilityElementsHidden = true
            view.endEditing(true)
            covers.append(cover)
        }
    }

    private func removeCovers() {
        covers.forEach { $0.removeFromSuperview() }
        covers.removeAll()
        secrets.forEach { $0.view?.accessibilityElementsHidden = false }
    }

    private func warnAfterScreenshot() {
        // Never stacks on, or blocks, a sheet or transition the screen itself started.
        guard let owner, owner.controller.viewIfLoaded?.window != nil,
              owner.controller.presentedViewController == nil,
              owner.controller.transitionCoordinator == nil,
              secrets.contains(where: { $0.view?.window != nil })
        else {
            return
        }
        let preferredLanguages = languages()
        present(
            message: R.string.localizable.secretScreenshotMessage(preferredLanguages: preferredLanguages),
            title: R.string.localizable.commonNoScreenshotTitle(preferredLanguages: preferredLanguages),
            closeAction: R.string.localizable.commonClose(preferredLanguages: preferredLanguages),
            from: owner
        )
    }
}

private final class SecretCaptureCover: UIView {
    init(note: String) {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        backgroundColor = R.color.colorBlack19()
        clipsToBounds = true

        let label = UILabel()
        label.translatesAutoresizingMaskIntoConstraints = false
        label.text = note
        label.textColor = R.color.colorWhite()
        label.textAlignment = .center
        label.numberOfLines = 3
        label.font = UIFont.preferredFont(forTextStyle: .footnote)
        label.adjustsFontForContentSizeCategory = true
        label.adjustsFontSizeToFitWidth = true
        label.minimumScaleFactor = 0.5
        label.accessibilityIdentifier = "SecretCaptureNote"
        addSubview(label)
        NSLayoutConstraint.activate([
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: UIConstants.horizontalInset),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -UIConstants.horizontalInset),
            label.topAnchor.constraint(greaterThanOrEqualTo: topAnchor),
            label.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor)
        ])
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}
