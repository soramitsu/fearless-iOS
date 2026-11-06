import UIKit
import SoraUI
import SoraFoundation

class PinSetupViewController: UIViewController, AdaptiveDesignable, NavigationDependable {
    private enum Constants {
        static var cancelBottomMargin: CGFloat = 30.0
    }

    var presenter: PinSetupPresenterProtocol!
    var mode = PinView.Mode.create

    var cancellable: Bool = false

    var mainViewAccessibilityId: String? = "MainViewAccessibilityId"
    var bgViewAccessibilityId: String? = "BgViewAccessibilityId"
    var inputFieldAccessibilityId: String? = "InputFieldAccessibilityId"
    var keyPrefixAccessibilityId: String? = "KeyPrefixAccessibilityId"
    var backspaceAccessibilityId: String? = "BackspaceAccessibilityId"

    var localizableTopTitle: LocalizableResource<String> = LocalizableResource { _ in "" }

    weak var navigationControlling: NavigationControlling?

    @IBOutlet private var titleLabel: UILabel!
    @IBOutlet private var pinView: PinView!

    @IBOutlet private var navigationBar: UINavigationBar!

    @IBOutlet private var navigationBarTop: NSLayoutConstraint!
    @IBOutlet private var pinViewTopConstraint: NSLayoutConstraint!
    @IBOutlet private var pinViewCenterConstraint: NSLayoutConstraint!

    private var cancelButton: UIButton?

    @IBOutlet var topLabel: UILabel!

    // MARK: View Setup

    override func viewDidLoad() {
        super.viewDidLoad()

        configureNavigationBar()
        configurePinView()

        if cancellable {
            configureCancelButton()
        }

        setupLocalization()
        adjustLayoutConstraints()
        setupAccessibilityIdentifiers()

        presenter.didLoad(view: self)
    }

    override func viewSafeAreaInsetsDidChange() {
        super.viewSafeAreaInsetsDidChange()
        updateNavigationBarTopInset()
    }

    // MARK: Configure

    private func configureNavigationBar() {
        navigationBar.setBackgroundImage(UIImage(), for: UIBarMetrics.default)
        navigationBar.shadowImage = UIImage()
        navigationBar.tintColor = R.color.colorWhite()!
        navigationBar.delegate = self

        updateNavigationBarTopInset()
    }

    private func updateNavigationBarTopInset() {
        let statusBarHeight = SceneWindowFinder.statusBarHeight(from: view.window?.windowScene)
        navigationBarTop.constant = max(statusBarHeight, view.safeAreaInsets.top)
    }

    private func configureCancelButton() {
        let cancelButton = UIButton()
        cancelButton.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(cancelButton)

        let bottomMargin = -Constants.cancelBottomMargin * designScaleRatio.height

        if #available(iOS 11.0, *) {
            cancelButton.bottomAnchor.constraint(
                equalTo: view.safeAreaLayoutGuide.bottomAnchor,
                constant: bottomMargin
            ).isActive = true
        } else {
            cancelButton.bottomAnchor.constraint(
                equalTo: view.bottomAnchor,
                constant: bottomMargin
            ).isActive = true
        }

        cancelButton.trailingAnchor.constraint(equalTo: pinView.trailingAnchor).isActive = true

        cancelButton.setTitleColor(R.color.colorWhite()!, for: .normal)
        cancelButton.titleLabel?.font = UIFont.p1Paragraph

        cancelButton.addTarget(
            self,
            action: #selector(actionCancel),
            for: .touchUpInside
        )

        self.cancelButton = cancelButton
    }

    private func updateTitleLabelState() {
        let languages = localizationManager?.preferredLocalizations

        if pinView.mode == .create {
            if pinView.creationState == .normal {
                titleLabel.text = R.string.localizable
                    .createNewPincode(preferredLanguages: languages)
            } else {
                titleLabel.text = R.string.localizable
                    .pincodeConfirmPinCode(preferredLanguages: languages)
            }
        } else {
            titleLabel.text = R.string.localizable
                .pincodeEnterPinCode(preferredLanguages: languages)
        }
    }

    private func configurePinView() {
        let numberOfCharacters = pinView.activeFieldsView.numberOfCharacters
        pinView.mode = mode
        pinView.activeFieldsView.numberOfCharacters = numberOfCharacters
        pinView.delegate = self

        pinView.numpadView?.accessoryIcon = pinView.numpadView?.accessoryIcon?.tinted(with: R.color.colorWhite()!)
        pinView.numpadView?.backspaceIcon = pinView.numpadView?.backspaceIcon?.tinted(with: R.color.colorWhite()!)
    }

    private func setupLocalization() {
        let locale = localizationManager?.selectedLocale ?? Locale.current
        cancelButton?.setTitle(
            R.string.localizable.commonCancel(preferredLanguages: locale.rLanguages),
            for: .normal
        )

        topLabel.text = localizableTopTitle.value(for: locale)

        updateTitleLabelState()
    }

    // MARK: Accessibility

    private func setupAccessibilityIdentifiers() {
        view.accessibilityIdentifier = mainViewAccessibilityId
        pinView.setupInputField(accessibilityId: inputFieldAccessibilityId)
        pinView.numpadView?.setupKeysAccessibilityIdWith(format: keyPrefixAccessibilityId)
        pinView.numpadView?.setupBackspace(accessibilityId: backspaceAccessibilityId)
    }

    // MARK: Layout

    private func adjustLayoutConstraints() {
        let designScaleRatio = self.designScaleRatio

        if isAdaptiveHeightDecreased || isAdaptiveWidthDecreased {
            let scale = min(designScaleRatio.width, designScaleRatio.height)

            if let numpadView = pinView.numpadView {
                pinView.numpadView?.keyRadius *= scale

                if let titleFont = numpadView.titleFont {
                    numpadView.titleFont = UIFont(name: titleFont.fontName, size: scale * titleFont.pointSize)
                }
            }

            if let currentFieldsView = pinView.characterFieldsView {
                let font = currentFieldsView.fieldFont

                if let newFont = UIFont(name: font.fontName, size: scale * font.pointSize) {
                    currentFieldsView.fieldFont = newFont
                }
            }

            pinView.securedCharacterFieldsView?.fieldRadius *= scale
        }

        if isAdaptiveHeightDecreased {
            pinView.verticalSpacing *= designScaleRatio.height

            if let cancelButton = cancelButton {
                pinView.verticalSpacing -= cancelButton.intrinsicContentSize.height
                pinViewCenterConstraint.constant -= cancelButton.intrinsicContentSize.height
            }

            pinView.numpadView?.verticalSpacing *= designScaleRatio.height
            pinView.characterFieldsView?.fieldSize.height *= designScaleRatio.height
            pinView.securedCharacterFieldsView?.fieldSize.height *= designScaleRatio.height
        }

        if isAdaptiveWidthDecreased {
            pinView.numpadView?.horizontalSpacing *= designScaleRatio.width
            pinView.characterFieldsView?.fieldSize.width *= designScaleRatio.width
            pinView.securedCharacterFieldsView?.fieldSize.width *= designScaleRatio.width
        }
    }

    // MARK: Action

    @objc func actionCancel() {
        presenter.cancel()
    }
}

extension PinSetupViewController: PinSetupViewProtocol {
    func didRequestBiometryUsage(biometryType: AvailableBiometryType, completionBlock: @escaping (Bool) -> Void) {
        var title: String?
        var message: String?

        let languages = localizationManager?.selectedLocale.rLanguages

        switch biometryType {
        case .touchId:
            title = R.string.localizable.askTouchidTitle(preferredLanguages: languages)
            message = R.string.localizable.askTouchidMessage(preferredLanguages: languages)
        case .faceId:
            title = R.string.localizable.askFaceidTitle(preferredLanguages: languages)
            message = R.string.localizable.askFaceidMessage(preferredLanguages: languages)
        case .none:
            completionBlock(true)
            return
        }

        let alertView = UIAlertController(title: title, message: message, preferredStyle: .alert)

        let useAction = UIAlertAction(
            title: R.string.localizable.commonUse(preferredLanguages: languages),
            style: .default
        ) { (_: UIAlertAction) -> Void in
            completionBlock(true)
        }

        let skipAction = UIAlertAction(
            title: R.string.localizable.commonSkip(preferredLanguages: languages),
            style: .cancel
        ) { (_: UIAlertAction) -> Void in
            completionBlock(false)
        }

        alertView.addAction(useAction)
        alertView.addAction(skipAction)

        present(alertView, animated: true, completion: nil)
    }

    func didReceiveWrongPincode() {
        if mode != .create {
            pinView?.reset(shouldAnimateError: true)
        }
    }

    func didChangeAccessoryState(enabled: Bool, availableBiometryType: AvailableBiometryType) {
        pinView?.numpadView?.supportsAccessoryControl = enabled
        pinView?.numpadView?.accessoryIcon = availableBiometryType.accessoryIcon?.tinted(
            with: R.color.colorWhite()!
        )
    }
}

extension PinSetupViewController: PinViewDelegate {
    func didFailConfirmation(pinView _: PinView) {}

    func didCompleteInput(pinView _: PinView, result: String) {
        presenter.submit(pin: result)
    }

    func didChange(pinView: PinView, from _: PinView.CreationState) {
        updateTitleLabelState()

        let shouldAnimate = navigationControlling == nil
        if pinView.creationState == .confirm {
            navigationControlling?.setNavigationBarHidden(true, animated: false)
            navigationBar.pushItem(UINavigationItem(), animated: shouldAnimate)
        } else {
            navigationControlling?.setNavigationBarHidden(false, animated: false)
            navigationBar.popItem(animated: shouldAnimate)
        }
    }

    func didSelectAccessoryControl(pinView _: PinView) {
        presenter.activateBiometricAuth()
    }
}

extension PinSetupViewController: UINavigationBarDelegate {
    func navigationBar(_: UINavigationBar, shouldPop _: UINavigationItem) -> Bool {
        if pinView.creationState == .confirm {
            navigationControlling?.setNavigationBarHidden(false, animated: false)
        }

        pinView.resetCreationState(animated: true)
        updateTitleLabelState()
        return true
    }
}

extension PinSetupViewController: Localizable {
    func applyLocalization() {
        if isViewLoaded {
            setupLocalization()
            view.setNeedsLayout()
        }
    }
}
