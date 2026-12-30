import Foundation
import UIKit

/// The raised Polkaswap orb: an emissive brand-gradient circle with its own glow (sun-lit redesign).
final class TabBarMiddleButton: UIButton {
    private let gradient = CAGradientLayer()

    override init(frame: CGRect) {
        super.init(frame: frame)

        let image = R.image.polkaswapPinkButton()?.withRenderingMode(.alwaysTemplate)
        setImage(image, for: .normal)
        tintColor = .white
        backgroundColor = .clear
        accessibilityLabel = "Polkaswap"
        accessibilityTraits = .button
        gradient.colors = [FWSunlit.Palette.gradientStart, FWSunlit.Palette.gradientEnd].map(\.cgColor)
        gradient.startPoint = .zero
        gradient.endPoint = CGPoint(x: 1, y: 1)
        layer.insertSublayer(gradient, at: 0)
        layer.borderColor = UIColor(white: 1, alpha: FWSunlit.Rim.emissiveHighlightAlpha).cgColor
        layer.borderWidth = 1
        layer.shadowColor = FWSunlit.Palette.brand.cgColor
        layer.shadowOffset = CGSize(width: 0, height: 6)
        layer.shadowRadius = 11
        layer.shadowOpacity = 0.45
    }

    override var isSelected: Bool {
        didSet {
            layer.shadowOpacity = isSelected ? 0.8 : 0.45
            transform = isSelected ? CGAffineTransform(scaleX: 1.05, y: 1.05) : .identity
            accessibilityTraits = isSelected ? [.button, .selected] : .button
        }
    }

    override var isHighlighted: Bool {
        didSet {
            guard isHighlighted != oldValue else { return }
            gradient.opacity = isHighlighted ? 0.86 : 1
        }
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        rounded()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        gradient.frame = bounds
        gradient.cornerRadius = bounds.height / 2
        layer.shadowPath = UIBezierPath(ovalIn: bounds).cgPath
        CATransaction.commit()
        if let imageView = imageView {
            bringSubviewToFront(imageView)
        }
    }
}

/// Extends the raised artwork's touch region above the tab bar. UIKit can hide
/// the bar after an animated push without laying out its controller again, so
/// every touch re-checks that the artwork is still on screen.
final class TabBarMiddleButtonTouchTarget: UIControl {
    var acceptsTouches: () -> Bool = { false }

    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        acceptsTouches() && super.point(inside: point, with: event)
    }
}

/// The tab bar: a floating Raised-2 capsule lit from the top-left, with the selected tab's light well
/// sliding beneath its items (sun-lit redesign). It never takes touches.
final class TabBarBackgroundView: UIView {
    let surface: FWNeuView = {
        let view = FWNeuView()
        view.style = .raised
        view.isUserInteractionEnabled = false
        view.shape = { UIBezierPath(roundedRect: $0, cornerRadius: FWSunlit.Radius.tabBar) }
        return view
    }()

    /// Kit v3: the glass capsule's lit rim.
    let rim = FWLitRimLayer()

    init() {
        super.init(frame: .zero)
        backgroundColor = .clear
        clipsToBounds = false
        isUserInteractionEnabled = false
        addSubview(surface)
        rim.cornerRadiusValue = FWSunlit.Radius.tabBar
        surface.layer.addSublayer(rim)
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// The least gap between the capsule's rim and the well of the first or last tab.
    static let wellGap: CGFloat = 5

    /// The capsule around the tab items where the system draws none: inset from the sides, clear of the home indicator,
    /// and wide enough that the first and last tabs' wells stay inside its rim.
    static func capsuleFrame(in bounds: CGRect, bottomInset: CGFloat) -> CGRect {
        let itemHeight = max(44, bounds.height - bottomInset)
        let top: CGFloat = -4
        let bottom = min(itemHeight + 6, bounds.height - 2)
        let slot = bounds.width / CGFloat(MainTabBarDestination.allCases.count)
        let side = max(0, min(12, (slot - FWTabWellView.size.width) / 2 - wellGap))
        return CGRect(x: side, y: top, width: max(0, bounds.width - side * 2), height: max(44, bottom - top))
    }

    /// From iOS 26 the system draws its items and their selection in a glass capsule of its own, which is not where
    /// `capsuleFrame` would be. The frame of that capsule in the tab bar's coordinates, or nil when there is none:
    /// the widest part of the bar that spans several items without filling the bar.
    static func systemCapsuleFrame(in tabBar: UITabBar) -> CGRect? {
        guard TabBarSunlitWell.systemDrawsSelection else { return nil }
        return tabBar.subviews.lazy
            .filter { !isDrawnByApp($0) }
            .filter { !$0.isHidden && $0.alpha > 0.01 && $0.bounds.height >= 44 }
            .map(\.frame)
            .filter { $0.width > FWTabWellView.size.width * 4 && $0.width < tabBar.bounds.width }
            .max { $0.width < $1.width }
    }

    /// The views the app adds to the tab bar, beside the system's own.
    static func isDrawnByApp(_ view: UIView) -> Bool {
        view is TabBarBackgroundView || view is TabBarMiddleButton
            || view is FWTabWellView || view is FWTabWellView.DotView
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        // On the system's own capsule, so that its selection sits evenly inside the rim and only one edge shows.
        let system = (superview as? UITabBar).flatMap(Self.systemCapsuleFrame(in:))
        let frame = system ?? Self.capsuleFrame(in: bounds, bottomInset: safeAreaInsets.bottom)
        let radius = system == nil ? FWSunlit.Radius.tabBar : frame.height / 2
        if rim.cornerRadiusValue != radius {
            surface.shape = { UIBezierPath(roundedRect: $0, cornerRadius: radius) }
            rim.cornerRadiusValue = radius
        }
        surface.frame = frame
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        rim.frame = surface.bounds
        CATransaction.commit()
    }
}

/// A single accessible action for each surrounding tab avoids announcing the
/// system center item a second time beside the raised Polkaswap button.
final class TabBarAccessibilityElement: UIAccessibilityElement {
    private let activate: () -> Void

    init(container: Any, activate: @escaping () -> Void) {
        self.activate = activate
        super.init(accessibilityContainer: container)
    }

    override func accessibilityActivate() -> Bool {
        activate()
        return true
    }
}

/// The selected tab's light well and the tab colours (sun-lit redesign). The well slides beneath the items
/// with a spring; the raised Polkaswap orb carries its own light, so the well hides for it.
final class TabBarSunlitWell {
    let view = FWTabWellView()
    private var placed = false
    private var target: (center: CGPoint, visible: Bool)?
    private var shownIndex: Int?

    static func applyColors(to tabBar: UITabBar, appearance: UITabBarAppearance) {
        appearance.stackedLayoutAppearance.normal.iconColor = FWSunlit.Palette.textTertiary
        // The active tab is pink; its label and icon use the text pink, which keeps 4.5:1 on the bar.
        appearance.stackedLayoutAppearance.selected.iconColor = FWSunlit.Palette.brandText
        tabBar.tintColor = FWSunlit.Palette.brandText
        tabBar.unselectedItemTintColor = FWSunlit.Palette.textTertiary
    }

    /// Keeps the well directly above the tab bar's background, and its dot in front of the system's glass.
    func keep(in tabBar: UITabBar, above background: UIView) {
        if tabBar.subviews[safe: 1] !== view {
            tabBar.insertSubview(view, aboveSubview: background)
        }
        if Self.systemDrawsSelection, tabBar.subviews.last(where: { !($0 is TabBarMiddleButton) }) !== view.dotView {
            view.raiseDot(in: tabBar)
        }
    }

    func update(in tabBar: UITabBar, selectedIndex: Int, animated: Bool) {
        guard tabBar.bounds.width > 0 else { return }
        view.bounds = CGRect(origin: .zero, size: FWTabWellView.size)
        var center = Self.wellCenter(
            in: tabBar.bounds, bottomInset: tabBar.safeAreaInsets.bottom, selectedIndex: selectedIndex
        )
        // The glow and its gold dot mark every selected tab but the Polkaswap orb; the inset well itself shows only
        // where the system draws no selection of its own.
        var visible = Self.showsActiveGlow(selectedIndex: selectedIndex)
        if Self.systemDrawsSelection, visible {
            // From iOS 26 the system lays the items out itself, not in equal slots: follow the selected item's frame.
            tabBar.layoutIfNeeded()
            if let frame = Self.systemItemFrame(in: tabBar, index: selectedIndex) {
                center = CGPoint(x: frame.midX, y: frame.midY)
                view.systemSelectionHeight = frame.height
            } else {
                visible = false
            }
        }
        if let target = target, target.center == center, target.visible == visible { return }
        target = (center, visible)
        view.systemDrawsSelection = Self.systemDrawsSelection
        view.move(to: center, visible: visible, animated: animated && placed)
        placed = true
        guard Self.systemDrawsSelection else { return }
        // UIKit may size its items once more after this, without laying out the controller again: look again until the
        // selected item stays put.
        shownIndex = selectedIndex
        DispatchQueue.main.async { [weak self, weak tabBar] in
            guard let self, let tabBar, self.shownIndex == selectedIndex else { return }
            self.update(in: tabBar, selectedIndex: selectedIndex, animated: animated)
        }
    }

    /// From iOS 26 the system tab bar draws its own sliding selection.
    static var systemDrawsSelection: Bool {
        if #available(iOS 26.0, *) { return true }
        return false
    }

    /// The drawn frame of the tab bar's item at `index`, in the tab bar's coordinates. Nil when the system draws none.
    /// The item is found by the title it shows, or by its place in the row when the title settles nothing. UIKit gives
    /// its item views accessibility labels only while VoiceOver or another accessibility client runs, and enlarges the
    /// item under a finger; the frame is the item's own, at rest.
    static func systemItemFrame(in tabBar: UITabBar, index: Int) -> CGRect? {
        guard let items = tabBar.items, let item = items[safe: index] else { return nil }
        let rows = itemRows(in: tabBar)
        var found: CGRect?
        if let title = item.title, !title.isEmpty {
            let titled = rows.lazy.map { $0.filter { shows(title, in: $0) } }.first { $0.count == 1 }
            found = titled.map { restingFrame(of: $0[0], in: tabBar) }
        }
        if found == nil, let row = rows.first(where: { $0.count == items.count }) {
            let frames = row.map { restingFrame(of: $0, in: tabBar) }.sorted { $0.midX < $1.midX }
            let mirrored = tabBar.effectiveUserInterfaceLayoutDirection == .rightToLeft
            found = frames[mirrored ? frames.count - 1 - index : index]
        }
        // Older UIKit stretches the first and last items' touch areas over the whole bar.
        guard let found, found.width < tabBar.bounds.width / 2 else { return nil }
        return found
    }

    /// The system's item controls, one group for each view that holds several (iOS 26 draws the row twice).
    private static func itemRows(in view: UIView) -> [[UIControl]] {
        let shown = view.subviews.filter {
            !TabBarBackgroundView.isDrawnByApp($0) && !$0.isHidden && $0.alpha > 0.01
        }
        let row = shown.compactMap { $0 as? UIControl }.filter { $0.bounds.width >= 24 }
        return row.count > 1 ? [row] : shown.flatMap(itemRows(in:))
    }

    /// The frame of `view` in its ancestor `container` without any transform on the way.
    private static func restingFrame(of view: UIView, in container: UIView) -> CGRect {
        var center = view.center
        var ancestor = view.superview
        while let current = ancestor, current !== container {
            center.x += current.center.x - current.bounds.midX
            center.y += current.center.y - current.bounds.midY
            ancestor = current.superview
        }
        let size = view.bounds.size
        return CGRect(origin: CGPoint(x: center.x - size.width / 2, y: center.y - size.height / 2), size: size)
    }

    private static func shows(_ title: String, in view: UIView) -> Bool {
        (view as? UILabel)?.text == title || view.subviews.contains { shows(title, in: $0) }
    }

    /// The selected tab's glow and gold dot: never under the raised Polkaswap orb, which carries its own light.
    static func showsActiveGlow(selectedIndex: Int) -> Bool {
        selectedIndex != MainTabBarDestination.polkaswap.rawValue
    }

    /// The well marks the selected tab only where the system draws no selection of its own, and never under
    /// the raised Polkaswap orb.
    static func showsWell(selectedIndex: Int, systemDrawsSelection: Bool) -> Bool {
        !systemDrawsSelection && selectedIndex != MainTabBarDestination.polkaswap.rawValue
    }

    /// The middle of the selected tab's equal slot, on the raised capsule's midline.
    static func wellCenter(in bounds: CGRect, bottomInset: CGFloat, selectedIndex: Int) -> CGPoint {
        let slot = bounds.width / CGFloat(MainTabBarDestination.allCases.count)
        let capsule = TabBarBackgroundView.capsuleFrame(in: bounds, bottomInset: bottomInset)
        return CGPoint(x: slot * (CGFloat(selectedIndex) + 0.5), y: capsule.midY - 2)
    }
}
