import AppKit
import Foundation
import SwiftUI
import Testing
import WalletCore
@testable import WalletPreviewSupport
@testable import WalletUI

/// Two spellings of one password that look the same on paper.
enum Fix101UIPaperPaths {
    /// `docs/substrate-password-vectors.json`, vector
    /// "default24-unicode-decomposed-input": a + ◌̈ and o + ◌̈ with
    /// full-width letters. It is neither the NFC nor the NFKD spelling,
    /// so its as-typed account is in no candidate of the composed one.
    static let decomposed = "//polkadot///pa\u{308}sswo\u{308}rd \u{FF26}\u{FF37}"
    /// The same password as a Mac keyboard types it (ä and ö precomposed).
    static let composed = "//polkadot///p\u{E4}ssw\u{F6}rd \u{FF26}\u{FF37}"

    /// Settings a written copy does restore.
    static let recordable: [DerivationOptions] = [
        // As typed, but already the spelling a keyboard produces: the NFC candidate opens it.
        DerivationOptions(substrateDerivationPath: composed, substratePasswordRule: .asTyped),
        // Read by a normalising rule: every spelling gives the same bytes.
        DerivationOptions(substrateDerivationPath: decomposed, substratePasswordRule: .nfc),
        DerivationOptions(substrateDerivationPath: decomposed),
        DerivationOptions(substrateDerivationPath: "//polkadot///preview-only", evmDerivationPath: "m/44'/60'/0'/0/1")
    ]
}

/// Codex review 1, finding 2: the backup sheet told every wallet with
/// derivation settings to write them down. A `///password` kept as typed can
/// hold text that looks the same on paper in more than one encoding, and
/// only one of them opens the account.
extension Fix101UI {
    @MainActor
    @Suite struct PaperBackupTests {
        private let password = PreviewWalletServices.samplePassword

        private static func hex(_ text: String) -> String {
            text.utf8.map { String(format: "%02x", $0) }.joined()
        }

        @Test func theTwoSpellingsAreThePublishedVectors() {
            #expect(Self.hex(Fix101UIPaperPaths.decomposed) == "2f2f706f6c6b61646f742f2f2f7061cc887373776fcc88726420efbca6efbcb7")
            #expect(Self.hex(Fix101UIPaperPaths.composed) == "2f2f706f6c6b61646f742f2f2f70c3a4737377c3b6726420efbca6efbcb7")
            #expect(Fix101UIPaperPaths.decomposed == Fix101UIPaperPaths.composed, "they read as the same text")
        }

        @Test func paperRestoresOnlyWhatRetypingReproduces() {
            let asTypedDecomposed = DerivationOptions(substrateDerivationPath: Fix101UIPaperPaths.decomposed, substratePasswordRule: .asTyped)
            #expect(!PaperBackup.restoresPolkadotAccount(asTypedDecomposed), "neither the NFC nor the NFKD candidate of the retyped password has these bytes")
            for options in Fix101UIPaperPaths.recordable {
                #expect(PaperBackup.restoresPolkadotAccount(options))
            }
            #expect(PaperBackup.restoresPolkadotAccount(.standard))
            // As typed, and already the NFKD spelling: the first candidate opens it.
            let nfkdSpelling = DerivationOptions(substrateDerivationPath: "//polkadot///pa\u{308}sswo\u{308}rd FW", substratePasswordRule: .asTyped)
            #expect(PaperBackup.restoresPolkadotAccount(nfkdSpelling))

            // Junctions are used as typed under every rule, and no candidate covers another spelling.
            #expect(!PaperBackup.restoresPolkadotAccount(DerivationOptions(substrateDerivationPath: "//cafe\u{301}")))
            #expect(!PaperBackup.restoresPolkadotAccount(DerivationOptions(substrateDerivationPath: "//cafe\u{301}///secret", substratePasswordRule: .nfc)))
            #expect(PaperBackup.restoresPolkadotAccount(DerivationOptions(substrateDerivationPath: "//caf\u{E9}///secret")))
            // The Ethereum password is a BIP-39 passphrase: always normalised.
            #expect(PaperBackup.restoresPolkadotAccount(DerivationOptions(evmDerivationPath: "m/44'/60'/0'/0/1///pa\u{308}ss")))
        }

        @Test func aJunctionPaperCannotRecordGetsTheSameWarning() async {
            let options = DerivationOptions(substrateDerivationPath: "//cafe\u{301}")
            let exports = CovM2Flag(false)
            let host = CovM2Host(
                DerivationDetailsView(options: options, isRevealed: false, exportAccount: { exports.value = true }),
                size: CGSize(width: 520, height: 260)
            )
            defer { host.close() }
            #expect(await host.waitFor { $0.hasFragment(DerivationDetailsView.paperWarning) })
            #expect(!host.tree.hasFragment(DerivationDetailsView.writeDownAdvice))
            #expect(host.tree.elements.contains { $0.label == "Polkadot derivation path" && $0.value == "Hidden" }, "the path itself stays hidden until the phrase is revealed")
            #expect(await host.press("Export JSON Backup…"))
            #expect(exports.value)

            // Without an export action (a preview, a snapshot) the warning stands alone.
            let plain = CovM2Host(DerivationDetailsView(options: options, isRevealed: false), size: CGSize(width: 520, height: 260))
            defer { plain.close() }
            #expect(await plain.waitFor { $0.hasFragment(DerivationDetailsView.paperWarning) })
            #expect(plain.tree.button("Export JSON Backup…") == nil)
        }

        /// The backup sheet of the main wallet after approval, with the
        /// given options reported for it.
        private func backupSheet(_ options: DerivationOptions) async throws -> (CovM2Host, WalletsSettingsModel, Wallet) {
            let (services, wallets, _) = Fix101UIServices.make()
            let model = WalletsSettingsModel(services: services) {}
            await model.load()
            let main = try #require(model.wallets.first { $0.id == PreviewSampleData.mainWalletID })
            wallets.setBackupOptions(options, for: main.id)
            model.begin(.revealPhrase(main))
            await model.approve(with: .password(password))
            #expect(ExactText.same(model.revealedDerivation?.substrateDerivationPath ?? "", options.substrateDerivationPath))
            let sheet = CovM2Host(WalletSecretSheet(model: model) {}, size: CGSize(width: 560, height: 700))
            #expect(await sheet.waitFor { $0.elements.contains { $0.label == "Polkadot derivation path" } })
            return (sheet, model, main)
        }

        @Test func aPasswordPaperCannotRecordIsSentToTheEncryptedBackup() async throws {
            let options = DerivationOptions(substrateDerivationPath: Fix101UIPaperPaths.decomposed, substratePasswordRule: .asTyped)
            let (sheet, model, main) = try await backupSheet(options)
            defer { sheet.close() }

            let tree = sheet.tree
            #expect(!tree.hasFragment("Write them down with the words"), "paper is not presented as enough")
            #expect(tree.hasFragment("may not restore"), "the sheet says so plainly")
            #expect(tree.elements.filter { $0.contains("may not restore") || $0.contains("Write them down") }.count == 1, "one warning")

            #expect(await sheet.press("Export JSON Backup…"), "and offers the encrypted account backup")
            #expect(model.secretAction == .exportJSON(main))
            #expect(model.exportEcosystem == .substrate, "of the Polkadot account")
            #expect(model.revealedBackup == nil, "the phrase leaves the screen with the step")
            #expect(await sheet.waitFor { $0.hasFragment("Export “Main Wallet” as JSON") })
        }

        @Test(arguments: Fix101UIPaperPaths.recordable)
        func settingsPaperCanRecordAreStillWrittenDown(_ options: DerivationOptions) async throws {
            let (sheet, _, _) = try await backupSheet(options)
            defer { sheet.close() }
            let tree = sheet.tree
            #expect(tree.hasFragment("Write them down with the words"))
            #expect(!tree.hasFragment("may not restore"))
            #expect(tree.button("Export JSON Backup…") == nil)
        }
    }
}
