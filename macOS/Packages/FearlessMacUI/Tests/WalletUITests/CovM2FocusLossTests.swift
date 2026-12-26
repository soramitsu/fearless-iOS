import AppKit
import Foundation
import SwiftUI
import Testing
import WalletCore
@testable import WalletPreviewSupport
@testable import WalletUI

/// A revealed secret hides again as soon as its window stops being the key
/// window, unless the view is only being pictured (snapshots).
extension CovM2 {
    @MainActor
    @Suite struct CovM2FocusLossTests {
        private let words = PreviewWalletServices.samplePhrase(.words12)

        @Test func aRevealedPhraseHidesWhenTheWindowLosesFocus() async throws {
            let revealed = CovM2Flag(true)
            let isKey = CovM2Flag(true)
            let host = CovM2Host(CovM2KeyedRevealPanel(words: words, revealed: revealed, isKey: isKey), size: CGSize(width: 520, height: 340))
            defer { host.close() }
            #expect(await host.waitFor { $0.elements.contains { $0.label == "Word 1: \(words[0])" } })
            #expect(host.tree.button("Hide") != nil)

            isKey.value = false
            #expect(await waitUntil { !revealed.value })
            #expect(await host.waitFor { $0.button("Reveal Phrase") != nil })
            #expect(!host.tree.elements.contains { $0.label.hasPrefix("Word 1:") })
        }

        @Test func aPicturedPhraseStaysAsItIs() async throws {
            let revealed = CovM2Flag(true)
            let isKey = CovM2Flag(true)
            let host = CovM2Host(CovM2KeyedRevealPanel(words: words, revealed: revealed, isKey: isKey, staticRendering: true), size: CGSize(width: 520, height: 340))
            defer { host.close() }
            #expect(await host.waitFor { $0.elements.contains { $0.label == "Word 1: \(words[0])" } })
            isKey.value = false
            await host.settle(10)
            #expect(revealed.value)
            #expect(host.tree.elements.contains { $0.label == "Word 1: \(words[0])" })
        }

        @Test func aShownSeedHidesWhenTheWindowLosesFocus() async throws {
            let services = PreviewWalletServices.make(scenario: PreviewScenario.standard.instant())
            let model = OnboardingModel(mode: .addWallet, services: services, existingWalletCount: 3) { _ in }
            await model.choose(.importSeed)
            model.seedHex = "0x" + String(repeating: "cd", count: 32)
            let visible = CovM2Flag(true)
            let isKey = CovM2Flag(true)
            let host = CovM2Host(CovM2KeyedSeedStep(model: model, visible: visible, isKey: isKey), size: CGSize(width: 680, height: 640))
            defer { host.close() }
            #expect(await host.waitFor { $0.elements.contains { $0.label == "Seed, shown" } })
            #expect(host.tree.elements.contains { $0.label == "Hide seed" })

            isKey.value = false
            #expect(await waitUntil { !visible.value })
            #expect(await host.waitFor { tree in !tree.elements.contains { $0.label == "Seed, shown" } && tree.elements.contains { $0.label == "Show seed" } })
            #expect(model.seedHex.count == 66, "hiding keeps what was typed")
        }
    }
}

/// The phrase panel in a window whose key state the test sets.
struct CovM2KeyedRevealPanel: View {
    let words: [String]
    @Bindable var revealed: CovM2Flag
    let isKey: CovM2Flag
    var staticRendering = false

    var body: some View {
        PhraseRevealPanel(words: words, isRevealed: $revealed.value)
            .padding()
            .environment(\.controlActiveState, isKey.value ? .key : .inactive)
            .environment(\.staticRendering, staticRendering)
    }
}

/// The seed step in a window whose key state the test sets.
struct CovM2KeyedSeedStep: View {
    let model: OnboardingModel
    @Bindable var visible: CovM2Flag
    let isKey: CovM2Flag

    var body: some View {
        ImportSeedStep(model: model, compact: true, isVisible: $visible.value)
            .environment(\.controlActiveState, isKey.value ? .key : .inactive)
    }
}
