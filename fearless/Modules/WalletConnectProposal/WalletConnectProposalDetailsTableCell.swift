import Foundation
import UIKit

final class WalletConnectProposalDetailsTableCell: UITableViewCell {
    private enum Constants {
        static let iconSize = CGSize(width: 24, height: 24)
    }

    let view: DetailsTriangularedView = {
        let view = DetailsTriangularedView()
        view.fillColor = R.color.colorSemiBlack()!
        view.highlightedFillColor = R.color.colorSemiBlack()!
        view.titleLabel.font = .h5Title
        view.titleLabel.textColor = R.color.colorStrokeGray()
        view.subtitleLabel?.font = .p1Paragraph
        view.strokeColor = R.color.colorWhite8()!
        view.borderWidth = 1
        view.iconView.contentMode = .scaleAspectFit
        view.isUserInteractionEnabled = false
        return view
    }()

    let reviewStack = UIFactory.default.createVerticalStackView(spacing: UIConstants.defaultOffset)

    let dropTriangleImageView: UIImageView = {
        let imageView = UIImageView()
        imageView.image = R.image.dropTriangle()
        imageView.isHidden = true
        return imageView
    }()

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        backgroundColor = .clear
        separatorInset = .zero
        selectionStyle = .none
        setupLayout()
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        view.iconImage = nil
        view.contentInsets = UIEdgeInsets(top: 8.0, left: 8.0, bottom: 8.0, right: 8.0)
    }

    func bind(
        viewModel: WalletConnectProposalCellModel.DetailsViewModel,
        review: WalletConnectPermissionReview? = nil
    ) {
        reviewStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        reviewStack.isHidden = review == nil
        if let review {
            addReviewLine(review.title, title: true)
            if let site = review.site { addReviewLine(site) }
            if let warning = review.warning { addReviewLine(warning, warning: true) }
            addReviewLine(review.boundary)
            for group in review.groups { addReviewLine(group) }
            if let expiry = review.expiry { addReviewLine(expiry) }
        }
        view.title = viewModel.title
        view.subtitle = viewModel.subtitle
        if viewModel.icon != nil {
            view.layout = .largeIconTitleSubtitle
            viewModel.icon?.loadImage(
                on: view.iconView,
                placholder: R.image.iconOpenWeb(),
                targetSize: Constants.iconSize,
                animated: true
            )
        } else {
            view.layout = .withoutIcon
        }
        if !dropTriangleImageView.isHidden {
            view.contentInsets.right = UIConstants.bigOffset * 2
        }
    }

    // MARK: - Private methods

    private func addReviewLine(_ text: String, title: Bool = false, warning: Bool = false) {
        let label = UILabel()
        label.text = text
        label.font = .fw(title ? .titleS : .bodyM, compatibleWith: traitCollection)
        label.adjustsFontForContentSizeCategory = true
        label.textColor = warning ? R.color.colorOrange() : R.color.colorWhite()
        label.numberOfLines = 0
        if title { label.accessibilityTraits.insert(.header) }
        reviewStack.addArrangedSubview(label)
    }

    private func setupLayout() {
        let stack = UIStackView(arrangedSubviews: [view, reviewStack])
        stack.axis = .vertical
        stack.spacing = UIConstants.defaultOffset
        reviewStack.isHidden = true
        contentView.addSubview(stack)
        stack.snp.makeConstraints { make in
            make.leading.trailing.equalToSuperview()
            make.top.bottom.equalToSuperview().inset(UIConstants.minimalOffset)
        }
        view.snp.makeConstraints { make in
            make.height.equalTo(UIConstants.cellHeight64)
        }

        view.addSubview(dropTriangleImageView)
        dropTriangleImageView.snp.makeConstraints { make in
            make.centerY.equalToSuperview()
            make.trailing.equalToSuperview().inset(UIConstants.bigOffset)
        }
    }
}
