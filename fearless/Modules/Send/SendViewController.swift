import UIKit
import SoraFoundation
import SnapKit

final class SendViewController: UIViewController, ViewHolder {
    typealias RootViewType = SendViewLayout

    // MARK: Private properties

    private let output: SendViewOutput
    private let initialData: SendFlowInitialData

    private var amountInputViewModel: IAmountInputViewModel?

    // MARK: - Constructor

    init(
        initialData: SendFlowInitialData,
        output: SendViewOutput,
        localizationManager: LocalizationManagerProtocol?
    ) {
        self.initialData = initialData
        self.output = output
        super.init(nibName: nil, bundle: nil)
        self.localizationManager = localizationManager
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    // MARK: - Life cycle

    override func loadView() {
        view = SendViewLayout()
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        output.didLoad(view: self)
        setupLocalization()
        configure()
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(applicationDidEnterBackground),
            name: UIApplication.didEnterBackgroundNotification,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(applicationDidBecomeActive),
            name: UIApplication.didBecomeActiveNotification,
            object: nil
        )
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        setupKeyboardHandler()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        (output as? SolanaSendFormScopeManaging)?.resumeSendForm()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        let scope = output as? SolanaSendFormScopeManaging
        let navigatedAway = isMovingFromParent || isBeingDismissed ||
            navigationController?.isBeingDismissed == true ||
            (navigationController != nil && navigationController?.topViewController !== self)
        let ownedSheet = (presentedViewController as? SheetAletViewController).map {
            scope?.ownsSendFormPresentation($0.presentationID) == true
        } ?? false
        if navigatedAway || !ownedSheet {
            scope?.suspendSendForm()
        }
    }

    @objc private func applicationDidEnterBackground() {
        (output as? SolanaSendFormScopeManaging)?.suspendSendForm()
    }

    @objc private func applicationDidBecomeActive() {
        guard viewIfLoaded?.window != nil,
              navigationController == nil || navigationController?.topViewController === self else { return }
        let scope = output as? SolanaSendFormScopeManaging
        if let presentedViewController {
            guard let sheet = presentedViewController as? SheetAletViewController,
                  scope?.ownsSendFormPresentation(sheet.presentationID) == true else { return }
        }
        scope?.resumeSendForm()
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        clearKeyboardHandler()
    }

    // MARK: - Private methods

    private func setupLocalization() {
        rootView.locale = selectedLocale
    }

    private func configure() {
        let presentingTabBar = tabBarController as? MainTabBarViewController
            ?? presentingViewController as? MainTabBarViewController
            ?? presentingViewController?.tabBarController as? MainTabBarViewController
            ?? navigationController?.presentingViewController?.tabBarController as? MainTabBarViewController
            ?? navigationController?.presentingViewController as? MainTabBarViewController
        rootView.crossNetworkButton.isHidden = presentingTabBar == nil
        rootView.crossNetworkButton.addAction(UIAction { [weak self, weak presentingTabBar] _ in
            guard let self, let presentingTabBar else { return }
            (self.output as? SolanaSendFormScopeManaging)?.suspendSendForm()
            self.view.endEditing(true)
            if self.navigationController?.presentingViewController != nil {
                self.dismiss(animated: true) { presentingTabBar.select(destination: .crossChain) }
            } else {
                presentingTabBar.select(destination: .crossChain)
            }
        }, for: .touchUpInside)
        rootView.searchView.textField.delegate = self
        rootView.amountView.textField.delegate = self

        rootView.actionButton.addTarget(
            self,
            action: #selector(continueButtonClicked),
            for: .touchUpInside
        )
        rootView.navigationBar.backButton.addTarget(
            self,
            action: #selector(backButtonClicked),
            for: .touchUpInside
        )
        rootView.scanButton.addTarget(
            self,
            action: #selector(scanButtonClicked),
            for: .touchUpInside
        )
        rootView.historyButton.addTarget(
            self,
            action: #selector(historyButtonClicked),
            for: .touchUpInside
        )
        rootView.searchView.onPasteTapped = { [weak self] in
            self?.output.didTapPasteButton()
        }

        let tapGesture = UITapGestureRecognizer(target: self, action: #selector(selectNetworkClicked))
        rootView.selectNetworkView.addGestureRecognizer(tapGesture)

        rootView.amountView.selectHandler = { [weak self] in
            self?.output.didTapSelectAsset()
        }

        rootView.sendAllSwitch.addTarget(self, action: #selector(sendAllToggleSwitched), for: .valueChanged)
    }

    private func updateActionButton() {
        let isEnabled = (amountInputViewModel?.isValid == true) && rootView.searchView.textField.text?.isNotEmpty == true
        rootView.actionButton.set(enabled: isEnabled)
    }

    @objc private func continueButtonClicked() {
        output.didTapContinueButton()
    }

    @objc private func backButtonClicked() {
        output.didTapBackButton()
    }

    @objc private func scanButtonClicked() {
        output.didTapScanButton()
    }

    @objc private func historyButtonClicked() {
        output.didTapHistoryButton()
    }

    @objc private func selectNetworkClicked() {
        output.didTapSelectNetwork()
    }

    @objc private func sendAllToggleSwitched() {
        output.didSwitchSendAll(rootView.sendAllSwitch.isOn)
    }
}

// MARK: - SendViewInput

extension SendViewController: SendViewInput {
    func setInputAccessoryView(visible: Bool) {
        rootView.amountView.textField.resignFirstResponder()
        if visible {
            let accessoryView = UIFactory.default.createAmountAccessoryView(for: self, locale: selectedLocale)
            rootView.amountView.textField.inputAccessoryView = accessoryView
        } else {
            rootView.amountView.textField.inputAccessoryView = nil
        }
    }

    func didBlockUserInteractive(isUserInteractiveAmount: Bool) {
        rootView.searchView.isUserInteractionEnabled = false
        rootView.selectNetworkView.isUserInteractionEnabled = false
        rootView.amountView.selectHandler = nil
        rootView.amountView.textField.isUserInteractionEnabled = isUserInteractiveAmount
        rootView.optionsStackView.isHidden = true
        if isUserInteractiveAmount {
            rootView.amountView.textField.becomeFirstResponder()
        }
    }

    func didReceive(assetBalanceViewModel: AssetBalanceViewModelProtocol?) {
        if let assetViewModel = assetBalanceViewModel {
            rootView.bind(assetViewModel: assetViewModel)
        }
    }

    func didReceive(amountInputViewModel: IAmountInputViewModel?) {
        self.amountInputViewModel = amountInputViewModel
        if let amountViewModel = amountInputViewModel {
            amountViewModel.observable.remove(observer: self)
            amountViewModel.observable.add(observer: self)
            rootView.amountView.inputFieldText = amountViewModel.displayAmount
        }
    }

    func didReceive(selectNetworkViewModel: SelectNetworkViewModel) {
        rootView.bind(selectNetworkviewModel: selectNetworkViewModel)
    }

    func didReceive(feeViewModel: BalanceViewModelProtocol?) {
        rootView.bind(feeViewModel: feeViewModel)
    }

    func didReceive(tipViewModel: TipViewModel?) {
        rootView.bind(tipViewModel: tipViewModel)
    }

    func didReceive(scamInfo: ScamInfo?) {
        rootView.bind(scamInfo: scamInfo)
    }

    func didStartFeeCalculation() {
        rootView.actionButton.set(loading: true)
    }

    func didStopFeeCalculation() {
        rootView.actionButton.set(loading: false)
        updateActionButton()
    }

    func didStopTipCalculation() {
        updateActionButton()
    }

    func didReceive(viewModel: RecipientViewModel) {
        rootView.bind(viewModel: viewModel)
    }

    func didReceive(accountScoreViewModel: AccountScoreViewModel?) {
        rootView.bind(accountScoreViewModel: accountScoreViewModel)
    }

    func didStartLoading() {
        rootView.actionButton.set(loading: true)
    }

    func didStopLoading() {
        rootView.actionButton.set(loading: false)
        updateActionButton()
    }

    func setHistoryButton(isVisible: Bool) {
        rootView.historyButton.isHidden = !isVisible
    }

    func switchEnableSendAllState(enabled: Bool) {
        rootView.sendAllSwitch.isOn = enabled
    }

    func switchEnableSendAllVisibility(isVisible: Bool) {
        rootView.switchEnableSendAllVisibility(isVisible: isVisible)
    }
}

extension SendViewController: HiddableBarWhenPushed {}

extension SendViewController: UITextFieldDelegate {
    func textField(
        _ textField: UITextField,
        shouldChangeCharactersIn range: NSRange,
        replacementString string: String
    ) -> Bool {
        if textField == rootView.amountView.textField {
            return amountInputViewModel?.didReceiveReplacement(string, for: range) ?? false
        } else if textField == rootView.searchView.textField {
            if range.length == 1, string.isEmpty {
                output.searchTextDidChanged("")
                textField.text = ""
                return true
            } else if range.length == 0, range.location == 0, string.count > 1 {
                output.searchTextDidChanged(string)
            } else {
                return false
            }
        }
        return false
    }

    func textFieldShouldClear(_ textField: UITextField) -> Bool {
        if textField == rootView.searchView.textField {
            output.searchTextDidChanged("")
        }
        return true
    }

    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        textField.resignFirstResponder()

        guard let text = textField.text else {
            return false
        }
        if textField == rootView.searchView.textField {
            output.searchTextDidChanged(text)
        }
        return false
    }

    func textFieldDidBeginEditing(_ textField: UITextField) {
        let amountIsFirstResponder = textField == rootView.amountView.textField
        rootView.amountView.set(highlighted: amountIsFirstResponder, animated: false)
        let searchIsFirstResponder = textField == rootView.searchView.textField
        rootView.searchView.set(highlighted: searchIsFirstResponder, animated: false)
        if searchIsFirstResponder {
            textField.resignFirstResponder()
        }
    }

    func textFieldDidEndEditing(_: UITextField) {
        rootView.amountView.set(highlighted: false, animated: false)
        rootView.searchView.set(highlighted: false, animated: false)
    }
}

extension SendViewController: AmountInputAccessoryViewDelegate {
    func didSelect(on _: AmountInputAccessoryView, percentage: Float) {
        rootView.amountView.textField.resignFirstResponder()

        output.selectAmountPercentage(percentage, validate: true)
    }

    func didSelectDone(on _: AmountInputAccessoryView) {
        rootView.amountView.textField.resignFirstResponder()
    }
}

extension SendViewController: AmountInputViewModelObserver {
    func amountInputDidChange() {
        rootView.amountView.inputFieldText = amountInputViewModel?.displayAmount

        NSObject.cancelPreviousPerformRequests(
            withTarget: self,
            selector: #selector(updateAmount),
            object: nil
        )
        perform(#selector(updateAmount), with: nil, afterDelay: 0.75)
    }

    @objc private func updateAmount() {
        let amount = amountInputViewModel?.decimalAmount ?? 0.0
        output.updateAmount(amount)
    }
}

// MARK: - Localizable

extension SendViewController: Localizable {
    func applyLocalization() {
        guard isViewLoaded, FWAppearance.sendPresentationRestyled else { return }
        setupLocalization()
    }
}

extension SendViewController: KeyboardViewAdoptable {
    var target: Constraint? {
        rootView.keyboardAdoptableConstraint
    }

    func offsetFromKeyboardWithInset(_: CGFloat) -> CGFloat {
        UIConstants.bigOffset
    }

    func updateWhileKeyboardFrameChanging(_ frame: CGRect) {
        guard FWAppearance.sendPresentationRestyled else { return }
        let localFrame = view.convert(frame, from: nil)
        let overlap = frame.isEmpty ? 0 : max(0, view.bounds.maxY - localFrame.minY - view.safeAreaInsets.bottom)
        rootView.keyboardAdoptableConstraint?.update(inset: overlap)
        view.layoutIfNeeded()
        if !frame.isEmpty, rootView.amountView.textField.isFirstResponder {
            let scroll = rootView.contentView.scrollView
            scroll.scrollRectToVisible(
                rootView.amountView.textField.convert(rootView.amountView.textField.bounds, to: scroll), animated: false
            )
        }
    }

    func keyboardWillChangeFrame(notification: Notification) {
        guard FWAppearance.sendPresentationRestyled,
              let frame = notification.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? NSValue else { return }
        updateWhileKeyboardFrameChanging(frame.cgRectValue)
    }
}

extension SendViewLayout {
    func updateTypography() {
        guard FWAppearance.sendPresentationRestyled else { return }
        navigationTitleLabel.font = .fw(.titleM, locale: locale, compatibleWith: traitCollection)
        navigationBar.configureSendTitle(navigationTitleLabel, in: contentView.stackView, traits: traitCollection)
        sendAllLabel.font = .fw(.bodyM, locale: locale, compatibleWith: traitCollection)
        crossNetworkButton.titleLabel?.font = .fw(.bodyM, locale: locale, compatibleWith: traitCollection)
        amountView.configureSendPresentation(locale: locale, traits: traitCollection)
        searchView.configureSendPresentation(locale: locale, traits: traitCollection)
        selectNetworkView.configureWrapping(locale: locale, compatibleWith: traitCollection, reservesAction: true)
        [feeView, tipView].forEach { $0.configureSendPresentation(locale: locale, traits: traitCollection) }
        for item in [actionButton, scanButton, historyButton] {
            item.configureWrappingTitle(locale: locale, compatibleWith: traitCollection)
        }
        setNeedsLayout()
    }
}

/// Retain native switch drawing while providing the minimum touch target in Send's reserved row.
final class SendAllSwitch: UISwitch {
    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        guard FWAppearance.sendPresentationRestyled else { return super.point(inside: point, with: event) }
        return bounds.insetBy(dx: 0, dy: -max(0, (44 - bounds.height) / 2)).contains(point)
    }
}
