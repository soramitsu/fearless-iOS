import AppKit
import DesignSystem
import Foundation
import SwiftUI
import Testing
import WalletCore
@testable import WalletPreviewSupport
@testable import WalletUI

/// Mac 1.0.1: the lock screen asks for Touch ID once, as soon as it is in
/// the key window, and never from a picture of the lock screen.
extension CovM2 {
    @MainActor
    @Suite struct CovM2LockTouchIDTests {
        private func lockedVault(_ biometrics: BiometricsAvailability = .enabled) -> any VaultServicing {
            PreviewWalletServices.make(scenario: PreviewScenario(vault: .locked, biometrics: biometrics).instant()).vault
        }

        /// The lock screen as the key window of the active app shows it.
        private func lockScreen(_ model: LockModel, active: ControlActiveState, staticRendering: Bool = false) -> some View {
            LockView(model: model)
                .environment(\.controlActiveState, active)
                .environment(\.staticRendering, staticRendering)
        }

        @Test func theKeyLockScreenUnlocksWithOneTouch() async throws {
            let vault = lockedVault()
            let model = LockModel(vault: vault)
            let host = CovM2Host(lockScreen(model, active: .key))
            defer { host.close() }
            #expect(await waitUntil { model.offeredTouchIDAutomatically })
            #expect(await waitUntil { !model.isWorking })
            #expect(await vault.state() == .unlocked, "Touch ID was asked without a click")
            #expect(model.errorMessage == nil)
        }

        @Test func aBackgroundWindowWaitsUntilItBecomesKey() async throws {
            let vault = lockedVault()
            let model = LockModel(vault: vault)
            let active = CovM2Flag(false)
            let host = CovM2Host(CovM2KeyFollowingLock(model: model, isKey: active))
            defer { host.close() }
            #expect(await host.waitFor { $0.button("Unlock with Touch ID") != nil })
            #expect(!model.offeredTouchIDAutomatically, "an inactive window never prompts")
            #expect(await vault.state() == .locked)

            active.value = true
            #expect(await waitUntil { model.offeredTouchIDAutomatically })
            #expect(await waitUntil { !model.isWorking })
            #expect(await vault.state() == .unlocked)
        }

        @Test func theAutomaticPromptSurvivesTakingKeyFocus() async throws {
            let vault = Fix101UIVault(base: lockedVault())
            vault.biometricPrompt.close()
            let model = LockModel(vault: vault)
            let active = CovM2Flag(true)
            let host = CovM2Host(CovM2KeyFollowingLock(model: model, isKey: active))
            defer {
                vault.biometricPrompt.open()
                host.close()
            }
            try #require(await waitUntil { vault.biometricPrompt.waiting == 1 })

            active.value = false
            await host.settle()
            vault.biometricPrompt.open()

            try #require(await waitUntil { !model.isWorking })
            #expect(await vault.state() == .unlocked)
            #expect(vault.unlockAttempts == 1)
        }

        @Test func aPictureOfTheLockScreenNeverPrompts() async throws {
            let vault = lockedVault()
            let model = LockModel(vault: vault)
            let host = CovM2Host(lockScreen(model, active: .key, staticRendering: true))
            defer { host.close() }
            #expect(await host.waitFor { $0.button("Unlock with Touch ID") != nil })
            await host.settle(10)
            #expect(!model.offeredTouchIDAutomatically)
            #expect(await vault.state() == .locked)
        }

        @Test func withoutTouchIDTheKeyLockScreenWaitsForThePassword() async throws {
            let vault = lockedVault(.available)
            let model = LockModel(vault: vault)
            let host = CovM2Host(lockScreen(model, active: .key))
            defer { host.close() }
            #expect(await host.waitFor { $0.hasFragment("Fearless Is Locked") && $0.elements.contains { $0.label == "App password" } })
            await host.settle(10)
            #expect(!model.offeredTouchIDAutomatically)
            #expect(host.tree.button("Unlock with Touch ID") == nil)
            #expect(await vault.state() == .locked)
        }
    }
}

/// A lock screen whose window becomes key when the test says.
struct CovM2KeyFollowingLock: View {
    let model: LockModel
    let isKey: CovM2Flag

    var body: some View {
        LockView(model: model)
            .environment(\.controlActiveState, isKey.value ? .key : .inactive)
    }
}
