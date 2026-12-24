import SnapKit
import UIKit

/// "Send to": one field for the address, with paste and scan under it and the networks it works on.
final class SendHomeRecipientView: UIView {
    var onAddressChange: ((String) -> Void)?
    var onPaste: (() -> Void)?
    var onScan: (() -> Void)?
    /// The line under the address came or went without a new address, so the height may differ.
    var onStatusChange: (() -> Void)?

    let titleLabel = UILabel()
    let field = UITextField()
    let clearButton = UIButton(type: .system)
    let pasteButton = SendHomeRecipientView.makeAction(symbol: "doc.on.clipboard")
    let scanButton = SendHomeRecipientView.makeAction(symbol: "qrcode.viewfinder")
    let statusLabel = UILabel()
    private let statusIcon = UIImageView()
    let statusRow = UIStackView()
    private let actions = UIStackView()
    private let well: FWNeuView = {
        let view = FWNeuView()
        view.style = .inset
        view.isInteractive = true
        view.shape = { UIBezierPath(roundedRect: $0, cornerRadius: FWSunlit.Radius.button) }
        return view
    }()

    private let surface = SendHomeSurface.card()

    override init(frame: CGRect) {
        super.init(frame: frame)
        configureField()
        configureStatus()
        layout()
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        surface.sunRim = FWSunAnchor.shared.sunRim(for: surface, fallback: FWRowSunlit.fallbackRim)
    }

    func localize(_ locale: Locale) {
        titleLabel.text = PortfolioStrings.text("search.view.title", locale: locale)
        field.accessibilityLabel = titleLabel.text
        field.attributedPlaceholder = NSAttributedString(
            string: PortfolioStrings.text("send.home.address_placeholder", locale: locale),
            attributes: [.foregroundColor: FWSunlit.Palette.textTertiary]
        )
        pasteButton.configuration?.title = PortfolioStrings.text("common.paste", locale: locale)
        scanButton.configuration?.title = PortfolioStrings.text("send.home.scan", locale: locale)
        clearButton.accessibilityLabel = PortfolioStrings.text("send.home.clear_address", locale: locale)
        titleLabel.font = .fw(.labelM, locale: locale, compatibleWith: traitCollection)
        field.font = .fw(.monoM, locale: locale, compatibleWith: traitCollection)
        statusLabel.font = .fw(.bodyS, locale: locale, compatibleWith: traitCollection)
        arrangeActions()
    }

    override func traitCollectionDidChange(_ previous: UITraitCollection?) {
        super.traitCollectionDidChange(previous)
        arrangeActions()
    }

    private func arrangeActions() {
        actions.axis = traitCollection.preferredContentSizeCategory.isAccessibilityCategory ? .vertical : .horizontal
    }

    func show(recipient: SendHomeRecipient, status: SendHomeRecipientStatus, locale: Locale) {
        if field.text?.trimmingCharacters(in: .whitespacesAndNewlines) != recipient.address {
            field.text = recipient.address
        }
        clearButton.isHidden = recipient.isEmpty
        shown = Shown(recipient: recipient, status: status, locale: locale)
        // An address is not wrong while it is still being typed.
        let isUnfinished = isTyping && status == .unknown && recipient.address.count < Self.shortestAddress
        let status = isUnfinished ? .empty : status
        statusRow.isHidden = status == .empty
        well.hasError = status == .unknown
        switch status {
        case .empty:
            statusLabel.text = nil
        case .unknown:
            show(
                text: PortfolioStrings.text("send.home.unknown_address", locale: locale),
                symbol: "exclamationmark.triangle.fill", color: FWSunlit.Palette.danger
            )
        case let .accepted(networks):
            let names = Self.networksText(networks, locale: locale)
            show(
                text: [recipient.contact?.name, names].compactMap { $0 }.joined(separator: " · "),
                symbol: "checkmark.circle.fill", color: FWSunlit.Palette.success
            )
        }
    }

    /// Bitcoin has the shortest addresses this wallet can pay.
    private static let shortestAddress = 26

    private struct Shown {
        let recipient: SendHomeRecipient
        let status: SendHomeRecipientStatus
        let locale: Locale
    }

    private var shown: Shown?

    private var isTyping = false {
        didSet {
            guard isTyping != oldValue, let shown else { return }
            show(recipient: shown.recipient, status: shown.status, locale: shown.locale)
            onStatusChange?()
        }
    }

    static func networksText(_ networks: [String], locale: Locale) -> String {
        let named = SendHomeViewModelFactory.list(
            Array(networks.prefix(SendHomeViewModelFactory.namedNetworks)), locale: locale
        )
        let rest = networks.count - SendHomeViewModelFactory.namedNetworks
        guard rest > 0 else { return named }
        return String(
            format: PortfolioStrings.text("send.home.networks_more", locale: locale), locale: locale, named, rest
        )
    }

    // MARK: - Private

    private func show(text: String, symbol: String, color: UIColor) {
        statusLabel.text = text
        statusLabel.textColor = color
        statusIcon.image = UIImage(systemName: symbol)
        statusIcon.tintColor = color
    }

    private func configureField() {
        titleLabel.textColor = FWSunlit.Palette.textSecondary
        titleLabel.adjustsFontForContentSizeCategory = true
        titleLabel.isAccessibilityElement = false
        field.textColor = FWSunlit.Palette.textPrimary
        field.tintColor = FWSunlit.Palette.brandText
        // Another keyboard would convert what is typed: romaji turns an address into kana.
        field.keyboardType = .asciiCapable
        field.autocorrectionType = .no
        field.autocapitalizationType = .none
        field.spellCheckingType = .no
        field.smartDashesType = .no
        field.smartQuotesType = .no
        field.returnKeyType = .done
        field.keyboardAppearance = .dark
        // The whole address stays on one line, so it can be compared with the one the recipient gave.
        field.adjustsFontSizeToFitWidth = true
        field.adjustsFontForContentSizeCategory = true
        field.minimumFontSize = 9
        field.delegate = self
        field.accessibilityIdentifier = "sendHome.address"
        field.addTarget(self, action: #selector(addressChanged), for: .editingChanged)
        clearButton.setImage(UIImage(systemName: "xmark.circle.fill"), for: .normal)
        clearButton.tintColor = FWSunlit.Palette.textTertiary
        clearButton.isHidden = true
        clearButton.accessibilityIdentifier = "sendHome.clear"
        clearButton.addTarget(self, action: #selector(clear), for: .touchUpInside)
        pasteButton.accessibilityIdentifier = "sendHome.paste"
        pasteButton.addAction(UIAction { [weak self] _ in self?.onPaste?() }, for: .touchUpInside)
        scanButton.accessibilityIdentifier = "sendHome.scan"
        scanButton.addAction(UIAction { [weak self] _ in self?.onScan?() }, for: .touchUpInside)
    }

    private func configureStatus() {
        statusLabel.numberOfLines = 0
        statusLabel.setContentCompressionResistancePriority(.required, for: .vertical)
        statusLabel.adjustsFontForContentSizeCategory = true
        statusLabel.accessibilityIdentifier = "sendHome.status"
        statusIcon.contentMode = .scaleAspectFit
        statusIcon.setContentHuggingPriority(.required, for: .horizontal)
        // A list of networks that takes two lines must not squeeze the icon.
        statusIcon.setContentCompressionResistancePriority(.required, for: .horizontal)
        statusIcon.preferredSymbolConfiguration = UIImage.SymbolConfiguration(textStyle: .footnote)
        statusRow.addArrangedSubview(statusIcon)
        statusRow.addArrangedSubview(statusLabel)
        statusRow.spacing = FWTokens.Spacing.s8
        statusRow.alignment = .firstBaseline
        statusRow.isHidden = true
    }

    private func layout() {
        let entry = UIStackView(arrangedSubviews: [field, clearButton])
        entry.alignment = .center
        entry.spacing = FWTokens.Spacing.s4
        well.addSubview(entry)
        entry.snp.makeConstraints { make in
            make.leading.equalToSuperview().inset(FWTokens.Spacing.s16)
            make.trailing.equalToSuperview().inset(FWTokens.Spacing.s4)
            make.top.bottom.equalToSuperview()
        }
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        clearButton.snp.makeConstraints { $0.size.equalTo(44) }
        well.snp.makeConstraints { $0.height.greaterThanOrEqualTo(52) }

        actions.addArrangedSubview(pasteButton)
        actions.addArrangedSubview(scanButton)
        actions.spacing = FWTokens.Spacing.s12
        actions.distribution = .fillEqually

        let content = UIStackView(arrangedSubviews: [titleLabel, well, statusRow, actions])
        content.axis = .vertical
        content.spacing = FWTokens.Spacing.s12
        addSubview(surface)
        addSubview(content)
        surface.snp.makeConstraints { $0.edges.equalToSuperview() }
        content.snp.makeConstraints { $0.edges.equalToSuperview().inset(FWTokens.Spacing.s16) }
    }

    private static func makeAction(symbol: String) -> PortfolioActionButton {
        let button = PortfolioActionButton()
        button.configuration?.image = UIImage(systemName: symbol)
        button.configuration?.imagePadding = FWTokens.Spacing.s8
        button.configuration?.preferredSymbolConfigurationForImage = UIImage.SymbolConfiguration(textStyle: .footnote)
        button.configuration?.contentInsets = NSDirectionalEdgeInsets(top: 10, leading: 8, bottom: 10, trailing: 8)
        button.configuration?.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { attributes in
            var attributes = attributes
            attributes.font = UIFont.fw(.labelM)
            return attributes
        }
        button.snp.makeConstraints { $0.height.greaterThanOrEqualTo(44) }
        return button
    }

    @objc private func addressChanged() {
        onAddressChange?(field.text ?? "")
    }

    @objc private func clear() {
        field.text = nil
        onAddressChange?("")
    }
}

extension SendHomeRecipientView: UITextFieldDelegate {
    func textFieldDidBeginEditing(_: UITextField) {
        well.controlFocused = true
        isTyping = true
    }

    func textFieldDidEndEditing(_: UITextField) {
        well.controlFocused = false
        isTyping = false
    }

    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        textField.resignFirstResponder()
        return true
    }
}

enum SendHomeSurface {
    static func card() -> FWNeuView {
        let view = FWNeuView()
        view.style = .raised
        view.isUserInteractionEnabled = false
        view.shape = { UIBezierPath(roundedRect: $0, cornerRadius: FWSunlit.Radius.card) }
        return view
    }
}
