import AppKit
import Foundation
import SwiftUI
import Testing
import WalletCore
@testable import WalletPreviewSupport
@testable import WalletUI

/// Return in a field does what the default button does: unlock, approve,
/// move to the next password field and submit, change the password, add a
/// node, name the wallet, continue an import and review a transfer.
extension CovM2 {
    @MainActor
    @Suite struct CovM2ReturnKeyTests {
        /// Presses Return in the field with this placeholder, as typing does:
        /// the field takes keyboard focus and its editor inserts a newline.
        private func pressReturn(in host: CovM2Host, placeholder: String) -> Bool {
            guard let field = covM2TextField(in: host.hosting, placeholder: placeholder),
                  host.window.makeFirstResponder(field),
                  let editor = field.currentEditor() else { return false }
            editor.doCommand(by: #selector(NSResponder.insertNewline(_:)))
            host.spin()
            return true
        }

        @Test func returnInThePasswordUnlocks() async throws {
            let services = PreviewWalletServices.make(scenario: PreviewScenario(vault: .locked, biometrics: .available).instant())
            let model = LockModel(vault: services.vault)
            let host = CovM2Host(LockView(model: model), size: CGSize(width: 900, height: 640))
            defer { host.close() }
            await host.settle()

            model.password = "not-the-password"
            #expect(pressReturn(in: host, placeholder: "App password"))
            #expect(await waitUntil { model.failedAttempts == 1 && !model.isWorking })
            #expect(await services.vault.state() == .locked)

            model.password = PreviewWalletServices.samplePassword
            #expect(pressReturn(in: host, placeholder: "App password"))
            #expect(await waitUntil { !model.isWorking && model.password.isEmpty && model.failedAttempts == 1 && model.errorMessage == nil })
            #expect(await services.vault.state() == .unlocked)
        }

        @Test func returnInTheApprovalFieldShowsThePhraseOnlyWithAPassword() async throws {
            let services = PreviewWalletServices.make(scenario: PreviewScenario.standard.instant())
            let model = WalletsSettingsModel(services: services) {}
            await model.load()
            let wallet = try #require(model.wallets.first { $0.id == PreviewSampleData.savingsWalletID })
            model.begin(.revealPhrase(wallet))
            let sheet = CovM2Host(WalletSecretSheet(model: model) {}, size: CGSize(width: 560, height: 420))
            defer { sheet.close() }
            await sheet.settle()

            #expect(pressReturn(in: sheet, placeholder: "App password"))
            await sheet.settle()
            #expect(model.revealedPhrase.isEmpty, "nothing typed, nothing submitted")
            #expect(model.approvalError == nil)

            model.approvalPassword = PreviewWalletServices.samplePassword
            #expect(pressReturn(in: sheet, placeholder: "App password"))
            #expect(await waitUntil { !model.revealedPhrase.isEmpty })
        }

        @Test func returnMovesToTheConfirmationThenSetsThePassword() async throws {
            let services = PreviewWalletServices.make(scenario: PreviewScenario.firstRun.instant())
            let model = OnboardingModel(mode: .firstRun, services: services, existingWalletCount: 0) { _ in }
            await model.choose(.create)
            try #require(model.step == .password)
            let host = CovM2Host(OnboardingStepView(model: model, compact: true), size: CGSize(width: 680, height: 640))
            defer { host.close() }
            await host.settle()
            model.password = PreviewWalletServices.samplePassword

            #expect(pressReturn(in: host, placeholder: "At least 8 characters"))
            let confirmation = try #require(covM2TextField(in: host.hosting, placeholder: "Type it again"))
            #expect(await waitUntil { (host.window.firstResponder as? NSText)?.delegate === confirmation }, "focus moves to the confirmation")
            #expect(model.step == .password, "Return in the first field does not submit")

            model.passwordConfirmation = PreviewWalletServices.samplePassword
            #expect(pressReturn(in: host, placeholder: "Type it again"))
            #expect(await waitUntil { model.step == .biometrics })
        }

        @Test func returnInTheNewPasswordConfirmationChangesIt() async throws {
            let services = PreviewWalletServices.make(scenario: PreviewScenario.standard.instant())
            let app = AppModel(services: services, settings: makeSettings())
            app.start(monitorSystem: false)
            try #require(await waitUntil { app.route == .main })
            let model = app.securitySettings
            let host = CovM2Host(SecuritySettingsTab(app: app), size: CGSize(width: 640, height: 700))
            defer { host.close() }
            await host.settle()
            model.currentPassword = PreviewWalletServices.samplePassword
            model.newPassword = "Another-Strong-Pass-42"
            model.newPasswordConfirmation = "Another-Strong-Pass-42"
            #expect(pressReturn(in: host, placeholder: "Type it again"))
            #expect(await waitUntil { model.passwordChanged })
            try await services.vault.verify(.password("Another-Strong-Pass-42"))
        }

        @Test func returnInTheNodeAddressAddsTheNode() async throws {
            let service = CovM2NodeService(nodes: [ChainNode(name: "Node A", url: URL(string: "wss://a.example.org")!, isCustom: false)])
            let model = NodesModel(nodeService: service)
            await model.load(PreviewCatalog.polkadot)
            model.beginAdd()
            model.newNodeURL = "wss://typed.example.org"
            let host = CovM2Host(NodesEditorView(model: model), size: CGSize(width: 360, height: 520))
            defer { host.close() }
            await host.settle()
            #expect(pressReturn(in: host, placeholder: NodesModel.example(for: PreviewCatalog.polkadot)))
            #expect(await waitUntil { model.nodes.contains { $0.url.absoluteString == "wss://typed.example.org" } })
            #expect(!model.isAddingNode, "the form closes")
        }

        @Test func returnInTheWalletNameAddsTheWallet() async throws {
            let services = PreviewWalletServices.make(scenario: PreviewScenario.standard.instant())
            final class Box { var wallet: Wallet? }
            let box = Box()
            let model = OnboardingModel(mode: .addWallet, services: services, existingWalletCount: 3) { box.wallet = $0 }
            await model.choose(.watchOnly)
            model.watchEVMAddress = PreviewSampleData.sampleRecipientEVM
            await model.continueImport()
            try #require(model.step == .confirm)
            model.walletName = "Watched by Return"
            // The Confirm step is only driven here, never read: see the lane notes.
            let host = CovM2Host(OnboardingStepView(model: model, compact: true), size: CGSize(width: 680, height: 600))
            defer { host.close() }
            await host.settle()
            #expect(pressReturn(in: host, placeholder: "My Wallet"))
            #expect(await waitUntil { box.wallet != nil })
            #expect(box.wallet?.name == "Watched by Return")
        }

        @Test func returnInTheBackupPasswordContinuesTheImport() async throws {
            let (services, wallets, _) = CovM2Services.make(.standard)
            let model = OnboardingModel(mode: .addWallet, services: services, existingWalletCount: 3) { _ in }
            await model.choose(.importJSON)
            model.setJSON(data: Data("{}".utf8), fileName: "empty.json")
            model.jsonPassword = "secret-of-the-file"
            wallets.fail("preview", with: "The backup password is not right.")
            let host = CovM2Host(OnboardingStepView(model: model, compact: true), size: CGSize(width: 680, height: 600))
            defer { host.close() }
            await host.settle()
            #expect(pressReturn(in: host, placeholder: "The password of the backup file"))
            #expect(await waitUntil { model.errorMessage == "The backup password is not right." && !model.isWorking })
            #expect(model.step == .importJSON)
        }

        @Test func returnInTheAmountReviewsTheTransfer() async throws {
            let fixture = try await Fixture.make()
            let model = fixture.sendModel()
            let host = CovM2Host(SendSheet(model: model) {}, size: CGSize(width: 540, height: 640))
            defer { host.close() }
            await host.settle()
            model.recipientText = PreviewSampleData.sampleRecipientPolkadot
            model.amountText = "2"
            #expect(pressReturn(in: host, placeholder: "0"))
            #expect(await waitUntil { model.stage == .review })
            #expect(await host.waitFor { $0.hasFragment("Review Transfer") })
        }
    }
}

/// The editable text field (secure or plain) with this placeholder.
@MainActor
func covM2TextField(in view: NSView, placeholder: String) -> NSTextField? {
    if let field = view as? NSTextField, field.isEditable,
       field.placeholderString == placeholder || field.placeholderAttributedString?.string == placeholder {
        return field
    }
    for subview in view.subviews {
        if let field = covM2TextField(in: subview, placeholder: placeholder) { return field }
    }
    return nil
}
