import AppKit
import Foundation
import SwiftUI
import Testing
import WalletCore
@testable import WalletPreviewSupport
@testable import WalletUI

/// The 1.0.1 round-2 fix-lane UI suites are nested here, so they run one at
/// a time: several hold a service call open or render a window on the main actor.
@MainActor
@Suite(.serialized) struct Fix102UI {}

/// What the engine derives a Polkadot account from when it reads `path`
/// under a password rule (`WalletKeys.SubstrateReading`, FearlessMacEngine
/// `WalletKeys.swift:269`): the `.nfc` rule reads the whole path as NFC
/// first, the other two read it as typed; junction text becomes chain codes
/// byte for byte; the `///password` salts the seed as the rule reads it.
struct Fix102UIReading: Equatable {
    let junctions: [UInt8]
    let salt: [UInt8]

    init(_ path: String, rule: SubstratePasswordRule) {
        let read = rule == .nfc ? path.precomposedStringWithCanonicalMapping : path
        let split = read.range(of: "///")
        junctions = Array(read[..<(split?.lowerBound ?? read.endIndex)].utf8)
        let password = split.map { String(read[$0.upperBound...]) } ?? ""
        switch rule {
        case .nfkd: salt = Array(password.decomposedStringWithCompatibilityMapping.utf8)
        case .nfc: salt = Array(password.precomposedStringWithCanonicalMapping.utf8)
        case .asTyped: salt = Array(password.utf8)
        }
    }

    /// Whether importing the words with the path typed as `retyped` can give
    /// the wallet's Polkadot account. The import derives the retyped text
    /// under every rule that reads it differently and lets the user pick, so
    /// any rule will do.
    static func restores(_ stored: DerivationOptions, from retyped: String) -> Bool {
        let wallet = Fix102UIReading(stored.substrateDerivationPath, rule: stored.substratePasswordRule)
        return SubstratePasswordRule.allCases.contains { Fix102UIReading(retyped, rule: $0) == wallet }
    }
}

/// A wallet's stored Polkadot path and what someone restoring it from paper
/// is likely to type: the written characters in the spelling a keyboard
/// produces (precomposed or decomposed accents), without what paper cannot
/// show (a zero-width space), with a plain space for a space-like character.
struct Fix102UIPaperCase: CustomTestStringConvertible, Sendable {
    let name: String
    let stored: DerivationOptions
    let retypings: [String]

    var testDescription: String { name }

    /// Codex review 2, finding 1: `//café///é` read by `.nfkd`, restored
    /// from a decomposed retyping. The round-1 check called this recordable.
    static let cafeNFKD = Fix102UIPaperCase(
        name: "//café///é under NFKD",
        stored: DerivationOptions(substrateDerivationPath: "//caf\u{E9}///\u{E9}"),
        retypings: ["//caf\u{E9}///\u{E9}", "//cafe\u{301}///e\u{301}"]
    )
    /// A zero-width space in the password: on paper it is not there at all.
    static let zeroWidthPassword = Fix102UIPaperCase(
        name: "zero-width space in the password",
        stored: DerivationOptions(substrateDerivationPath: "//polkadot///pass\u{200B}word"),
        retypings: ["//polkadot///password"]
    )
    /// The same in a junction, which every rule uses as typed.
    static let zeroWidthJunction = Fix102UIPaperCase(
        name: "zero-width space in a junction",
        stored: DerivationOptions(substrateDerivationPath: "//polka\u{200B}dot"),
        retypings: ["//polkadot"]
    )
    /// A no-break space kept as typed: on paper it is a space.
    static let noBreakSpace = Fix102UIPaperCase(
        name: "no-break space in an as-typed password",
        stored: DerivationOptions(substrateDerivationPath: "//polkadot///my\u{A0}pass", substratePasswordRule: .asTyped),
        retypings: ["//polkadot///my pass"]
    )
    /// A decomposed junction (refused in round 1 already).
    static let decomposedJunction = Fix102UIPaperCase(
        name: "decomposed junction under NFKD",
        stored: DerivationOptions(substrateDerivationPath: "//cafe\u{301}///secret"),
        retypings: ["//caf\u{E9}///secret"]
    )
    /// The published vector "default24-unicode-decomposed-input", as typed
    /// (refused in round 1 already).
    static let publishedVector = Fix102UIPaperCase(
        name: "published decomposed vector, as typed",
        stored: DerivationOptions(substrateDerivationPath: Fix101UIPaperPaths.decomposed, substratePasswordRule: .asTyped),
        retypings: [Fix101UIPaperPaths.composed, "//polkadot///p\u{E4}ssw\u{F6}rd FW"]
    )

    /// Paths for which a likely retyping opens another account.
    static let unrecoverable: [Fix102UIPaperCase] = [
        cafeNFKD, zeroWidthPassword, zeroWidthJunction, noBreakSpace, decomposedJunction, publishedVector
    ]

    /// Printable ASCII paths: every spelling of them is the same bytes, and
    /// every rule reads them the same way.
    static let printableASCII: [Fix102UIPaperCase] = [
        DerivationOptions.standard,
        DerivationOptions(substrateCryptoType: .ed25519),
        DerivationOptions(substrateDerivationPath: "//polkadot"),
        DerivationOptions(substrateDerivationPath: "//polkadot///preview-only", evmDerivationPath: "m/44'/60'/0'/0/1"),
        DerivationOptions(substrateDerivationPath: "//hard/soft//1///P@ss~w0rd!#{}", substratePasswordRule: .asTyped),
        DerivationOptions(substrateDerivationPath: "//polkadot///Correct-Horse_42", substratePasswordRule: .nfc)
    ].map { options in
        let path = options.substrateDerivationPath
        return Fix102UIPaperCase(
            name: path.isEmpty ? "no path (\(options.substrateCryptoType.rawValue))" : path,
            stored: options,
            retypings: [path.precomposedStringWithCanonicalMapping, path.decomposedStringWithCanonicalMapping]
        )
    }
}

/// Codex review 2, finding 1: the round-1 check still called some paths
/// recordable on paper that a retyping cannot restore. The rule is now
/// simple and conservative: paper is enough only for a Polkadot path of
/// printable ASCII (U+0021–U+007E).
extension Fix102UI {
    @MainActor
    @Suite struct PaperBackupTests {
        private let password = PreviewWalletServices.samplePassword

        @Test(arguments: Fix102UIPaperCase.unrecoverable)
        func aPathALikelyRetypingCannotRestoreIsNotLeftToPaper(_ paper: Fix102UIPaperCase) {
            let failing = paper.retypings.filter { !Fix102UIReading.restores(paper.stored, from: $0) }
            #expect(!failing.isEmpty, "a likely retyping opens another account")
            #expect(!PaperBackup.restoresPolkadotAccount(paper.stored), "so paper is not presented as enough")
        }

        @Test func theCafePathRestoresOnlyFromTheSpellingItWasTypedIn() {
            let paper = Fix102UIPaperCase.cafeNFKD
            #expect(Fix102UIReading.restores(paper.stored, from: "//caf\u{E9}///\u{E9}"))
            // NFKD and as typed keep the decomposed junction; NFC fixes the
            // junction but salts with the precomposed password.
            #expect(!Fix102UIReading.restores(paper.stored, from: "//cafe\u{301}///e\u{301}"))
            #expect("//caf\u{E9}///\u{E9}" == "//cafe\u{301}///e\u{301}", "and the two read as the same text")
        }

        @Test(arguments: Fix102UIPaperCase.printableASCII)
        func aPrintableASCIIPathIsStillLeftToPaper(_ paper: Fix102UIPaperCase) {
            #expect(PaperBackup.restoresPolkadotAccount(paper.stored))
            for retyped in paper.retypings {
                #expect(ExactText.same(retyped, paper.stored.substrateDerivationPath), "a keyboard has one spelling for it")
                #expect(Fix102UIReading.restores(paper.stored, from: retyped))
            }
        }

        @Test func everyPrintableASCIICharacterReadsTheSameUnderEveryRule() {
            for value in UInt32(0x21)...0x7E {
                let path = "//a///" + String(Character(Unicode.Scalar(value)!))
                let readings = SubstratePasswordRule.allCases.map { Fix102UIReading(path, rule: $0) }
                #expect(Set(readings.map(\.salt)).count == 1 && Set(readings.map(\.junctions)).count == 1, "U+\(String(value, radix: 16))")
                #expect(PaperBackup.restoresPolkadotAccount(DerivationOptions(substrateDerivationPath: path)))
            }
        }

        @Test func everythingElseIsRefusedEvenWhereRetypingMightWork() {
            let refused: [String] = [
                "//polkadot///my pass", // a space: paper does not show how many, or a trailing one
                "//polkadot///pass\tword", "//polkadot///pass\u{7F}", "//polkadot///pass\u{0}", // controls
                "//polkadot///p\u{E4}ss", "//polkadot///pa\u{308}ss", // accents, either spelling
                "//polkadot///\u{FF26}\u{FF37}", "//polkadot///密码", "//polkadot///€", // beyond ASCII
                "//polkadot///pass\u{200D}", "//polkadot///\u{FEFF}pass", "//polkadot///pass\u{2060}", // invisible
                "//polkadot///pass\u{A0}", "//polkadot///pass\u{2009}", // other spaces
                "//polka dot", "//caf\u{E9}" // junctions too
            ]
            for path in refused {
                for rule in SubstratePasswordRule.allCases {
                    let options = DerivationOptions(substrateDerivationPath: path, substratePasswordRule: rule)
                    #expect(!PaperBackup.restoresPolkadotAccount(options), "\(path.unicodeScalars.map { String($0.value, radix: 16) }) \(rule)")
                }
            }
            // An accent read by `.nfc` would survive a retyping, and is refused all the same: the rule is simple.
            let nfc = DerivationOptions(substrateDerivationPath: "//polkadot///p\u{E4}ss", substratePasswordRule: .nfc)
            #expect(Fix102UIReading.restores(nfc, from: "//polkadot///pa\u{308}ss"))
            #expect(!PaperBackup.restoresPolkadotAccount(nfc))
            // The Ethereum path is checked on its own (`restoresEthereumAccount`).
            #expect(PaperBackup.restoresPolkadotAccount(DerivationOptions(substrateDerivationPath: "//polkadot", evmDerivationPath: "m/44'/60'/0'/0/1///p\u{E4}ss")))
        }

        /// The Ethereum `///password` is a BIP-39 passphrase, read as NFKD:
        /// the two spellings of an accent fold, but a zero-width character
        /// stays, so a retyping without it opens another account (the engine's
        /// `Fix102EngineRetypingTests` derives it). The same printable-ASCII
        /// rule applies, accents included, to keep it simple.
        @Test func anEthereumPathIsCheckedTheSameWay() {
            let zeroWidth = "m/44'/60'/0'/0/0///pass\u{200B}word"
            #expect(zeroWidth.decomposedStringWithCompatibilityMapping.unicodeScalars.contains("\u{200B}"), "NFKD keeps it")
            #expect(!PaperBackup.restoresEthereumAccount(DerivationOptions(evmDerivationPath: zeroWidth)))
            for refused in ["m/44'/60'/0'/0/0///p\u{E4}ss", "m/44'/60'/0'/0/0///my pass", "m/44'/60'/0'/0/0///\u{FF26}W"] {
                #expect(!PaperBackup.restoresEthereumAccount(DerivationOptions(evmDerivationPath: refused)), "\(refused)")
            }
            for kept in [DerivationOptions.defaultEVMPath, "m/44'/60'/0'/0/1", "m/44'/60'/0'/0/1///P@ss~w0rd!", "m"] {
                #expect(PaperBackup.restoresEthereumAccount(DerivationOptions(evmDerivationPath: kept)), "\(kept)")
            }

            #expect(PaperBackup.accountsAtRisk(.standard).isEmpty)
            #expect(PaperBackup.accountsAtRisk(DerivationOptions(substrateDerivationPath: "//caf\u{E9}")) == [.substrate])
            #expect(PaperBackup.accountsAtRisk(DerivationOptions(substrateDerivationPath: "//polkadot", evmDerivationPath: zeroWidth)) == [.evm])
            #expect(PaperBackup.accountsAtRisk(DerivationOptions(substrateDerivationPath: "//caf\u{E9}", evmDerivationPath: zeroWidth)) == [.substrate, .evm])
        }

        /// The backup sheet of the main wallet after approval, with `options`
        /// reported for it.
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

        @Test(arguments: [Fix102UIPaperCase.cafeNFKD, Fix102UIPaperCase.zeroWidthPassword])
        func theSheetGivesOneWarningAndTheEncryptedBackup(_ paper: Fix102UIPaperCase) async throws {
            let (sheet, model, main) = try await backupSheet(paper.stored)
            defer { sheet.close() }

            let tree = sheet.tree
            #expect(!tree.hasFragment(DerivationDetailsView.writeDownAdvice), "paper is not presented as enough")
            #expect(tree.hasFragment(DerivationDetailsView.paperWarning(for: [.substrate])))
            #expect(tree.elements.filter { $0.contains("may not restore") || $0.contains("Write them down") }.count == 1, "one warning")
            #expect(tree.elements.filter { $0.isButton && $0.matches("Export JSON Backup…") }.count == 1, "one action")

            #expect(await sheet.press("Export JSON Backup…"))
            #expect(model.secretAction == .exportJSON(main))
            #expect(model.exportEcosystem == .substrate, "of the Polkadot account")
            #expect(model.revealedBackup == nil)
        }

        /// A zero-width space in the Ethereum `///password`: the sheet names
        /// that account and its one action exports it.
        @Test func anEthereumPathPaperCannotRecordIsSentToTheEthereumBackup() async throws {
            let options = DerivationOptions(substrateDerivationPath: "//polkadot", evmDerivationPath: "m/44'/60'/0'/0/0///pass\u{200B}word")
            let (sheet, model, main) = try await backupSheet(options)
            defer { sheet.close() }

            let tree = sheet.tree
            #expect(!tree.hasFragment("Write them down with the words"), "paper is not presented as enough")
            #expect(tree.hasFragment("may not restore this wallet's Ethereum account"))
            #expect(tree.elements.filter { $0.contains("may not restore") || $0.contains("Write them down") }.count == 1, "one warning")
            #expect(tree.elements.filter { $0.isButton && $0.matches("Export JSON Backup…") }.count == 1, "one action")

            #expect(await sheet.press("Export JSON Backup…"))
            #expect(model.secretAction == .exportJSON(main))
            #expect(model.exportEcosystem == .evm, "of the Ethereum account")
            #expect(model.revealedBackup == nil)
        }

        /// Both paths at risk: one warning names both accounts, and the one
        /// action opens the Polkadot export, whose sheet can switch to the
        /// Ethereum account.
        @Test func bothPathsAtRiskGiveOneWarningAndOneAction() async throws {
            let options = DerivationOptions(substrateDerivationPath: "//caf\u{E9}///\u{E9}", evmDerivationPath: "m/44'/60'/0'/0/0///pass\u{200B}word")
            let (sheet, model, main) = try await backupSheet(options)
            defer { sheet.close() }

            let tree = sheet.tree
            #expect(!tree.hasFragment("Write them down with the words"))
            #expect(tree.hasFragment("may not restore this wallet's Polkadot and Ethereum accounts"))
            #expect(tree.elements.filter { $0.contains("may not restore") || $0.contains("Write them down") }.count == 1, "one warning")
            #expect(tree.elements.filter { $0.isButton && $0.matches("Export JSON Backup…") }.count == 1, "one action")

            #expect(await sheet.press("Export JSON Backup…"))
            #expect(model.secretAction == .exportJSON(main))
            #expect(model.exportEcosystem == .substrate)
            #expect(await sheet.waitFor { $0.elements(role: .radioButton).count == 2 }, "the export sheet offers both accounts")
        }
    }
}
