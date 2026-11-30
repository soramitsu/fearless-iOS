import AppKit
import Foundation
import SwiftUI
import Testing
import WalletCore
@testable import WalletPreviewSupport
@testable import WalletUI

/// Setup steps in states the gallery does not reach: failures, waiting,
/// the add-wallet mode and every confirm title.
extension CovM2 {
    @MainActor
    @Suite struct CovM2OnboardingStepsTests {
        private static let size = CGSize(width: 900, height: 700)

        private func firstRunModel() -> (OnboardingModel, CovM2Wallets, CovM2Vault) {
            let (services, wallets, vault) = CovM2Services.make(.firstRun)
            let model = OnboardingModel(mode: .firstRun, services: services, existingWalletCount: 0) { _ in }
            return (model, wallets, vault)
        }

        private func addWalletModel(_ scenario: PreviewScenario = .standard) -> (OnboardingModel, CovM2Wallets, CovM2Vault) {
            let (services, wallets, vault) = CovM2Services.make(scenario)
            let model = OnboardingModel(mode: .addWallet, services: services, existingWalletCount: 3) { _ in }
            return (model, wallets, vault)
        }

        private func setPassword(_ model: OnboardingModel) async {
            model.password = PreviewWalletServices.samplePassword
            model.passwordConfirmation = PreviewWalletServices.samplePassword
            await model.submitPassword()
        }

        @Test func chooserInAddWalletModeListsEveryPathWithCancel() async throws {
            let (model, _, _) = addWalletModel()
            final class Box { var cancelled = false }
            let box = Box()
            let host = CovM2Host(OnboardingStepView(model: model, compact: true) { box.cancelled = true }, size: CGSize(width: 680, height: 600))
            defer { host.close() }
            await host.settle()
            let tree = host.tree
            #expect(tree.hasFragment("Add a Wallet"))
            #expect(!tree.hasFragment("Add Your First Wallet"))
            for path in OnboardingModel.Path.allCases {
                #expect(tree.hasFragment(path.detail))
            }
            #expect(await host.press("Cancel"))
            #expect(box.cancelled)

            model.errorMessage = "Something failed."
            #expect(await host.waitFor { $0.hasFragment("Something failed.") })
        }

        @Test func chooserInFirstWalletModeUsesTheFirstWalletTitle() async throws {
            let services = PreviewWalletServices.make(scenario: PreviewScenario.emptyWalletList.instant())
            let model = OnboardingModel(mode: .firstWallet, services: services, existingWalletCount: 0) { _ in }
            let host = CovM2Host(OnboardingView(model: model), size: Self.size)
            defer { host.close() }
            await host.settle()
            #expect(host.tree.hasFragment("Add Your First Wallet"))
            #expect(host.tree.hasFragment("Add a wallet"), "the side panel names the mode")
            #expect(await host.press("Recovery Phrase"))
            #expect(await waitUntil { model.step == .importPhrase })
        }

        @Test func passwordStepShowsAVaultError() async throws {
            let (model, _, vault) = firstRunModel()
            vault.fail("initialize", with: "The vault could not be created.")
            await model.choose(.create)
            let host = CovM2Host(OnboardingView(model: model), size: Self.size)
            defer { host.close() }
            model.password = PreviewWalletServices.samplePassword
            model.passwordConfirmation = PreviewWalletServices.samplePassword
            #expect(await host.waitFor { $0.button("Continue")?.enabled == true })
            #expect(await host.press("Continue"))
            #expect(await waitUntil { model.errorMessage == "The vault could not be created." })
            #expect(model.step == .password)
            #expect(await host.waitFor { $0.hasFragment("The vault could not be created.") })
        }

        @Test func touchIDFailureStaysOnTheOffer() async throws {
            let (model, _, vault) = firstRunModel()
            vault.fail("biometrics", with: "Touch ID could not be turned on.")
            await model.choose(.create)
            await setPassword(model)
            #expect(model.step == .biometrics)
            let host = CovM2Host(OnboardingView(model: model), size: Self.size)
            defer { host.close() }
            await host.settle()
            #expect(await host.press("Enable Touch ID"))
            #expect(await waitUntil { model.errorMessage != nil })
            #expect(model.step == .biometrics)
            #expect(await host.waitFor { $0.hasFragment("Touch ID could not be turned on.") })
        }

        @Test func noPathAfterThePasswordReturnsToWelcome() async throws {
            let (model, _, _) = firstRunModel()
            await model.choose(.create)
            // Going back to the welcome step forgets the path; skipping Touch ID then returns there.
            await setPassword(model)
            #expect(model.step == .biometrics)
            model.back()
            #expect(model.step == .welcome)
            #expect(model.path == nil)
            #expect(model.password.isEmpty, "leaving the Touch ID offer clears the password")
        }

        @Test func phraseGenerationFailureOffersTryAgain() async throws {
            let (model, wallets, _) = addWalletModel()
            wallets.fail("generate", with: "No randomness available.")
            await model.choose(.create)
            #expect(model.phrase.isEmpty)
            let host = CovM2Host(OnboardingStepView(model: model, compact: true), size: CGSize(width: 680, height: 600))
            defer { host.close() }
            await host.settle()
            var tree = host.tree
            #expect(tree.hasFragment("No randomness available."))
            #expect(tree.button("Try Again") != nil)
            #expect(tree.button("I Wrote It Down")?.enabled == false)
            #expect(tree.button("Back Up Later")?.enabled == false)

            wallets.fail("generate", with: nil)
            #expect(await host.press("Try Again"))
            #expect(await waitUntil { !model.phrase.isEmpty })
            #expect(await host.waitFor { $0.button("Reveal Phrase") != nil })
            tree = host.tree
            #expect(tree.button("I Wrote It Down")?.enabled == true)
        }

        @Test func phraseGenerationShowsProgressWhileWaiting() async throws {
            let (model, wallets, _) = addWalletModel()
            wallets.generateGate.close()
            let choosing = Task { await model.choose(.create) }
            #expect(await waitUntil { model.step == .phraseReveal && model.isWorking })
            let host = CovM2Host(OnboardingStepView(model: model, compact: true), size: CGSize(width: 680, height: 600))
            defer { host.close() }
            #expect(await host.waitFor { $0.hasFragment("Making a new phrase…") })
            #expect(host.tree.elements.contains { $0.label == "Working" })
            wallets.generateGate.open()
            await choosing.value
            #expect(await host.waitFor { !$0.hasFragment("Making a new phrase…") })
        }

        @Test func verifyStepErrorIsShown() async throws {
            let (model, wallets, _) = addWalletModel()
            await model.choose(.create)
            model.beginVerification()
            wallets.fail("preview", with: "Addresses could not be derived.")
            await model.backUpLater()
            #expect(model.step == .phraseVerify)
            let message = try #require(model.errorMessage)
            let host = CovM2Host(OnboardingStepView(model: model, compact: true), size: CGSize(width: 680, height: 600))
            defer { host.close() }
            await host.settle()
            #expect(host.tree.hasFragment(message))
            #expect(host.tree.hasFragment("Check Your Backup"))
        }

        @Test func confirmTitlesFollowThePath() async throws {
            // Watch-only: "Add Wallet".
            let (watch, _, _) = addWalletModel()
            await watch.choose(.watchOnly)
            watch.watchSubstrateAddress = PreviewSampleData.sampleRecipientPolkadot
            await watch.continueImport()
            #expect(watch.step == .confirm)
            let host = CovM2Host(OnboardingStepView(model: watch, compact: true), size: CGSize(width: 680, height: 600))
            defer { host.close() }
            await host.settle()
            #expect(host.tree.button("Add Wallet") != nil)
            #expect(!host.tree.hasFragment("Settings → Wallets to save an encrypted backup or verify the recovery phrase."))

            // A finishing error is shown under the name.
            watch.errorMessage = "The wallet could not be saved."
            #expect(await host.waitFor { $0.hasFragment("The wallet could not be saved.") })
        }

        @Test func confirmFinishesTheAddedWallet() async throws {
            let (services, _, _) = CovM2Services.make(.standard)
            final class Box { var added: Wallet? }
            let box = Box()
            let model = OnboardingModel(mode: .addWallet, services: services, existingWalletCount: 3) { wallet in box.added = wallet }
            await model.choose(.watchOnly)
            model.watchEVMAddress = PreviewSampleData.sampleRecipientEVM
            await model.continueImport()
            let host = CovM2Host(AddWalletSheet(model: model) {}, size: CGSize(width: 680, height: 600))
            defer { host.close() }
            await host.settle()
            model.walletName = "Watched EVM"
            #expect(await host.waitFor { $0.button("Add Wallet")?.enabled == true })
            #expect(await host.press("Add Wallet"))
            #expect(await waitUntil { box.added != nil })
            #expect(box.added?.name == "Watched EVM")
            #expect(box.added?.isWatchOnly == true)
        }

        @Test func seedStepRevealsAndHidesTheTypedHex() async throws {
            let (model, _, _) = addWalletModel()
            await model.choose(.importSeed)
            let flag = CovM2Flag(false)
            let host = CovM2Host(CovM2SeedHost(model: model, flag: flag), size: CGSize(width: 680, height: 640))
            defer { host.close() }
            let sample = String(repeating: "0f", count: 32)
            model.seedHex = sample
            await host.settle()
            #expect(host.tree.elements.contains { $0.label == "Show seed" })
            #expect(!host.tree.elements.contains { $0.label == "Seed, shown" })
            #expect(await host.press("Show seed"))
            #expect(flag.value)
            #expect(await host.waitFor { $0.elements.contains { $0.label == "Seed, shown" } })
            #expect(host.tree.elements.contains { $0.label == "Hide seed" })
            #expect(await host.press("Hide seed"))
            #expect(!flag.value)
            #expect(await host.waitFor { !$0.elements.contains { $0.label == "Seed, shown" } })

            // A finishing error from the engine is shown on the step.
            model.errorMessage = "That seed is not valid."
            #expect(await host.waitFor { $0.hasFragment("That seed is not valid.") })
        }

        @Test func importJSONContinueWithAWrongFileShowsTheError() async throws {
            let (model, wallets, _) = addWalletModel()
            await model.choose(.importJSON)
            model.setJSON(data: Data("{}".utf8), fileName: "empty.json")
            model.jsonPassword = "secret-of-the-file"
            wallets.fail("preview", with: "The backup password is not right.")
            let host = CovM2Host(OnboardingStepView(model: model, compact: true), size: CGSize(width: 680, height: 600))
            defer { host.close() }
            await host.settle()
            #expect(host.tree.elements.contains { $0.label == "Backup file empty.json" })
            #expect(await host.press("Continue"))
            #expect(await waitUntil { model.errorMessage != nil && !model.isWorking })
            #expect(await host.waitFor { $0.hasFragment("The backup password is not right.") })
            model.clearJSON()
            #expect(await host.waitFor { $0.hasFragment("Drop a .json backup here") })
        }

        @Test func welcomeShowsTheModelError() async throws {
            let (model, _, _) = firstRunModel()
            model.errorMessage = "The vault could not be read."
            let host = CovM2Host(OnboardingView(model: model), size: Self.size)
            defer { host.close() }
            await host.settle()
            #expect(host.tree.hasFragment("The vault could not be read."))
            #expect(host.tree.hasFragment("Your keys. Every chain. One Mac."))
        }

        @Test func jsonDropAcceptsOnlyJSONFiles() async throws {
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("covm2-drop-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: folder) }
            let json = folder.appendingPathComponent("wallet.json")
            let text = folder.appendingPathComponent("wallet.txt")
            try Data("{}".utf8).write(to: json)
            try Data("{}".utf8).write(to: text)

            final class Box { var urls: [URL] = [] }
            let box = Box()
            #expect(!JSONDrop.handle([NSItemProvider(object: "plain" as NSString)]) { box.urls.append($0) })
            #expect(JSONDrop.handle([NSItemProvider(object: text as NSURL)]) { box.urls.append($0) })
            #expect(JSONDrop.handle([NSItemProvider(object: json as NSURL)]) { box.urls.append($0) })
            #expect(await waitUntil { box.urls.count == 1 })
            #expect(box.urls.first?.lastPathComponent == "wallet.json")
        }
    }
}

/// The seed step with an eye-button state the test can read.
struct CovM2SeedHost: View {
    let model: OnboardingModel
    @Bindable var flag: CovM2Flag

    var body: some View {
        ImportSeedStep(model: model, compact: true, isVisible: $flag.value)
    }
}
