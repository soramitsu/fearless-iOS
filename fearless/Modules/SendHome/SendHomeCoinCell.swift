import Kingfisher
import SnapKit
import UIKit

/// One coin the wallet can send: what it is on the left, how much there is on the right.
final class SendHomeCoinCell: UITableViewCell {
    let symbolLabel = UILabel()
    let networkLabel = UILabel()
    let balanceLabel = UILabel()
    let fiatLabel = UILabel()
    private let iconView = UIImageView()
    private let networkIconView = UIImageView()
    private let row = UIStackView()
    private let values = UIStackView()
    private let card = UIView()
    private let surface = FWRowSunlit.rowSurface()
    private let sunlit = FWRowSunlit()

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        backgroundColor = .clear
        selectionStyle = .none
        for label in [symbolLabel, networkLabel, balanceLabel, fiatLabel] {
            label.adjustsFontForContentSizeCategory = true
            label.numberOfLines = 2
        }
        [symbolLabel, balanceLabel].forEach { $0.textColor = FWSunlit.Palette.textPrimary }
        [networkLabel, fiatLabel].forEach { $0.textColor = FWSunlit.Palette.textSecondary }
        balanceLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        iconView.contentMode = .scaleAspectFit
        networkIconView.contentMode = .scaleAspectFit
        networkIconView.backgroundColor = FWSunlit.Palette.background
        networkIconView.layer.cornerRadius = 9
        networkIconView.clipsToBounds = true
        layout()
        isAccessibilityElement = true
        accessibilityTraits = .button
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        [iconView, networkIconView].forEach { view in
            view.kf.cancelDownloadTask()
            view.image = nil
        }
    }

    override func setHighlighted(_ highlighted: Bool, animated: Bool) {
        guard highlighted != isHighlighted else { return }
        super.setHighlighted(highlighted, animated: animated)
        FWPress.apply(highlighted, to: card, surface: surface)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        surface.sunRim = FWSunAnchor.shared.sunRim(for: surface, fallback: FWRowSunlit.fallbackRim)
    }

    func bind(_ coin: SendHomeCoin, locale: Locale) {
        symbolLabel.text = coin.symbol
        networkLabel.text = coin.networkName
        balanceLabel.text = coin.balanceText
        fiatLabel.text = coin.fiatText
        fiatLabel.isHidden = coin.fiatText == nil
        symbolLabel.font = .fw(.titleS, locale: locale, compatibleWith: traitCollection)
        networkLabel.font = .fw(.bodyS, locale: locale, compatibleWith: traitCollection)
        balanceLabel.font = .fw(.numberL, locale: locale, compatibleWith: traitCollection)
        fiatLabel.font = .fw(.numberS, locale: locale, compatibleWith: traitCollection)
        let stacked = traitCollection.preferredContentSizeCategory.isAccessibilityCategory
        row.axis = stacked ? .vertical : .horizontal
        row.alignment = stacked ? .leading : .center
        values.alignment = stacked ? .leading : .trailing
        [balanceLabel, fiatLabel].forEach { $0.textAlignment = stacked ? .natural : .right }

        load(coin.chainAsset.asset.icon, into: iconView, size: 32)
        networkIconView.isHidden = coin.networkIcon == nil
        load(coin.networkIcon, into: networkIconView, size: 18)
        accessibilityIdentifier = "sendHome.coin.\(coin.symbol)"
        accessibilityLabel = [coin.symbol, coin.networkName, coin.balanceText, coin.fiatText]
            .compactMap { $0 }.joined(separator: ", ")
    }

    private func load(_ url: URL?, into view: UIImageView, size: CGFloat) {
        view.kf.cancelDownloadTask()
        view.image = nil
        RemoteImageViewModel(url: url)?.loadImage(
            on: view, targetSize: CGSize(width: size, height: size), animated: false
        )
    }

    private func layout() {
        contentView.addSubview(card)
        card.addSubview(surface)
        card.addSubview(iconView)
        card.addSubview(networkIconView)
        card.addSubview(row)
        card.snp.makeConstraints { make in
            make.leading.trailing.equalToSuperview().inset(FWSunlit.Spacing.gutter)
            make.top.bottom.equalToSuperview().inset(FWTokens.Spacing.s4 + FWTokens.Spacing.s2)
        }
        surface.snp.makeConstraints { $0.edges.equalToSuperview() }
        iconView.snp.makeConstraints { make in
            make.leading.equalToSuperview().inset(FWTokens.Spacing.s20)
            make.centerY.equalToSuperview()
            make.size.equalTo(32)
        }
        sunlit.installWell(behind: iconView, in: card, growth: 10)
        networkIconView.snp.makeConstraints { make in
            make.size.equalTo(18)
            make.trailing.bottom.equalTo(iconView).offset(5)
        }

        let names = UIStackView(arrangedSubviews: [symbolLabel, networkLabel])
        values.addArrangedSubview(balanceLabel)
        values.addArrangedSubview(fiatLabel)
        for stack in [names, values] {
            stack.axis = .vertical
            stack.spacing = FWTokens.Spacing.s2
        }
        names.setContentHuggingPriority(.defaultLow, for: .horizontal)
        values.setContentHuggingPriority(.required, for: .horizontal)
        row.addArrangedSubview(names)
        row.addArrangedSubview(values)
        row.spacing = FWTokens.Spacing.s12
        row.snp.makeConstraints { make in
            make.leading.equalTo(iconView.snp.trailing).offset(FWTokens.Spacing.s16)
            make.trailing.equalToSuperview().inset(FWTokens.Spacing.s16)
            make.top.bottom.equalToSuperview().inset(FWTokens.Spacing.s16)
            make.height.greaterThanOrEqualTo(36)
        }
    }
}
