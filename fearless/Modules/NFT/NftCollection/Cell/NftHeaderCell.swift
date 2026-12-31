import UIKit
import Kingfisher

class NftHeaderCell: UICollectionViewCell {
    enum LayoutConstants {
        static let imageSize: CGFloat = 152.0
        static let labelFont: UIFont = .p1Paragraph
    }

    private var imageViewModel: ImageViewModelProtocol?

    let imageView: UIImageView = {
        let imageView = UIImageView()
        imageView.contentMode = .scaleAspectFit
        imageView.layer.cornerRadius = 8
        return imageView
    }()

    let titleLabel: UILabel = {
        let label = UILabel()
        label.font = LayoutConstants.labelFont
        label.textColor = R.color.colorWhite()
        label.numberOfLines = 0
        return label
    }()

    override init(frame: CGRect) {
        super.init(frame: frame)
        setupSubviews()
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        retireImage()
        titleLabel.text = nil
    }

    private func retireImage() {
        imageViewModel?.cancel(on: imageView)
        imageViewModel = nil
        imageView.kf.cancelDownloadTask()
        // Clearing the source invalidates callbacks already queued for the main thread.
        imageView.kf.setImage(with: nil as Source?)
        imageView.image = nil
    }

    private func setupSubviews() {
        addSubview(imageView)
        addSubview(titleLabel)

        setupConstraints()
    }

    private func setupConstraints() {
        imageView.snp.makeConstraints { make in
            make.leading.top.trailing.equalToSuperview()
            make.height.equalTo(imageView.snp.width)
        }

        titleLabel.snp.makeConstraints { make in
            make.leading.trailing.bottom.equalToSuperview()
            make.top.equalTo(imageView.snp.bottom).offset(UIConstants.minimalOffset)
        }
    }

    func bind(cellModel: NftHeaderCellViewModel) {
        retireImage()
        imageViewModel = cellModel.imageViewModel
        if let imageViewModel = cellModel.imageViewModel {
            imageViewModel.loadImage(on: imageView, targetSize: CGSize(width: LayoutConstants.imageSize, height: LayoutConstants.imageSize), animated: true, cornerRadius: 0)
        } else {
            imageView.image = R.image.nftStub()
        }
        titleLabel.text = cellModel.title
    }
}
