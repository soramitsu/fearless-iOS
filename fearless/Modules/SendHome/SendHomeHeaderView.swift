import SnapKit
import UIKit

/// Everything above the coin rows: the recipient, saved contacts, and the title and search of the list.
final class SendHomeHeaderView: UIView {
    var onQueryChange: ((String) -> Void)?

    let titleLabel = UILabel()
    let recipientView = SendHomeRecipientView()
    let contactsView = SendHomeContactsView()
    let coinsTitleLabel = UILabel()
    let searchField = UITextField()
    let placeholderView = SendHomePlaceholderView()
    /// Shown only in a version that can move coins between networks.
    let networkTransfersButton = PortfolioActionButton()
    private let searchWell: FWNeuView = {
        let view = FWNeuView()
        view.style = .inset
        view.isInteractive = true
        view.shape = { UIBezierPath(roundedRect: $0, cornerRadius: min(FWSunlit.Radius.button, $0.height / 2)) }
        return view
    }()

    private let content = UIStackView()

    override init(frame: CGRect) {
        super.init(frame: frame)
        for label in [titleLabel, coinsTitleLabel] {
            label.textColor = FWSunlit.Palette.textPrimary
            label.adjustsFontForContentSizeCategory = true
            label.accessibilityTraits = .header
            label.numberOfLines = 0
        }
        networkTransfersButton.emphasis = .plain
        networkTransfersButton.accessibilityIdentifier = "sendHome.networkTransfers"
        configureSearch()

        content.axis = .vertical
        content.spacing = FWTokens.Spacing.s16
        [
            titleLabel, recipientView, contactsView, networkTransfersButton, coinsTitleLabel, searchWell, placeholderView
        ].forEach(content.addArrangedSubview)
        content.setCustomSpacing(FWTokens.Spacing.s24, after: recipientView)
        content.setCustomSpacing(FWTokens.Spacing.s24, after: contactsView)
        content.setCustomSpacing(FWTokens.Spacing.s12, after: coinsTitleLabel)
        addSubview(content)
        content.snp.makeConstraints { make in
            make.leading.trailing.equalToSuperview().inset(FWSunlit.Spacing.gutter)
            make.top.equalToSuperview().inset(FWTokens.Spacing.s12)
            // The table fixes the height once the content has been measured.
            make.bottom.equalToSuperview().inset(FWTokens.Spacing.s8).priority(.high)
        }
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func localize(_ locale: Locale) {
        titleLabel.text = PortfolioStrings.text("send.home.title", locale: locale)
        titleLabel.font = .fw(.titleL, locale: locale, compatibleWith: traitCollection)
        coinsTitleLabel.font = .fw(.titleS, locale: locale, compatibleWith: traitCollection)
        networkTransfersButton.configuration?.title = PortfolioStrings.text("ux.transfer_networks", locale: locale)
        searchField.font = .fw(.bodyM, locale: locale, compatibleWith: traitCollection)
        let search = PortfolioStrings.text("common.search", locale: locale)
        searchField.accessibilityLabel = search
        searchField.attributedPlaceholder = NSAttributedString(
            string: search, attributes: [.foregroundColor: FWSunlit.Palette.textTertiary]
        )
        recipientView.localize(locale)
    }

    func show(_ model: SendHomeViewModel?, placeholder: SendHomePlaceholder?, note: String?, locale: Locale) {
        let matching = if case .accepted = model?.recipientStatus { true } else { false }
        coinsTitleLabel.text = PortfolioStrings.text(
            matching ? "send.home.choose_matching_coin" : "send.home.choose_coin", locale: locale
        )
        // A title over nothing to choose from says nothing.
        let hidesList = switch placeholder {
        case .none, .noSearchResults: false
        default: true
        }
        coinsTitleLabel.isHidden = hidesList
        searchWell.isHidden = hidesList || model?.showsSearch != true
        placeholderView.show(placeholder, note: note, locale: locale)
    }

    private func configureSearch() {
        searchField.textColor = FWSunlit.Palette.textPrimary
        searchField.adjustsFontForContentSizeCategory = true
        searchField.tintColor = FWSunlit.Palette.brandText
        searchField.keyboardType = .asciiCapable
        searchField.autocorrectionType = .no
        searchField.autocapitalizationType = .none
        searchField.returnKeyType = .search
        searchField.keyboardAppearance = .dark
        searchField.clearButtonMode = .whileEditing
        searchField.delegate = self
        searchField.accessibilityIdentifier = "sendHome.search"
        searchField.addTarget(self, action: #selector(queryChanged), for: .editingChanged)
        let icon = UIImageView(image: UIImage(systemName: "magnifyingglass"))
        icon.tintColor = FWSunlit.Palette.textTertiary
        icon.setContentHuggingPriority(.required, for: .horizontal)
        let row = UIStackView(arrangedSubviews: [icon, searchField])
        row.alignment = .center
        row.spacing = FWTokens.Spacing.s8
        searchWell.addSubview(row)
        row.snp.makeConstraints { make in
            make.leading.trailing.equalToSuperview().inset(FWTokens.Spacing.s16)
            make.top.bottom.equalToSuperview()
            make.height.greaterThanOrEqualTo(44)
        }
    }

    @objc private func queryChanged() {
        onQueryChange?(searchField.text ?? "")
    }
}

extension SendHomeHeaderView: UITextFieldDelegate {
    func textFieldDidBeginEditing(_: UITextField) { searchWell.controlFocused = true }
    func textFieldDidEndEditing(_: UITextField) { searchWell.controlFocused = false }

    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        textField.resignFirstResponder()
        return true
    }
}

/// What stands in for the coin rows, with the one thing that helps next.
final class SendHomePlaceholderView: UIView {
    var onAction: ((SendHomePlaceholder) -> Void)?

    let titleLabel = UILabel()
    let messageLabel = UILabel()
    let actionButton = PortfolioActionButton()
    private let spinner = UIActivityIndicatorView(style: .medium)
    private let surface = SendHomeSurface.card()
    private var placeholder: SendHomePlaceholder?

    override init(frame: CGRect) {
        super.init(frame: frame)
        isHidden = true
        for label in [titleLabel, messageLabel] {
            label.numberOfLines = 0
            label.textAlignment = .center
            label.adjustsFontForContentSizeCategory = true
        }
        titleLabel.textColor = FWSunlit.Palette.textPrimary
        messageLabel.textColor = FWSunlit.Palette.textSecondary
        spinner.color = FWSunlit.Palette.textSecondary
        actionButton.emphasis = .primary
        actionButton.accessibilityIdentifier = "sendHome.placeholderAction"
        actionButton.addAction(UIAction { [weak self] _ in
            guard let self, let placeholder else { return }
            onAction?(placeholder)
        }, for: .touchUpInside)
        let content = UIStackView(arrangedSubviews: [spinner, titleLabel, messageLabel, actionButton])
        content.axis = .vertical
        content.spacing = FWTokens.Spacing.s12
        content.setCustomSpacing(FWTokens.Spacing.s20, after: messageLabel)
        addSubview(surface)
        addSubview(content)
        surface.snp.makeConstraints { $0.edges.equalToSuperview() }
        content.snp.makeConstraints { $0.edges.equalToSuperview().inset(FWTokens.Spacing.s24) }
        actionButton.snp.makeConstraints { $0.height.greaterThanOrEqualTo(48) }
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// `note` says why the coins the wallet does hold are not offered.
    func show(_ placeholder: SendHomePlaceholder?, note: String?, locale: Locale) {
        self.placeholder = placeholder
        isHidden = placeholder == nil
        guard let placeholder else {
            spinner.stopAnimating()
            return
        }
        titleLabel.font = .fw(.titleS, locale: locale, compatibleWith: traitCollection)
        messageLabel.font = .fw(.bodyM, locale: locale, compatibleWith: traitCollection)
        func text(_ key: String) -> String { PortfolioStrings.text("send.home." + key, locale: locale) }
        var (message, action): (String?, String?) = (nil, nil)
        switch placeholder {
        case .loading:
            titleLabel.text = text("loading")
        case .failed:
            titleLabel.text = text("failed")
            action = text("retry")
        case .noCoins:
            titleLabel.text = text("no_coins.title")
            message = note ?? text("no_coins.message")
            action = PortfolioStrings.text("common.action.receive", locale: locale)
        case .noCoinsForRecipient:
            titleLabel.text = text("no_match.title")
            message = text("no_match.message")
            action = text("clear_address")
        case let .noSearchResults(query):
            titleLabel.text = String(format: text("no_results"), locale: locale, query)
        }
        // Clearing the address is a way back, not the next step of a payment.
        actionButton.emphasis = placeholder == .noCoinsForRecipient ? .secondary : .primary
        messageLabel.text = message
        messageLabel.isHidden = message == nil
        actionButton.configuration?.title = action
        actionButton.isHidden = action == nil
        placeholder == .loading ? spinner.startAnimating() : spinner.stopAnimating()
        spinner.isHidden = placeholder != .loading
    }
}

/// One quiet line under the coins for those the wallet holds but this version cannot send.
final class SendHomeNoteView: UIView {
    let label = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        label.numberOfLines = 0
        label.textAlignment = .center
        label.textColor = FWSunlit.Palette.textSecondary
        label.adjustsFontForContentSizeCategory = true
        label.accessibilityIdentifier = "sendHome.note"
        addSubview(label)
        label.snp.makeConstraints { make in
            make.leading.trailing.equalToSuperview().inset(FWSunlit.Spacing.gutter)
            make.top.equalToSuperview().inset(FWTokens.Spacing.s12)
            make.bottom.equalToSuperview().inset(FWTokens.Spacing.s24).priority(.high)
        }
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func show(_ text: String?, locale: Locale) {
        label.text = text
        label.font = .fw(.bodyS, locale: locale, compatibleWith: traitCollection)
    }
}
