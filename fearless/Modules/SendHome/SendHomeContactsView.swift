import SnapKit
import UIKit

/// Saved contacts in one scrolling line. A tap fills the recipient in.
final class SendHomeContactsView: UIView {
    var onSelect: ((Contact) -> Void)?

    let titleLabel = UILabel()
    private(set) var buttons: [SendHomeContactButton] = []
    private let scrollView = UIScrollView()
    private let line = UIStackView()
    private var contacts: [Contact] = []

    override init(frame: CGRect) {
        super.init(frame: frame)
        titleLabel.textColor = FWSunlit.Palette.textPrimary
        titleLabel.accessibilityTraits = .header
        titleLabel.adjustsFontForContentSizeCategory = true
        // The status-bar tap belongs to the coin list.
        scrollView.scrollsToTop = false
        scrollView.showsHorizontalScrollIndicator = false
        scrollView.clipsToBounds = false
        line.alignment = .top
        line.spacing = FWTokens.Spacing.s12
        addSubview(titleLabel)
        addSubview(scrollView)
        scrollView.addSubview(line)
        titleLabel.snp.makeConstraints { $0.top.leading.trailing.equalToSuperview() }
        scrollView.snp.makeConstraints { make in
            make.top.equalTo(titleLabel.snp.bottom).offset(FWTokens.Spacing.s12)
            make.leading.trailing.bottom.equalToSuperview()
        }
        line.snp.makeConstraints { make in
            make.edges.equalTo(scrollView.contentLayoutGuide)
            make.height.equalTo(scrollView.frameLayoutGuide)
        }
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func show(_ newContacts: [Contact], networkNames: [String: String], selected: Contact?, locale: Locale) {
        titleLabel.text = PortfolioStrings.text("common.contacts", locale: locale)
        titleLabel.font = .fw(.titleS, locale: locale, compatibleWith: traitCollection)
        if newContacts != contacts || buttons.count != newContacts.count {
            contacts = newContacts
            buttons.forEach { $0.removeFromSuperview() }
            buttons = newContacts.map { contact in
                let button = SendHomeContactButton(contact: contact)
                button.addAction(UIAction { [weak self] _ in self?.onSelect?(contact) }, for: .touchUpInside)
                line.addArrangedSubview(button)
                return button
            }
        }
        for button in buttons {
            button.show(network: networkNames[button.contact.chainId], locale: locale)
            button.isSelected = button.contact == selected
        }
    }
}

final class SendHomeContactButton: UIControl {
    static let diameter: CGFloat = 52
    let contact: Contact
    private let surface = FWNeuView()
    private let initialLabel = UILabel()
    private let nameLabel = UILabel()
    private let networkLabel = UILabel()

    override var isSelected: Bool {
        didSet {
            surface.style = isSelected ? .emissive : .raised1
            accessibilityTraits = isSelected ? [.button, .selected] : .button
        }
    }

    override var isHighlighted: Bool {
        didSet {
            guard oldValue != isHighlighted else { return }
            FWPress.apply(isHighlighted, to: self, surface: surface)
        }
    }

    init(contact: Contact) {
        self.contact = contact
        super.init(frame: .zero)
        surface.style = .raised1
        surface.isInteractive = true
        surface.shape = { UIBezierPath(ovalIn: $0) }
        initialLabel.text = contact.name.first.map { String($0).uppercased() }
        initialLabel.textColor = FWSunlit.Palette.textPrimary
        nameLabel.text = contact.name
        nameLabel.textColor = FWSunlit.Palette.textPrimary
        networkLabel.textColor = FWSunlit.Palette.textSecondary
        for label in [nameLabel, networkLabel] {
            label.textAlignment = .center
            label.adjustsFontForContentSizeCategory = true
        }
        let stack = UIStackView(arrangedSubviews: [surface, nameLabel, networkLabel])
        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = FWTokens.Spacing.s4
        stack.setCustomSpacing(FWTokens.Spacing.s8, after: surface)
        stack.isUserInteractionEnabled = false
        addSubview(stack)
        surface.addSubview(initialLabel)
        surface.snp.makeConstraints { $0.size.equalTo(Self.diameter) }
        initialLabel.snp.makeConstraints { $0.center.equalToSuperview() }
        for label in [nameLabel, networkLabel] {
            label.snp.makeConstraints { $0.width.equalToSuperview() }
        }
        stack.snp.makeConstraints { $0.edges.equalToSuperview() }
        snp.makeConstraints { $0.width.equalTo(76) }
        isAccessibilityElement = true
        accessibilityTraits = .button
        accessibilityIdentifier = "sendHome.contact"
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func show(network: String?, locale: Locale) {
        networkLabel.text = network
        networkLabel.isHidden = network == nil
        initialLabel.font = .fw(.titleM, locale: locale)
        nameLabel.font = .fw(.labelS, locale: locale, compatibleWith: traitCollection)
        networkLabel.font = .fw(.labelS, locale: locale, compatibleWith: traitCollection)
        accessibilityLabel = [contact.name, network].compactMap { $0 }.joined(separator: ", ")
    }
}
