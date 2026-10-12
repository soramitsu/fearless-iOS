import UIKit
import SoraUI

final class AssetManagementTableCell: UITableViewCell {
    let iconImageView = UIImageView()

    let symbolLabel: UILabel = {
        let label = UILabel()
        label.textColor = R.color.colorWhite()
        label.font = .p1Paragraph
        return label
    }()

    let chainNameLabel: UILabel = {
        let label = UILabel()
        label.textColor = R.color.colorStrokeGray()
        label.font = .p2Paragraph
        return label
    }()

    let preferenceLabel: UILabel = {
        let label = UILabel()
        label.textColor = R.color.colorStrokeGray()
        label.font = .p2Paragraph
        return label
    }()

    let balanceLabel: UILabel = {
        let label = UILabel()
        label.textColor = R.color.colorWhite()
        label.font = .h5Title
        label.textAlignment = .right
        return label
    }()

    let fiatBalanceLabel: UILabel = {
        let label = UILabel()
        label.textColor = R.color.colorStrokeGray()
        label.font = .p2Paragraph
        label.textAlignment = .right
        return label
    }()

    let switchView: UISwitch = {
        let switchView = UISwitch()
        switchView.onTintColor = R.color.colorPink()
        switchView.isUserInteractionEnabled = false
        switchView.setContentCompressionResistancePriority(.required, for: .horizontal)
        switchView.setContentHuggingPriority(.required, for: .horizontal)
        return switchView
    }()

    let textContainer = UIFactory.default.createHorizontalStackView()
    let assetTextsContainer = UIFactory.default.createVerticalStackView()
    let balanceTextsContainer = UIFactory.default.createVerticalStackView()
    private var skeletonView: SkrullableView?

    private var viewModel: AssetManagementTableCellViewModel?
    private var bindingId = UUID()

    override func prepareForReuse() {
        super.prepareForReuse()
        bindingId = UUID()
        preferenceLabel.text = nil
        accessibilityLabel = nil
        accessibilityValue = nil
        accessibilityCustomActions = nil
        iconImageView.image = nil
        iconImageView.highlightedImage = nil
        viewModel?.assetImage?.cancel(on: iconImageView)
        viewModel = nil
    }

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        selectionStyle = .none
        setupLayout()
        updateTextLayout()
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        updateTextLayout()
    }

    private func updateTextLayout() {
        let stacked = traitCollection.preferredContentSizeCategory.isAccessibilityCategory
        textContainer.axis = stacked ? .vertical : .horizontal
        balanceLabel.textAlignment = stacked ? .left : .right
        fiatBalanceLabel.textAlignment = stacked ? .left : .right
    }

    func bind(viewModel: AssetManagementTableCellViewModel) {
        self.viewModel?.assetImage?.cancel(on: iconImageView)
        bindingId = UUID()
        let binding = bindingId
        self.viewModel = viewModel
        iconImageView.image = nil
        iconImageView.highlightedImage = nil
        viewModel.assetImage?.loadImage(
            on: iconImageView,
            targetSize: CGSize(width: 32, height: 32),
            animated: true,
            cornerRadius: 16,
            completionHandler: { [weak self, viewModel] result in
                guard self?.bindingId == binding, let image = try? result.get() else {
                    return
                }
                self?.iconImageView.highlightedImage = image.image.monochrome()
                self?.iconImageView.isHighlighted = viewModel.hidden
            }
        )
        symbolLabel.text = viewModel.assetName
        chainNameLabel.text = viewModel.chainName
        preferenceLabel.text = viewModel.preferenceCaption
        isAccessibilityElement = true
        accessibilityLabel = viewModel.assetName + " · " + viewModel.chainName
        accessibilityValue = viewModel.preferenceCaption
        accessibilityTraits = viewModel.hidden ? [.button] : [.button, .selected]
        balanceLabel.text = viewModel.balance.amount
        fiatBalanceLabel.text = viewModel.balance.price
        switchView.isOn = !viewModel.hidden

        applyStyle(isOn: !viewModel.hidden, hasGroup: viewModel.hasGroup)
        viewModel.isLoadingBalance ? startLoadingIfNeeded() : stopLoadingIfNeeded()
    }

    private func startLoadingIfNeeded() {
        guard skeletonView == nil else {
            return
        }

        balanceLabel.alpha = 0.0
        fiatBalanceLabel.alpha = 0.0

        setupSkeleton()
    }

    private func stopLoadingIfNeeded() {
        balanceLabel.alpha = 1.0
        fiatBalanceLabel.alpha = 1.0

        guard skeletonView != nil else {
            return
        }

        skeletonView?.stopSkrulling()
        skeletonView?.removeFromSuperview()
        skeletonView = nil
    }

    private func setupSkeleton() {
        setNeedsLayout()
        layoutIfNeeded()
        let spaceSize = contentView.frame.size

        guard spaceSize != .zero else {
            self.skeletonView = Skrull(size: .zero, decorations: [], skeletons: []).build()
            return
        }

        let skeletonView = Skrull(
            size: spaceSize,
            decorations: [],
            skeletons: createSkeletons(for: spaceSize)
        )
        .fillSkeletonStart(R.color.colorSkeletonStart()!)
        .fillSkeletonEnd(color: R.color.colorSkeletonEnd()!)
        .build()

        self.skeletonView = skeletonView

        skeletonView.frame = CGRect(origin: .zero, size: spaceSize)
        skeletonView.autoresizingMask = []
        insertSubview(skeletonView, aboveSubview: contentView)

        skeletonView.startSkrulling()
    }

    private func createSkeletons(for spaceSize: CGSize) -> [Skeletonable] {
        let balanceSize = CGSize(width: 72, height: 14)
        let priceSize = CGSize(width: 52, height: 10)

        return [
            SingleSkeleton.createRow(
                spaceSize: spaceSize,
                position: CGPoint(x: textContainer.frame.maxX - 72, y: textContainer.frame.midY - 7),
                size: balanceSize
            ),
            SingleSkeleton.createRow(
                spaceSize: spaceSize,
                position: CGPoint(x: textContainer.frame.maxX - 52, y: textContainer.frame.midY + 10),
                size: priceSize
            )
        ]
    }

    private func applyStyle(isOn: Bool, hasGroup: Bool) {
        if hasGroup {
            contentView.backgroundColor = R.color.colorBlack02()
        } else {
            contentView.backgroundColor = R.color.colorBlack19()
        }

        if isOn {
            symbolLabel.textColor = R.color.colorWhite()
        } else {
            symbolLabel.textColor = R.color.colorStrokeGray()
        }
        // Hidden holdings must remain inspectable in Manage.
        balanceTextsContainer.isHidden = false
    }

    private func setupLayout() {
        [symbolLabel, chainNameLabel, preferenceLabel, balanceLabel, fiatBalanceLabel].forEach { label in
            label.numberOfLines = 0
            label.lineBreakMode = .byCharWrapping
            label.adjustsFontForContentSizeCategory = true
            label.setContentCompressionResistancePriority(.required, for: .vertical)
        }
        [symbolLabel, chainNameLabel, preferenceLabel].forEach { $0.lineBreakMode = .byWordWrapping }
        [textContainer, assetTextsContainer, balanceTextsContainer].forEach { stack in
            stack.distribution = .fill
            stack.alignment = .fill
            stack.spacing = 2
        }
        [
            symbolLabel,
            chainNameLabel,
            preferenceLabel
        ].forEach { assetTextsContainer.addArrangedSubview($0) }

        [
            balanceLabel,
            fiatBalanceLabel
        ].forEach { balanceTextsContainer.addArrangedSubview($0) }

        [
            assetTextsContainer,
            balanceTextsContainer
        ].forEach { textContainer.addArrangedSubview($0) }

        [
            iconImageView,
            textContainer,
            switchView
        ].forEach { contentView.addSubview($0) }

        iconImageView.snp.makeConstraints { make in
            make.leading.equalToSuperview().offset(UIConstants.bigOffset)
            make.centerY.equalToSuperview()
            make.size.equalTo(32)
        }

        textContainer.snp.makeConstraints { make in
            make.leading.equalTo(iconImageView.snp.trailing).offset(12)
            make.top.bottom.equalToSuperview().inset(8)
            make.height.greaterThanOrEqualTo(39)
        }

        switchView.snp.makeConstraints { make in
            make.leading.equalTo(textContainer.snp.trailing).offset(12)
            make.trailing.equalToSuperview().inset(UIConstants.bigOffset)
            make.centerY.equalToSuperview()
        }
    }
}
