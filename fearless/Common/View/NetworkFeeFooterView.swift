import UIKit
import Foundation
import SoraFoundation

final class NetworkFeeFooterView: UIView {
    private let contentStackView = UIFactory.default.createVerticalStackView(spacing: 8)
    private let tipView = NetworkFeeView()

    private var durationViewModel: LocalizableResource<TitleWithSubtitleViewModel>?

    var networkFeeView: NetworkFeeView?
    var durationView: TitleValueView?

    let actionButton: TriangularedButton = {
        let button = TriangularedButton()
        button.applyEnabledStyle()
        return button
    }()

    var locale = Locale.current {
        didSet {
            if locale != oldValue {
                applyLocalization()
            }
        }
    }

    var actionTitle: LocalizableResource<String>? {
        didSet {
            applyLocalization()
        }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        applyLocalization()
        setupLayout()
    }

    func bindBalance(viewModel: BalanceViewModelProtocol?) {
        if networkFeeView == nil {
            let balanceView = NetworkFeeView()
            contentStackView.insertArranged(view: balanceView, before: actionButton)
            networkFeeView = balanceView
            networkFeeView?.locale = locale
            networkFeeView?.snp.makeConstraints { make in
                make.height.equalTo(UIConstants.actionHeight)
            }
        }
        networkFeeView?.bind(viewModel: viewModel)
    }

    func bindDuration(viewModel: LocalizableResource<TitleWithSubtitleViewModel>) {
        durationViewModel = viewModel
        if durationView == nil {
            let durView = UIFactory.default.createTitleValueView()
            contentStackView.insertArranged(view: durView, before: actionButton)
            durationView = durView
            durationView?.snp.makeConstraints { make in
                make.height.equalTo(UIConstants.actionHeight)
            }
        }
        applyLocalization()
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func applyLocalization() {
        if let duration = durationViewModel?.value(for: locale) {
            durationView?.titleLabel.text = duration.title
            durationView?.valueLabel.text = duration.subtitle
        }
        actionButton.imageWithTitleView?.title = actionTitle?.value(for: locale) ?? R.string.localizable
            .commonConfirm(preferredLanguages: locale.rLanguages)
        tipView.titleLabel.text = R.string.localizable.walletSendTipTitle(preferredLanguages: locale.rLanguages)
        networkFeeView?.locale = locale
    }

    private func setupLayout() {
        addSubview(contentStackView)
        contentStackView.snp.makeConstraints { make in
            make.top.equalToSuperview()
            make.leading.trailing.equalToSuperview().inset(UIConstants.horizontalInset)
            make.bottom.equalTo(safeAreaLayoutGuide).inset(UIConstants.actionBottomInset)
        }

        tipView.isHidden = true // by default, because this view is being used among other screens but send confirmatio
        contentStackView.addArrangedSubview(tipView)
        contentStackView.addArrangedSubview(actionButton)

        actionButton.snp.makeConstraints { make in
            make.height.equalTo(UIConstants.actionHeight)
        }
    }
}
