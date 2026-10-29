import UIKit
import FearlessUtils

final class CrowdloanAgreementConfirmViewLayout: UIView {
    let contentView: ScrollableContainerView = {
        let view = ScrollableContainerView()
        view.stackView.alignment = .leading
        view.stackView.spacing = UIConstants.verticalInset
        view.stackView.isLayoutMarginsRelativeArrangement = true
        view.stackView.layoutMargins = UIEdgeInsets(top: 24.0, left: 0.0, bottom: 0.0, right: 0.0)
        return view
    }()

    let titleLabel: UILabel = {
        let label = UILabel()
        label.font = .h4Title
        label.textAlignment = .left
        label.numberOfLines = 2
        return label
    }()

    let accountView: DetailsTriangularedView = {
        let view = UIFactory.default.createAccountView()
        view.actionView.isHidden = true
        view.isUserInteractionEnabled = false
        return view
    }()

    let infoIconImageView: UIImageView = {
        let imageView = UIImageView()
        imageView.image = R.image.iconInfoFilled()?.withRenderingMode(.alwaysTemplate)
        imageView.tintColor = R.color.colorStrokeGray()
        return imageView
    }()

    let infoContainer: UIView = {
        UIView()
    }()

    let infoLabel: UILabel = {
        let label = UILabel()
        label.font = .p2Paragraph
        label.numberOfLines = 0
        return label
    }()

    let networkFeeConfirmView: NetworkFeeConfirmView = UIFactory().createNetworkFeeConfirmView()

    var locale = Locale.current {
        didSet {
            if locale != oldValue {
                applyLocalization()
            }
        }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)

        setupLayout()
        applyLocalization()

        backgroundColor = R.color.colorBlack()
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func bind(feeViewModel: BalanceViewModelProtocol?) {
        networkFeeConfirmView.networkFeeView.bind(viewModel: feeViewModel)

        if feeViewModel != nil {
            networkFeeConfirmView.actionButton.isEnabled = true
            networkFeeConfirmView.actionButton.applyEnabledStyle()
        } else {
            networkFeeConfirmView.actionButton.isEnabled = false
            networkFeeConfirmView.actionButton.applyDisabledStyle()
        }
    }

    func bind(accountViewModel: CrowdloanAccountViewModel?) {
        let icon = accountViewModel?.accountIcon?.imageWithFillColor(
            R.color.colorWhite()!,
            size: UIConstants.smallAddressIconSize,
            contentScale: UIScreen.main.scale
        )

        accountView.iconImage = icon
        accountView.subtitle = accountViewModel?.accountName
    }

    private func applyLocalization() {
        titleLabel.text = R.string.localizable.moonbeamRegistration(preferredLanguages: locale.rLanguages)
        accountView.title = R.string.localizable.accountInfoTitle(preferredLanguages: locale.rLanguages)
        infoLabel.text = R.string.localizable.moonbeamRegistrationDescription(preferredLanguages: locale.rLanguages)

        networkFeeConfirmView.locale = locale
    }

    private func setupLayout() {
        addSubview(contentView)
        contentView.snp.makeConstraints { make in
            make.top.equalTo(safeAreaLayoutGuide)
            make.width.equalTo(safeAreaLayoutGuide)
            make.centerX.equalTo(safeAreaLayoutGuide)
        }

        contentView.stackView.addArrangedSubview(titleLabel)

        titleLabel.snp.makeConstraints { make in
            make.leading.equalTo(UIConstants.bigOffset)
        }

        contentView.stackView.addArrangedSubview(accountView)

        accountView.snp.makeConstraints { make in
            make.centerX.equalToSuperview()
            make.leading.equalTo(UIConstants.bigOffset)
            make.width.equalToSuperview().offset(-2 * UIConstants.bigOffset)
            make.height.equalTo(UIConstants.triangularedViewHeight)
        }

        contentView.stackView.addArrangedSubview(infoContainer)

        infoContainer.addSubview(infoIconImageView)

        infoIconImageView.snp.makeConstraints { make in
            make.top.equalToSuperview().offset(UIConstants.defaultOffset)
            make.leading.equalToSuperview()
            make.width.equalTo(14)
            make.height.equalTo(14)
        }

        infoContainer.addSubview(infoLabel)

        infoLabel.snp.makeConstraints { make in
            make.leading.equalTo(infoIconImageView.snp.trailing).offset(UIConstants.defaultOffset)
            make.top.equalTo(infoIconImageView.snp.top)
            make.bottom.equalToSuperview().inset(UIConstants.defaultOffset)
            make.trailing.equalToSuperview().inset(UIConstants.bigOffset)
        }

        addSubview(networkFeeConfirmView)
        networkFeeConfirmView.snp.makeConstraints { make in
            make.top.equalTo(contentView.snp.bottom)
            make.leading.equalTo(safeAreaLayoutGuide)
            make.trailing.equalTo(safeAreaLayoutGuide)
            make.bottom.equalTo(safeAreaLayoutGuide)
        }
    }
}
