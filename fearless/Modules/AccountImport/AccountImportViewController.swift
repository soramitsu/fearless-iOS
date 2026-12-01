import SnapKit
import SoraFoundation
import SoraUI
import UIKit

final class AccountImportViewController: UIViewController, ViewHolder {
    enum Constants {
        static let imageSize = CGSize(width: 15, height: 15)
    }

    typealias RootViewType = AccountImportViewLayout

    private let presenter: AccountImportPresenterProtocol
    private var substrateDerivationPathModel: InputViewModelProtocol?
    private var ethereumDerivationPathModel: InputViewModelProtocol?
    private var usernameViewModel: InputViewModelProtocol?
    private var passwordViewModel: InputViewModelProtocol?
    private var sourceViewModel: InputViewModelProtocol?
    private var selectedSource: AccountImportSource?
    private var selectedChainType: AccountCreateChainType?
    private var isFirstLayoutCompleted: Bool = false
    private var importPending = false
    private var importCommitted = false
    private var importContainerInteraction: [(UIView, Bool)]?
    var keyboardHandler: KeyboardHandler?

    /// The phrase or raw seed being typed.
    private lazy var captureGuard = SecretCaptureGuard(
        owner: self,
        languages: { [weak self] in self?.locale.rLanguages }
    )

    private var locale: Locale {
        localizationManager?.selectedLocale ?? Locale.current
    }

    init(presenter: AccountImportPresenterProtocol) {
        self.presenter = presenter
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func loadView() {
        view = AccountImportViewLayout()
    }

    override func viewDidLoad() {
        super.viewDidLoad()

        setupActions()
        setupLocalization()

        presenter.setup()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        setupKeyboardHandler()

        navigationController?.isNavigationBarHidden = false
        captureGuard.start()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        (presenter as? AccountImportPresentationOwning)?.resumeImportPresentation()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        (presenter as? AccountImportPresentationOwning)?.suspendPendingImportPresentation()
        if isMovingFromParent || isBeingDismissed || navigationController?.isBeingDismissed == true {
            (presenter as? NativeTonImportLifecycleOwning)?.cancelPendingNativeTonImport()
        }
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        clearKeyboardHandler()
        captureGuard.stop()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        isFirstLayoutCompleted = true
    }
}

private extension AccountImportViewController {
    func setupActions() {
        rootView.usernameTextField.animatedInputField.delegate = self
        rootView.passwordTextField.animatedInputField.delegate = self
        rootView.substrateDerivationPathField.delegate = self
        rootView.ethereumDerivationPathField.delegate = self
        rootView.textView.delegate = self

        rootView.usernameTextField.animatedInputField
            .addTarget(self, action: #selector(actionNameTextFieldChanged), for: .editingChanged)
        rootView.passwordTextField.animatedInputField
            .addTarget(self, action: #selector(actionPasswordTextFieldChanged), for: .editingChanged)
        rootView.substrateDerivationPathField
            .addTarget(self, action: #selector(substrateTextFieldEditingChanged), for: .editingChanged)
        rootView.ethereumDerivationPathField
            .addTarget(self, action: #selector(ethereumTextFieldEditingChanged), for: .editingChanged)

        rootView.sourceTypeView.actionControl.addTarget(
            self,
            action: #selector(actionOpenSourceType),
            for: .valueChanged
        )

        rootView.substrateCryptoTypeView.actionControl.addTarget(
            self,
            action: #selector(actionOpenCryptoType),
            for: .valueChanged
        )

        rootView.uploadView.addTarget(self, action: #selector(actionUpload), for: .touchUpInside)
        rootView.nextButton.addTarget(self, action: #selector(actionNext), for: .touchUpInside)
    }

    func setupLocalization() {
        if let sourceSelection = sourceSelection {
            rootView.sourceTypeView.actionControl.contentView.subtitleLabelView.text =
                sourceSelection.type.titleForLocale(locale)
            rootView.sourceTypeView.actionControl.sizeToFit()
            rootView.uploadView.title = sourceSelection.chainType.includeSubstrate
                ? R.string.localizable.importSubstrateRecoveryJson(preferredLanguages: locale.rLanguages)
                : R.string.localizable.importEthereumRecoveryJson(preferredLanguages: locale.rLanguages)
        }
        if isViewLoaded {
            rootView.locale = locale
            view.setNeedsLayout()
        }
        switch presenter.flow {
        case .wallet:
            title = R.string.localizable.importWallet(preferredLanguages: locale.rLanguages)
        case .chain:
            title = R.string.localizable.onboardingRestoreAccount(preferredLanguages: locale.rLanguages)
        }

        if !rootView.uploadViewContainer.isHidden {
            updateUploadView()
        }
        refreshLocalizedInputCaptions()
    }

    func refreshLocalizedInputCaptions() {
        if let source = selectedSource {
            rootView.sourceTypeView.actionControl.contentView.subtitleLabelView.text = source.titleForLocale(locale)
            rootView.sourceTypeView.invalidateLayout()
        }
        if let chain = selectedChainType {
            rootView.uploadView.title = chain.includeSubstrate ?
                R.string.localizable.importSubstrateRecoveryJson(preferredLanguages: locale.rLanguages) :
                R.string.localizable.importEthereumRecoveryJson(preferredLanguages: locale.rLanguages)
        }
        let substrate = R.string.localizable.substrateSecretDerivationPath(preferredLanguages: locale.rLanguages)
        let ethereum = R.string.localizable.ethereumSecretDerivationPath(preferredLanguages: locale.rLanguages)
        rootView.substrateDerivationPathField.accessibilityLabel = substrate
        rootView.ethereumDerivationPathField.accessibilityLabel = ethereum
        rootView.substrateDerivationPathField.attributedPlaceholder = NSAttributedString(
            string: substrate,
            attributes: [.foregroundColor: R.color.colorGray()!]
        )
        rootView.ethereumDerivationPathField.attributedPlaceholder = NSAttributedString(
            string: ethereum,
            attributes: [.foregroundColor: R.color.colorGray()!]
        )
        if let model = substrateDerivationPathModel {
            rootView.substrateDerivationPathLabel.text = R.string.localizable.example(
                model.placeholder,
                preferredLanguages: locale.rLanguages
            )
        }
        if let model = ethereumDerivationPathModel {
            rootView.ethereumDerivationPathLabel.text = R.string.localizable.example(
                model.placeholder,
                preferredLanguages: locale.rLanguages
            )
        }
    }

    func updateNextButton() {
        if importPending || importCommitted {
            rootView.nextButton.set(enabled: importCommitted)
            return
        }
        var isEnabled = true

        if let viewModel = sourceViewModel, viewModel.inputHandler.required {
            let uploadViewActive = !rootView.uploadViewContainer.isHidden
            let textViewActive = !rootView.textViewContainer.isHidden
            if uploadViewActive {
                isEnabled = isEnabled && sourceViewModel?.inputHandler.normalizedValue.isNotEmpty ?? false
            } else if textViewActive {
                isEnabled = isEnabled && viewModel.inputHandler.normalizedValue.isNotEmpty
            }
        }

        if let viewModel = usernameViewModel, viewModel.inputHandler.required {
            isEnabled = isEnabled && !(rootView.usernameTextField.text?.isEmpty ?? true)
        }

        if let viewModel = passwordViewModel, viewModel.inputHandler.required {
            isEnabled = isEnabled && !(rootView.passwordTextField.text?.isEmpty ?? true)
        }

        if let viewModel = substrateDerivationPathModel, viewModel.inputHandler.required {
            isEnabled = isEnabled && !(rootView.substrateDerivationPathField.text?.isEmpty ?? true)
        }

        if let viewModel = ethereumDerivationPathModel, viewModel.inputHandler.required {
            isEnabled = isEnabled && !(rootView.ethereumDerivationPathField.text?.isEmpty ?? true)
        }

        rootView.nextButton.set(enabled: isEnabled)
    }

    func updateUploadView() {
        if let viewModel = sourceViewModel, !viewModel.inputHandler.normalizedValue.isEmpty {
            rootView.uploadView.subtitleLabel?.textColor = R.color.colorWhite()
            rootView.uploadView.subtitle = viewModel.inputHandler.normalizedValue
        } else {
            rootView.uploadView.subtitleLabel?.textColor = R.color.colorLightGray()

            rootView.uploadView.subtitle = R.string.localizable.recoverJsonHint(preferredLanguages: locale.rLanguages)
        }
    }

    @objc func actionNameTextFieldChanged() {
        if usernameViewModel?.inputHandler.value != rootView.usernameTextField.text {
            rootView.usernameTextField.text = usernameViewModel?.inputHandler.value
        }

        updateNextButton()
    }

    @objc func actionPasswordTextFieldChanged() {
        if passwordViewModel?.inputHandler.value != rootView.passwordTextField.text {
            rootView.passwordTextField.text = passwordViewModel?.inputHandler.value
        }

        updateNextButton()
    }

    @objc func substrateTextFieldEditingChanged() {
        if substrateDerivationPathModel?.inputHandler.value != rootView.substrateDerivationPathField.text {
            rootView.substrateDerivationPathField.text = substrateDerivationPathModel?.inputHandler.value
        }

        updateNextButton()
    }

    @objc func ethereumTextFieldEditingChanged() {
        if ethereumDerivationPathModel?.inputHandler.value != rootView.ethereumDerivationPathField.text {
            rootView.ethereumDerivationPathField.text = ethereumDerivationPathModel?.inputHandler.value
        }

        updateNextButton()
    }

    @objc func actionUpload() {
        presenter.activateUpload()
    }

    @objc func actionOpenSourceType() {
        if rootView.sourceTypeView.actionControl.isActivated {
            presenter.selectSourceType()
        }
    }

    @objc func actionOpenCryptoType() {
        if rootView.substrateCryptoTypeView.actionControl.isActivated {
            presenter.selectCryptoType()
        }
    }

    @objc func actionNext() {
        presenter.proceed()
    }
}

extension AccountImportViewController: AccountImportViewProtocol {
    func setUniqueChain(viewModel: UniqueChainViewModel) {
        rootView.chainViewContainer.isHidden = false
        rootView.chainView.actionControl.contentView.subtitleLabelView.text = viewModel.text
        rootView.chainView.invalidateLayout()
        let imageView = rootView.chainView.actionControl.contentView.subtitleImageView
        viewModel.icon?.loadImage(
            on: imageView,
            targetSize: Constants.imageSize,
            animated: true
        )
    }

    func show(chainType: AccountCreateChainType) {
        rootView.set(chainType: chainType)
    }

    func setSource(type: AccountImportSource, chainType: AccountCreateChainType, selectable: Bool) {
        selectedSource = type
        selectedChainType = chainType
        switch type {
        case .mnemonic, .legacyTonMnemonic:
            rootView
                .setAdvancedVisibility(type == .mnemonic && (chainType.includeSubstrate || chainType.includeEthereum))

            rootView.textViewContainer.isHidden = false

            rootView.passwordContainerView.isHidden = true
            rootView.uploadViewContainer.isHidden = true
        case .seed:
            switch chainType {
            case .substrate, .both:
                rootView.setAdvancedVisibility(true)
            case .ethereum, .universal:
                rootView.setAdvancedVisibility(false)
            }
            rootView.textViewContainer.isHidden = false

            rootView.passwordContainerView.isHidden = true
            rootView.uploadViewContainer.isHidden = true
        case .keystore:
            rootView.setAdvancedVisibility(false)

            rootView.textViewContainer.isHidden = true

            rootView.passwordContainerView.isHidden = false
            rootView.uploadViewContainer.isHidden = false

            rootView.passwordTextField.text = nil
            rootView.textView.text = nil
        }
        // The phrase or seed editor, the chosen keystore (shown verbatim; it can hold an
        // unencrypted key) and the derivation paths (which can hold a password). Hidden
        // arranged subviews collapse, so their covers do too.
        captureGuard.protect([rootView.textViewContainer, rootView.uploadViewContainer, rootView.advancedContainerView])

        rootView.warningContainerView.isHidden = true

        rootView.expandableControl.deactivate(animated: false)
        rootView.advancedContainerView.isHidden = true

        rootView.sourceTypeView.actionControl.contentView.subtitleLabelView.text = type.titleForLocale(locale)
        rootView.sourceTypeView.actionControl.sizeToFit()
        rootView.sourceTypeView.invalidateLayout()
        if selectable {
            rootView.sourceTypeView.enable()
        } else {
            rootView.sourceTypeView.disable()
        }
        rootView.uploadView.title =
            chainType.includeSubstrate ? R.string.localizable
                .importSubstrateRecoveryJson(preferredLanguages: locale.rLanguages) :
                R.string.localizable.importEthereumRecoveryJson(preferredLanguages: locale.rLanguages)

        rootView.substrateCryptoTypeView.actionControl.contentView.invalidateLayout()
        rootView.substrateCryptoTypeView.actionControl.invalidateLayout()
        rootView.substrateCryptoTypeView.actionControl.contentView.invalidateLayout()
    }

    func setSource(viewModel: InputViewModelProtocol) {
        sourceViewModel = viewModel
        rootView.textView.accessibilityLabel = viewModel.placeholder

        if !rootView.uploadViewContainer.isHidden {
            updateUploadView()
        } else {
            if rootView.textView.text != viewModel.inputHandler.value {
                rootView.textView.text = viewModel.inputHandler.value
            }
            rootView.textPlaceholderLabel.text = viewModel.placeholder
        }

        rootView.updateTextViewPlaceholder()
        updateNextButton()
    }

    func setName(viewModel: InputViewModelProtocol, visible: Bool) {
        usernameViewModel = viewModel

        rootView.usernameTextField.text = viewModel.inputHandler.value
        if viewModel.inputHandler.value.isEmpty {
            rootView.usernameTextField.enable()
        } else {
            rootView.usernameTextField.disable()
        }

        rootView.setUsernameVisibility(visible)

        updateNextButton()
    }

    func setPassword(viewModel: InputViewModelProtocol) {
        passwordViewModel = viewModel

        rootView.passwordTextField.text = viewModel.inputHandler.value
        rootView.passwordTextField.isUserInteractionEnabled = viewModel.inputHandler.value.isEmpty

        updateNextButton()
    }

    func setSelectedCrypto(model: SelectableViewModel<TitleWithSubtitleViewModel>) {
        let title = "\(model.underlyingViewModel.title) | \(model.underlyingViewModel.subtitle)"

        rootView.substrateCryptoTypeView.actionControl.contentView.subtitleLabelView.text = title

        if model.selectable {
            rootView.substrateCryptoTypeView.enable()
        } else {
            rootView.substrateCryptoTypeView.disable()
        }

        rootView.substrateCryptoTypeView.actionControl.contentView.invalidateLayout()
        rootView.substrateCryptoTypeView.actionControl.invalidateLayout()
        rootView.substrateCryptoTypeView.invalidateLayout()
    }

    func bind(substrateViewModel: InputViewModelProtocol) {
        substrateDerivationPathModel = substrateViewModel

        rootView.substrateDerivationPathField.text = substrateViewModel.inputHandler.value

        let attributedPlaceholder = NSAttributedString(
            string: R.string.localizable.substrateSecretDerivationPath(
                preferredLanguages: locale.rLanguages
            ),
            attributes: [.foregroundColor: R.color.colorGray()!]
        )
        rootView.substrateDerivationPathField.attributedPlaceholder = attributedPlaceholder
        rootView.substrateDerivationPathLabel.text = R.string.localizable
            .example(substrateViewModel.placeholder, preferredLanguages: locale.rLanguages)
        refreshLocalizedInputCaptions()
    }

    func bind(ethereumViewModel: InputViewModelProtocol) {
        ethereumDerivationPathModel = ethereumViewModel

        rootView.ethereumDerivationPathField.text = ethereumViewModel.inputHandler.value

        let attributedPlaceholder = NSAttributedString(
            string: R.string.localizable.ethereumSecretDerivationPath(
                preferredLanguages: locale.rLanguages
            ),
            attributes: [.foregroundColor: R.color.colorGray()!]
        )
        rootView.ethereumDerivationPathField.attributedPlaceholder = attributedPlaceholder
        rootView.ethereumDerivationPathLabel.text = R.string.localizable
            .example(ethereumViewModel.placeholder, preferredLanguages: locale.rLanguages)
        refreshLocalizedInputCaptions()
    }

    func setUploadWarning(message: String) {
        rootView.warningLabel.text = message
        rootView.warningContainerView.isHidden = false
    }

    func didCompleteSourceTypeSelection() {
        rootView.sourceTypeView.actionControl.deactivate(animated: true)
        rootView.updateInputViewState(.normal)
    }

    func didCompleteCryptoTypeSelection() {
        rootView.substrateCryptoTypeView.actionControl.deactivate(animated: true)
    }

    func didValidateSubstrateDerivationPath(_ status: FieldStatus) {
        rootView.substrateDerivationPathImage.image = status.icon
    }

    func didValidateEthereumDerivationPath(_ status: FieldStatus) {
        rootView.ethereumDerivationPathImage.image = status.icon
    }

    func didChangeState(_ state: ErrorPresentableInputField.State) {
        rootView.updateInputViewState(state)
    }
}

extension AccountImportViewController: UITextFieldDelegate {
    func textFieldDidEndEditing(_ textField: UITextField) {
        rootView.contentView.scrollView.scrollRectToVisible(textField.frame, animated: true)
        if textField == rootView.substrateDerivationPathField {
            presenter.validateSubstrateDerivationPath()
        } else if textField == rootView.ethereumDerivationPathField {
            presenter.validateEthereumDerivationPath()
        }
    }

    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        textField.resignFirstResponder()
        if textField == rootView.substrateDerivationPathField {
            presenter.validateSubstrateDerivationPath()
        } else if textField == rootView.ethereumDerivationPathField {
            presenter.validateEthereumDerivationPath()
        }
        return false
    }

    func textField(
        _ textField: UITextField,
        shouldChangeCharactersIn range: NSRange,
        replacementString string: String
    ) -> Bool {
        guard let viewModel = viewModel(for: textField) else {
            return true
        }

        let shouldApply = viewModel.inputHandler.didReceiveReplacement(string, for: range)

        if !shouldApply, textField.text != viewModel.inputHandler.value {
            textField.text = viewModel.inputHandler.value
        }

        return shouldApply
    }
}

extension AccountImportViewController: AnimatedTextFieldDelegate {
    func animatedTextFieldShouldReturn(_ textField: AnimatedTextField) -> Bool {
        textField.resignFirstResponder()
        return false
    }

    func animatedTextField(
        _ textField: AnimatedTextField,
        shouldChangeCharactersIn range: NSRange,
        replacementString string: String
    ) -> Bool {
        var viewModel: InputViewModelProtocol?

        if textField === rootView.usernameTextField.animatedInputField {
            viewModel = usernameViewModel
        } else if textField === rootView.passwordTextField.animatedInputField {
            viewModel = passwordViewModel
        }

        guard let currentViewModel = viewModel else {
            return true
        }

        let shouldApply = currentViewModel.inputHandler.didReceiveReplacement(string, for: range)

        if !shouldApply, textField.text != currentViewModel.inputHandler.value {
            textField.text = currentViewModel.inputHandler.value
            updateNextButton()
        }

        return shouldApply
    }
}

extension AccountImportViewController: UITextViewDelegate {
    func textViewDidChange(_ textView: UITextView) {
        if let model = sourceViewModel,
           model.inputHandler.value != textView.text {
            model.inputHandler.changeValue(to: textView.text)
            presenter.validateInput(value: model.inputHandler.normalizedValue)
        }

        rootView.updateTextViewPlaceholder()
        updateNextButton()
    }

    func textView(
        _ textView: UITextView,
        shouldChangeTextIn range: NSRange,
        replacementText text: String
    ) -> Bool {
        if text == String.returnKey {
            textView.resignFirstResponder()
            return false
        }

        guard let model = sourceViewModel else {
            return false
        }

        let shouldApply = model.inputHandler.didReceiveReplacement(text, for: range)

        if !shouldApply, textView.text != model.inputHandler.value {
            textView.text = model.inputHandler.value
        }

        presenter.validateInput(value: model.inputHandler.normalizedValue)

        return shouldApply
    }
}

extension AccountImportViewController: KeyboardViewAdoptable {
    var target: Constraint? {
        rootView.keyboardAdoptableConstraint
    }

    var shouldApplyKeyboardFrame: Bool {
        isFirstLayoutCompleted
    }

    func offsetFromKeyboardWithInset(_: CGFloat) -> CGFloat {
        rootView.adaptiveEntry ? 0 : UIConstants.bigOffset
    }

    func updateWhileKeyboardFrameChanging(_ frame: CGRect) {
        if rootView.adaptiveEntry {
            rootView.contentView.scrollView.contentInset.bottom = 0
            if let responder = rootView.firstResponder {
                let rect = responder.convert(responder.bounds, to: rootView.contentView.scrollView)
                rootView.contentView.scrollView.scrollRectToVisible(rect.insetBy(dx: 0, dy: -8), animated: true)
            }
            return
        }
        if let responder = rootView.firstResponder {
            var inset = rootView.contentView.scrollView.contentInset
            var responderFrame: CGRect
            responderFrame = responder.convert(responder.frame, to: rootView.contentView.scrollView)

            if frame.height == 0 {
                inset.bottom = 0
                rootView.contentView.scrollView.contentInset = inset
            } else {
                inset.bottom = frame.height
                rootView.contentView.scrollView.contentInset = inset
            }
            rootView.contentView.scrollView.scrollRectToVisible(responderFrame, animated: true)
        }
    }
}

extension AccountImportViewController: Localizable {
    func applyLocalization() {
        if isViewLoaded {
            setupLocalization()
            view.setNeedsLayout()
        }
    }
}

private extension AccountImportViewController {
    func viewModel(for field: UITextField) -> InputViewModelProtocol? {
        if field == rootView.substrateDerivationPathField {
            return substrateDerivationPathModel
        } else if field == rootView.ethereumDerivationPathField {
            return ethereumDerivationPathModel
        }
        return nil
    }
}

/// Keeps the acknowledged import visible without allowing the form to imply that
/// editing it will replace an already committed wallet when Continue is tapped.
protocol AccountImportPersistenceView: AnyObject {
    func bindImportPersistence(pending: Bool, committed: Bool)
}

extension AccountImportViewController: AccountImportPersistenceView {
    func bindImportPersistence(pending: Bool, committed: Bool) {
        importPending = pending
        importCommitted = committed
        if pending || committed {
            view.endEditing(true)
            if importContainerInteraction == nil {
                importContainerInteraction = rootView.contentView.stackView.arrangedSubviews
                    .filter { $0 !== rootView.nextButton }
                    .map { ($0, $0.isUserInteractionEnabled) }
            }
            importContainerInteraction?.forEach { $0.0.isUserInteractionEnabled = false }
        } else {
            importContainerInteraction?.forEach { $0.0.isUserInteractionEnabled = $0.1 }
            importContainerInteraction = nil
        }
        updateNextButton()
    }
}
