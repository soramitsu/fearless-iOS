import SwiftUI

/// Iroha Connect's sakura. The full field falls behind the cards, with a
/// smaller breeze in the artwork so petals remain visible in a short window.
package struct SakuraPetals: View {
    package enum Placement {
        case window, artwork
    }

    let placement: Placement
    @MotionAllowed private var motionAllowed
    @WindowInUse private var windowInUse
    @State private var clock = AmbientClock()

    package init(_ placement: Placement) {
        self.placement = placement
    }

    package var body: some View {
        let falling = motionAllowed && windowInUse
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !falling)) { timeline in
            let time = motionAllowed ? clock.seconds(at: timeline.date) : 0
            Canvas { context, size in
                for index in 0 ..< (placement == .window ? 26 : 8) {
                    let petal = Petal(index: index, placement: placement, size: size, time: time)
                    var brush = context
                    brush.translateBy(x: petal.center.x, y: petal.center.y)
                    brush.rotate(by: petal.rotation)
                    brush.scaleBy(x: petal.width, y: petal.radius)
                    brush.opacity = petal.opacity
                    brush.fill(Self.outline, with: Self.blush)
                }
            }
        }
        .onChange(of: falling, initial: true) { clock.setRunning(falling, at: Date()) }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    struct Petal {
        let center: CGPoint
        let rotation: Angle
        let radius: Double
        let width: Double
        let opacity: Double

        init(index: Int, placement: Placement, size: CGSize, time: TimeInterval) {
            // Stagger both axes from the first frame, including under Reduce Motion.
            let seed = Double(index)
            let phase = seed * 2.4
            let depth = 0.5 + 0.5 * sin(seed * 4.1 + 1)
            let speed = (24 + 24 * depth) * (placement == .window ? 1 : 0.6)
            let travel = size.height + 24
            let start = ((placement == .window ? 0.16 : 0.32) + seed * 0.618).truncatingRemainder(dividingBy: 1)
            let vertical = (start * travel + time * speed).truncatingRemainder(dividingBy: travel) - 12
            let sway = sin(phase + time * 0.9) + 0.5 * cos(phase + time * 1.6)
            let horizontal: Double
            if placement == .window, index < 8 {
                // Let a few petals drift through the exposed margins of even a full card stack.
                let inset = 10 + 5 * sway
                horizontal = index.isMultiple(of: 2) ? inset : size.width - inset
            } else {
                let column = (0.75 + seed * 0.279).truncatingRemainder(dividingBy: 1)
                horizontal = size.width * column + (placement == .window ? 18 : 10) * sway
            }
            center = CGPoint(x: horizontal, y: vertical)
            rotation = .radians(phase + 0.6 * sway + time * (index.isMultiple(of: 2) ? 0.7 : -0.5))
            radius = 4.5 + 5 * depth
            width = radius * (0.3 + 0.7 * abs(cos(phase + time * 1.2)))
            // Soften the boundary at the header divider.
            let edge = min(vertical, size.height - vertical)
            let fade = placement == .artwork ? min(1, max(0, edge / 14)) : 1
            opacity = (0.46 + 0.42 * depth) * fade
        }
    }

    /// A forked tip, rounded lobes and a tapered, deeper pink base.
    private static let outline = Path { path in
        path.move(to: CGPoint(x: 0, y: -0.65))
        path.addCurve(
            to: CGPoint(x: 0.66, y: -0.32),
            control1: CGPoint(x: 0.28, y: -1.37),
            control2: CGPoint(x: 0.72, y: -0.89)
        )
        path.addCurve(
            to: CGPoint(x: 0, y: 1),
            control1: CGPoint(x: 0.58, y: 0.34),
            control2: CGPoint(x: 0.3, y: 0.74)
        )
        path.addCurve(
            to: CGPoint(x: -0.66, y: -0.32),
            control1: CGPoint(x: -0.38, y: 0.72),
            control2: CGPoint(x: -0.72, y: 0.12)
        )
        path.addCurve(
            to: CGPoint(x: 0, y: -0.65),
            control1: CGPoint(x: -0.6, y: -0.91),
            control2: CGPoint(x: -0.21, y: -1.36)
        )
        path.closeSubpath()
    }

    private static let blush = GraphicsContext.Shading.linearGradient(
        Gradient(colors: [Color(hex: 0xFFE2EB), Color(hex: 0xFAA3C9), Color(hex: 0xEB538D)]),
        startPoint: CGPoint(x: -0.5, y: -0.85), endPoint: CGPoint(x: 0.4, y: 0.9)
    )
}
