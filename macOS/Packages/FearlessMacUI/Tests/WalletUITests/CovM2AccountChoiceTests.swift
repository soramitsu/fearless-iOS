import AppKit
import DesignSystem
import Foundation
import SwiftUI
import Testing
import WalletCore
@testable import WalletPreviewSupport
@testable import WalletUI

/// Review L8 on screen: a phrase whose `///password` earlier browser
/// extensions read differently lists one account per rule on the Confirm
/// step, and a wallet imported under an earlier rule names that rule in its
/// backup details.
extension CovM2 {
    @MainActor
    @Suite struct CovM2AccountChoiceTests {
        /// "pässwörd ＦＷ" typed decomposed: NFKD, NFC and as typed all differ.
        private static let decomposedPath = "//polkadot///pa\u{0308}sswo\u{0308}rd \u{FF26}\u{FF37}"

        /// True when the node carries the selected trait.
        private func isSelected(_ element: CovM2Element) -> Bool {
            guard element.object.responds(to: NSSelectorFromString("isAccessibilitySelected")) else { return false }
            return (element.object.value(forKey: "accessibilitySelected") as? Bool) ?? false
        }

        private func choiceButtons(_ tree: CovM2Tree) -> [CovM2Element] {
            SubstratePasswordRule.allCases.compactMap { rule in
                tree.elements.first { $0.isButton && $0.label == rule.title }
            }
        }

        @Test func confirmListsEveryAccountWithItsAddressCurrentRuleFirst() async throws {
            let gallery = try await CovM2Gallery.render(.onboardingAccountChoice)
            defer { gallery.close() }
            let model = try #require(gallery.app.onboarding)
            let choices = model.accountChoices
            #expect(choices.map(\.passwordRule) == [.nfkd, .nfc, .asTyped])
            #expect(await gallery.window.waitFor { $0.hasFragment("Choose your Polkadot account") })
            let tree = gallery.tree
            #expect(tree.hasFragment("Name Your Wallet"))
            #expect(tree.hasFragment("Earlier Fearless browser extensions read this password differently"))

            // One button per account, in the engine's order, each naming its rule
            // and carrying the account's address as its value.
            let buttons = choiceButtons(tree)
            #expect(buttons.map(\.label) == choices.map(\.passwordRule.title))
            for (button, candidate) in zip(buttons, choices) {
                let address = try #require(candidate.preview.substrate)
                #expect(button.value == AddressFormat.grouped(address))
                #expect(button.enabled)
            }
            #expect(Set(buttons.map(\.value)).count == 3, "three different accounts")
            // The current rule is preselected; the others are not.
            #expect(buttons.map(isSelected) == [true, false, false])
            #expect(tree.button("Import Wallet")?.enabled == true)
        }

        @Test func pressingAnEarlierAccountSelectsItAndImportsIt() async throws {
            let gallery = try await CovM2Gallery.render(.onboardingAccountChoice)
            defer { gallery.close() }
            let model = try #require(gallery.app.onboarding)
            let earlier = try #require(model.accountChoices.first { $0.passwordRule == .nfc })
            #expect(await gallery.window.waitFor { $0.button(SubstratePasswordRule.nfc.title) != nil })

            #expect(await gallery.window.press(SubstratePasswordRule.nfc.title))
            #expect(model.selectedPasswordRule == .nfc)
            #expect(model.addressPreview == earlier.preview, "the address card follows the choice")
            #expect(await gallery.window.waitFor { tree in
                let buttons = choiceButtons(tree)
                return buttons.count == 3 && buttons.map(isSelected) == [false, true, false]
            })

            model.walletName = "Extension account"
            #expect(await gallery.window.waitFor { $0.button("Import Wallet")?.enabled == true })
            #expect(await gallery.window.press("Import Wallet"))
            #expect(await waitUntil { gallery.app.wallets.contains { $0.name == "Extension account" } })
            let wallet = try #require(gallery.app.wallets.first { $0.name == "Extension account" })
            let backup = try await gallery.app.services.wallets.exportMnemonic(wallet.id, approval: .password(PreviewWalletServices.samplePassword))
            #expect(backup.options.substratePasswordRule == .nfc)
        }

        @Test func aPhraseWithoutAPasswordShowsNoChoice() async throws {
            let gallery = try await CovM2Gallery.render(.onboardingConfirm)
            defer { gallery.close() }
            let model = try #require(gallery.app.onboarding)
            #expect(model.accountChoices.isEmpty)
            #expect(await gallery.window.waitFor { $0.hasFragment("Name Your Wallet") })
            let tree = gallery.tree
            #expect(!tree.hasFragment("Choose your Polkadot account"))
            #expect(choiceButtons(tree).isEmpty)
        }

        // MARK: Backup details

        @Test func derivationDetailsNameAnEarlierPasswordRuleOnly() async throws {
            let path = Self.decomposedPath
            for rule in SubstratePasswordRule.allCases {
                let options = DerivationOptions(substrateDerivationPath: path, substratePasswordRule: rule)
                let host = CovM2Host(DerivationDetailsView(options: options, isRevealed: false), size: CGSize(width: 520, height: 240))
                defer { host.close() }
                await host.settle()
                let tree = host.tree
                #expect(tree.elements.contains { $0.label == "Polkadot derivation path" && $0.value == "Hidden" })
                #expect(tree.elements.contains { $0.label == "Polkadot key type" && $0.value == "Hidden" })
                let ruleRow = tree.elements.first { $0.label == "Polkadot password read by" }
                if rule == .nfkd {
                    #expect(ruleRow == nil, "the current rule needs no note")
                } else {
                    // The rule is not a secret: it is named while the path is hidden.
                    #expect(ruleRow?.value == rule.title)
                }
            }
        }

        @Test func revealingAWalletImportedUnderAnEarlierRuleNamesTheRule() async throws {
            let services = PreviewWalletServices.make(scenario: PreviewScenario.standard.instant())
            final class Box { var wallet: Wallet? }
            let box = Box()
            let onboarding = OnboardingModel(mode: .addWallet, services: services, existingWalletCount: 3) { box.wallet = $0 }
            await onboarding.choose(.importPhrase)
            onboarding.derivation.substrateDerivationPath = Self.decomposedPath
            onboarding.phraseEntry.setText(PreviewWalletServices.samplePhrase(.words12).joined(separator: " "), at: 0)
            await onboarding.phraseEntry.revalidate()
            await onboarding.continueImport()
            onboarding.chooseAccount(.nfc)
            onboarding.walletName = "Extension 4.2"
            await onboarding.finish()
            let imported = try #require(box.wallet)

            let model = WalletsSettingsModel(services: services) {}
            await model.load()
            let wallet = try #require(model.wallets.first { $0.id == imported.id })
            model.begin(.revealPhrase(wallet))
            await model.approve(with: .password(PreviewWalletServices.samplePassword))
            let derivation = try #require(model.revealedDerivation)
            #expect(derivation.substratePasswordRule == .nfc)

            let sheet = CovM2Host(WalletSecretSheet(model: model) {}, size: CGSize(width: 560, height: 700))
            defer { sheet.close() }
            #expect(await sheet.waitFor { $0.elements.contains { $0.label == "Polkadot password read by" } })
            let rule = try #require(sheet.tree.elements.first { $0.label == "Polkadot password read by" })
            #expect(rule.value == SubstratePasswordRule.nfc.title)
            #expect(sheet.tree.elements.contains { $0.label == "Polkadot derivation path" && $0.value == "Hidden" })
        }
    }
}
