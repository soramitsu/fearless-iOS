import UIKit

/// Layout rules for a phone-idiom window as large as a small iPad's, such as the inner screen of a foldable
/// iPhone. They key on the window's measured size, never on the device model.
extension AdaptiveLayout {
    /// The shorter side a phone-idiom window needs to be laid out like a regular-width iPad window. No slab
    /// iPhone reaches it in any orientation: a Pro Max is 440 pt on its short side, portrait or landscape.
    static let largePhoneWindowMinimumSide: CGFloat = 600

    static func isLargePhoneWindow(size: CGSize, idiom: UIUserInterfaceIdiom) -> Bool {
        idiom == .phone && min(size.width, size.height) >= largePhoneWindowMinimumSide
    }

    /// The code paths that switch live between a wide layout and a compact one: every iPad window, and a large
    /// phone window. An iPhone keeps its fixed phone presentation.
    static func usesAdaptiveLayout(_ traits: UITraitCollection) -> Bool {
        traits.userInterfaceIdiom == .pad || isRegularWidth(traits)
    }

    /// The custom tab bar draws its capsule, light well and raised Polkaswap orb along a horizontal bar, so a phone
    /// keeps horizontal bars where the system would otherwise place a vertical bar. False returns the system's
    /// default; iPad is never changed.
    static let keepsHorizontalBars = true

    static func keepsHorizontalBars(idiom: UIUserInterfaceIdiom) -> Bool {
        keepsHorizontalBars && idiom != .pad
    }

    /// Sheets sized as a share of the window give way to a card's bounds on iPad and in a large phone window;
    /// an iPhone keeps its required heights.
    static func sheetHeightsGiveWay(idiom: UIUserInterfaceIdiom, windowTraits: UITraitCollection?) -> Bool {
        idiom == .pad || windowTraits?.isLargePhoneWindow == true
    }

    static var sheetHeightsGiveWay: Bool {
        sheetHeightsGiveWay(
            idiom: UIDevice.current.userInterfaceIdiom,
            windowTraits: SceneWindowFinder.mainWindow()?.traitCollection
        )
    }

    /// Keep a system bar's title, artwork and accessible controls on the same side as the content column.
    static func layoutHorizontalBar(_ bar: UIView, in view: UIView, wasUsingPane: Bool) -> Bool {
        guard let container = bar.superview else { return wasUsingPane }
        let bounds = view.bounds
        let book = fold(in: view).flatMap { $0.isVertical && $0.crosses(bounds) ? $0 : nil }
        guard book != nil || wasUsingPane else { return false }

        let pane = book?.contentSide(of: bounds, layoutDirection: view.effectiveUserInterfaceLayoutDirection) ?? bounds
        let span = view.convert(pane, to: container)
        var frame = bar.frame
        frame.origin.x = span.minX
        frame.size.width = span.width
        if bar.frame != frame {
            bar.frame = frame
            bar.setNeedsLayout()
            bar.layoutIfNeeded()
        }
        return book != nil
    }

    /// The height of the app's window, for sheets sized as a share of it. On an iPhone it is the screen's height;
    /// a foldable's window follows the display it is on.
    static var appWindowHeight: CGFloat {
        SceneWindowFinder.mainWindow()?.bounds.height ?? UIScreen.main.bounds.height
    }
}

/// Whether a window is a large phone window. `FearlessWindow` sets it from its own size, and every view, child
/// controller and presentation in that window inherits it.
@available(iOS 17.0, *)
enum LargePhoneWindowTrait: UITraitDefinition {
    static let defaultValue = false
    static let name = "LargePhoneWindow"
}

extension UITraitCollection {
    var isLargePhoneWindow: Bool {
        guard #available(iOS 17.0, *) else {
            return false
        }
        return self[LargePhoneWindowTrait.self]
    }
}

// MARK: - Half open

/// The hinge's state, mirrored from `UIHinge.Status` (iOS 27.1) so layout and its tests do not depend on it.
enum AdaptiveHingePosture: Equatable {
    case unknown
    case closed
    case halfOpen
    case open
}

@available(iOS 27.1, *)
extension AdaptiveHingePosture {
    init(_ status: UIHinge.Status?) {
        switch status {
        case .closed:
            self = .closed
        case .partiallyOpen:
            self = .halfOpen
        case .fullyOpen:
            self = .open
        default:
            self = .unknown
        }
    }
}

/// A division region the system reserves in a view: the fold, margins for interactive content included.
struct AdaptiveFoldRegion: Equatable {
    let frame: CGRect
    let isActive: Bool
}

/// Where the hinge divides a view while the device is half open, in that view's coordinates.
struct AdaptiveFold: Equatable {
    let frame: CGRect

    /// A fold from top to bottom, held like a book, rather than across, held like a laptop.
    var isVertical: Bool {
        frame.height >= frame.width
    }

    /// Only a half-open hinge divides the screen; flat, it is one surface.
    static func mayDivide(posture: AdaptiveHingePosture) -> Bool {
        posture == .halfOpen
    }

    /// A region divides when the posture allows it and the region says it is active.
    static func isRespected(regionIsActive: Bool, posture: AdaptiveHingePosture) -> Bool {
        regionIsActive && mayDivide(posture: posture)
    }

    /// The fold that divides `bounds` now, if any.
    static func dividing(
        _ bounds: CGRect,
        regions: [AdaptiveFoldRegion],
        posture: AdaptiveHingePosture
    ) -> AdaptiveFold? {
        let region = regions.first { region in
            isRespected(regionIsActive: region.isActive, posture: posture) &&
                !region.frame.isEmpty && region.frame.intersects(bounds)
        }
        return region.map { AdaptiveFold(frame: $0.frame) }
    }

    /// Whether the fold runs through `rect` along its axis.
    func crosses(_ rect: CGRect) -> Bool {
        isVertical
            ? frame.minX < rect.maxX && frame.maxX > rect.minX
            : frame.minY < rect.maxY && frame.maxY > rect.minY
    }

    /// The parts of `rect` on either side of the fold: left then right, or top then bottom.
    func sides(of rect: CGRect) -> (first: CGRect, second: CGRect) {
        var first = rect
        var second = rect
        if isVertical {
            first.size.width = max(0, min(frame.minX, rect.maxX) - rect.minX)
            second.origin.x = max(frame.maxX, rect.minX)
            second.size.width = max(0, rect.maxX - second.minX)
        } else {
            first.size.height = max(0, min(frame.minY, rect.maxY) - rect.minY)
            second.origin.y = max(frame.maxY, rect.minY)
            second.size.height = max(0, rect.maxY - second.minY)
        }
        return (first, second)
    }

    /// Where one pane of content goes: beside a vertical fold the wider side, the trailing one when they match; below a
    /// horizontal fold, on the half that lies flat under the hands.
    func contentSide(of rect: CGRect, layoutDirection: UIUserInterfaceLayoutDirection = .leftToRight) -> CGRect {
        let (first, second) = sides(of: rect)
        guard isVertical else {
            return second
        }
        if abs(first.width - second.width) < 1 {
            return layoutDirection == .rightToLeft ? first : second
        }
        return first.width > second.width ? first : second
    }
}

extension AdaptiveLayout {
    /// The fold dividing `view` while a foldable's large window is half open; nil everywhere else.
    static func fold(in view: UIView) -> AdaptiveFold? {
        guard view.traitCollection.isLargePhoneWindow, let window = view.window as? FearlessWindow else {
            return nil
        }
        return window.fold(in: view)
    }

    /// Insets that place a column of at most `maxWidth` in `available`, on one side of a vertical fold that runs
    /// through it. Nil when there is no such fold.
    static func columnInsets(
        in available: CGRect,
        avoiding fold: AdaptiveFold?,
        maxWidth: CGFloat = contentColumnWidth
    ) -> (left: CGFloat, right: CGFloat)? {
        guard let fold = fold, fold.isVertical, fold.crosses(available) else {
            return nil
        }
        let side = fold.contentSide(of: available)
        let width = min(maxWidth, side.width)
        let left = (side.midX - width / 2 - available.minX).rounded(.down)
        let right = (available.maxX - side.midX - width / 2).rounded(.down)
        return (max(0, left), max(0, right))
    }

    /// Two panes split at a vertical fold that runs through `frame`, one on each side and each at least
    /// `minimumWidth` wide. Nil when there is no such fold.
    static func panes(
        of frame: CGRect,
        avoiding fold: AdaptiveFold?,
        minimumWidth: CGFloat = 300
    ) -> (first: CGRect, second: CGRect)? {
        guard let fold = fold, fold.isVertical, fold.crosses(frame) else {
            return nil
        }
        let sides = fold.sides(of: frame)
        guard sides.first.width >= minimumWidth, sides.second.width >= minimumWidth else {
            return nil
        }
        return sides
    }

    /// A card's frame in `safeFrame` kept off a fold: in the content side of a vertical fold, or below a
    /// horizontal fold when it fits there. Nil when nothing needs to move.
    static func cardFrame(height: CGFloat, in safeFrame: CGRect, avoiding fold: AdaptiveFold?) -> CGRect? {
        guard let fold = fold, fold.crosses(safeFrame) else {
            return nil
        }
        let side = fold.contentSide(of: safeFrame)
        let width = sheetCardWidth(containerWidth: fold.isVertical ? side.width : safeFrame.width)
        let available = max(0, side.height - 2 * sheetMargin)
        if !fold.isVertical, height > available {
            return nil
        }
        let cardHeight = min(height, available)
        return CGRect(x: side.midX - width / 2, y: side.midY - cardHeight / 2, width: width, height: cardHeight)
    }
}
