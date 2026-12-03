import AppKit
import Foundation
import SwiftUI
import Testing
import WalletCore
@testable import WalletPreviewSupport
@testable import WalletUI

/// The sheets and confirmation dialogs Settings, the lock screen and the
/// phrase panel present over their window: the secret sheet, deleting a
/// wallet, the Touch ID password, erasing and copying the phrase.
extension CovM2 {
    @MainActor
    @Suite struct CovM2SettingsSheetsTests {
        private static let tabSize = CGSize(width: 640, height: 700)

        private func unlockedApp(_ scenario: PreviewScenario = .standard) async throws -> AppModel {
            let services = PreviewWalletServices.make(scenario: scenario.instant())
            let app = AppModel(services: services, settings: makeSettings())
            app.start(monitorSystem: false)
            try #require(await waitUntil { app.route == .main && app.selectedWallet != nil })
            return app
        }

        // MARK: Wallets

        @Test func showRecoveryPhrasePresentsTheApprovalSheetAndCancelClosesIt() async throws {
            let app = try await unlockedApp()
            let model = app.walletsSettings
            let host = CovM2Host(WalletsSettingsTab(app: app), size: Self.tabSize)
            defer { host.close() }
            #expect(await waitUntil { !model.wallets.isEmpty })
            model.select(PreviewSampleData.savingsWalletID)
            #expect(await host.press("Show Recovery Phrase…"))
            let title = "Recovery Phrase of “Savings”"
            #expect(await host.waitForSheet { $0.hasFragment(title) })
            let sheet = try #require(host.sheetTree { $0.hasFragment(title) })
            #expect(sheet.hasFragment("Make sure nobody can see your screen, then confirm it is you."))
            #expect(sheet.button("Show Phrase")?.enabled == false)

            #expect(await host.pressInSheet("Cancel"))
            #expect(await waitUntil { model.secretAction == nil }, "Cancel closes the sheet")
        }

        @Test func deletingAWatchWalletAsksFirstAndRemovesIt() async throws {
            let app = try await unlockedApp()
            let model = app.walletsSettings
            let host = CovM2Host(WalletsSettingsTab(app: app), size: Self.tabSize)
            defer { host.close() }
            #expect(await waitUntil { !model.wallets.isEmpty })
            model.select(PreviewSampleData.watchWalletID)
            #expect(await host.press("Delete Wallet…"))
            #expect(await host.waitForSheet { $0.button("Delete Wallet") != nil })
            let dialog = try #require(host.sheetTree { $0.button("Delete Wallet") != nil })
            #expect(dialog.hasFragment("Delete “Treasury (watch)”?"))
            #expect(dialog.hasFragment("The address is removed from this Mac. You can add it again at any time."))
            #expect(dialog.button("Cancel") != nil)
            #expect(model.wallets.contains { $0.id == PreviewSampleData.watchWalletID }, "nothing is deleted before it is confirmed")

            #expect(await host.pressInSheet("Delete Wallet"))
            #expect(await waitUntil { !model.wallets.contains { $0.id == PreviewSampleData.watchWalletID } })
            #expect(model.walletPendingDeletion == nil)
            #expect(await waitUntil { host.window.attachedSheet == nil })
        }

        @Test func deletingAKeyWalletWarnsAboutTheBackupAndCancelKeepsIt() async throws {
            let app = try await unlockedApp()
            let model = app.walletsSettings
            let host = CovM2Host(WalletsSettingsTab(app: app), size: Self.tabSize)
            defer { host.close() }
            #expect(await waitUntil { !model.wallets.isEmpty })
            model.select(PreviewSampleData.savingsWalletID)
            #expect(await host.press("Delete Wallet…"))
            let warning = "Without the recovery phrase or a backup file, the funds cannot be reached again."
            #expect(await host.waitForSheet { $0.hasFragment(warning) })
            #expect(host.sheetTree { $0.hasFragment(warning) }?.hasFragment("Delete “Savings”?") == true)

            #expect(await host.pressInSheet("Cancel"))
            #expect(await waitUntil { model.walletPendingDeletion == nil })
            #expect(await waitUntil { host.window.attachedSheet == nil })
            #expect(model.wallets.contains { $0.id == PreviewSampleData.savingsWalletID })
        }

        // MARK: Security

        @Test func turningOnTouchIDAsksForThePasswordInASheet() async throws {
            let app = try await unlockedApp()
            let model = app.securitySettings
            let host = CovM2Host(SecuritySettingsTab(app: app), size: Self.tabSize)
            defer { host.close() }
            #expect(await waitUntil { model.biometrics == .available })
            model.requestBiometrics(true)
            #expect(await host.waitForSheet { $0.hasFragment("Turn On Touch ID") })
            let sheet = try #require(host.sheetTree { $0.hasFragment("Turn On Touch ID") })
            #expect(sheet.hasFragment("Enter your app password to confirm."))
            #expect(sheet.button("Confirm")?.enabled == false, "no password typed")

            // A wrong password is reported in the sheet, which stays.
            model.biometricsPassword = "not-the-password"
            #expect(await host.pressInSheet("Confirm"))
            #expect(await waitUntil { model.biometricsError != nil && !model.isWorking })
            let error = try #require(model.biometricsError)
            #expect(await host.waitForSheet { $0.hasFragment("Turn On Touch ID") && $0.hasFragment(error) })
            #expect(model.isAskingBiometricsPassword)

            model.biometricsPassword = PreviewWalletServices.samplePassword
            #expect(await host.pressInSheet("Confirm"))
            #expect(await waitUntil { model.biometricsEnabled })
            #expect(!model.isAskingBiometricsPassword, "the sheet closes")
        }

        @Test func turningOffTouchIDCanBeCancelled() async throws {
            let app = try await unlockedApp(PreviewScenario(biometrics: .enabled))
            let model = app.securitySettings
            let host = CovM2Host(SecuritySettingsTab(app: app), size: Self.tabSize)
            defer { host.close() }
            #expect(await waitUntil { model.biometricsEnabled })
            model.requestBiometrics(false)
            #expect(await host.waitForSheet { $0.hasFragment("Turn Off Touch ID") })
            #expect(await host.pressInSheet("Cancel"))
            #expect(await waitUntil { !model.isAskingBiometricsPassword })
            #expect(model.biometricsEnabled, "nothing changed")
        }

        @Test func eraseAllDataFromSettingsNeedsTheWord() async throws {
            let app = try await unlockedApp()
            let model = app.securitySettings
            let host = CovM2Host(SecuritySettingsTab(app: app), size: Self.tabSize)
            defer { host.close() }
            #expect(await host.press("Erase All Data…"))
            #expect(await host.waitForSheet { $0.hasFragment("Erase All Data?") })
            let sheet = try #require(host.sheetTree { $0.hasFragment("Erase All Data?") })
            #expect(sheet.hasFragment("Fearless returns to first launch."))
            #expect(sheet.button("Erase All Data")?.enabled == false)

            #expect(await host.pressInSheet("Cancel"))
            #expect(await waitUntil { !model.isShowingErase })

            model.beginErase()
            model.eraseConfirmation = LockModel.eraseConfirmationWord
            #expect(await host.pressInSheet("Erase All Data"))
            #expect(await waitUntil { app.route == .onboarding })
        }

        // MARK: Recovery phrase

        @Test func copyingThePhraseAsksFirstAndCancelLeavesItUncopied() async throws {
            let flag = CovM2Flag(true)
            let words = PreviewWalletServices.samplePhrase(.words12)
            let host = CovM2Host(CovM2RevealPanelHost(words: words, flag: flag), size: CGSize(width: 520, height: 340))
            defer { host.close() }
            #expect(await host.press("Copy…"))
            #expect(await host.waitForSheet { $0.button("Copy for 60 Seconds") != nil })
            let dialog = try #require(host.sheetTree { $0.button("Copy for 60 Seconds") != nil })
            #expect(dialog.hasFragment("Copy the recovery phrase?"))
            #expect(dialog.hasFragment("Other apps can read the clipboard."))
            #expect(dialog.button("Cancel") != nil)

            #expect(await host.pressInSheet("Cancel"))
            #expect(await waitUntil { host.window.attachedSheet == nil })
            #expect(host.tree.button("Copy…") != nil, "nothing was copied")
            #expect(host.tree.button("Copied") == nil)
            #expect(flag.value, "the phrase stays revealed")
        }

        // MARK: Lock screen

        @Test func forgotPasswordOnTheLockScreenErasesAfterTheWord() async throws {
            let services = PreviewWalletServices.make(scenario: PreviewScenario.locked.instant())
            let app = AppModel(services: services, settings: makeSettings())
            app.start(monitorSystem: false)
            try #require(await waitUntil { app.route == .locked })
            let model = app.lockModel
            let host = CovM2Host(LockView(model: model), size: CGSize(width: 900, height: 640))
            defer { host.close() }
            #expect(await host.press("Forgot password?"))
            #expect(await host.waitForSheet { $0.hasFragment("Forgot Your Password?") })
            let sheet = try #require(host.sheetTree { $0.hasFragment("Forgot Your Password?") })
            #expect(sheet.hasFragment("The app password cannot be reset."))
            #expect(sheet.button("Erase All Data")?.enabled == false)

            model.eraseConfirmation = LockModel.eraseConfirmationWord
            #expect(await host.pressInSheet("Erase All Data"))
            #expect(await waitUntil { app.route == .onboarding })
        }
    }
}
