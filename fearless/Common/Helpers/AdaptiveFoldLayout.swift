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
