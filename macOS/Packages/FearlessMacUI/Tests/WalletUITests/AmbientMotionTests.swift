import AppKit
import Foundation
import SwiftUI
import Testing
@testable import DesignSystem

/// The welcome, launch and lock screens draw a drifting backdrop and a
/// turning halo. They used to redraw at the display's rate for as long as
/// the screen stayed open, even in a background window: about 7 % of a core
/// for a locked app left open behind other windows.
@MainActor
@Suite("Ambient motion", .serialized)
struct AmbientMotionTests {
    @Test func theBackdropDriftsOnTheSameEasedAutoreversingPath() {
        #expect(BrandBackdrop.drift(at: 0) == 0)
        #expect(abs(BrandBackdrop.drift(at: 15) - 0.5) < 0.000_1)
        #expect(abs(BrandBackdrop.drift(at: 30) - 1) < 0.000_1)
        #expect(abs(BrandBackdrop.drift(at: 45) - 0.5) < 0.000_1)
        #expect(abs(BrandBackdrop.drift(at: 60)) < 0.000_1)
        // Ease in and out: slow near the ends, fastest in the middle.
        let start = BrandBackdrop.drift(at: 1) - BrandBackdrop.drift(at: 0)
        let middle = BrandBackdrop.drift(at: 15.5) - BrandBackdrop.drift(at: 14.5)
        #expect(middle > start * 5)
        for second in stride(from: 0.0, through: 30, by: 0.5) {
            #expect(abs(BrandBackdrop.drift(at: second) - BrandBackdrop.drift(at: 60 - second)) < 0.000_1)
        }
    }

    @Test func sakuraStartsInViewAndKeepsFalling() {
        let size = CGSize(width: 460, height: 420)
        let bounds = CGRect(origin: .zero, size: size)
        let first = SakuraPetals.Petal(index: 0, placement: .window, size: size, time: 0)
        let later = SakuraPetals.Petal(index: 0, placement: .window, size: size, time: 1)
        #expect(bounds.contains(first.center))
        #expect(later.center.y > first.center.y)
        #expect(later.center.x != first.center.x)
        #expect(later.rotation != first.rotation)
        // Long after the first petals have fallen, both margins still have visible petals.
        for second in [0.0, 15, 60, 3_600] {
            let centers = (0 ..< 8).map {
                SakuraPetals.Petal(index: $0, placement: .window, size: size, time: second).center
            }.filter { bounds.contains($0) }
            #expect(centers.contains { $0.x < 20 })
            #expect(centers.contains { $0.x > size.width - 20 })
        }
    }

    @Test func theClockHoldsWhilePausedAndResumesWithoutAJump() {
        let clock = AmbientClock()
        let start = Date(timeIntervalSinceReferenceDate: 1_000)
        #expect(clock.seconds(at: start) == 0)
        clock.setRunning(true, at: start)
        #expect(clock.seconds(at: start.addingTimeInterval(4)) == 4)
        clock.setRunning(false, at: start.addingTimeInterval(4))
        // Paused for an hour: still where it stopped.
        #expect(clock.seconds(at: start.addingTimeInterval(3_604)) == 4)
        clock.setRunning(true, at: start.addingTimeInterval(3_604))
        clock.setRunning(true, at: start.addingTimeInterval(3_605))
        #expect(clock.seconds(at: start.addingTimeInterval(3_606)) == 6)
        clock.setRunning(false, at: start.addingTimeInterval(3_606))
        clock.setRunning(false, at: start.addingTimeInterval(3_700))
        #expect(clock.seconds(at: start.addingTimeInterval(3_800)) == 6)
    }

    @Test(arguments: [false, true])
    func brandScreensDrawNoFramesInABackgroundWindow(sakura: Bool) async {
        // Check the sakura separately so that a running halo cannot hide a stalled petal animation.
        // A loaded machine draws fewer frames, so wait up to 20 s for a few.
        let active = await framesDrawn(sakura: sakura, controlActiveState: .key, seconds: 20, enough: 6)
        let background = await framesDrawn(sakura: sakura, controlActiveState: .inactive, seconds: 1.5)
        #expect(active >= 6, "frames in an active window: \(active)")
        #expect(background == 0, "frames in a background window: \(background)")
    }

    /// Hosts the decoration far outside every display and
    /// counts the frames it draws after the first layout, for `seconds` or
    /// until `enough` frames are drawn.
    private func framesDrawn(
        sakura: Bool,
        controlActiveState: ControlActiveState,
        seconds: TimeInterval,
        enough: Int = .max
    ) async -> Int {
        _ = NSApplication.shared
        // Small, so each frame is cheap: the blur scales with the window.
        let size = NSSize(width: 320, height: 240)
        let window = NSWindow(
            contentRect: NSRect(origin: CGPoint(x: -20_000, y: -20_000), size: size),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        let content = ZStack {
            if sakura {
                SakuraPetals(.window)
            } else {
                BrandBackdrop()
                SolarHalo(size: 176)
            }
        }
        .environment(\.controlActiveState, controlActiveState)
        window.contentView = NSHostingView(rootView: content)
        window.setFrame(NSRect(origin: CGPoint(x: -20_000, y: -20_000), size: size), display: true)
        window.orderFrontRegardless()
        defer {
            window.orderOut(nil)
            window.contentView = nil
            window.close()
        }
        await pump(for: 0.5)
        let before = AmbientClock.framesDrawn
        await pump(for: seconds) { AmbientClock.framesDrawn - before >= enough }
        return AmbientClock.framesDrawn - before
    }

    /// Runs the main run loop in short turns with long gaps, so suites that
    /// run alongside on the main actor are not starved while this one waits.
    private func pump(for seconds: TimeInterval, until done: () -> Bool = { false }) async {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline, !done() {
            spin()
            try? await Task.sleep(for: .milliseconds(25))
        }
    }

    private func spin() {
        RunLoop.main.run(until: Date().addingTimeInterval(0.002))
    }
}
