import AppKit
import Foundation
import SwiftUI
import Testing
import WalletCore
@testable import WalletPreviewSupport
@testable import WalletUI

/// Settings tabs and the wallet backup sheet in their gallery states.
extension CovM2 {
    @MainActor
    @Suite struct CovM2SettingsGalleryTests {
        private static let tabSize = CGSize(width: 640, height: 700)

        @Test func generalTabShowsDisplayAssetsPrivacyAndMenuBar() async throws {
            let gallery = try await CovM2Gallery.render(.settingsGeneral, size: Self.tabSize)
            defer { gallery.close() }
            let tree = gallery.tree
            #expect(tree.hasFragment("Display"))
            #expect(tree.hasFragment("Currency"))
            #expect(tree.hasFragment("Appearance"))
            #expect(tree.hasFragment("Hide zero balances"))
            #expect(tree.hasFragment("Show test networks"))
            #expect(tree.hasFragment("Hidden assets"))
            #expect(tree.has("None"))
            #expect(tree.button("Show All")?.enabled == false)
            #expect(tree.hasFragment("Hide balances"))
            #expect(tree.hasFragment("Masks every amount in the window"))
            #expect(tree.hasFragment("Show Fearless in the menu bar"))

            // Hidden assets are counted and can all be shown again.
            let settings = gallery.app.settings
            settings.hiddenAssetKeys = ["a", "b"]
            #expect(await gallery.window.waitFor { $0.has("2") && $0.button("Show All")?.enabled == true })
            #expect(await gallery.window.press("Show All"))
            #expect(settings.hiddenAssetKeys.isEmpty)
        }

        @Test func securityTabShowsAutoLockApprovalAndPassword() async throws {
            let gallery = try await CovM2Gallery.render(.settingsSecurity, size: Self.tabSize)
            defer { gallery.close() }
            let tree = gallery.tree
            #expect(tree.hasFragment("Auto-Lock"))
            #expect(tree.hasFragment("Lock after"))
            #expect(tree.hasFragment("Lock when the Mac sleeps"))
            #expect(tree.hasFragment("Lock when the screen locks"))
            #expect(tree.button("Lock Fearless") != nil)
            #expect(tree.hasFragment("Unlock and approve with Touch ID"))
            #expect(tree.hasFragment("Require approval for every transfer"))
            #expect(tree.hasFragment("Every transfer is approved with the app password or Touch ID."))
            #expect(tree.hasFragment("App Password"))
            #expect(tree.button("Change Password")?.enabled == false)
            #expect(tree.hasFragment("Erase Fearless on this Mac"))
            #expect(tree.button("Erase All Data…") != nil)
        }

        @Test func securityTabPasswordChangeStates() async throws {
            let gallery = try await CovM2Gallery.render(.settingsSecurity, size: Self.tabSize)
            defer { gallery.close() }
            let model = gallery.app.securitySettings
            model.currentPassword = PreviewWalletServices.samplePassword
            model.newPassword = "Another-Strong-Pass-42"
            model.newPasswordConfirmation = "Another-Strong-Pass-4"
            #expect(await gallery.window.waitFor { $0.hasFragment("do not match") })
            #expect(gallery.tree.button("Change Password")?.enabled == false)

            model.newPasswordConfirmation = model.newPassword
            #expect(await gallery.window.waitFor { $0.button("Change Password")?.enabled == true })
            #expect(await gallery.window.press("Change Password"))
            #expect(await waitUntil { model.passwordChanged })
            #expect(await gallery.window.waitFor { $0.hasFragment("The app password was changed.") })

            // A wrong current password is reported in the section.
            model.currentPassword = "wrong-current"
            model.newPassword = "Third-Strong-Pass-77"
            model.newPasswordConfirmation = "Third-Strong-Pass-77"
            await model.changePassword()
            let error = try #require(model.passwordError)
            #expect(await gallery.window.waitFor { $0.hasFragment(error) })
        }

        @Test func securityTabLockButtonLocksTheApp() async throws {
            let gallery = try await CovM2Gallery.render(.settingsSecurity, size: Self.tabSize)
            defer { gallery.close() }
            #expect(await gallery.window.press("Lock Fearless"))
            #expect(await waitUntil { !gallery.app.isUnlocked })
            #expect(await gallery.window.waitFor { $0.hasFragment("Fearless Is Locked") })
            #expect(gallery.tree.hasFragment("Unlock Fearless in its main window to change security settings."))
        }

        @Test func securityTabWithoutTouchIDExplainsWhy() async throws {
            let scenario = PreviewScenario(biometrics: .unavailable(reason: "This Mac has no Touch ID sensor.")).instant()
            let gallery = try await CovM2Gallery.render(.settingsSecurity, scenario: scenario, size: Self.tabSize)
            defer { gallery.close() }
            #expect(await gallery.window.waitFor { $0.hasFragment("This Mac has no Touch ID sensor.") })
            #expect(!gallery.tree.hasFragment("Unlock and approve with Touch ID"))
        }

        @Test func walletsTabListsWalletsAndTheSelectedWalletsDetails() async throws {
            let gallery = try await CovM2Gallery.render(.settingsWallets, size: Self.tabSize)
            defer { gallery.close() }
            let model = gallery.app.walletsSettings
            #expect(await gallery.window.waitFor { $0.hasFragment("Main Wallet") })
            let tree = gallery.tree
            // List rows are not exposed offscreen; the list's data is checked on the model.
            #expect(model.wallets.map(\.name) == ["Main Wallet", "Savings", "Treasury (watch)"])
            #expect(model.wallets.filter { model.needsBackup($0) }.map(\.id) == [PreviewSampleData.savingsWalletID])
            #expect(tree.elements.contains { $0.contains("Delete wallet") || $0.contains("Add wallet") })
            let selected = try #require(model.selectedWallet)
            #expect(tree.hasFragment("Name"))
            #expect(tree.hasFragment("About"))
            #expect(tree.hasFragment(selected.origin.displayName))
            #expect(tree.button("Delete Wallet…") != nil)
            #expect(tree.button("Rename")?.enabled == false)
        }

        @Test func walletsTabShowsBackupStateAndExportPerWallet() async throws {
            let gallery = try await CovM2Gallery.render(.settingsWallets, size: Self.tabSize)
            defer { gallery.close() }
            let model = gallery.app.walletsSettings

            model.select(PreviewSampleData.savingsWalletID)
            #expect(await gallery.window.waitFor { $0.button("Mark as Backed Up") != nil })
            var tree = gallery.tree
            #expect(tree.hasFragment("Not backed up"))
            #expect(tree.button("Show Recovery Phrase…") != nil)
            #expect(tree.button("Export JSON…") != nil)
            #expect(tree.button("Back Up Wallet…")?.enabled == true)
            #expect(tree.hasFragment("Showing the phrase asks for your app password or Touch ID."))

            #expect(await gallery.window.press("Mark as Backed Up"))
            #expect(await waitUntil { model.selectedWallet.map { !model.needsBackup($0) } == true })
            #expect(await gallery.window.waitFor { $0.hasFragment("Backed up") && $0.button("Mark as Backed Up") == nil })

            model.select(PreviewSampleData.watchWalletID)
            #expect(await gallery.window.waitFor { $0.button("Export JSON…") == nil })
            tree = gallery.tree
            #expect(tree.button("Show Recovery Phrase…") == nil)
            #expect(tree.button("Back Up Wallet…") == nil)
            #expect(tree.button("Delete Wallet…") != nil)

            model.select(nil)
            #expect(await gallery.window.waitFor { $0.hasFragment("No Wallet Selected") })
        }

        @Test func walletsTabRenamesTheSelectedWallet() async throws {
            let gallery = try await CovM2Gallery.render(.settingsWallets, size: Self.tabSize)
            defer { gallery.close() }
            let model = gallery.app.walletsSettings
            model.select(PreviewSampleData.mainWalletID)
            model.renameText = "Everyday"
            #expect(await gallery.window.waitFor { $0.button("Rename")?.enabled == true })
            #expect(await gallery.window.press("Rename"))
            #expect(await waitUntil { model.wallets.contains { $0.name == "Everyday" } })
            #expect(await gallery.window.waitFor { $0.hasFragment("Everyday") })
        }

        @Test func walletsTabShowRecoveryPhraseOpensTheApprovalSheet() async throws {
            let gallery = try await CovM2Gallery.render(.settingsWallets, size: Self.tabSize)
            defer { gallery.close() }
            let model = gallery.app.walletsSettings
            model.select(PreviewSampleData.savingsWalletID)
            #expect(await gallery.window.waitFor { $0.button("Show Recovery Phrase…") != nil })
            #expect(await gallery.window.press("Show Recovery Phrase…"))
            #expect(model.secretAction?.id == "reveal-\(PreviewSampleData.savingsWalletID)")
            // Export too.
            model.finishSecretAction()
            #expect(model.secretAction == nil)
            #expect(await gallery.window.press("Export JSON…"))
            #expect(model.secretAction?.id == "export-\(PreviewSampleData.savingsWalletID)")
            model.finishSecretAction()
        }

        @Test func walletsTabDeleteAsksForConfirmation() async throws {
            let gallery = try await CovM2Gallery.render(.settingsWallets, size: Self.tabSize)
            defer { gallery.close() }
            let model = gallery.app.walletsSettings
            model.select(PreviewSampleData.watchWalletID)
            #expect(await gallery.window.waitFor { $0.button("Delete Wallet…") != nil })
            #expect(await gallery.window.press("Delete Wallet…"))
            #expect(model.walletPendingDeletion?.id == PreviewSampleData.watchWalletID)
            // Nothing is deleted until it is confirmed.
            #expect(model.wallets.contains { $0.id == PreviewSampleData.watchWalletID })
            model.walletPendingDeletion = nil

            if let minus = gallery.tree.elements.first(where: { $0.label == "Delete wallet" }) {
                #expect(minus.press())
                #expect(model.walletPendingDeletion?.id == PreviewSampleData.watchWalletID)
            }
            model.walletPendingDeletion = model.selectedWallet
            let wallet = try #require(model.walletPendingDeletion)
            await model.delete(wallet)
            #expect(!model.wallets.contains { $0.id == PreviewSampleData.watchWalletID })
        }

        @Test func lockedSettingsTabsShowThePlaceholder() async throws {
            let services = PreviewWalletServices.make(scenario: PreviewScenario.locked.instant())
            let app = AppModel(services: services, settings: makeSettings())
            app.start(monitorSystem: false)
            #expect(await waitUntil { app.route == .locked })
            for (view, what) in [(AnyView(SecuritySettingsTab(app: app)), "security settings"), (AnyView(WalletsSettingsTab(app: app)), "wallets")] {
                let window = CovM2Host(view, size: Self.tabSize)
                defer { window.close() }
                await window.settle()
                #expect(window.tree.hasFragment("Fearless Is Locked"))
                #expect(window.tree.hasFragment("Unlock Fearless in its main window to change \(what)."))
            }
        }

        @Test func networksTabShowsTheFirstNetworksNodes() async throws {
            let gallery = try await CovM2Gallery.render(.settingsNetworks, size: Self.tabSize)
            defer { gallery.close() }
            #expect(await gallery.window.waitFor { $0.hasFragment("Node") && $0.hasFragment("Automatic") })
            let tree = gallery.tree
            let first = try #require(gallery.app.portfolio.chains.first)
            #expect(tree.hasFragment("\(first.name) Node"))
            #expect(tree.hasFragment("Fearless reads balances and sends transfers through this node."))
            // The network list's rows are not exposed offscreen; its data is on the model.
            #expect(gallery.app.portfolio.chains.contains { $0.isTestnet })
            #expect(tree.button("Add Custom Node…") != nil)
        }

        @Test func settingsWindowHostsEveryTab() async throws {
            let services = PreviewWalletServices.make(scenario: PreviewScenario.standard.instant())
            let app = AppModel(services: services, settings: makeSettings())
            let window = CovM2Host(SettingsView(app: app), size: CGSize(width: 640, height: 600), fixedFrame: false)
            defer { window.close() }
            #expect(await waitUntil { app.route == .main })
            #expect(await window.waitFor { $0.hasFragment("Currency") })
            // The tab bar is not exposed offscreen; the first tab's content is.
            #expect(window.tree.hasFragment("Hide zero balances"))
        }

        // MARK: Backup sheet

        @Test func backupPhraseSheetShowsTheWordsAndChecksTheBackup() async throws {
            let gallery = try await CovM2Gallery.render(.backupPhrase, size: CGSize(width: 560, height: 640))
            defer { gallery.close() }
            let model = gallery.app.walletsSettings
            let words = model.revealedPhrase
            let wordCount = words.count
            #expect(wordCount == 24)
            let tree = gallery.tree
            #expect(tree.hasFragment("Recovery Phrase of “Savings”"))
            #expect(tree.hasFragment("Write these words on paper, in order."))
            #expect(tree.has("24 words"))
            let all = (1...24).allSatisfy { index in tree.elements.contains { $0.label == "Word \(index): \(words[index - 1])" } }
            #expect(all)
            #expect(tree.button("Check My Backup…") != nil)
            #expect(tree.button("Done") != nil)
            // No derivation settings for a created wallet.
            #expect(!tree.hasFragment("This wallet also needs these settings"))

            #expect(await gallery.window.press("Check My Backup…"))
            let verification = try #require(model.verification)
            #expect(await gallery.window.waitFor { $0.hasFragment("Choose the right word for each position") })
            #expect(gallery.tree.button("Confirm Backup")?.enabled == false)
            for challenge in verification.challenges {
                verification.select(words[challenge.position], for: challenge.position)
            }
            #expect(await gallery.window.waitFor { $0.button("Confirm Backup")?.enabled == true })
            #expect(await gallery.window.press("Confirm Backup"))
            #expect(await waitUntil { model.wallets.first { $0.id == PreviewSampleData.savingsWalletID }.map { !model.needsBackup($0) } == true })
        }

        @Test func backupDerivationSheetShowsThePathsOnlyWhileRevealed() async throws {
            let gallery = try await CovM2Gallery.render(.backupDerivation, size: CGSize(width: 560, height: 700))
            defer { gallery.close() }
            let model = gallery.app.walletsSettings
            let derivation = try #require(model.revealedDerivation)
            let tree = gallery.tree
            #expect(tree.hasFragment("Recovery Phrase of “Main Wallet”"))
            #expect(tree.hasFragment("This wallet also needs these settings to be restored."))
            // Selectable values sit under a text-interaction view the reader does not enter;
            // the path holding a ///password is not selectable, so it is read here.
            #expect(tree.elements.contains { $0.label == "Polkadot derivation path" && $0.value == derivation.substrateDerivationPath })
            // The path holds a ///password, so it is copied only with its button.
            #expect(tree.elements.contains { $0.label == "Copy Polkadot derivation path" })
            #expect(tree.button("Check My Backup…") == nil, "the main wallet is already backed up")

            model.isPhraseVisible = false
            #expect(await gallery.window.waitFor { $0.elements.contains { $0.label == "Polkadot derivation path" && $0.value == "Hidden" } })
            let hidden = gallery.tree
            #expect(!hidden.elements.contains { $0.value == derivation.substrateDerivationPath })
            #expect(hidden.button("Reveal Phrase") != nil)
        }

        @Test func secretSheetAsksForApprovalBeforeShowingThePhrase() async throws {
            let gallery = try await CovM2Gallery.render(.settingsWallets, size: Self.tabSize)
            defer { gallery.close() }
            let model = gallery.app.walletsSettings
            let wallet = try #require(model.wallets.first { $0.id == PreviewSampleData.savingsWalletID })
            model.begin(.revealPhrase(wallet))
            let sheet = CovM2Host(WalletSecretSheet(model: model) {}, size: CGSize(width: 560, height: 420))
            defer { sheet.close() }
            await sheet.settle()
            var tree = sheet.tree
            #expect(tree.hasFragment("Make sure nobody can see your screen"))
            #expect(tree.elements.contains { $0.label == "App password" })
            #expect(tree.button("Show Phrase")?.enabled == false)
            #expect(tree.button("Cancel") != nil)

            model.approvalPassword = "wrong-password"
            #expect(await sheet.waitFor { $0.button("Show Phrase")?.enabled == true })
            #expect(await sheet.press("Show Phrase"))
            #expect(await waitUntil { model.approvalError != nil && !model.isWorking })
            let error = try #require(model.approvalError)
            #expect(await sheet.waitFor { $0.hasFragment(error) })
            #expect(model.revealedPhrase.isEmpty)

            model.approvalPassword = PreviewWalletServices.samplePassword
            #expect(await sheet.press("Show Phrase"))
            #expect(await waitUntil { !model.revealedPhrase.isEmpty })
            tree = sheet.tree
            #expect(await sheet.waitFor { $0.button("Reveal Phrase") != nil })
            #expect(!sheet.tree.elements.contains { $0.label.hasPrefix("Word 1") })
        }

        @Test func exportSheetChecksTheFilePasswordAndApproval() async throws {
            let gallery = try await CovM2Gallery.render(.settingsWallets, size: Self.tabSize)
            defer { gallery.close() }
            let model = gallery.app.walletsSettings
            let wallet = try #require(model.wallets.first { $0.id == PreviewSampleData.mainWalletID })
            model.begin(.exportJSON(wallet))
            let sheet = CovM2Host(WalletSecretSheet(model: model) {}, size: CGSize(width: 560, height: 560))
            defer { sheet.close() }
            await sheet.settle()
            let tree = sheet.tree
            #expect(tree.hasFragment("Export “Main Wallet” as JSON"))
            #expect(tree.elements(role: .radioButton).count == 2, "both accounts can be exported")
            #expect(tree.elements.contains { $0.label == "Backup file password" })
            #expect(tree.elements.contains { $0.label == "Confirm backup file password" })
            #expect(tree.button("Export")?.enabled == false)

            model.exportPassword = "File-Password-2026"
            model.exportPasswordConfirmation = "File-Password-202"
            #expect(await sheet.waitFor { $0.hasFragment("must match exactly") })

            model.exportPasswordConfirmation = model.exportPassword
            model.approvalPassword = PreviewWalletServices.samplePassword
            #expect(await sheet.waitFor { $0.button("Export")?.enabled == true })
            #expect(await sheet.press("Export"))
            #expect(await waitUntil { model.exportedJSON != nil })
            #expect(await sheet.waitFor { $0.hasFragment("The backup is ready. Choose where to save it.") })
            #expect(sheet.tree.button("Save As…") != nil)
            #expect(sheet.tree.hasFragment("Keep the file and its password apart."))
        }
    }
}
