import AppKit
import Foundation
import SwiftUI
import Testing
import WalletCore
@testable import WalletPreviewSupport
@testable import WalletUI

/// Settings states the gallery does not show: load and action failures,
/// the Touch ID password sheet and erasing.
extension CovM2 {
    @MainActor
    @Suite struct CovM2SettingsStatesTests {
        private static let tabSize = CGSize(width: 640, height: 700)

        private func unlockedApp(_ services: WalletServices) async -> AppModel {
            let app = AppModel(services: services, settings: makeSettings())
            app.start(monitorSystem: false)
            _ = await waitUntil { app.route == .main && app.selectedWallet != nil }
            return app
        }

        @Test func walletsTabLoadFailureOffersTryAgain() async throws {
            let (services, wallets, _) = CovM2Services.make(.standard)
            let app = await unlockedApp(services)
            wallets.fail("wallets", with: "The wallet list could not be read.")
            let host = CovM2Host(WalletsSettingsTab(app: app), size: Self.tabSize)
            defer { host.close() }
            #expect(await waitUntil { app.walletsSettings.loadError != nil })
            #expect(await host.waitFor { $0.hasFragment("Wallets could not be loaded") })
            #expect(host.tree.hasFragment("The wallet list could not be read."))

            wallets.fail("wallets", with: nil)
            let retry = try #require(host.tree.buttons.first { $0.contains("Try Again") || $0.contains("Retry") })
            #expect(retry.press())
            #expect(await waitUntil { app.walletsSettings.loadError == nil && !app.walletsSettings.wallets.isEmpty })
            #expect(await host.waitFor { $0.hasFragment("Main Wallet") })
        }

        @Test func walletsTabRenameFailureIsShownInTheForm() async throws {
            let (services, wallets, _) = CovM2Services.make(.standard)
            let app = await unlockedApp(services)
            let model = app.walletsSettings
            await model.load()
            model.select(PreviewSampleData.mainWalletID)
            wallets.fail("rename", with: "The name could not be saved.")
            model.renameText = "New name"
            await model.rename()
            #expect(model.actionError == "The name could not be saved.")
            let host = CovM2Host(WalletsSettingsTab(app: app), size: Self.tabSize)
            defer { host.close() }
            #expect(await host.waitFor { $0.hasFragment("The name could not be saved.") })
        }

        @Test func walletsTabDeleteFailureKeepsTheWallet() async throws {
            let (services, wallets, _) = CovM2Services.make(.standard)
            let app = await unlockedApp(services)
            let model = app.walletsSettings
            await model.load()
            let wallet = try #require(model.wallets.first { $0.id == PreviewSampleData.savingsWalletID })
            wallets.fail("delete", with: "The wallet could not be deleted.")
            await model.delete(wallet)
            #expect(model.wallets.contains { $0.id == wallet.id })
            #expect(model.actionError == "The wallet could not be deleted.")
            wallets.fail("backup", with: "Could not mark it.")
            await model.markBackedUp(wallet)
            #expect(model.actionError == "Could not mark it.")
        }

        @Test func securityTouchIDSwitchAsksForThePassword() async throws {
            let services = PreviewWalletServices.make(scenario: PreviewScenario.standard.instant())
            let app = await unlockedApp(services)
            let model = app.securitySettings
            await model.load()
            let host = CovM2Host(SecuritySettingsTab(app: app), size: Self.tabSize)
            defer { host.close() }
            await host.settle()
            model.requestBiometrics(!model.biometricsEnabled)
            #expect(model.isAskingBiometricsPassword)
            await host.settle()

            // Wrong password first, then the right one.
            model.biometricsPassword = "wrong-password"
            await model.confirmBiometrics()
            #expect(model.biometricsError != nil)
            #expect(model.isAskingBiometricsPassword)
            model.biometricsPassword = PreviewWalletServices.samplePassword
            await model.confirmBiometrics()
            #expect(!model.isAskingBiometricsPassword)
            #expect(model.biometricsEnabled)
            await host.settle()

            model.requestBiometrics(false)
            #expect(model.isAskingBiometricsPassword)
            #expect(!model.pendingBiometricsValue)
            model.cancelBiometricsRequest()
            #expect(!model.isAskingBiometricsPassword)
            #expect(model.biometricsEnabled)
        }

        @Test func securityEraseNeedsTheWordAndReportsAFailure() async throws {
            let (services, _, vault) = CovM2Services.make(.standard)
            let app = await unlockedApp(services)
            let model = app.securitySettings
            await model.load()
            let host = CovM2Host(SecuritySettingsTab(app: app), size: Self.tabSize)
            defer { host.close() }
            await host.settle()
            #expect(await host.press("Erase All Data…"))
            #expect(model.isShowingErase)
            #expect(!model.canErase)
            model.eraseConfirmation = LockModel.eraseConfirmationWord
            #expect(model.canErase)
            vault.fail("erase", with: "The data could not be erased.")
            await model.eraseAll()
            #expect(model.eraseError == "The data could not be erased.")
            await host.settle()
            model.isShowingErase = false
        }

        @Test func lockEraseFromTheLockScreen() async throws {
            let (services, _, vault) = CovM2Services.make(.locked)
            let app = AppModel(services: services, settings: makeSettings())
            app.start(monitorSystem: false)
            #expect(await waitUntil { app.route == .locked })
            let model = app.lockModel
            let host = CovM2Host(LockView(model: model), size: CGSize(width: 900, height: 640))
            defer { host.close() }
            await host.settle()
            model.beginErase()
            #expect(model.isShowingErase)
            await host.settle()
            model.eraseConfirmation = LockModel.eraseConfirmationWord
            vault.fail("erase", with: "The data could not be erased.")
            await model.eraseAll()
            #expect(model.eraseError == "The data could not be erased.")
            vault.fail("erase", with: nil)
            await model.eraseAll()
            #expect(await waitUntil { app.route == .onboarding })
        }
    }
}
