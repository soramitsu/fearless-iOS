import AppKit
import Observation
import SwiftUI
import Testing
@testable import DesignSystem

/// Drives a hosted seal through stage and failure changes.
@MainActor
@Observable
final class CovM3SealModel {
    var stage: SealStage
    var failed = false
    var uncertain = false

    init(stage: SealStage) {
        self.stage = stage
    }
}

struct CovM3SealHarness: View {
    let model: CovM3SealModel

    var body: some View {
        SealView(stage: model.stage, failed: model.failed, uncertain: model.uncertain, size: 120)
    }
}

extension CovM3UI {
@MainActor
@Suite("CovM3 seal", .serialized)
struct CovM3SealTests {
    private let side: CGFloat = 160
    private let t0 = Date(timeIntervalSinceReferenceDate: 800_000_000)

    private func reachedClock(_ stage: SealStage, failed: Bool = false) -> SealClock {
        var clock = SealClock()
        clock.adopt(stage: stage, failed: failed, at: t0, alreadyReached: true)
        return clock
    }

    /// One frame of the seal renderer, drawn straight into a canvas.
    private func frame(
        _ stage: SealStage,
        failed: Bool = false,
        uncertain: Bool = false,
        clock: SealClock? = nil,
        now: Date = .distantFuture,
        animated: Bool = false
    ) async throws -> CovM3Pixels {
        let clock = clock ?? reachedClock(stage, failed: failed)
        return try #require(await CovM3Render.canvas(size: CGSize(width: side, height: side)) { context, size in
            SealRenderer(stage: stage, failed: failed, uncertain: uncertain, clock: clock, now: now, animated: animated)
                .draw(in: &context, size: size)
        })
    }

    @Test func theClockRecordsEachStageOnceAndStaggersStagesThatArriveTogether() async {
        var clock = SealClock()
        clock.adopt(stage: .idle, failed: false, at: t0, alreadyReached: false)
        #expect(clock.reachedAt.isEmpty, "idle is never a reached stage")
        #expect(clock.failedAt == nil)

        clock.adopt(stage: .signed, failed: false, at: t0, alreadyReached: true)
        #expect(clock.reachedAt[.ready] == .distantPast)
        #expect(clock.reachedAt[.signed] == .distantPast)
        #expect(clock.reachedAt[.sent] == nil)

        let later = t0.addingTimeInterval(10)
        clock.adopt(stage: .accepted, failed: false, at: later, alreadyReached: false)
        #expect(clock.reachedAt[.signed] == .distantPast, "a stage already reached keeps its time")
        #expect(clock.reachedAt[.sent] == later)
        #expect(clock.reachedAt[.accepted] == later.addingTimeInterval(BrandMotion.d180))
        #expect(clock.reachedAt[.finalized] == nil)

        clock.adopt(stage: .accepted, failed: true, at: later.addingTimeInterval(1), alreadyReached: false)
        #expect(clock.failedAt == later.addingTimeInterval(1))
        clock.adopt(stage: .accepted, failed: true, at: later.addingTimeInterval(5), alreadyReached: false)
        #expect(clock.failedAt == later.addingTimeInterval(1), "the first failure time stays")
        clock.adopt(stage: .accepted, failed: false, at: later.addingTimeInterval(6), alreadyReached: false)
        #expect(clock.failedAt == nil, "a failure that is withdrawn is forgotten")

        var appeared = SealClock()
        appeared.adopt(stage: .ready, failed: true, at: t0, alreadyReached: true)
        #expect(appeared.failedAt == .distantPast, "a failure seen on appear is drawn complete")
        #expect(appeared != clock)
    }

    @Test func anIdleSealDrawsNothing() async throws {
        let idle = try await frame(.idle)
        #expect(idle.inked() == 0)
        let animatedIdle = try await frame(.idle, now: t0, animated: true)
        #expect(animatedIdle.inked() == 0)
    }

    @Test func eachStageAddsStrokesAndOnlyTheFinalFigureIsWithoutAComet() async throws {
        let ready = try await frame(.ready)
        let signed = try await frame(.signed)
        let sent = try await frame(.sent)
        let accepted = try await frame(.accepted)
        let finalized = try await frame(.finalized)
        #expect(ready.inked() > 0)
        #expect(signed.inked() > ready.inked())
        #expect(sent.inked() > signed.inked())
        #expect(accepted.inked() > sent.inked())
        #expect(finalized.inked() > accepted.inked(), "the lattice and rays ignite only when final")
        for inFlight in [ready, signed, sent, accepted] {
            #expect(inFlight.cyan() > 0, "the stroke still to come is traced in cyan")
        }
        #expect(finalized.cyan() == 0, "nothing is awaited once the transfer is final")
        #expect(finalized.gold() > accepted.gold())
        #expect(ready.gold() > 0, "the rings are drawn in the seal's gold")
    }

    @Test func aFailedSealTurnsEmberWithoutStarsOrGold() async throws {
        let failed = try await frame(.sent, failed: true)
        let healthy = try await frame(.sent)
        #expect(failed.red() > 100)
        #expect(failed.gold() * 10 < failed.red())
        #expect(failed.cyan() == 0, "a failed transfer waits for nothing")
        #expect(healthy.red() < failed.red(), "only the orange glow of a healthy seal comes near ember")
    }

    @Test func anUnconfirmedSealIsNeutralAndStill() async throws {
        let unknown = try await frame(.accepted, uncertain: true)
        #expect(unknown.inked() > 0)
        #expect(unknown.gold() == 0, "neither final gold")
        #expect(unknown.red() == 0, "nor failed ember")
        #expect(unknown.cyan() == 0, "and no comet")
        // Even a final stage drawn as unconfirmed keeps no comet trace.
        let finalUnknown = try await frame(.finalized, uncertain: true)
        #expect(finalUnknown.cyan() == 0)
        #expect(finalUnknown.inked() > unknown.inked())
    }

    @Test func strokesDrawOverTheirOwnTime() async throws {
        var clock = SealClock()
        clock.adopt(stage: .ready, failed: false, at: t0, alreadyReached: false)
        let early = try await frame(.ready, clock: clock, now: t0.addingTimeInterval(0.04), animated: true)
        let done = try await frame(.ready, clock: clock, now: t0.addingTimeInterval(5), animated: true)
        #expect(early.inked() > 0)
        #expect(early.inked() < done.inked(), "the rings are still being drawn")
        let before = try await frame(.ready, clock: clock, now: t0.addingTimeInterval(-1), animated: true)
        #expect(before.inked() < early.inked(), "nothing of a stroke shows before its stage")
    }

    @Test func theFinalIgniteSpreadsOverTime() async throws {
        var clock = reachedClock(.accepted)
        clock.adopt(stage: .finalized, failed: false, at: t0, alreadyReached: false)
        let igniting = try await frame(.finalized, clock: clock, now: t0, animated: true)
        let ignited = try await frame(.finalized, clock: clock, now: t0.addingTimeInterval(ShikibanTokens.sealIgniteSeconds), animated: true)
        let resting = try await frame(.finalized, clock: clock, now: t0.addingTimeInterval(10), animated: true)
        let glowing = try await frame(.finalized, clock: clock, now: t0.addingTimeInterval(0.9), animated: true)
        #expect(igniting.inked() < ignited.inked(), "the lattice ignites after the hexagram")
        #expect(resting.changedPixels(from: ignited) > 100, "the glow eases back once the figure rests")
        #expect(igniting.cyan() == 0)
        #expect(glowing.gold() > 0)
        // Without a recorded time the figure is drawn whole.
        let unrecorded = try await frame(.finalized, clock: SealClock(), now: t0, animated: true)
        #expect(unrecorded.inked() >= resting.inked() - resting.inked() / 20)
    }

    @Test func aBreakingSealFallsApart() async throws {
        var clock = reachedClock(.sent)
        clock.adopt(stage: .sent, failed: true, at: t0, alreadyReached: false)
        let intact = try await frame(.sent, failed: true, clock: clock, now: t0, animated: true)
        let broken = try await frame(.sent, failed: true, clock: clock, now: t0.addingTimeInterval(5), animated: true)
        let intactY = try #require(intact.centroidY())
        let brokenY = try #require(broken.centroidY())
        #expect(brokenY > intactY + 1, "the strokes drop as the figure breaks")
        // A failure with no recorded time is drawn fully broken.
        let unrecorded = try await frame(.sent, failed: true, clock: reachedClock(.sent), now: t0, animated: true)
        #expect(try #require(unrecorded.centroidY()) > intactY + 1)
    }

    @Test func theCometRunsAlongTheAwaitedStroke() async throws {
        let clock = reachedClock(.signed)
        let period = ShikibanTokens.sealCometSeconds
        let base = (t0.timeIntervalSinceReferenceDate / period).rounded(.down) * period
        let still = try await frame(.signed, clock: clock, now: .distantFuture, animated: false)
        let midway = try await frame(.signed, clock: clock, now: Date(timeIntervalSinceReferenceDate: base + period * 0.5), animated: true)
        let starting = try await frame(.signed, clock: clock, now: Date(timeIntervalSinceReferenceDate: base + period * 0.02), animated: true)
        let leaving = try await frame(.signed, clock: clock, now: Date(timeIntervalSinceReferenceDate: base + period * 0.97), animated: true)
        #expect(midway.cyan() > still.cyan(), "the comet adds to the dashed trace")
        #expect(midway.cyan() > starting.cyan(), "a comet entering the stroke shows only its head")
        #expect(leaving.cyan() >= still.cyan())
        for stage in [SealStage.ready, .sent, .accepted] {
            let moving = try await frame(stage, clock: reachedClock(stage), now: Date(timeIntervalSinceReferenceDate: base + period * 0.5), animated: true)
            #expect(moving.cyan() > 0, "\(stage) awaits a stroke")
        }
        // An unconfirmed seal keeps a still trace even when motion is allowed.
        let unknown = try await frame(.signed, uncertain: true, clock: clock, now: Date(timeIntervalSinceReferenceDate: base + period * 0.5), animated: true)
        #expect(unknown.cyan() == 0)
    }

    @Test func theViewDrawsTheSameFigureWithAndWithoutMotion() async throws {
        let size = CGSize(width: 120, height: 120)
        let moving = try #require(await CovM3Render.pixels(SealView(stage: .accepted, size: 120), size: size))
        let still = try #require(await CovM3Render.pixels(SealView(stage: .accepted, size: 120).environment(\.staticRendering, true), size: size))
        let reduced = try #require(await CovM3Render.pixels(SealView(stage: .accepted, size: 120).environment(\._accessibilityReduceMotion, true), size: size))
        for image in [moving, still, reduced] {
            #expect(image.inked() > 120 * 120 / 2, "the disc fills the frame")
            #expect(image.gold() > 0)
        }
        let failed = try #require(await CovM3Render.pixels(SealView(stage: .accepted, failed: true, size: 120).environment(\.staticRendering, true), size: size))
        #expect(failed.red() > 0)
        #expect(failed.red() > still.red())
        let unknownButFailed = try #require(await CovM3Render.pixels(SealView(stage: .accepted, failed: true, uncertain: true, size: 120).environment(\.staticRendering, true), size: size))
        #expect(unknownButFailed.changedPixels(from: failed) < 120 * 120 / 100, "a failure outranks an unknown outcome")
        #expect(unknownButFailed.red() > 0)
    }

    @Test func theHostedSealFollowsStageChangesAndSaysWhereItIs() async throws {
        let model = CovM3SealModel(stage: .ready)
        let window = CovM3Window(CovM3SealHarness(model: model).environment(\.staticRendering, true), size: CGSize(width: 120, height: 120))
        defer { window.close() }
        await window.pump(0.05)
        #expect(window.node(label: "Transfer progress")?.value == "Preparing to sign")
        let ready = try #require(window.snapshot())

        model.stage = .accepted
        await window.pump(0.05)
        let accepted = try #require(window.snapshot())
        #expect(accepted.gold() > ready.gold(), "new stages draw new strokes")
        #expect(window.node(label: "Transfer progress")?.value == "Included in a block")

        model.failed = true
        await window.pump(0.05)
        let failed = try #require(window.snapshot())
        #expect(failed.red() > accepted.red())
        #expect(window.node(label: "Transfer progress")?.value == "Failed")

        model.failed = false
        model.uncertain = true
        await window.pump(0.05)
        let unknown = try #require(window.snapshot())
        #expect(unknown.red() < failed.red())
        #expect(window.node(label: "Transfer progress")?.value == "Sent, confirmation unknown")

        model.uncertain = false
        model.stage = .finalized
        // The redraw stops once the final stroke has landed (1.8 s later).
        try await Task.sleep(for: .seconds(2.1))
        await window.pump(0.05)
        let final = try #require(window.snapshot())
        #expect(final.gold() > accepted.gold())
        #expect(window.node(label: "Transfer progress")?.value == "Final")
    }

    @Test func theAnimatedHostedSealSettles() async throws {
        let model = CovM3SealModel(stage: .signed)
        let window = CovM3Window(CovM3SealHarness(model: model), size: CGSize(width: 120, height: 120))
        defer { window.close() }
        await window.pump(0.05)
        model.stage = .sent
        // Both stages animate. Check the sent frame after SwiftUI has applied the change.
        #expect(await window.settle(timeout: 2 * ShikibanTokens.sealCometSeconds) {
            guard window.node(label: "Transfer progress")?.value == SealStage.sent.spokenDescription,
                  let sent = window.snapshot() else { return false }
            return sent.cyan() > 0
        }, "the comet runs while the transfer is in flight")
        model.failed = true
        try await Task.sleep(for: .seconds(2.0))
        await window.pump(0.05)
        let failed = try #require(window.snapshot())
        #expect(failed.red() > 0)
        #expect(failed.cyan() == 0)
    }
}

@MainActor
@Suite("CovM3 dial and loader", .serialized)
struct CovM3DialLoaderTests {
    private let size = CGSize(width: 80, height: 80)

    private func dial(_ done: Int, _ failed: Int, _ total: Int, still: Bool = true) async throws -> CovM3Pixels {
        let view = SyncDial(done: done, failed: failed, total: total, size: 80)
        return try #require(await CovM3Render.pixels(still ? AnyView(view.environment(\.staticRendering, true)) : AnyView(view), size: size, scale: 1))
    }

    private let centre = CGRect(x: 32, y: 32, width: 16, height: 16)
    private let rightHalf = CGRect(x: 44, y: 0, width: 36, height: 80)
    private let leftHalf = CGRect(x: 0, y: 0, width: 36, height: 80)
    private let topLeft = CGRect(x: 0, y: 0, width: 36, height: 36)

    @Test func aFinishedSyncFillsTheCentre() async throws {
        let finished = try await dial(8, 0, 8)
        #expect(finished.warm(in: centre) > 50, "a gold dot marks a finished sync")
        #expect(finished.red() == 0)
        let halfway = try await dial(4, 0, 8)
        #expect(halfway.warm(in: centre) == 0, "no dot while networks are outstanding")
        #expect(halfway.warm(in: rightHalf) > halfway.warm(in: leftHalf) + 20, "shares light clockwise from 12 o'clock")
    }

    @Test func networksThatGaveUpAreEmberAtTheEnd() async throws {
        let partly = try await dial(6, 2, 8)
        #expect(partly.red(in: topLeft) > 20, "the last share is ember")
        #expect(partly.red(in: rightHalf) == 0)
        #expect(partly.warm(in: centre) > 50, "everything answered or gave up")
    }

    @Test func aCometCirclesOnlyWhileNetworksAreOutstanding() async throws {
        let moving = try await dial(0, 0, 8, still: false)
        let still = try await dial(0, 0, 8, still: true)
        #expect(moving.cyan() > 0)
        #expect(still.cyan() == 0, "nothing moves in a still render")
        let finishedMoving = try await dial(8, 0, 8, still: false)
        #expect(finishedMoving.cyan() == 0, "the comet stops when everything has answered")
    }

    @Test func invalidCountsAreClampedAndNoNetworksIsNotASync() async throws {
        let none = try await dial(0, 0, 0)
        let negative = try await dial(-3, -1, -5)
        #expect(!negative.differs(from: none))
        #expect(none.warm(in: centre) == 0, "no dot without networks")
        #expect(none.inked() > 0, "the unlit ring is still drawn")

        let window = CovM3Window(HStack {
            SyncDial(done: 2, failed: 0, total: 8)
            SyncDial(done: 0, failed: 0, total: 0)
            SyncDial(done: 6, failed: 2, total: 8)
        }.environment(\.staticRendering, true), size: CGSize(width: 120, height: 40))
        defer { window.close() }
        await window.pump(0.05)
        let labels = window.labels()
        #expect(labels.filter { $0 == "Syncing networks" }.count == 1)
        #expect(labels.filter { $0 == "Networks synced" }.count == 2)
        let values = Set(window.nodes().filter { $0.label.hasPrefix("Syncing") || $0.label.hasPrefix("Networks") }.map(\.value))
        #expect(values == ["2 of 8 answered", "No networks", "6 of 8 answered, 2 unavailable"])
    }

    @Test func theLoaderDrawsThreeCometsAndBrightensOneUnderReduceMotion() async throws {
        let loaderSize = CGSize(width: 60, height: 60)
        let still = try #require(await CovM3Render.pixels(CometLoader(size: 60).environment(\.staticRendering, true), size: loaderSize))
        let reduced = try #require(await CovM3Render.pixels(CometLoader(size: 60).environment(\._accessibilityReduceMotion, true), size: loaderSize))
        let moving = try #require(await CovM3Render.pixels(CometLoader(size: 60), size: loaderSize))
        #expect(still.cyan() > 0)
        #expect(reduced.cyan() > 0)
        #expect(reduced.cyan() < still.cyan(), "two of the three comets rest dimmed")
        #expect(moving.cyan() > 0)
        #expect(still.inked() > moving.cyan(), "the rim is drawn under the comets")

        let window = CovM3Window(CometLoader().environment(\.staticRendering, true), size: CGSize(width: 40, height: 40))
        defer { window.close() }
        await window.pump(0.05)
        #expect(window.node(label: "Loading") != nil)
    }
}

@MainActor
@Suite("CovM3 brand surfaces", .serialized)
struct CovM3BrandSurfaceTests {
    @Test func theLatticeTilesTheSurfaceInItsColour() async throws {
        let size = CGSize(width: 120, height: 120)
        let fine = try #require(await CovM3Render.pixels(AsanohaPattern(cell: 12, color: .red, lineWidth: 1), size: size))
        let coarse = try #require(await CovM3Render.pixels(AsanohaPattern(cell: 48, color: .red, lineWidth: 1), size: size))
        let standard = try #require(await CovM3Render.pixels(AsanohaPattern(), size: size, scheme: .dark))
        #expect(fine.red() > coarse.red(), "a smaller cell draws more lines")
        #expect(coarse.red() > 0)
        #expect(fine.cyan() == 0)
        #expect(standard.inked(alpha: 10) > 0, "the default lattice is thin white")
    }

    @Test func registrationMarksSitInTheCornersAndOnTheEdges() async throws {
        let marks = try #require(await CovM3Render.pixels(RegistrationMarks(), size: CGSize(width: 200, height: 120), scale: 1))
        for corner in [CGRect(x: 0, y: 0, width: 24, height: 24), CGRect(x: 176, y: 0, width: 24, height: 24),
                       CGRect(x: 0, y: 96, width: 24, height: 24), CGRect(x: 176, y: 96, width: 24, height: 24)] {
            #expect(marks.warm(in: corner) > 0, "a bracket in \(corner)")
        }
        #expect(marks.warm(in: CGRect(x: 95, y: 0, width: 10, height: 12)) > 0, "a tick at the top centre")
        #expect(marks.inked(in: CGRect(x: 40, y: 30, width: 120, height: 60)) == 0, "the middle stays clear")
        let tight = try #require(await CovM3Render.pixels(RegistrationMarks(inset: 30, arm: 4), size: CGSize(width: 200, height: 120), scale: 1))
        #expect(tight.warm(in: CGRect(x: 0, y: 0, width: 20, height: 20)) == 0, "a larger inset moves the brackets in")
    }

    @Test func theBackdropIsInkWithASunriseFromTheTop() async throws {
        let size = CGSize(width: 300, height: 200)
        let still = try #require(await CovM3Render.pixels(BrandBackdrop().environment(\.staticRendering, true), size: size, scale: 1))
        #expect(still.inked() == 300 * 200, "the backdrop is opaque")
        let topCentre = still.at(150, 2)
        let bottomCorner = still.at(2, 198)
        #expect(topCentre.r > bottomCorner.r + 40, "the glow comes from the top")
        #expect(bottomCorner.b > bottomCorner.r, "the ink is a deep violet")

        // Hosted, the drift starts on appear when motion is allowed and not otherwise.
        for environment in [false, true] {
            let window = CovM3Window(BrandBackdrop().environment(\.staticRendering, environment), size: CGSize(width: 200, height: 140))
            defer { window.close() }
            await window.pump(0.1)
            let drawn = try #require(window.snapshot())
            #expect(drawn.inked() == drawn.width * drawn.height)
            #expect(window.nodes().isEmpty, "the backdrop is hidden from VoiceOver")
        }
    }

    @Test func theHaloDrawsTheRingsAndTicksAtRestWithoutMotion() async throws {
        let size = CGSize(width: 100, height: 100)
        let still = try #require(await CovM3Render.pixels(SolarHalo(size: 100).environment(\.staticRendering, true), size: size))
        let again = try #require(await CovM3Render.pixels(SolarHalo(size: 100).environment(\.staticRendering, true), size: size))
        let moving = try #require(await CovM3Render.pixels(SolarHalo(size: 100), size: size))
        #expect(still.gold() > 0)
        #expect(!still.differs(from: again), "a still halo always rests in the same place")
        #expect(moving.gold() > 0)
        #expect(still.inked(in: CGRect(x: 40, y: 40, width: 20, height: 20)) < still.inked(in: CGRect(x: 0, y: 40, width: 20, height: 20)) + 400)
    }
}

@Suite("CovM3 geometry and motion")
struct CovM3GeometryTests {
    private let centre = CGPoint(x: 50, y: 40)

    @Test func unitPointsMapIntoTheView() async {
        #expect(ShikibanGeometry.point(0, 0, centre: centre, scale: 10) == centre)
        #expect(ShikibanGeometry.point(1, -1, centre: centre, scale: 10) == CGPoint(x: 60, y: 30))
    }

    @Test func strokesBecomePathsOfTheirShape() async {
        let line = SolarStroke(shape: .line(x1: -1, y1: 0, x2: 1, y2: 0), group: .ray, weight: 1, revealStart: 0, revealEnd: 1)
        let linePath = ShikibanGeometry.path(for: line, centre: centre, scale: 20)
        #expect(linePath.boundingRect.width == 40)
        #expect(linePath.boundingRect.height == 0)
        let ring = SolarStroke(shape: .circle(cx: 0, cy: 0, r: 1), group: .ring, weight: 1, revealStart: 0, revealEnd: 1)
        let ringPath = ShikibanGeometry.path(for: ring, centre: centre, scale: 20)
        #expect(abs(ringPath.boundingRect.width - 40) < 0.5)
        #expect(abs(ringPath.boundingRect.midX - centre.x) < 0.5)
        // Circles start at 12 o'clock; anticlockwise reaches 9 o'clock a quarter of the way round.
        let quarter = ringPath.trimmedPath(from: 0, to: 0.25).boundingRect
        #expect(quarter.minX < centre.x - 19)
        #expect(quarter.maxX <= centre.x + 0.5)
        let clockwise = ShikibanGeometry.circle(cx: 0, cy: 0, r: 1, centre: centre, scale: 20, clockwise: true, segments: 8)
        #expect(clockwise.trimmedPath(from: 0, to: 0.25).boundingRect.minX >= centre.x - 0.5)
    }

    @Test func arcsRunClockwiseAndEmptySpansCollapse() async {
        let quarter = ShikibanGeometry.arc(radius: 1, fromTurn: 0, toTurn: 0.25, centre: centre, scale: 10)
        #expect(abs(quarter.currentPoint!.x - 60) < 0.01, "a quarter turn ends at 3 o'clock")
        #expect(abs(quarter.currentPoint!.y - 40) < 0.01)
        let backwards = ShikibanGeometry.arc(radius: 1, fromTurn: 0.5, toTurn: 0.2, centre: centre, scale: 10)
        #expect(backwards.boundingRect.width < 0.001)
        #expect(backwards.boundingRect.height < 0.001)
    }

    @Test func theMirrorRimIsClosedAndWithinTheFigure() async {
        let rim = ShikibanGeometry.mirrorRim(centre: centre, scale: 10)
        #expect(!rim.isEmpty)
        #expect(rim.boundingRect.width <= 20.01)
        #expect(rim.boundingRect.width > 18)
        #expect(abs(rim.boundingRect.midX - centre.x) < 0.1)
    }

    @Test func trimsWrapPastTheEnd() async {
        let rim = ShikibanGeometry.mirrorRim(centre: centre, scale: 10)
        #expect(ShikibanGeometry.wrappedTrim(rim, from: 0.95, length: 0.1).count == 2)
        #expect(ShikibanGeometry.wrappedTrim(rim, from: 1.2, length: 0.1).count == 1, "whole turns are dropped")
        #expect(ShikibanGeometry.wrappedTrim(rim, from: -0.3, length: 0.1).count == 1)
    }

    @Test func settleEasesFromZeroToOne() async {
        #expect(ShikibanGeometry.settle(-1) == 0)
        #expect(ShikibanGeometry.settle(0) == 0)
        #expect(ShikibanGeometry.settle(1) == 1)
        #expect(ShikibanGeometry.settle(3) == 1)
        let half = ShikibanGeometry.settle(0.5)
        #expect(half > 0.85 && half < 1, "a fast start and a long settle")
    }

    @Test func motionUsesTheKitLadderAndEasings() async {
        #expect([BrandMotion.d90, BrandMotion.d128, BrandMotion.d180, BrandMotion.d255, BrandMotion.d360, BrandMotion.d510, BrandMotion.d720, BrandMotion.d1020] == ShikibanTokens.durations)
        #expect(BrandMotion.settle() == BrandMotion.settle(BrandMotion.d360))
        #expect(BrandMotion.settle() != BrandMotion.settle(BrandMotion.d180))
        #expect(BrandMotion.depart() == BrandMotion.depart(BrandMotion.d128))
        #expect(BrandMotion.glide() == BrandMotion.glide(BrandMotion.d255))
        #expect(BrandMotion.glide(BrandMotion.d360) != BrandMotion.settle(BrandMotion.d360), "each easing has its own curve")
        #expect(BrandMotion.depart(BrandMotion.d360) != BrandMotion.settle(BrandMotion.d360))
    }

    @Test func theSnapshotAndPrivacyFlagsLiveInTheEnvironment() async {
        var environment = EnvironmentValues()
        #expect(!environment.staticRendering)
        #expect(!environment.balancesHidden)
        environment.staticRendering = true
        environment.balancesHidden = true
        #expect(environment.staticRendering)
        #expect(environment.balancesHidden)
    }
}
}
