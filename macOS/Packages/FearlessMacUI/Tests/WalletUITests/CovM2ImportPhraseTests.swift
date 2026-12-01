import AppKit
import Foundation
import SwiftUI
import Testing
import WalletCore
@testable import WalletPreviewSupport
@testable import WalletUI

/// The recovery-phrase import step: suggestions, Clear, the word count,
/// the address preview and the advanced derivation options.
extension CovM2 {
    @MainActor
    @Suite struct CovM2ImportPhraseTests {
        private static let size = CGSize(width: 680, height: 760)
        private let words = PreviewWalletServices.samplePhrase(.words12)

        private func importModel() async -> OnboardingModel {
            let services = PreviewWalletServices.make(scenario: PreviewScenario.standard.instant())
            let model = OnboardingModel(mode: .addWallet, services: services, existingWalletCount: 3) { _ in }
            await model.choose(.importPhrase)
            return model
        }

        @Test func suggestionsAppearForAPartialWordAndCanBeTaken() async throws {
            let model = await importModel()
            let entry = model.phraseEntry
            entry.setText(String(words[0].prefix(3)), at: 0)
            entry.focusedIndex = 0
            let host = CovM2Host(OnboardingStepView(model: model, compact: true), size: Self.size)
            host.resignsFocusBeforeReading = false
            defer { host.close() }
            #expect(await host.waitFor { tree in tree.buttons.contains { $0.label.hasPrefix("Use ") } })
            let suggestion = try #require(host.tree.buttons.first { $0.label.hasPrefix("Use ") })
            #expect(suggestion.press())
            #expect(await waitUntil { entry.wordList.contains(entry.words[0]) })
            #expect(entry.filledCount == 1)
        }

        @Test func clearEmptiesTheGridAndTheHintReturns() async throws {
            let model = await importModel()
            let entry = model.phraseEntry
            entry.setText(words.prefix(5).joined(separator: " "), at: 0)
            entry.focusedIndex = nil
            let host = CovM2Host(OnboardingStepView(model: model, compact: true), size: Self.size)
            defer { host.close() }
            #expect(await host.waitFor { $0.hasFragment("5 of 12") })
            #expect(await host.press("Clear"))
            #expect(await waitUntil { entry.filledCount == 0 })
            #expect(await host.waitFor { $0.hasFragment("Suggestions appear here as you type.") })
            #expect(host.tree.button("Clear")?.enabled == false)
        }

        @Test func aValidPhraseShowsItsAddressesAndContinues() async throws {
            let model = await importModel()
            let entry = model.phraseEntry
            entry.setText(words.joined(separator: " "), at: 0)
            await entry.revalidate()
            #expect(entry.isValid)
            let host = CovM2Host(OnboardingStepView(model: model, compact: true), size: Self.size)
            defer { host.close() }
            #expect(await host.waitFor { $0.hasFragment("The phrase is valid.") })
            #expect(await host.waitFor { $0.hasFragment("Addresses of this wallet") })
            let tree = host.tree
            #expect(tree.hasFragment("Polkadot"))
            #expect(tree.hasFragment("Ethereum"))
            #expect(tree.button("Copy Polkadot Address") != nil)
            #expect(tree.button("Copy Ethereum Address") != nil)
            #expect(await host.press("Continue"))
            #expect(await waitUntil { model.step == .confirm })
        }

        @Test func wordCountChoiceGrowsTheGrid() async throws {
            let model = await importModel()
            let entry = model.phraseEntry
            let host = CovM2Host(OnboardingStepView(model: model, compact: true), size: Self.size)
            defer { host.close() }
            #expect(await host.waitFor { $0.hasFragment("0 of 12") })
            entry.setWordCount(24)
            #expect(await host.waitFor { $0.hasFragment("0 of 24") })
            #expect(entry.words.count == 24)
        }

        @Test func advancedOptionsShowTheDerivationForm() async throws {
            let model = await importModel()
            let host = CovM2Host(OnboardingStepView(model: model, compact: true), size: Self.size)
            defer { host.close() }
            #expect(await host.waitFor { $0.hasFragment("Advanced") })
            let advanced = try #require(host.tree.elements.first { $0.contains("Advanced") && ($0.isButton || $0.role == "AXDisclosureTriangle") })
            #expect(advanced.press())
            #expect(await host.waitFor { $0.hasFragment("Polkadot key type") })
            var tree = host.tree
            #expect(tree.hasFragment("Polkadot derivation path"))
            #expect(tree.hasFragment("Ethereum derivation path"))
            #expect(tree.hasFragment("Leave these as they are unless the wallet was made with other settings."))
            #expect(tree.button("Reset") == nil, "the default Ethereum path needs no reset")

            model.derivation.evmDerivationPath = "m/44'/60'/0'/0/7"
            #expect(await host.waitFor { $0.button("Reset") != nil })
            #expect(await host.press("Reset"))
            #expect(model.derivation.evmDerivationPath == DerivationOptions.defaultEVMPath)

            model.derivation.substrateDerivationPath = "//polkadot\n"
            #expect(await host.waitFor { $0.hasFragment("A derivation path contains a line break.") })
            tree = host.tree
            #expect(tree.hasFragment("Remove it unless the wallet was made with one."))
        }

        @Test func previewCardWithoutAddressesSaysSo() async throws {
            let host = CovM2Host(AddressPreviewCard(preview: WalletAddressPreview(substrate: nil, evm: nil)), size: CGSize(width: 420, height: 120))
            defer { host.close() }
            await host.settle()
            #expect(host.tree.hasFragment("No address could be derived."))
            #expect(host.tree.button("Copy Polkadot Address") == nil)
        }

        @Test func wordGridLayoutPlacesFieldsInRows() async throws {
            let layout = WordGridLayout(columns: 3, spacing: 8)
            let host = CovM2Host(
                layout {
                    ForEach(0..<7, id: \.self) { index in
                        Text("Cell \(index)").frame(height: 20)
                    }
                }
                .frame(width: 320),
                size: CGSize(width: 320, height: 200)
            )
            defer { host.close() }
            await host.settle()
            #expect((0..<7).allSatisfy { index in host.tree.hasFragment("Cell \(index)") })
            let empty = WordGridLayout(columns: 0, spacing: 4)
            let emptyHost = CovM2Host(empty { EmptyView() }.frame(width: 100), size: CGSize(width: 100, height: 40))
            defer { emptyHost.close() }
            await emptyHost.settle()
            #expect(emptyHost.tree.elements.allSatisfy { !$0.contains("Cell") })
        }
    }
}
