import SnapKit
import UIKit

/// The memo of a TON payment, typed or taken over from a payment link.
final class SendMemoView: UIView {
    let backgroundView: TriangularedView = {
        let view = TriangularedView()
        view.fillColor = R.color.colorSemiBlack()!
        view.highlightedFillColor = R.color.colorSemiBlack()!
        view.strokeColor = R.color.colorWhite8()!
        view.highlightedStrokeColor = R.color.colorPink()!
        view.strokeWidth = 0.5
        view.shadowOpacity = 0
        view.fwMakeInsetWell()
        return view
    }()

    let titleLabel: UILabel = {
        let label = UILabel()
        label.font = .h5Title
        label.textColor = R.color.colorStrokeGray()
        label.numberOfLines = 0
        return label
    }()

    let hintLabel: UILabel = {
        let label = UILabel()
        label.font = .p2Paragraph
        label.textColor = FWSunlit.Palette.textTertiary
        label.numberOfLines = 0
        return label
    }()

    let textField: UITextField = {
        let field = UITextField()
        field.tintColor = R.color.colorPink()
        field.font = .p1Paragraph
        field.textColor = R.color.colorWhite()
        field.returnKeyType = .done
        field.clearButtonMode = .whileEditing
        // The recipient compares every character, so the keyboard must not change any.
        field.autocorrectionType = .no
        field.autocapitalizationType = .none
        field.spellCheckingType = .no
        field.smartQuotesType = .no
        field.smartDashesType = .no
        field.smartInsertDeleteType = .no
        field.accessibilityIdentifier = "send.memo"
        return field
    }()

    var locale = Locale.current {
        didSet { applyLocalization() }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        let column = UIStackView(arrangedSubviews: [titleLabel, textField, hintLabel])
        column.axis = .vertical
        column.spacing = 6
        addSubview(backgroundView)
        addSubview(column)
        backgroundView.snp.makeConstraints { $0.edges.equalToSuperview() }
        column.snp.makeConstraints { $0.edges.equalToSuperview().inset(12) }
        textField.snp.makeConstraints { $0.height.greaterThanOrEqualTo(44) }
        applyLocalization()
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func updateTypography(locale: Locale, traits: UITraitCollection) {
        titleLabel.font = .fw(.bodyS, locale: locale, compatibleWith: traits)
        textField.font = .fw(.monoM, locale: locale, compatibleWith: traits)
        hintLabel.font = .fw(.bodyS, locale: locale, compatibleWith: traits)
        setNeedsLayout()
    }

    static func title(for locale: Locale) -> String {
        NSLocalizedString("send.memo.title", bundle: .localizationBundle(for: locale), value: "Memo", comment: "")
    }

    private func applyLocalization() {
        titleLabel.text = Self.title(for: locale)
        hintLabel.text = NSLocalizedString(
            "send.memo.hint", bundle: .localizationBundle(for: locale),
            value: "Exchanges often need a memo. Leave this empty if you weren't given one.", comment: ""
        )
        textField.accessibilityLabel = titleLabel.text
        textField.accessibilityHint = hintLabel.text
    }
}
