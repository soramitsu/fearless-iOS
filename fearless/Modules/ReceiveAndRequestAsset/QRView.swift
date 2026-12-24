import UIKit

/// The receive QR code: a white field, kept pure white for scanners, set into an inset well (sun-lit redesign).
/// The brand badge and the quiet zone are part of the code's image (`WalletQRCodeRenderer`), so nothing covers it.
final class QRView: UIView {
    private enum LayoutConstants {
        static let wellRadius: CGFloat = 30
        static let wellInset: CGFloat = 10
        static let fieldRadius: CGFloat = 20
        static let fieldPadding: CGFloat = 2
    }

    let qrImageView = UIImageView()
    /// Kit v3 design pass: the well's lit rim, gold on the upper-left fading through pink.
    private let rim = FWLitRimLayer()

    private let well: FWNeuView = {
        let view = FWNeuView()
        view.style = .inset
        view.isUserInteractionEnabled = false
        view.shape = { UIBezierPath(roundedRect: $0, cornerRadius: LayoutConstants.wellRadius) }
        return view
    }()

    private let field: UIView = {
        let view = UIView()
        view.backgroundColor = FWSunlit.Palette.qrField
        view.layer.cornerRadius = LayoutConstants.fieldRadius
        view.layer.cornerCurve = .continuous
        // The image's white corners reach past the field's round ones.
        view.clipsToBounds = true
        return view
    }()

    override init(frame: CGRect) {
        super.init(frame: frame)
        configure()
        setupLayout()
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure() {
        backgroundColor = .clear
        rim.cornerRadiusValue = LayoutConstants.wellRadius
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        rim.frame = well.bounds
        CATransaction.commit()
    }

    func setupLayout() {
        addSubview(well)
        well.snp.makeConstraints { make in
            make.edges.equalToSuperview()
        }
        well.layer.addSublayer(rim)

        addSubview(field)
        field.snp.makeConstraints { make in
            make.edges.equalToSuperview().inset(LayoutConstants.wellInset)
        }

        field.addSubview(qrImageView)
        qrImageView.snp.makeConstraints { make in
            make.edges.equalTo(field.safeAreaLayoutGuide).inset(LayoutConstants.fieldPadding)
        }
    }
}
