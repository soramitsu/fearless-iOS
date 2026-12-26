import AppKit
import SwiftUI
import Testing
import WalletCore
@testable import DesignSystem

extension CovM3UI {
@MainActor
@Suite("CovM3 brand marks", .serialized)
struct CovM3BrandMarkTests {
    @Test func marksKeepTheirProportions() async throws {
        let wordmark = try #require(await CovM3Render.pixels(Wordmark(height: 20).foregroundStyle(.white), size: CGSize(width: 300, height: 20), scale: 2))
        let wordWidth = try #require(wordmark.inkBounds()).width / 2
        #expect(abs(wordWidth - 20 * 675.5 / 102) < 14, "the wordmark is \(wordWidth) points wide")

        let stacked = try #require(await CovM3Render.pixels(StackedLockup(width: 100).foregroundStyle(.white), size: CGSize(width: 100, height: 200), scale: 2))
        let stackedHeight = try #require(stacked.inkBounds()).height / 2
        #expect(abs(stackedHeight - 100 * 505.3 / 640) < 10, "the stacked lockup is \(stackedHeight) points tall")

        let horizontal = try #require(await CovM3Render.pixels(HorizontalLockup(height: 30).foregroundStyle(.white), size: CGSize(width: 300, height: 30), scale: 2))
        let horizontalWidth = try #require(horizontal.inkBounds()).width / 2
        #expect(abs(horizontalWidth - 30 * 694.31 / 150) < 14, "the horizontal lockup is \(horizontalWidth) points wide")
    }

    @Test func theCrestTakesTheForegroundAndSwitchesToTheSmallMaster() async throws {
        let small = try #require(await CovM3Render.pixels(CrestMark(size: 48).foregroundStyle(Color(hex: 0xFF0000)), size: CGSize(width: 48, height: 48)))
        let large = try #require(await CovM3Render.pixels(CrestMark(size: 96).foregroundStyle(Color(hex: 0xFF0000)), size: CGSize(width: 96, height: 96)))
        let largeAtSmall = try #require(await CovM3Render.pixels(CrestMark(size: 96).foregroundStyle(Color(hex: 0xFF0000)).frame(width: 48, height: 48).scaleEffect(0.5), size: CGSize(width: 48, height: 48)))
        #expect(small.near(0xFF0000) > 50, "the crest is a template image")
        #expect(large.near(0xFF0000) > small.near(0xFF0000))
        #expect(small.differs(from: largeAtSmall), "below 64 points the small master is used")

        let badge = try #require(await CovM3Render.pixels(CrestBadge(size: 80), size: CGSize(width: 80, height: 80)))
        #expect(badge.white() > 100, "a white crest")
        #expect(badge.warm() > 500, "on the icon's sunrise gradient")
        #expect(badge.inked(in: CGRect(x: 0, y: 0, width: 6, height: 6)) == 0, "inside a circle")
        let smallBadge = try #require(await CovM3Render.pixels(CrestBadge(size: 32), size: CGSize(width: 32, height: 32)))
        #expect(smallBadge.white() > 10)
    }

    @Test func marksReadAsTheBrandName() async throws {
        let window = CovM3Window(VStack {
            CrestMark(size: 32)
            CrestBadge(size: 32)
            Wordmark(height: 12)
            StackedLockup(width: 60)
            HorizontalLockup(height: 16)
        }, size: CGSize(width: 200, height: 260))
        defer { window.close() }
        await window.pump(0.05)
        let marks = window.nodes().filter { $0.label == "Fearless" }
        #expect(marks.count == 5)
        #expect(marks.allSatisfy { $0.role == NSAccessibility.Role.image.rawValue })
    }

    @Test func theMenuBarCrestAndToolIconAreTemplatesAndBitmaps() async throws {
        let crest = try #require(NSImage.fearlessMenuBarCrest(pointSize: 22))
        #expect(crest.size == NSSize(width: 22, height: 22))
        #expect(crest.isTemplate)
        let defaultCrest = try #require(NSImage.fearlessMenuBarCrest())
        #expect(defaultCrest.size == NSSize(width: 18, height: 18))
        #expect(crest !== defaultCrest, "each call returns its own copy")

        let icon = try #require(BrandIcon.applicationIcon(size: 64))
        #expect(icon.size == NSSize(width: 64, height: 64))
        let cg = try #require(icon.cgImage(forProposedRect: nil, context: nil, hints: nil))
        #expect(cg.width == 128, "drawn at twice the point size")
        let pixels = try #require(CovM3Pixels(cg))
        #expect(pixels.inked(in: CGRect(x: 0, y: 0, width: 8, height: 8)) == 0, "the rounded square is inset")
        #expect(pixels.warm(in: CGRect(x: 32, y: 32, width: 64, height: 64)) > 100)
        #expect(pixels.white() > 100, "the crest is white")
    }

    @Test func toolsGetThePinkAccentOnlyWhenNoneIsChosen() async {
        let defaults = UserDefaults.standard
        let key = "AppleAccentColor"
        let saved = defaults.volatileDomain(forName: UserDefaults.argumentDomain)
        defer { defaults.setVolatileDomain(saved, forName: UserDefaults.argumentDomain) }
        let before = defaults.object(forKey: key)
        ToolAccent.applyIfUnset()
        if let before {
            #expect((defaults.object(forKey: key) as? NSObject) == (before as? NSObject), "a chosen accent is left alone")
        } else {
            #expect(defaults.integer(forKey: key) == 6, "the system's pink accent for this process")
        }
        let after = defaults.object(forKey: key) as? NSObject
        ToolAccent.applyIfUnset()
        #expect((defaults.object(forKey: key) as? NSObject) == after, "a second call changes nothing")
    }
}

@MainActor
@Suite("CovM3 palette, fonts and formats", .serialized)
struct CovM3PaletteTests {
    @Test func hexColoursParseOnlySixDigits() async {
        #expect(CovM3Render.hex(Color(hex: 0x123456)) == 0x123456)
        #expect(Color(hexString: "#E6007A").flatMap { CovM3Render.hex($0) } == 0xE6007A)
        #expect(Color(hexString: " e6007a \n").flatMap { CovM3Render.hex($0) } == 0xE6007A)
        #expect(Color(hexString: "#E6007") == nil)
        #expect(Color(hexString: "GGGGGG") == nil)
        #expect(Color(hexString: "") == nil)
        #expect(Color(hexString: nil) == nil)
        let faded = NSColor(Color(hex: 0xFF0000, opacity: 0.25)).usingColorSpace(.sRGB)
        #expect(abs((faded?.alphaComponent ?? 0) - 0.25) < 0.01)
    }

    @Test func windowColoursFollowLightAndDark() async {
        let pairs: [(Color, UInt32, UInt32)] = [
            (BrandColor.accent, 0xC2005F, 0xFF4FA3), (BrandColor.gain, 0x00706C, 0x38E8E0), (BrandColor.loss, 0xB93A0B, 0xFF8A3D),
            (BrandColor.final, 0x8A5A00, 0xFFC24A), (BrandColor.warning, 0x9A5B00, 0xFFB13D), (BrandColor.failure, 0xC2261A, 0xFF6A5E),
            (BrandColor.inFlight, 0x00706C, 0x38E8E0), (BrandColor.card, 0xFFFFFF, 0x25242B)
        ]
        for (color, light, dark) in pairs {
            #expect(CovM3Render.hex(color, appearance: .aqua) == light)
            #expect(CovM3Render.hex(color, appearance: .darkAqua) == dark)
            #expect(CovM3Render.hex(color, appearance: .vibrantDark) == dark)
            #expect(CovM3Render.hex(color, appearance: .vibrantLight) == light)
        }
        #expect(CovM3Render.hex(BrandColor.accentFill) == 0xD6006A)
        #expect(CovM3Render.hex(BrandColor.accentFillPressed) == 0xA8005A)
        #expect(CovM3Render.hex(BrandPalette.gold) == 0xFFC24A)
        #expect(CovM3Render.hex(BrandPalette.sealCore) == 0xFFD58A)
        #expect(CovM3Render.components(BrandColor.hairline) != nil)
    }

    @Test func theIconGradientRunsFromEmberToInk() async throws {
        let disc = try #require(await CovM3Render.pixels(Circle().fill(BrandPalette.iconGradient(diameter: 100)), size: CGSize(width: 100, height: 100)))
        let centre = disc.at(50, 42)
        let edge = disc.at(50, 99)
        #expect(centre.r > 220 && centre.b < 90, "ember at the centre")
        #expect(edge.r < centre.r && edge.b >= edge.g, "violet ink towards the rim")
    }

    @Test func theDisplayFaceIsBundledForEveryWeight() async {
        BrandFont.registerIfNeeded()
        BrandFont.registerIfNeeded()
        for weight in BrandFont.Weight.allCases {
            #expect(BrandFont.isAvailable(weight), "\(weight.rawValue) registered")
            #expect(BrandFont.display(20, weight: weight) != Font.system(size: 20, weight: weight.fallback))
        }
        #expect(BrandFont.Weight.regular.fallback == .regular)
        #expect(BrandFont.Weight.medium.fallback == .medium)
        #expect(BrandFont.Weight.semibold.fallback == .semibold)
        #expect(BrandFont.Weight.bold.fallback == .bold)
        #expect(Font.brandDisplay(30) == BrandFont.display(30, weight: .bold))
        #expect(Font.brandDisplay(30, weight: .medium) != Font.brandDisplay(30))
        #expect(NSFontManager.shared.availableFontFamilies.contains { $0.lowercased().contains("figtree") })
    }

    @Test func approximateAndCompactFiatValues() async {
        let us = Locale(identifier: "en_US")
        #expect(Money.fiatApproximate(Decimal(string: "0.06")!, currency: .usd, locale: us) == "$0.06")
        #expect(Money.fiatApproximate(Decimal(string: "0.001")!, currency: .usd, locale: us) == "< $0.01")
        #expect(Money.fiatApproximate(0, currency: .usd, locale: us) == "$0.00", "zero is not 'less than'")
        #expect(Money.fiatApproximate(Decimal(string: "0.4")!, currency: .jpy, locale: us) == "< ¥1", "currencies without cents round to one unit")
        #expect(Money.fiatApproximate(Decimal(string: "12.346")!, currency: .usd, locale: us) == "$12.35")
        #expect(Money.fiatCompact(Decimal(string: "1234.56")!, currency: .usd, locale: us) == "$1,235")
        #expect(Money.fiatCompact(Decimal(string: "0.4")!, currency: .eur, locale: us) == "€0")
        #expect(Money.fiat(Decimal(string: "-0.5")!, currency: .usd, locale: us).contains("0.50"), "small losses keep their digits")
        let tiny = Money.displayDigits(isStablecoin: true, decimals: 1)
        #expect(tiny.minimum == 1 && tiny.maximum == 1)
        let coarse = Money.displayDigits(isStablecoin: false, decimals: 2)
        #expect(coarse.minimum == 0 && coarse.maximum == 2)
        #expect(AddressFormat.grouped("abcdef", size: 0) == "abcdef")
        #expect(AddressFormat.grouped("") == "")
    }

    @Test func theSharedClipboardAndResourcesAreAvailable() async throws {
        #expect(Clipboard.shared === Clipboard.shared)
        #expect(Clipboard.concealedType.rawValue == "org.nspasteboard.ConcealedType")
        #expect(Clipboard.defaultClearDelay == 60)
        #expect(DesignSystemResources.url(forResource: "fearless-crest", withExtension: "svg", subdirectory: "Brand") != nil)
        #expect(DesignSystemResources.url(forResource: "nope", withExtension: "svg", subdirectory: "Brand") == nil)
        let chains = DesignSystemResources.index(of: "Icons/chains", withExtension: "svg")
        #expect(chains["polkadot"] != nil)
        #expect(chains.keys.allSatisfy { $0 == $0.lowercased() }, "stems are lowercased")
        #expect(DesignSystemResources.index(of: "Nope", withExtension: "svg").isEmpty)
        #expect(DesignSystemResources.bundle.bundleURL.lastPathComponent.contains("DesignSystem"))
    }
}
}
