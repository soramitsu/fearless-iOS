import UIKit

/// The light "well" under the selected tab (spec section 4: it slides under the new tab with a 260 ms
/// spring). An inset rounded well in a soft pink glow, with a small gold dot (kit v3 design pass); touches pass
/// through to the tab. Where the system draws its own selection the well hides and the glow and dot remain.
final class FWTabWellView: UIView {
    /// Holds the dot on the well's centre. The system's glass blurs what lies beneath it, so there the tab bar puts
    /// this view in front of the glass, and it moves with the well.
    final class DotView: UIView {}

    static let size = CGSize(width: 56, height: 46)
    let well: FWNeuView
    let dotView = DotView()
    let dot = UIView()
    let glow = CAGradientLayer()
    private let effects: FWEffects

    /// The height of the system's own selection, which shares this view's centre (iOS 26 and later).
    var systemSelectionHeight: CGFloat = 54 {
        didSet {
            if systemSelectionHeight != oldValue { setNeedsLayout() }
        }
    }

    /// The system draws the selection (iOS 26 and later): the dot sits inside the bottom of its pill, under the title.
    var systemDrawsSelection = false {
        didSet {
            well.isHidden = systemDrawsSelection
            setNeedsLayout()
        }
    }

    init(effects: FWEffects = .shared) {
        self.effects = effects
        well = FWNeuView(effects: effects)
        super.init(frame: CGRect(origin: .zero, size: Self.size))
        isUserInteractionEnabled = false
        isAccessibilityElement = false
        well.isUserInteractionEnabled = false
        well.style = .inset
        well.shape = { UIBezierPath(roundedRect: $0, cornerRadius: FWSunlit.Radius.tabWell) }
        glow.type = .radial
        glow.startPoint = CGPoint(x: 0.5, y: 0.5)
        glow.endPoint = CGPoint(x: 1, y: 1)
        glow.colors = [FWSunlit.Palette.brand.withAlphaComponent(0.34), FWSunlit.Palette.brand.withAlphaComponent(0)]
            .map(\.cgColor)
        glow.locations = [0, 1]
        layer.addSublayer(glow)
        addSubview(well)
        dot.backgroundColor = FWSunlit.Palette.sun
        dot.layer.shadowColor = FWSunlit.Palette.sun.cgColor
        dot.layer.shadowOpacity = 0.9
        dot.layer.shadowRadius = 4
        dot.layer.shadowOffset = .zero
        dot.isUserInteractionEnabled = false
        dotView.isUserInteractionEnabled = false
        dotView.isAccessibilityElement = false
        dotView.addSubview(dot)
        dotView.frame = bounds
        addSubview(dotView)
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        well.frame = bounds
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        glow.frame = bounds.insetBy(dx: -bounds.width * 0.45, dy: -bounds.height * 0.55)
        CATransaction.commit()
        let dotSide: CGFloat = 5
        let dotY = systemDrawsSelection ? bounds.midY + systemSelectionHeight / 2 - dotSide - 1 : bounds.maxY + 2
        dot.frame = CGRect(x: bounds.midX - dotSide / 2, y: dotY, width: dotSide, height: dotSide)
        dot.layer.cornerRadius = dotSide / 2
        dot.layer.shadowPath = UIBezierPath(ovalIn: dot.bounds).cgPath
    }

    /// Moves the well under `center` (in the superview). The first placement and Reduce Motion jump or fade.
    func move(to center: CGPoint, visible: Bool, animated: Bool) {
        let style = FWMotionPolicy.current(effects: effects).style(for: .tabChange)
        let alpha: CGFloat = visible ? 1 : 0
        guard animated, style.animates, self.alpha > 0 || visible else {
            place(at: center, alpha: alpha)
            return
        }
        switch style {
        case let .full(duration):
            UIView.animate(
                withDuration: duration, delay: 0, usingSpringWithDamping: 0.78, initialSpringVelocity: 0.4,
                options: [.beginFromCurrentState, .allowUserInteraction]
            ) {
                self.place(at: center, alpha: alpha)
            }
        case let .crossfade(duration):
            UIView.animate(withDuration: duration / 2, delay: 0, options: [.beginFromCurrentState]) {
                self.place(at: self.center, alpha: 0)
            } completion: { _ in
                self.place(at: center, alpha: 0)
                UIView.animate(withDuration: duration / 2) { self.place(at: center, alpha: alpha) }
            }
        case .none:
            place(at: center, alpha: alpha)
        }
    }

    /// Puts the dot in front of everything in `container`, the view this well is in.
    func raiseDot(in container: UIView) {
        container.addSubview(dotView)
        dotView.center = center
        dotView.alpha = alpha
    }

    private func place(at center: CGPoint, alpha: CGFloat) {
        self.center = center
        self.alpha = alpha
        if dotView.superview !== self {
            dotView.center = center
            dotView.alpha = alpha
        }
    }
}

extension FWNeuView {
    /// The selected segment's Raised-1 thumb inside an inset segmented track.
    static func segmentThumb() -> FWNeuView {
        let view = FWNeuView()
        view.style = .raised1
        view.isUserInteractionEnabled = false
        view.shape = { UIBezierPath(roundedRect: $0, cornerRadius: min(FWSunlit.Radius.button, $0.height / 2)) }
        return view
    }
}
