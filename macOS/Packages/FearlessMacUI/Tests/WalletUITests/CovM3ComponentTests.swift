import AppKit
import SwiftUI
import Testing
import WalletCore
@testable import DesignSystem
@testable import WalletPreviewSupport

private let us = Locale(identifier: "en_US")

@MainActor
private func covM3Has(_ window: CovM3Window, _ text: String) -> Bool {
    window.nodes().contains { $0.label == text || $0.value == text || $0.title == text }
}

/// Collects what a view's callbacks report.
@MainActor
final class CovM3Flag {
    var count = 0
}

extension CovM3UI {
@MainActor
@Suite("CovM3 amounts", .serialized)
struct CovM3AmountTests {
    private let size = CGSize(width: 220, height: 30)

    private func same(_ view: some View, as reference: some View) async throws -> Bool {
        let a = try #require(await CovM3Render.pixels(view.environment(\.locale, us), size: size))
        let b = try #require(await CovM3Render.pixels(reference.environment(\.locale, us), size: size))
        #expect(a.inked() > 0)
        return !a.differs(from: b)
    }

    @Test func amountsShowTheirSignSymbolAndDigits() async throws {
        #expect(try await same(AmountText(amount("12.5", 10), symbol: "DOT", sign: .plus), as: Text("+12.5 DOT").monospacedDigit()))
        #expect(try await same(AmountText(amount("3", 12), symbol: "KSM", sign: .minus), as: Text("−3 KSM").monospacedDigit()))
        #expect(try await same(AmountText(amount("7.1", 6), minimumFractionDigits: 2), as: Text("7.10").monospacedDigit()))
        #expect(try await same(AmountText(amount("1.234567", 10), symbol: "DOT", maximumFractionDigits: 2), as: Text("1.23 DOT").monospacedDigit()))
        #expect(try await same(AmountText(amount("12.5", 10), symbol: "DOT"), as: Text("+12.5 DOT").monospacedDigit()) == false, "no sign unless asked")
        #expect(try await same(AmountText(amount("12.5", 10), symbol: "DOT", sign: .plus).environment(\.balancesHidden, true), as: Text(Money.mask).monospacedDigit()))
    }

    @Test func fiatValuesFormatMaskAndFallBack() async throws {
        #expect(try await same(FiatText(Decimal(string: "1234.5"), currency: .usd), as: Text("$1,234.50").monospacedDigit()))
        #expect(try await same(FiatText(nil, currency: .usd), as: Text("—").monospacedDigit()))
        #expect(try await same(FiatText(nil, currency: .usd, placeholder: "n/a"), as: Text("n/a").monospacedDigit()))
        #expect(try await same(FiatText(Decimal(string: "1234.5"), currency: .usd).environment(\.balancesHidden, true), as: Text(Money.mask).monospacedDigit()))
        #expect(try await same(FiatText(Decimal(string: "1234.5"), currency: .usd, isPrivate: false).environment(\.balancesHidden, true), as: Text("$1,234.50").monospacedDigit()), "market prices are never masked")
    }

    @Test func voiceOverReadsAmountsInWords() async throws {
        let window = CovM3Window(VStack {
            AmountText(amount("12.5", 10), symbol: "DOT", sign: .plus)
            AmountText(amount("3", 12), symbol: "KSM", sign: .minus)
            AmountText(amount("7", 6))
            FiatText(Decimal(string: "1234.5"), currency: .usd)
            FiatText(nil, currency: .usd)
            ChangeText(percent: nil)
            ChangeText(percent: Decimal(string: "2.34"))
            ChangeText(percent: 0)
        }.environment(\.locale, us), size: CGSize(width: 300, height: 300))
        defer { window.close() }
        await window.pump(0.05)
        for text in ["plus 12.5 DOT", "minus 3 KSM", "7", "$1,234.50", "No value", "No change data", "Up +2.34%", "Up 0.00%"] {
            #expect(covM3Has(window, text), "VoiceOver should read \(text)")
        }

        let hidden = CovM3Window(VStack {
            AmountText(amount("12.5", 10), symbol: "DOT")
            FiatText(Decimal(string: "1234.5"), currency: .usd)
            FiatText(Decimal(string: "5"), currency: .usd, isPrivate: false)
        }.environment(\.locale, us).environment(\.balancesHidden, true), size: CGSize(width: 300, height: 120))
        defer { hidden.close() }
        await hidden.pump(0.05)
        #expect(covM3Has(hidden, "Amount hidden"))
        #expect(covM3Has(hidden, "Value hidden"))
        #expect(covM3Has(hidden, "$5.00"))
        #expect(!hidden.contains("12.5"))
    }

    @Test func changesCarryDirectionInColourAndWords() async throws {
        let size = CGSize(width: 120, height: 24)
        let down = try #require(await CovM3Render.pixels(ChangeText(percent: Decimal(string: "-1.2")).environment(\.locale, us), size: size, scale: 2))
        let up = try #require(await CovM3Render.pixels(ChangeText(percent: Decimal(string: "2.34")).environment(\.locale, us), size: size, scale: 2))
        let flat = try #require(await CovM3Render.pixels(ChangeText(percent: 0).environment(\.locale, us), size: size, scale: 2))
        let loss: UInt32 = 0xB93A0B, gain: UInt32 = 0x00706C
        #expect(down.near(loss) > 10)
        #expect(down.near(gain) == 0)
        #expect(up.near(gain) > 10)
        #expect(up.near(loss) == 0)
        #expect(flat.near(gain) == 0 && flat.near(loss) == 0, "no change is neither gain nor loss")

        let window = CovM3Window(ChangeText(percent: Decimal(string: "-1.2")).environment(\.locale, us), size: CGSize(width: 120, height: 30))
        defer { window.close() }
        await window.pump(0.05)
        let label = try #require(window.nodes().first { $0.label.hasPrefix("Down") }?.label)
        #expect(label.contains("1.20%"))
    }
}

@MainActor
@Suite("CovM3 state views", .serialized)
struct CovM3StateViewTests {
    @Test func emptyAndErrorStatesSayWhatHappenedAndOfferActions() async throws {
        let added = CovM3Flag(), retried = CovM3Flag()
        let window = CovM3Window(VStack {
            EmptyStateView("No wallets", message: "Add a wallet to begin.", systemImage: "wallet.pass") {
                Button("Add Wallet") { added.count += 1 }
            }
            EmptyStateView("No activity", message: "Transfers appear here.", systemImage: "clock")
            ErrorStateView(message: "The node did not answer.") { retried.count += 1 }
            ErrorStateView("Offline", message: "Check the connection.")
        }, size: CGSize(width: 420, height: 760))
        defer { window.close() }
        await window.pump(0.1)
        for text in ["No wallets", "Add a wallet to begin.", "No activity", "Transfers appear here.", "Something went wrong", "The node did not answer.", "Offline", "Check the connection."] {
            #expect(window.contains(text), "\(text) is shown")
        }
        let tryAgain = window.nodes().filter { $0.isButton && $0.label == "Try Again" }
        #expect(tryAgain.count == 1, "only the error with a retry offers one")
        #expect(tryAgain.first?.press() == true)
        #expect(window.button("Add Wallet")?.press() == true)
        await window.pump(0.05)
        #expect(retried.count == 1)
        #expect(added.count == 1)
    }

    @Test func theLoadingStateReadsItsCaption() async throws {
        let window = CovM3Window(LoadingStateView("Loading balances").environment(\.staticRendering, true), size: CGSize(width: 300, height: 200))
        defer { window.close() }
        await window.pump(0.05)
        #expect(window.node(label: "Loading balances") != nil)
        #expect(window.node(label: "Loading") == nil, "the loader is folded into the caption")
        let drawn = try #require(window.snapshot())
        #expect(drawn.cyan() > 0, "the comet loader is drawn")
    }
}

@MainActor
@Suite("CovM3 icons", .serialized)
struct CovM3IconTests {
    private let size = CGSize(width: 48, height: 48)

    private func icon(_ view: some View) async throws -> CovM3Pixels {
        try #require(await CovM3Render.pixels(view, size: size, scale: 1))
    }

    @Test func assetIconsPreferTheTokenIconThenTheGlyphThenAMonogram() async throws {
        let byName = try await icon(AssetIconView(symbol: "XYZ", tokenIconName: "DOT", size: 48))
        let bySymbol = try await icon(AssetIconView(symbol: "dot", size: 48))
        #expect(byName.inked() > 500)
        #expect(!byName.differs(from: bySymbol), "the ticker finds the same bundled icon")

        let glyph = try await icon(AssetIconView(symbol: "ZZZQ", iconName: "polkadot", accentHex: "#E6007A", size: 48))
        let monogram = try await icon(AssetIconView(symbol: "ZZZQ", accentHex: "#E6007A", size: 48))
        #expect(glyph.near(0xE6007A) > 300)
        #expect(monogram.near(0xE6007A) > 300)
        #expect(glyph.differs(from: monogram))

        let red = try await icon(AssetIconView(symbol: "ZZZQ", accentHex: "#FF0000", size: 48))
        #expect(red.near(0xFF0000) > 600, "the catalog colour fills the disc")
        let pale = try await icon(AssetIconView(symbol: "ZZZQ", accentHex: "#FFFFFF", size: 48))
        #expect(pale.dark() > 5, "a pale disc gets an ink monogram")
        let unnamed = try await icon(AssetIconView(symbol: "ZZZQ", size: 48))
        #expect(unnamed.near(0xFFFFFF, tolerance: 20) > 5, "a monogram on the derived colour is white")
    }

    @Test func catalogAssetsCanShowTheirNetwork() async throws {
        let plain = try await icon(AssetIconView(asset: PreviewCatalog.dot, chain: PreviewCatalog.polkadot, size: 40))
        let badged = try await icon(AssetIconView(asset: PreviewCatalog.dot, chain: PreviewCatalog.polkadot, size: 40, showsNetworkBadge: true))
        #expect(badged.differs(from: plain))
        #expect(badged.inked(in: CGRect(x: 38, y: 38, width: 10, height: 10)) > 0, "the badge hangs past the corner")
        #expect(plain.inked(in: CGRect(x: 41, y: 41, width: 7, height: 7)) == 0)
        let missing = try await icon(AssetIconView(asset: nil, chain: nil, fallbackSymbol: "?", size: 40))
        let question = try await icon(AssetIconView(symbol: "?", size: 40))
        #expect(!missing.differs(from: question))
        #expect(missing.inked() > 0)
    }

    @Test func chainIconsUseGlyphsDiscsAndMonograms() async throws {
        let disc = try await icon(ChainIconView(name: "Ethereum", iconName: "ethereum", accentHex: "#627EEA", size: 48))
        let glyph = try await icon(ChainIconView(name: "Polkadot", iconName: "polkadot", accentHex: "#E6007A", size: 48))
        let monogram = try await icon(ChainIconView(name: "Avail", iconName: nil, accentHex: "#E6007A", size: 48))
        #expect(disc.near(0x627EEA) > 200)
        #expect(disc.white() > 20, "the cut-out mark is drawn in white")
        #expect(glyph.white() > 20)
        #expect(glyph.differs(from: monogram))
        let paleDisc = try await icon(ChainIconView(name: "Ethereum", iconName: "ethereum", accentHex: "#FFFFFF", size: 48))
        #expect(paleDisc.dark() > 20, "on a pale disc the mark is ink")
        let fallback = try await icon(ChainIconView(name: "Polkadot", iconName: nil, accentHex: nil, size: 48))
        #expect(fallback.near(0xE6007A, tolerance: 12) > 300, "a known network keeps its brand colour")
        let longName = try await icon(ChainIconView(name: "Moonbeam", iconName: nil, accentHex: "#000000", size: 48))
        let shortName = try await icon(ChainIconView(name: "Mo", iconName: nil, accentHex: "#000000", size: 48))
        #expect(longName.differs(from: shortName), "long names show two letters")
    }

    @Test func theLibraryFallsBackToBrandColoursAndCachesImages() async throws {
        let expected: [(String?, String, UInt32)] = [
            ("polkadot", "x", 0xE6007A), ("kusama", "x", 0x26262B), ("westend", "x", 0xDA68A7),
            ("assethub", "x", 0x4B2A7B), ("statemine", "x", 0x4B2A7B), ("ethereum", "x", 0x627EEA),
            ("eth", "x", 0x627EEA), ("bnbchain", "x", 0xC99400), ("polygon", "x", 0x8247E5), (nil, "Polygon", 0x8247E5)
        ]
        for (icon, name, hex) in expected {
            #expect(CovM3Render.hex(IconLibrary.fallbackAccent(iconName: icon, name: name)) == hex, "\(icon ?? name)")
        }
        #expect(CovM3Render.hex(IconLibrary.fallbackAccent(iconName: nil, name: "Avail")) == CovM3Render.hex(IconLibrary.monogramColor(for: "Avail")))
        #expect(CovM3Render.hex(IconLibrary.monogramColor(for: "DOT")) == CovM3Render.hex(IconLibrary.monogramColor(for: "dot")), "monogram colours ignore case")
        #expect(CovM3Render.hex(IconLibrary.monogramColor(for: "DOT")) != CovM3Render.hex(IconLibrary.monogramColor(for: "KSM")))

        #expect(IconLibrary.discScale(named: "Ethereum") == 1.0)
        #expect(IconLibrary.discScale(named: "assethub") == 1.2)
        #expect(IconLibrary.discScale(named: "polkadot") == nil)
        #expect(IconLibrary.discScale(named: nil) == nil)
        #expect(IconLibrary.chainGlyph(named: "") == nil)
        #expect(IconLibrary.tokenIcon(named: "") == nil)
        let first = try #require(IconLibrary.chainGlyph(named: "kusama"))
        #expect(IconLibrary.chainGlyph(named: "KUSAMA") === first, "glyphs are cached")
        #expect(first.isTemplate)
        let token = try #require(IconLibrary.tokenIcon(named: "ksm"))
        #expect(IconLibrary.tokenIcon(named: "KSM") === token, "token icons are cached")
    }
}

@MainActor
@Suite("CovM3 charts, codes and meters", .serialized)
struct CovM3ChartTests {
    @Test func chartSlotsFollowTheAppearance() async {
        #expect(CovM3Render.hex(ChartPalette.color(slot: 0)!, appearance: .aqua) == 0xD6006A)
        #expect(CovM3Render.hex(ChartPalette.color(slot: 0)!, appearance: .darkAqua) == 0xE6006F)
        #expect(CovM3Render.hex(ChartPalette.color(slot: 6)!, appearance: .aqua) == 0x008300)
        #expect(CovM3Render.hex(ChartPalette.other, appearance: .aqua) == 0x9A9AA2)
        #expect(CovM3Render.hex(ChartPalette.other, appearance: .darkAqua) == 0x6E6E78)
    }

    @Test func aShareBarSplitsItsWidthByFraction() async throws {
        let parts = [
            SegmentedShareBar.Part(id: "dot", fraction: 0.75, color: Color(hex: 0xFF0000), summary: "DOT, 75%"),
            SegmentedShareBar.Part(id: "ksm", fraction: 0.25, color: Color(hex: 0x0000FF), summary: "KSM, 25%"),
            SegmentedShareBar.Part(id: "none", fraction: 0, color: Color(hex: 0x00FF00), summary: "Empty, 0%")
        ]
        let bar = try #require(await CovM3Render.pixels(SegmentedShareBar(parts: parts, height: 10), size: CGSize(width: 200, height: 10)))
        let red = bar.near(0xFF0000), blue = bar.near(0x0000FF)
        #expect(blue > 0)
        #expect(Double(red) / Double(blue) > 2.5 && Double(red) / Double(blue) < 3.5)
        #expect(bar.near(0x00FF00) == 0, "empty parts are left out")
        let empty = try #require(await CovM3Render.pixels(SegmentedShareBar(parts: [parts[2]]), size: CGSize(width: 200, height: 10)))
        #expect(empty.near(0x00FF00) == 0, "a bar of empty parts draws no part")

        let window = CovM3Window(SegmentedShareBar(parts: parts), size: CGSize(width: 240, height: 20))
        defer { window.close() }
        await window.pump(0.05)
        #expect(window.node(label: "Allocation") != nil)
        #expect(window.node(label: "DOT, 75%") != nil)
        #expect(window.node(label: "KSM, 25%") != nil)
        #expect(window.node(label: "Empty, 0%") == nil)
    }

    @Test func qrCodesAreDarkModulesOnAWhiteCard() async throws {
        let address = PreviewSampleData.alice.polkadot
        let code = try #require(await CovM3Render.pixels(QRCodeView(address), size: CGSize(width: 200, height: 200)))
        // The modules glow from pink to ink, so they are judged by brightness, as a scanner does.
        func modules(_ pixels: CovM3Pixels, in rect: CGRect? = nil) -> Int {
            pixels.count(in: rect) { $0.a > 200 && 299 * Int($0.r) + 587 * Int($0.g) + 114 * Int($0.b) < 100_000 }
        }
        #expect(modules(code) > 2_000)
        #expect(code.white() > 2_000)
        #expect(modules(code, in: CGRect(x: 0, y: 0, width: 200, height: 10)) == 0, "a quiet zone surrounds the modules")
        let none = try #require(await CovM3Render.pixels(QRCodeView(""), size: CGSize(width: 200, height: 200)))
        #expect(modules(none) < modules(code) / 10, "no payload, no modules")
        #expect(none.white() > 10_000)

        let window = CovM3Window(QRCodeView(address).frame(width: 120, height: 120), size: CGSize(width: 140, height: 140))
        defer { window.close() }
        await window.pump(0.05)
        #expect(window.node(label: "QR code of the address") != nil)
    }

    @Test func theStrengthMeterLightsOneSegmentPerLevel() async throws {
        // 240 points wide: the bar takes the left 160 points, the word sits from 172.
        func meter(_ strength: PasswordStrength, empty: Bool = false) async throws -> CovM3Pixels {
            try #require(await CovM3Render.pixels(PasswordStrengthMeter(strength: strength, isEmpty: empty), size: CGSize(width: 240, height: 20), scale: 2))
        }
        let bar = CGRect(x: 0, y: 0, width: 330, height: 40)
        let word = CGRect(x: 340, y: 0, width: 140, height: 40)
        let failure: UInt32 = 0xC2261A, warning: UInt32 = 0x9A5B00, gain: UInt32 = 0x00706C
        let tooShort = try await meter(.tooShort).near(failure, tolerance: 12, alpha: 250, in: bar)
        let weak = try await meter(.weak).near(failure, tolerance: 12, alpha: 250, in: bar)
        let fair = try await meter(.fair).near(warning, tolerance: 12, alpha: 250, in: bar)
        let strong = try await meter(.strong).near(gain, tolerance: 12, alpha: 250, in: bar)
        #expect(tooShort > 100)
        let ratios = [Double(weak) / Double(tooShort), Double(fair) / Double(tooShort), Double(strong) / Double(tooShort)]
        #expect(abs(ratios[0] - 2) < 0.3)
        #expect(abs(ratios[1] - 3) < 0.4)
        #expect(abs(ratios[2] - 4) < 0.5)
        let empty = try await meter(.strong, empty: true)
        #expect(empty.near(gain, tolerance: 12, alpha: 120) == 0, "nothing is lit before a password is typed")
        #expect(empty.inked(in: word) == 0, "and no word is shown")
        #expect(try await meter(.strong).near(gain, alpha: 120, in: word) > 0, "the word is in the level's colour")

        let window = CovM3Window(VStack {
            PasswordStrengthMeter(strength: .fair, isEmpty: false)
            PasswordStrengthMeter(strength: .strong, isEmpty: true)
        }, size: CGSize(width: 240, height: 60))
        defer { window.close() }
        await window.pump(0.05)
        let values = Set(window.nodes().filter { $0.label == "Password strength" }.map(\.value))
        #expect(values == ["Fair", "No password entered"])
    }
}

@MainActor
@Suite("CovM3 pills, messages and cards", .serialized)
struct CovM3PillTests {
    private let size = CGSize(width: 140, height: 24)

    @Test func pillsStateTheirKindInColourAndIcon() async throws {
        let expected: [(StatusPill.Kind, UInt32?)] = [
            (.success, 0x8A5A00), (.pending, 0x00706C), (.failed, 0xC2261A), (.warning, 0x9A5B00), (.testnet, 0x9A5B00), (.neutral, nil)
        ]
        var images: [CovM3Pixels] = []
        for (kind, hex) in expected {
            let pill = try #require(await CovM3Render.pixels(StatusPill("Status", kind: kind), size: size, scale: 2))
            images.append(pill)
            if let hex {
                #expect(pill.near(hex, tolerance: 30) > 20, "\(kind) uses its colour")
            } else {
                for other in [0x8A5A00, 0x00706C, 0xC2261A, 0x9A5B00] as [UInt32] {
                    #expect(pill.near(other, tolerance: 30) == 0, "neutral is grey")
                }
            }
        }
        #expect(images[3].differs(from: images[4]), "testnet and warning share a colour but not an icon")
        let bare = try #require(await CovM3Render.pixels(StatusPill("Status", kind: .success, showsIcon: false), size: size, scale: 2))
        #expect(bare.inked() < images[0].inked())
        let contrast = try #require(await CovM3Render.pixels(StatusPill("Status", kind: .success).environment(\._colorSchemeContrast, .increased), size: size, scale: 2))
        #expect(contrast.differs(from: images[0]), "Increase Contrast draws a solid rim without a fill")

        let window = CovM3Window(HStack { StatusPill("Final", kind: .success); StatusPill("Testnet", kind: .testnet) }, size: CGSize(width: 240, height: 30))
        defer { window.close() }
        await window.pump(0.05)
        #expect(window.node(label: "Final") != nil)
        #expect(window.node(label: "Testnet") != nil)
    }

    @Test func inlineMessagesNameTheirKindForVoiceOver() async throws {
        let window = CovM3Window(VStack {
            InlineMessage("Backed up.", kind: .success)
            InlineMessage("Keep your phrase safe.", kind: .warning, boxed: true)
            InlineMessage("The node failed.", kind: .error) { Button("Retry") {} }
            InlineMessage("Fees vary.", kind: .info)
        }, size: CGSize(width: 360, height: 200))
        defer { window.close() }
        await window.pump(0.05)
        for text in ["Done: Backed up.", "Warning: Keep your phrase safe.", "Error: The node failed.", "Note: Fees vary."] {
            #expect(covM3Has(window, text), "\(text)")
        }
        #expect(window.button("Retry") != nil)

        let plain = try #require(await CovM3Render.pixels(InlineMessage("Keep your phrase safe.", kind: .warning), size: CGSize(width: 300, height: 44), scale: 1))
        let boxed = try #require(await CovM3Render.pixels(InlineMessage("Keep your phrase safe.", kind: .warning, boxed: true), size: CGSize(width: 300, height: 44), scale: 1))
        #expect(boxed.inked(alpha: 10) > plain.inked(alpha: 10) * 2, "a boxed message has a tinted background")
        let error = try #require(await CovM3Render.pixels(InlineMessage("Failed.", kind: .error), size: CGSize(width: 300, height: 44), scale: 2))
        #expect(error.near(0xC2261A, tolerance: 30) > 10)
    }

    @Test func cardsDrawASurfaceAndHeadersCarryAccessories() async throws {
        let card = try #require(await CovM3Render.pixels(Text("Inside").card().padding(10).background(Color(hex: 0x808080)), size: CGSize(width: 160, height: 80)))
        #expect(card.white() > 2_000, "the card is white in light appearance")
        let tight = try #require(await CovM3Render.pixels(Text("Inside").card(padding: 2).padding(10).background(Color(hex: 0x808080)), size: CGSize(width: 160, height: 80)))
        #expect(tight.white() < card.white(), "less padding, a smaller card")
        let contrast = try #require(await CovM3Render.pixels(Text("Inside").card().padding(10).background(Color(hex: 0x808080)).environment(\._colorSchemeContrast, .increased), size: CGSize(width: 160, height: 80)))
        #expect(contrast.differs(from: card), "Increase Contrast strengthens the rim")
        let dark = try #require(await CovM3Render.pixels(Text("Inside").card().padding(10).background(Color(hex: 0x808080)), size: CGSize(width: 160, height: 80), scheme: .dark))
        #expect(dark.near(0x25242B, tolerance: 6) > 2_000, "the dark card surface")

        let tapped = CovM3Flag()
        let window = CovM3Window(VStack {
            CardHeader("Assets") { Button("Manage") { tapped.count += 1 } }
            CardHeader("Activity")
        }, size: CGSize(width: 300, height: 80))
        defer { window.close() }
        await window.pump(0.05)
        #expect(window.contains("Assets"))
        #expect(window.contains("Activity"))
        #expect(window.button("Manage")?.press() == true)
        await window.pump(0.02)
        #expect(tapped.count == 1)
    }
}

@MainActor
@Suite("CovM3 buttons and addresses", .serialized)
struct CovM3ButtonTests {
    @Test func choiceCardsAreLitGlassOrBrandPink() async throws {
        let size = CGSize(width: 200, height: 90)
        func card(prominent: Bool) -> some View {
            Button {} label: { Text("Create") }.buttonStyle(ChoiceCardButtonStyle(prominent: prominent))
        }
        let prominent = try #require(await CovM3Render.pixels(card(prominent: true), size: size))
        let quiet = try #require(await CovM3Render.pixels(card(prominent: false), size: size, scheme: .dark))
        let opaque = try #require(await CovM3Render.pixels(card(prominent: false).environment(\._accessibilityReduceTransparency, true), size: size))
        let disabled = try #require(await CovM3Render.pixels(card(prominent: true).disabled(true), size: size))
        #expect(prominent.near(0xD6006A, tolerance: 10) > 8_000, "the prominent card is brand pink")
        #expect(quiet.near(0xD6006A, tolerance: 10) == 0)
        #expect(quiet.inked(alpha: 10) > 0, "a faint glass fill")
        #expect(opaque.near(0x1A0E3E, tolerance: 10) > 8_000, "Reduce Transparency makes the glass opaque night")
        #expect(disabled.count { $0.a > 230 } < prominent.count { $0.a > 230 } / 4, "a disabled card is half transparent")

        let pressed = CovM3Flag()
        let window = CovM3Window(Button { pressed.count += 1 } label: { Text("Restore") }.buttonStyle(ChoiceCardButtonStyle(prominent: false)), size: size)
        defer { window.close() }
        await window.pump(0.05)
        #expect(window.button("Restore")?.press() == true)
        await window.pump(0.02)
        #expect(pressed.count == 1)
    }

    @Test func brandButtonsStayNativeButtons() async throws {
        let sent = CovM3Flag()
        let window = CovM3Window(VStack(spacing: 20) {
            Button("Send") { sent.count += 1 }.brandProminentButton()
            Button("Tinted") {}.buttonStyle(.borderedProminent).brandTint()
            Toggle("Hide balances", isOn: .constant(true)).brandTint()
        }, size: CGSize(width: 200, height: 140))
        defer { window.close() }
        await window.pump(0.1)
        #expect(window.button("Tinted") != nil)
        #expect(window.contains("Hide balances"))
        #expect(window.button("Send")?.press() == true)
        await window.pump(0.02)
        #expect(sent.count == 1, "the prominent style keeps the native action")
        let drawn = try #require(window.snapshot())
        #expect(drawn.inked() > 0)
    }

    @Test func copyButtonsCopyAndConfirm() async throws {
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        let clipboard = Clipboard(pasteboard: pasteboard)
        let window = CovM3Window(HStack {
            CopyButton(value: "0xabc", label: "Copy Hash", clipboard: clipboard)
            CopyButton(value: "secret words", label: "Copy Phrase", concealed: true, clipboard: clipboard)
        }, size: CGSize(width: 120, height: 40))
        defer { window.close() }
        await window.pump(0.05)
        #expect(window.button("Copy Hash")?.press() == true)
        await window.pump(0.05)
        #expect(clipboard.string() == "0xabc")
        #expect(!clipboard.isConcealed)
        #expect(await window.settle(timeout: 2) { window.button("Copied") != nil }, "the button confirms the copy")

        #expect(window.button("Copy Phrase")?.press() == true)
        await window.pump(0.05)
        #expect(clipboard.string() == "secret words")
        #expect(clipboard.isConcealed, "secrets are marked concealed")
        #expect(await window.settle(timeout: 5) { window.button("Copy Hash") != nil && window.button("Copy Phrase") != nil }, "the confirmation ends")
        clipboard.clearConcealed()
    }

    @Test func addressesShowShortAndReadInGroups() async throws {
        let address = PreviewSampleData.alice.polkadot
        let window = CovM3Window(VStack {
            AddressChip(address)
            AddressChip(PreviewSampleData.bob.polkadot, head: 4, tail: 4, showsCopyButton: false)
            FullAddressText(PreviewSampleData.charlie.polkadot)
        }, size: CGSize(width: 420, height: 200))
        defer { window.close() }
        await window.pump(0.05)
        #expect(window.contains(AddressFormat.grouped(address)), "VoiceOver reads the whole address in groups")
        #expect(window.contains(AddressFormat.grouped(PreviewSampleData.bob.polkadot)))
        func descendants(_ view: NSView) -> [NSView] { view.subviews.flatMap { [$0] + descendants($0) } }
        #expect(descendants(window.host).contains { String(describing: type(of: $0)).contains("TextInteraction") }, "the full address is selectable text")
        #expect(window.nodes().filter { $0.isButton && $0.label == "Copy Address" }.count == 1, "only the first chip offers a copy button")

        let short = try #require(await CovM3Render.pixels(AddressChip(address, showsCopyButton: false), size: CGSize(width: 300, height: 24)))
        let reference = try #require(await CovM3Render.pixels(Text(AddressFormat.truncated(address)).font(.system(.body, design: .monospaced)).lineLimit(1), size: CGSize(width: 300, height: 24)))
        #expect(!short.differs(from: reference), "the chip shows the shortened address")
    }
}
}
