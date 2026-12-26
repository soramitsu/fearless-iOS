import AppKit
import Foundation
import SwiftUI
import Testing
import WalletCore
@testable import WalletPreviewSupport
@testable import WalletUI

/// Settings ▸ Wallets secrets: saving an exported JSON backup and the file
/// name it is offered under, choosing the account to export, and approving
/// a reveal or an export with Touch ID.
extension CovM2 {
    @MainActor
    @Suite struct CovM2WalletsExportTests {
        private static let filePassword = "File-Password-2026"

        /// Settings ▸ Wallets of an unlocked app, its wallets loaded.
        private func walletsModel(_ scenario: PreviewScenario = .standard) async throws -> (WalletsSettingsModel, WalletServices) {
            let services = PreviewWalletServices.make(scenario: scenario.instant())
            let app = AppModel(services: services, settings: makeSettings())
            app.start(monitorSystem: false)
            try #require(await waitUntil { app.route == .main })
            let model = app.walletsSettings
            await model.load()
            return (model, services)
        }

        private func exportedModel(ecosystem: Ecosystem) async throws -> WalletsSettingsModel {
            let (model, _) = try await walletsModel()
            let wallet = try #require(model.wallets.first { $0.id == PreviewSampleData.mainWalletID })
            model.begin(.exportJSON(wallet))
            model.exportEcosystem = ecosystem
            model.exportPassword = Self.filePassword
            model.exportPasswordConfirmation = Self.filePassword
            model.approvalPassword = PreviewWalletServices.samplePassword
            await model.approve(with: .password(model.approvalPassword))
            #expect(model.exportedJSON != nil)
            return model
        }

        /// The `address` field of an exported keystore.
        private func exportedAddress(_ data: Data?) throws -> String {
            let json = try #require(data)
            let object = try #require(try JSONSerialization.jsonObject(with: json) as? [String: Any])
            return try #require(object["address"] as? String)
        }

        private final class CovM2Closes {
            var count = 0
        }

        // MARK: Saving

        @Test func theFileNameIsSafeAndNamesTheAccount() async throws {
            let substrate = try await exportedModel(ecosystem: .substrate)
            #expect(substrate.exportFileName == "fearless-main-wallet-\(Ecosystem.substrate.rawValue).json")
            let evm = try await exportedModel(ecosystem: .evm)
            #expect(evm.exportFileName == "fearless-main-wallet-\(Ecosystem.evm.rawValue).json")
            evm.finishSecretAction()
            #expect(evm.exportFileName == "fearless-wallet-\(Ecosystem.evm.rawValue).json", "no wallet, a generic name")
        }

        @Test func savingWritesTheBackupAndClosesTheSheet() async throws {
            let model = try await exportedModel(ecosystem: .substrate)
            let exported = try #require(model.exportedJSON)
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("covm2-export-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: folder) }
            let file = folder.appendingPathComponent(model.exportFileName)
            model.writeExport(to: file)
            let written = try Data(contentsOf: file)
            #expect(written == exported)
            #expect(model.secretAction == nil, "a saved backup closes the sheet")
            #expect(model.exportedJSON == nil, "the backup is not kept in memory after saving")

            // Nothing is left to save a second time.
            let again = folder.appendingPathComponent("again.json")
            model.writeExport(to: again)
            #expect(!FileManager.default.fileExists(atPath: again.path))
        }

        @Test func aFolderThatCannotBeWrittenReportsIt() async throws {
            let model = try await exportedModel(ecosystem: .substrate)
            let missing = FileManager.default.temporaryDirectory
                .appendingPathComponent("covm2-missing-\(UUID().uuidString)", isDirectory: true)
                .appendingPathComponent("backup.json")
            model.writeExport(to: missing)
            #expect(model.approvalError == "The file could not be saved.")
            #expect(model.exportedJSON != nil, "the backup stays ready for another try")
            #expect(model.secretAction != nil)

            // Shown in the sheet beside Save As.
            let sheet = CovM2Host(WalletSecretSheet(model: model) {}, size: CGSize(width: 560, height: 360))
            defer { sheet.close() }
            #expect(await sheet.waitFor { $0.hasFragment("The file could not be saved.") })
            #expect(sheet.tree.hasFragment("The backup is ready. Choose where to save it."))
            #expect(sheet.tree.button("Save As…") != nil)
        }

        @Test func cancelClosesTheSheetBeforeAndAfterTheExport() async throws {
            let (model, _) = try await walletsModel()
            let wallet = try #require(model.wallets.first { $0.id == PreviewSampleData.mainWalletID })
            model.begin(.exportJSON(wallet))
            let closes = CovM2Closes()
            let sheet = CovM2Host(WalletSecretSheet(model: model) { closes.count += 1 }, size: CGSize(width: 560, height: 560))
            defer { sheet.close() }
            #expect(await sheet.press("Cancel"))
            #expect(closes.count == 1)

            model.exportPassword = Self.filePassword
            model.exportPasswordConfirmation = Self.filePassword
            model.approvalPassword = PreviewWalletServices.samplePassword
            #expect(await sheet.press("Export"))
            #expect(await waitUntil { model.exportedJSON != nil })
            #expect(await sheet.waitFor { $0.button("Save As…") != nil })
            #expect(await sheet.press("Cancel"))
            #expect(closes.count == 2)
        }

        // MARK: The account to export

        @Test func theSegmentChoosesTheAccountThatIsExported() async throws {
            let (model, _) = try await walletsModel()
            let wallet = try #require(model.wallets.first { $0.id == PreviewSampleData.mainWalletID })
            model.begin(.exportJSON(wallet))
            #expect(model.exportEcosystem == .substrate, "a wallet with a Polkadot account starts there")
            let sheet = CovM2Host(WalletSecretSheet(model: model) {}, size: CGSize(width: 560, height: 560))
            defer { sheet.close() }
            #expect(await sheet.waitFor { $0.elements(role: .radioButton).count == 2 })
            let segments = sheet.tree.elements(role: .radioButton)
            #expect(segments.map(\.label) == wallet.accounts.filter { $0.ecosystem != .solana }.map(\.ecosystem.displayName))

            let evm = try #require(segments.first { $0.label == Ecosystem.evm.displayName })
            #expect(evm.press())
            #expect(await waitUntil { model.exportEcosystem == .evm })

            model.exportPassword = Self.filePassword
            model.exportPasswordConfirmation = Self.filePassword
            model.approvalPassword = PreviewWalletServices.samplePassword
            #expect(await sheet.press("Export"))
            #expect(await waitUntil { model.exportedJSON != nil })
            #expect(try exportedAddress(model.exportedJSON).hasPrefix("0x"), "the Ethereum account was exported")
            #expect(model.exportFileName.hasSuffix("-evm.json"))
        }

        @Test func aWalletWithOneAccountExportsItWithoutAChoice() async throws {
            let (model, services) = try await walletsModel()
            let seed = String(repeating: "ab", count: 32)
            let added = try await services.wallets.addWallet(name: "Seed EVM", source: .seed(hex: seed, ecosystem: .evm, options: .standard))
            await model.load()
            let wallet = try #require(model.wallets.first { $0.id == added.id })
            model.begin(.exportJSON(wallet))
            #expect(model.exportEcosystem == .evm, "the only account is the Ethereum one")
            let sheet = CovM2Host(WalletSecretSheet(model: model) {}, size: CGSize(width: 560, height: 520))
            defer { sheet.close() }
            #expect(await sheet.waitFor { $0.hasFragment("Export “Seed EVM” as JSON") })
            #expect(sheet.tree.elements(role: .radioButton).isEmpty)
            #expect(!sheet.tree.elements.contains { $0.label == "Account to export" })
            #expect(sheet.tree.elements.contains { $0.label == "Backup file password" })
        }

        // MARK: Touch ID

        @Test func touchIDRevealsThePhraseWithoutThePassword() async throws {
            let (model, _) = try await walletsModel(PreviewScenario(biometrics: .enabled))
            #expect(model.canUseBiometrics)
            let wallet = try #require(model.wallets.first { $0.id == PreviewSampleData.savingsWalletID })
            model.begin(.revealPhrase(wallet))
            let closes = CovM2Closes()
            let sheet = CovM2Host(WalletSecretSheet(model: model) { closes.count += 1 }, size: CGSize(width: 560, height: 560))
            defer { sheet.close() }
            #expect(await sheet.waitFor { $0.button("Touch ID")?.enabled == true })
            #expect(sheet.tree.button("Show Phrase")?.enabled == false, "no password typed")

            #expect(await sheet.press("Touch ID"))
            #expect(await waitUntil { !model.revealedPhrase.isEmpty })
            #expect(model.approvalError == nil)
            // The words arrive hidden; the savings wallet is not backed up yet.
            #expect(await sheet.waitFor { $0.button("Reveal Phrase") != nil && $0.button("Check My Backup…") != nil })
            #expect(sheet.tree.hasFragment("Write these words on paper, in order."))
            #expect(await sheet.press("Done"))
            #expect(closes.count == 1)
        }

        @Test func touchIDExportWaitsForASoundFilePassword() async throws {
            let (model, _) = try await walletsModel(PreviewScenario(biometrics: .enabled))
            let wallet = try #require(model.wallets.first { $0.id == PreviewSampleData.mainWalletID })
            model.begin(.exportJSON(wallet))
            let sheet = CovM2Host(WalletSecretSheet(model: model) {}, size: CGSize(width: 560, height: 600))
            defer { sheet.close() }
            #expect(await sheet.waitFor { $0.button("Touch ID") != nil })
            #expect(sheet.tree.button("Touch ID")?.enabled == false, "the file password comes first")

            model.exportPassword = Self.filePassword
            model.exportPasswordConfirmation = Self.filePassword
            #expect(await sheet.waitFor { $0.button("Touch ID")?.enabled == true })
            #expect(await sheet.press("Touch ID"))
            #expect(await waitUntil { model.exportedJSON != nil })
            #expect(try exportedAddress(model.exportedJSON).hasPrefix("0x") == false, "the Polkadot account was exported")
            #expect(await sheet.waitFor { $0.hasFragment("The backup is ready. Choose where to save it.") })
        }

        // MARK: Onboarding

        @Test func hidingTheNewPhraseCoversItAgain() async throws {
            let services = PreviewWalletServices.make(scenario: PreviewScenario.standard.instant())
            let model = OnboardingModel(mode: .addWallet, services: services, existingWalletCount: 3) { _ in }
            await model.choose(.create)
            model.isPhraseRevealed = true
            model.hidePhrase()
            #expect(!model.isPhraseRevealed)
            #expect(!model.phrase.isEmpty, "hiding keeps the phrase")
        }
    }
}
