import SnapKit
import UIKit

/// A pool position at a glance: the pair and what it is worth, then its share of the pool, then the two amounts.
final class DeFiLiquidityPositionCell: UITableViewCell {
    static let cellIdentifier = "DeFiLiquidityPositionCell"

    enum Constants {
        static let iconSize = CGSize(width: 28, height: 28)
        static let iconsSize = CGSize(width: 47, height: 42)
        static let iconsToText: CGFloat = 12
    }

    let pairIconsView = TokenPairIconsView(frame: CGRect(origin: .zero, size: Constants.iconsSize))
    let titleLabel = DeFiLiquidityPositionCell.label(.headline, color: R.color.colorWhite())
    let valueLabel = DeFiLiquidityPositionCell.label(.headline, color: R.color.colorWhite())
    let kindLabel = DeFiLiquidityPositionCell.label(.subheadline, color: R.color.colorLightGray())
    let shareLabel = DeFiLiquidityPositionCell.label(.subheadline, color: R.color.colorLightGray())
    let amountsLabel = DeFiLiquidityPositionCell.label(.subheadline, color: R.color.colorWhite())
    let identityLabel = DeFiLiquidityPositionCell.label(.footnote, color: R.color.colorLightGray())

    private lazy var headlineRow = Self.row(titleLabel, valueLabel)
    private lazy var detailRow = Self.row(kindLabel, shareLabel)

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        backgroundColor = R.color.colorWhite8()
        accessoryType = .disclosureIndicator
        isAccessibilityElement = true
        accessibilityTraits = .button

        let texts = UIStackView(arrangedSubviews: [headlineRow, detailRow, amountsLabel, identityLabel])
        texts.axis = .vertical
        texts.spacing = 4
        texts.setCustomSpacing(8, after: detailRow)
        contentView.addSubview(pairIconsView)
        contentView.addSubview(texts)
        pairIconsView.snp.makeConstraints { make in
            make.leading.equalTo(contentView.layoutMarginsGuide)
            make.top.equalToSuperview().inset(16)
            make.size.equalTo(Constants.iconsSize)
            make.bottom.lessThanOrEqualToSuperview().inset(16)
        }
        texts.snp.makeConstraints { make in
            make.leading.equalTo(pairIconsView.snp.trailing).offset(Constants.iconsToText)
            make.trailing.equalTo(contentView.layoutMarginsGuide)
            make.top.bottom.equalToSuperview().inset(14)
        }
        updateAxis()
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        [pairIconsView.firstTokenIconView, pairIconsView.secondTokenIconView].forEach {
            $0.kf.cancelDownloadTask()
            $0.image = nil
        }
    }

    override func traitCollectionDidChange(_ previous: UITraitCollection?) {
        super.traitCollectionDidChange(previous)
        updateAxis()
    }

    func bind(viewModel: DeFiLiquidityPositionViewModel) {
        titleLabel.text = viewModel.title
        valueLabel.text = viewModel.value
        valueLabel.isHidden = viewModel.value == nil
        kindLabel.text = viewModel.kind
        shareLabel.text = viewModel.share
        amountsLabel.text = viewModel.amounts
        identityLabel.text = viewModel.identity
        identityLabel.isHidden = viewModel.identity == nil
        accessibilityLabel = viewModel.accessibilityLabel
        load(viewModel.baseIcon, symbol: viewModel.baseSymbol, on: pairIconsView.firstTokenIconView)
        load(viewModel.targetIcon, symbol: viewModel.targetSymbol, on: pairIconsView.secondTokenIconView)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        separatorInset.left = contentView.layoutMargins.left + Constants.iconsSize.width + Constants.iconsToText
    }

    /// The symbol's first letter stays when there is no icon or it cannot be loaded, such as without a connection.
    private func load(_ url: URL?, symbol: String, on imageView: UIImageView) {
        let placeholder = Self.letterIcon(symbol)
        guard let icon = RemoteImageViewModel(url: url) else {
            imageView.image = placeholder
            return
        }
        icon.loadImage(on: imageView, placholder: placeholder, targetSize: Constants.iconSize, animated: false)
    }

    private static func letterIcon(_ symbol: String) -> UIImage {
        UIGraphicsImageRenderer(size: Constants.iconSize).image { context in
            let bounds = CGRect(origin: .zero, size: Constants.iconSize)
            (R.color.colorDarkGray() ?? .darkGray).setFill()
            context.cgContext.fillEllipse(in: bounds)
            let letter = NSAttributedString(string: String(symbol.prefix(1)), attributes: [
                .font: UIFont.systemFont(ofSize: 14, weight: .semibold),
                .foregroundColor: UIColor.white
            ])
            let size = letter.size()
            letter.draw(at: CGPoint(x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2))
        }
    }

    /// Side by side the two texts would be cut at the largest text sizes, so they stack there.
    private func updateAxis() {
        let stacked = traitCollection.preferredContentSizeCategory.isAccessibilityCategory
        [headlineRow, detailRow].forEach {
            $0.axis = stacked ? .vertical : .horizontal
            $0.alignment = stacked ? .leading : .firstBaseline
        }
    }

    private static func row(_ leading: UILabel, _ trailing: UILabel) -> UIStackView {
        let row = UIStackView(arrangedSubviews: [leading, trailing])
        row.spacing = 8
        trailing.setContentHuggingPriority(.required, for: .horizontal)
        trailing.setContentCompressionResistancePriority(.required, for: .horizontal)
        return row
    }

    private static func label(_ style: UIFont.TextStyle, color: UIColor?) -> UILabel {
        let label = UILabel()
        label.font = .preferredFont(forTextStyle: style)
        label.adjustsFontForContentSizeCategory = true
        label.textColor = color
        label.numberOfLines = 0
        return label
    }
}
