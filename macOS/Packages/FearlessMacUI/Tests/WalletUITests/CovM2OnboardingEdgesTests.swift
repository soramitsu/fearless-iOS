import AppKit
import Foundation
import SwiftUI
import Testing
import WalletCore
@testable import WalletPreviewSupport
@testable import WalletUI

/// Setup corners: a Mac without Touch ID, a backup file that is too large,
/// a backup check whose result cannot be saved, the phrase step's word
/// count and error line, and the networks pane before the catalog.
extension CovM2 {
    @MainActor
    @Suite struct CovM2OnboardingEdgesTests {
        private let words = PreviewWalletServices.samplePhrase(.words12)

        @Test func withoutTouchIDThePasswordLeadsStraightToThePath() async throws {
            let scenario = PreviewScenario(vault: .uninitialized, wallets: .none, biometrics: .unavailable(reason: "No Touch ID sensor.")).instant()
            let services = PreviewWalletServices.make(scenario: scenario)
            let model = OnboardingModel(mode: .firstRun, services: services, existingWalletCount: 0) { _ in }
            await model.choose(.importPhrase)
            #expect(model.step == .password)
            model.password = PreviewWalletServices.samplePassword
            model.passwordConfirmation = PreviewWalletServices.samplePassword
            await model.submitPassword()
            #expect(model.step == .importPhrase, "no Touch ID offer on a Mac without it")
            #expect(model.password.isEmpty && model.passwordConfirmation.isEmpty, "the password is not kept")
            #expect(model.errorMessage == nil)
            #expect(await services.vault.state() == .unlocked)

            // The side panel marks the password done and the phrase current.
            let host = CovM2Host(OnboardingView(model: model), size: CGSize(width: 1000, height: 720))
            defer { host.close() }
            #expect(await host.waitFor { $0.hasFragment("Enter Your Recovery Phrase") })
            let tree = host.tree
            #expect(tree.elements.first { $0.label == "Step 1: App Password" }?.value == "Done")
            #expect(tree.elements.first { $0.label == "Step 2: Recovery Phrase" }?.value == "Current step")
            #expect(tree.elements.first { $0.label == "Step 3: Your Wallet" }?.value == "Not started")
        }

        @Test func aBackupFileOverOneMegabyteIsRefused() async throws {
            let services = PreviewWalletServices.make(scenario: PreviewScenario.standard.instant())
            let model = OnboardingModel(mode: .addWallet, services: services, existingWalletCount: 3) { _ in }
            await model.choose(.importJSON)
            let file = FileManager.default.temporaryDirectory.appendingPathComponent("covm2-large-\(UUID().uuidString).json")
            defer { try? FileManager.default.removeItem(at: file) }
            try Data(repeating: 0x20, count: 1_048_577).write(to: file)
            model.loadJSON(from: file)
            #expect(model.errorMessage == "That file is too large to be a wallet backup.")
            #expect(model.jsonFileName == nil, "nothing was loaded")
            #expect(!model.canContinueImport)

            let host = CovM2Host(OnboardingStepView(model: model, compact: true), size: CGSize(width: 680, height: 600))
            defer { host.close() }
            #expect(await host.waitFor { $0.hasFragment("That file is too large to be a wallet backup.") })
            #expect(host.tree.elements.contains { $0.label == "Backup file drop area" })
        }

        @Test func aCheckedBackupThatCannotBeMarkedStillAddsTheWallet() async throws {
            let (services, wallets, _) = CovM2Services.make(.standard)
            final class Box { var wallet: Wallet? }
            let box = Box()
            let model = OnboardingModel(mode: .addWallet, services: services, existingWalletCount: 3) { box.wallet = $0 }
            await model.choose(.create)
            let phrase = model.phrase
            try #require(!phrase.isEmpty)
            model.beginVerification()
            let verification = try #require(model.verification)
            for challenge in verification.challenges {
                verification.select(phrase[challenge.position], for: challenge.position)
            }
            await model.completeVerification()
            #expect(model.step == .confirm)
            #expect(model.backupVerified)
            wallets.fail("backup", with: "The backup state could not be saved.")
            model.walletName = "Checked"
            await model.finish()
            let wallet = try #require(box.wallet, "the wallet is added")
            #expect(wallet.name == "Checked")
            #expect(!wallet.isBackedUp, "it keeps its backup reminder")
            #expect(model.errorMessage == nil, "nothing to report: the reminder stays until the check is repeated")
        }

        // MARK: Phrase step

        @Test func thePhraseStepCountsTheWordsAndShowsAnError() async throws {
            let services = PreviewWalletServices.make(scenario: PreviewScenario.standard.instant())
            let model = OnboardingModel(mode: .addWallet, services: services, existingWalletCount: 3) { _ in }
            await model.choose(.importPhrase)
            let entry = model.phraseEntry
            entry.setText(words.prefix(3).joined(separator: " "), at: 0)
            entry.focusedIndex = nil
            let host = CovM2Host(OnboardingStepView(model: model, compact: true), size: CGSize(width: 680, height: 760))
            defer { host.close() }
            #expect(await host.waitFor { $0.elements.contains { $0.value == "3 of 12 words entered" } })

            // A longer phrase keeps the words typed so far.
            entry.setWordCount(24)
            #expect(await host.waitFor { $0.elements.contains { $0.value == "3 of 24 words entered" } })
            #expect(entry.words.prefix(3).elementsEqual(words.prefix(3)))

            model.errorMessage = "The phrase could not be checked."
            #expect(await host.waitFor { $0.hasFragment("The phrase could not be checked.") })
        }

        @Test func anEngineThatRejectsTheLengthIsExplained() async {
            let entry = PhraseEntryModel(wordList: PreviewBIP39.words) { _ in .invalidLength(count: 13) }
            entry.setText(words.joined(separator: " "), at: 0)
            await entry.revalidate()
            #expect(entry.problem == "A recovery phrase has 12, 15, 18, 21 or 24 words, not 13.")
            #expect(!entry.isValid)

            // An incomplete phrase has no verdict to show.
            entry.setText("", at: 11)
            await entry.revalidate()
            #expect(entry.validation == nil)
            #expect(entry.problem == nil)
        }

        // MARK: Networks

        @Test func theNetworksPaneWaitsForTheCatalog() async throws {
            let base = PreviewWalletServices.make(scenario: PreviewScenario.standard.instant())
            let catalog = CovM2Catalog(base: base.catalog)
            catalog.gate.close()
            defer { catalog.gate.open() }
            let services = WalletServices(vault: base.vault, wallets: base.wallets, catalog: catalog, nodes: base.nodes, balances: base.balances, prices: base.prices, transfers: base.transfers, activity: base.activity)
            let app = AppModel(services: services, settings: makeSettings())
            app.start(monitorSystem: false)
            let host = CovM2Host(NetworksView(app: app), size: CGSize(width: 1100, height: 700))
            defer { host.close() }
            #expect(await host.waitFor { $0.hasFragment("Loading networks…") })
            #expect(host.tree.hasFragment("0 networks"))
            #expect(!host.tree.hasFragment("No Networks"))

            catalog.gate.open()
            #expect(await waitUntil { app.portfolio.catalogLoaded })
            #expect(await host.waitFor { !$0.hasFragment("Loading networks…") && !$0.hasFragment("0 networks") })
        }
    }
}
