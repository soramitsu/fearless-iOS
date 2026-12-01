import AppKit
import Foundation
import SwiftUI
import Testing
import WalletCore
@testable import WalletPreviewSupport
@testable import WalletUI

/// The lock screen, the networks pane and the add-wallet sheet.
extension CovM2 {
    @MainActor
    @Suite struct CovM2LockNetworksGalleryTests {
        // MARK: Lock

        @Test func lockScreenOffersPasswordTouchIDAndErase() async throws {
            let gallery = try await CovM2Gallery.render(.lock)
            defer { gallery.close() }
            #expect(await gallery.window.waitFor { $0.button("Unlock with Touch ID") != nil })
            let tree = gallery.tree
            #expect(tree.hasFragment("Fearless Is Locked"))
            #expect(tree.hasFragment("Use Touch ID or enter your app password."))
            #expect(tree.elements.contains { $0.label == "App password" })
            #expect(tree.button("Unlock")?.enabled == false)
            #expect(tree.button("Forgot password?") != nil)
        }

        @Test func lockScreenWrongPasswordShowsTheError() async throws {
            let gallery = try await CovM2Gallery.render(.lock)
            defer { gallery.close() }
            let model = gallery.app.lockModel
            model.password = "not-the-password"
            #expect(await gallery.window.waitFor { $0.button("Unlock")?.enabled == true })
            #expect(await gallery.window.press("Unlock"))
            #expect(await waitUntil { model.failedAttempts == 1 && !model.isWorking })
            let error = try #require(model.errorMessage)
            #expect(await gallery.window.waitFor { $0.hasFragment(error) })

            model.password = PreviewWalletServices.samplePassword
            #expect(await gallery.window.press("Unlock"))
            #expect(await waitUntil { gallery.app.isUnlocked })
        }

        @Test func lockScreenUnlocksWithTouchID() async throws {
            let gallery = try await CovM2Gallery.render(.lock)
            defer { gallery.close() }
            #expect(await gallery.window.waitFor { $0.button("Unlock with Touch ID") != nil })
            #expect(await gallery.window.press("Unlock with Touch ID"))
            #expect(await waitUntil { gallery.app.isUnlocked })
        }

        @Test func lockScreenWithoutTouchIDHidesTheButton() async throws {
            let scenario = PreviewScenario(vault: .locked, biometrics: .available).instant()
            let gallery = try await CovM2Gallery.render(.lock, scenario: scenario)
            defer { gallery.close() }
            await gallery.window.settle()
            #expect(gallery.tree.hasFragment("Fearless Is Locked"))
            #expect(gallery.tree.button("Unlock with Touch ID") == nil)
            #expect(gallery.tree.hasFragment("Enter your app password to open your wallets."))
        }

        @Test func forgotPasswordOpensTheEraseConfirmation() async throws {
            let gallery = try await CovM2Gallery.render(.lock)
            defer { gallery.close() }
            let model = gallery.app.lockModel
            #expect(await gallery.window.press("Forgot password?"))
            #expect(model.isShowingErase)
            model.cancelErase()
            #expect(!model.isShowingErase)
        }

        @Test func eraseConfirmationNeedsTheTypedWord() async throws {
            final class Box { var erased = 0; var cancelled = 0 }
            let box = Box()
            let word = LockModel.eraseConfirmationWord
            for (confirmation, error) in [("", nil as String?), (word, "The data could not be erased.")] {
                let window = CovM2Host(
                    EraseConfirmationView(
                        title: "Forgot Your Password?",
                        message: "The app password cannot be reset.",
                        confirmation: .constant(confirmation),
                        canErase: confirmation == word,
                        isWorking: error != nil,
                        error: error,
                        onErase: { box.erased += 1 },
                        onCancel: { box.cancelled += 1 }
                    ),
                    size: CGSize(width: 460, height: 360)
                )
                defer { window.close() }
                await window.settle()
                let tree = window.tree
                #expect(tree.hasFragment("Forgot Your Password?"))
                #expect(tree.hasFragment("Erasing deletes every wallet, key and setting"))
                #expect(tree.elements.contains { $0.label == "Type \(word) to confirm" })
                #expect(tree.button("Erase All Data")?.enabled == (confirmation == word))
                if let error { #expect(tree.hasFragment(error)) }
                #expect(await window.press("Cancel"))
                if confirmation == word { #expect(await window.press("Erase All Data")) }
            }
            #expect(box.cancelled == 2)
            #expect(box.erased == 1)
        }

        @Test func shakeEffectMovesSideways() {
            let still = ShakeEffect(shakes: 0).effectValue(size: CGSize(width: 100, height: 20))
            #expect(still.m31 == 0)
            var effect = ShakeEffect(shakes: 0)
            effect.animatableData = 0.125
            #expect(effect.shakes == 0.125)
            let moved = effect.effectValue(size: CGSize(width: 100, height: 20))
            #expect(abs(moved.m31 - 9) < 0.0001)
            #expect(moved.m32 == 0)
        }

        // MARK: Networks

        @Test func networksPaneShowsSyncStateAndTheFailedNetwork() async throws {
            let gallery = try await CovM2Gallery.render(.networks, size: CGSize(width: 1200, height: 800))
            defer { gallery.close() }
            #expect(await gallery.window.waitFor { $0.hasFragment("Network problem") })
            let tree = gallery.tree
            // Table rows are not exposed offscreen; their state is checked on the model.
            let sync = gallery.app.portfolio.chainSync
            if case .failed? = sync[PreviewCatalog.kusama.id] {} else { Issue.record("Kusama should have failed") }
            if case .synced? = sync[PreviewCatalog.polkadot.id] {} else { Issue.record("Polkadot should be synced") }
            #expect(tree.hasFragment("Show testnets"))
            #expect(tree.hasFragment("networks"))
            #expect(tree.hasFragment(PreviewCatalog.kusama.name))
            // The inspector shows the failed network with Retry, its node and details.
            #expect(tree.button("Retry") != nil)
            #expect(tree.hasFragment("Node"))
            #expect(tree.hasFragment("Details"))
            #expect(tree.hasFragment("Address prefix"))
            #expect(tree.hasFragment("Explorer"))
            #expect(tree.hasFragment("Main network"))
            #expect(tree.button("Receive on \(PreviewCatalog.kusama.name)…") != nil)
            #expect(tree.button("Copy Address") != nil)
            #expect(tree.hasFragment("Automatic"))
        }

        @Test func networksPaneFiltersBySearchAndTestnets() async throws {
            let gallery = try await CovM2Gallery.render(.networks, size: CGSize(width: 1200, height: 800))
            defer { gallery.close() }
            let app = gallery.app
            #expect(await gallery.window.waitFor { $0.hasFragment("networks") })
            let mainnets = app.portfolio.chains.filter { !$0.isTestnet }.count
            #expect(gallery.tree.hasFragment("\(mainnets) networks"))
            app.settings.showTestnets = true
            #expect(await gallery.window.waitFor { $0.hasFragment("\(app.portfolio.chains.count) networks") })
            app.searchText = "zzzz-no-such-network"
            #expect(await gallery.window.waitFor { $0.hasFragment("No Networks") })
            #expect(gallery.tree.hasFragment("0 networks"))
            app.searchText = PreviewCatalog.sepolia.name
            #expect(await gallery.window.waitFor { $0.hasFragment("1 network") })

            // Selecting an EVM network shows its chain ID; clearing the selection shows the placeholder.
            app.selectedNetworkID = PreviewCatalog.sepolia.id
            #expect(await gallery.window.waitFor { $0.hasFragment("Chain ID") && $0.hasFragment("Test network") })
            app.selectedNetworkID = nil
            #expect(await gallery.window.waitFor { $0.hasFragment("No Network Selected") })
        }

        @Test func networksPaneForAWatchOnlyWalletDisablesOtherEcosystems() async throws {
            let services = PreviewWalletServices.make(scenario: PreviewScenario.standard.instant())
            let app = AppModel(services: services, settings: makeSettings())
            app.start(monitorSystem: false)
            #expect(await waitUntil { app.route == .main && app.selectedWallet != nil })
            await app.selectWallet(PreviewSampleData.watchWalletID)
            #expect(await waitUntil { app.portfolio.lastUpdated != nil })
            app.section = .networks
            app.settings.inspectorVisible = true
            app.selectedNetworkID = PreviewCatalog.ethereum.id
            let host = CovM2Host(RootView(app: app).frame(minWidth: 900, minHeight: 600), size: CGSize(width: 1200, height: 800))
            defer { host.close() }
            #expect(await host.waitFor { $0.button("Copy Address") != nil })
            let tree = host.tree
            #expect(tree.button("Copy Address")?.enabled == false)
            #expect(tree.button("Receive on \(PreviewCatalog.ethereum.name)…")?.enabled == false)
            #expect(tree.hasFragment("Chain ID"))
        }

        @Test func networkInspectorRetryRefreshes() async throws {
            let gallery = try await CovM2Gallery.render(.networks, size: CGSize(width: 1200, height: 800))
            defer { gallery.close() }
            #expect(await gallery.window.waitFor { $0.button("Retry") != nil })
            let before = gallery.app.portfolio.lastUpdated
            #expect(await gallery.window.press("Retry"))
            #expect(await waitUntil { gallery.app.portfolio.lastUpdated != before })
        }

        // MARK: Add wallet sheet

        @Test func addWalletSheetOffersEveryPath() async throws {
            let gallery = try await CovM2Gallery.render(.addWallet, size: CGSize(width: 680, height: 600))
            defer { gallery.close() }
            let tree = gallery.tree
            #expect(tree.hasFragment("Add a Wallet"))
            for path in OnboardingModel.Path.allCases {
                #expect(tree.hasFragment(path.title))
            }
            #expect(tree.button("Cancel") != nil)
        }

        @Test func addWalletSheetSeedStepValidatesTheHex() async throws {
            let gallery = try await CovM2Gallery.render(.addWallet, size: CGSize(width: 680, height: 600))
            defer { gallery.close() }
            let model = try #require(Mirror(reflecting: gallery.host).descendant("addWalletModel") as? OnboardingModel)
            #expect(await gallery.window.press("Raw Seed"))
            #expect(await waitUntil { model.step == .importSeed })
            #expect(await gallery.window.waitFor { $0.hasFragment("Import a Raw Seed") })
            var tree = gallery.tree
            let seedAccounts = tree.elements(role: .radioButton).map(\.label)
            #expect(seedAccounts == [Ecosystem.substrate, .evm, .solana].map(\.displayName))
            #expect(tree.elements.contains { $0.label == "Show seed" })
            #expect(tree.button("Continue")?.enabled == false)
            #expect(tree.hasFragment("Stop any screen sharing or recording"))

            model.seedHex = "0x1234"
            #expect(await gallery.window.waitFor { $0.hasFragment("Enter exactly 64 hexadecimal characters") })
            model.seedHex = "0x" + String(repeating: "ab", count: 32)
            #expect(await gallery.window.waitFor { $0.button("Continue")?.enabled == true })
            tree = gallery.tree
            #expect(!tree.hasFragment("Enter exactly 64 hexadecimal characters"))

            // Ethereum: the field is a private key and the derivation form goes away.
            model.seedEcosystem = .evm
            #expect(await gallery.window.waitFor { $0.elements.contains { $0.label == "Show private key" } })

            #expect(await gallery.window.press("Continue"))
            #expect(await waitUntil { model.step == .confirm })
            // After a step with secure fields, reading the new step's tree can overflow
            // SwiftUI's accessibility resolution (see the lane report), so the Confirm
            // step is rendered and checked on the model only.
            await gallery.window.settle()
            #expect(model.canFinish)
            #expect(model.addressPreview?.evm != nil)
        }

        @Test func addWalletSheetWatchOnlyStep() async throws {
            let gallery = try await CovM2Gallery.render(.addWallet, size: CGSize(width: 680, height: 600))
            defer { gallery.close() }
            let model = try #require(Mirror(reflecting: gallery.host).descendant("addWalletModel") as? OnboardingModel)
            #expect(await gallery.window.press("Watch-Only Address"))
            #expect(await waitUntil { model.step == .watchOnly })
            #expect(await gallery.window.waitFor { $0.hasFragment("Watch an Address") })
            let tree = gallery.tree
            #expect(tree.elements.contains { $0.label == "Polkadot-ecosystem address" })
            #expect(tree.elements.contains { $0.label == "Ethereum address" })
            #expect(tree.elements.contains { $0.label == "Solana address" })
            #expect(tree.hasFragment("Enter at least one address."))
            #expect(tree.button("Continue")?.enabled == false)

            model.watchEVMAddress = PreviewSampleData.sampleRecipientEVM
            #expect(await gallery.window.waitFor { $0.button("Continue")?.enabled == true })
            #expect(await gallery.window.press("Continue"))
            #expect(await waitUntil { model.step == .confirm })
            await gallery.window.settle()
            #expect(model.canFinish)
            model.back()
            #expect(model.step == .watchOnly)
            #expect(!model.hasPendingSource, "going back drops the confirmed source")
        }

        @Test func addWalletSheetBadWatchAddressShowsTheError() async throws {
            let gallery = try await CovM2Gallery.render(.addWallet, size: CGSize(width: 680, height: 600))
            defer { gallery.close() }
            let model = try #require(Mirror(reflecting: gallery.host).descendant("addWalletModel") as? OnboardingModel)
            await model.choose(.watchOnly)
            model.watchSubstrateAddress = "not-an-address"
            await model.continueImport()
            let error = try #require(model.errorMessage)
            #expect(model.step == .watchOnly)
            #expect(await gallery.window.waitFor { $0.hasFragment(error) })
        }
    }
}
