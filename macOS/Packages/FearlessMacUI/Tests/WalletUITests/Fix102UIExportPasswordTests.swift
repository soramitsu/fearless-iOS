import AppKit
import CryptoKit
import Foundation
import SwiftUI
import Testing
import WalletCore
@testable import WalletPreviewSupport
@testable import WalletUI

/// Wallet services whose JSON keystore is sealed with the export password's
/// exact UTF-8 bytes and opens only with the same bytes, as the engine's
/// does: scrypt takes `password.data(using: .utf8)` on export and on import
/// (Native `KeystoreBuilder.swift:43`, `KeystoreExtractor.swift:39`). Swift's
/// `==` is no guide to that: it calls the precomposed and decomposed
/// spellings of ä equal. Importing a keystore (Add Wallet ▸ JSON Backup)
/// opens it first, like the engine.
final class Fix102UIKeystoreWallets: WalletServicing, @unchecked Sendable {
    private let base: any WalletServicing
    private let mutex = NSLock()
    private var exported = 0

    init(base: any WalletServicing) {
        self.base = base
    }

    /// Keystores handed out so far.
    var exports: Int { mutex.withLock { exported } }

    private static func key(_ password: String) -> SymmetricKey {
        SymmetricKey(data: SHA256.hash(data: Data(password.utf8)))
    }

    static func seal(_ keystore: Data, password: String) throws -> Data {
        guard let sealed = try AES.GCM.seal(keystore, using: key(password)).combined else {
            throw WalletError.unknown("The keystore could not be sealed.")
        }
        return try JSONSerialization.data(withJSONObject: ["sealed": sealed.base64EncodedString()])
    }

    /// The keystore inside, for exactly the password it was sealed with.
    static func open(_ file: Data, password: String) throws -> Data {
        guard let object = try? JSONSerialization.jsonObject(with: file) as? [String: String],
              let text = object["sealed"], let sealed = Data(base64Encoded: text) else {
            throw WalletError.invalidJSON("the file is not a JSON keystore.")
        }
        do {
            return try AES.GCM.open(AES.GCM.SealedBox(combined: sealed), using: key(password))
        } catch {
            throw WalletError.wrongJSONPassword
        }
    }

    private func opened(_ source: WalletImportSource) throws -> WalletImportSource {
        guard case let .json(data, password) = source else { return source }
        return .json(data: try Self.open(data, password: password), password: password)
    }

    func exportJSON(_ id: WalletID, ecosystem: Ecosystem, approval: UserApproval, exportPassword: String) async throws -> Data {
        let keystore = try await base.exportJSON(id, ecosystem: ecosystem, approval: approval, exportPassword: exportPassword)
        mutex.withLock { exported += 1 }
        return try Self.seal(keystore, password: exportPassword)
    }

    func previewAddresses(for source: WalletImportSource) async throws -> WalletAddressPreview {
        try await base.previewAddresses(for: opened(source))
    }

    func addWallet(name: String, source: WalletImportSource) async throws -> Wallet {
        try await base.addWallet(name: name, source: opened(source))
    }

    var mnemonicWordList: [String] { base.mnemonicWordList }
    func wallets() async throws -> [Wallet] { try await base.wallets() }
    func generateMnemonic(length: MnemonicLength) async throws -> [String] { try await base.generateMnemonic(length: length) }
    func validateMnemonic(_ words: [String]) async -> MnemonicValidation { await base.validateMnemonic(words) }
    func importCandidates(for source: WalletImportSource) async throws -> [WalletImportCandidate] { try await base.importCandidates(for: source) }
    func renameWallet(_ id: WalletID, to name: String) async throws { try await base.renameWallet(id, to: name) }
    func deleteWallet(_ id: WalletID) async throws { try await base.deleteWallet(id) }
    func markBackedUp(_ id: WalletID) async throws { try await base.markBackedUp(id) }
    func exportMnemonic(_ id: WalletID, approval: UserApproval) async throws -> MnemonicBackup { try await base.exportMnemonic(id, approval: approval) }
    func address(of id: WalletID, on chainID: ChainID) async throws -> String { try await base.address(of: id, on: chainID) }
}

/// A backup password and its confirmation as typed into the export sheet.
struct Fix102UIPasswordPair: CustomTestStringConvertible, Sendable {
    let name: String
    let password: String
    let confirmation: String

    var testDescription: String { name }

    /// "Bäckup-Pässword-2026" with each ä as a + ◌̈ (pasted from a note, say).
    static let decomposed = "Ba\u{308}ckup-Pa\u{308}ssword-2026"
    /// The same password as a Mac keyboard types it.
    static let composed = "B\u{E4}ckup-P\u{E4}ssword-2026"

    static let all: [Fix102UIPasswordPair] = [
        Fix102UIPasswordPair(name: "decomposed, confirmed precomposed", password: decomposed, confirmation: composed),
        Fix102UIPasswordPair(name: "precomposed, confirmed decomposed", password: composed, confirmation: decomposed),
        Fix102UIPasswordPair(name: "decomposed both times", password: decomposed, confirmation: decomposed),
        Fix102UIPasswordPair(name: "precomposed both times", password: composed, confirmation: composed)
    ]
}

/// Codex review 2, finding 2: the export sheet accepted a confirmation that
/// only looked like the password (Swift `==`), and a password edited while
/// the approval ran could still end in a "ready" keystore sealed with the
/// earlier one. Either way the saved file did not open with the password the
/// user confirmed.
extension Fix102UI {
    @MainActor
    @Suite struct ExportPasswordTests {
        private let password = PreviewWalletServices.samplePassword

        private struct Setup {
            let services: WalletServices
            let keystores: Fix102UIKeystoreWallets
            let gates: Fix101UIWallets
            let model: WalletsSettingsModel
            let main: Wallet
        }

        private func setup() async throws -> Setup {
            let (fix101, gates, _) = Fix101UIServices.make()
            let keystores = Fix102UIKeystoreWallets(base: gates)
            let services = WalletServices(
                vault: fix101.vault, wallets: keystores, catalog: fix101.catalog, nodes: fix101.nodes,
                balances: fix101.balances, prices: fix101.prices, transfers: fix101.transfers, activity: fix101.activity
            )
            let model = WalletsSettingsModel(services: services) {}
            await model.load()
            let main = try #require(model.wallets.first { $0.id == PreviewSampleData.mainWalletID })
            return Setup(services: services, keystores: keystores, gates: gates, model: model, main: main)
        }

        /// Saves the ready keystore, removes the wallet it came from, and
        /// imports the file through Add Wallet ▸ JSON Backup with `entry` as
        /// its password. Returns the restored wallet, or the import's error.
        private func restore(_ setup: Setup, typing entry: String) async throws -> Result<Wallet, ImportRefusal> {
            let model = setup.model
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("fearless-tests-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: folder) }
            let url = folder.appendingPathComponent(model.exportFileName)
            model.writeExport(to: url, ticket: model.exportTicket)
            #expect(FileManager.default.fileExists(atPath: url.path))
            if model.wallets.contains(where: { $0.id == setup.main.id }) {
                await model.delete(setup.main)
            }

            final class Box { var wallet: Wallet? }
            let box = Box()
            let adding = OnboardingModel(mode: .addWallet, services: setup.services, existingWalletCount: model.wallets.count) { box.wallet = $0 }
            await adding.choose(.importJSON)
            adding.loadJSON(from: url)
            adding.jsonPassword = entry
            await adding.continueImport()
            if adding.step == .confirm { await adding.finish() }
            if let wallet = box.wallet { return .success(wallet) }
            return .failure(ImportRefusal(message: adding.errorMessage ?? "no wallet and no error"))
        }

        struct ImportRefusal: Error, Equatable {
            let message: String
        }

        @Test func theTwoSpellingsLookTheSameButAreNotTheSameBytes() throws {
            let pair = Fix102UIPasswordPair.self
            #expect(pair.decomposed == pair.composed, "Swift's == calls them equal")
            #expect(!ExactText.same(pair.decomposed, pair.composed))
            #expect(PasswordPolicy.isAcceptable(pair.decomposed) && PasswordPolicy.isAcceptable(pair.composed), "strong enough to export")

            let keystore = Data(#"{"address":"x"}"#.utf8)
            let sealed = try Fix102UIKeystoreWallets.seal(keystore, password: pair.decomposed)
            #expect(try Fix102UIKeystoreWallets.open(sealed, password: pair.decomposed) == keystore)
            #expect(throws: WalletError.wrongJSONPassword) { try Fix102UIKeystoreWallets.open(sealed, password: pair.composed) }
        }

        @Test(arguments: Fix102UIPasswordPair.all)
        func aBackupOpensWithThePasswordAsConfirmed(_ pair: Fix102UIPasswordPair) async throws {
            let setup = try await setup()
            let model = setup.model
            model.begin(.exportJSON(setup.main))
            model.exportPassword = pair.password
            model.exportPasswordConfirmation = pair.confirmation
            let confirmed = model.exportPasswordConfirmation
            model.approvalPassword = password
            await model.approve(with: .password(password))

            let same = ExactText.same(pair.password, pair.confirmation)
            #expect((model.exportedJSON != nil) == same, "only a confirmation with the same bytes exports")
            guard model.exportedJSON != nil else { return }
            let restored = try await restore(setup, typing: confirmed)
            let wallet = try #require(try? restored.get(), "the file opens with the confirmation entry: \(restored)")
            #expect(wallet.origin == .json)
            #expect(wallet.account(for: .substrate)?.publicKey == Data(PreviewSampleData.alice.publicKey), "and gives back the exported account")
        }

        @Test func aConfirmationThatOnlyLooksTheSameIsRefusedBeforeExport() async throws {
            let setup = try await setup()
            let model = setup.model
            model.begin(.exportJSON(setup.main))
            model.exportPassword = Fix102UIPasswordPair.decomposed
            model.exportPasswordConfirmation = Fix102UIPasswordPair.composed
            model.approvalPassword = password

            let mismatch = try #require(model.exportPasswordMismatch, "the sheet says they differ")
            #expect(mismatch.contains("must match exactly"))
            #expect(!model.canApprove)
            await model.approve(with: .password(password))
            #expect(model.exportedJSON == nil)
            #expect(setup.keystores.exports == 0, "nothing was exported")

            // Typing the confirmation the same way as the password clears it.
            model.exportPasswordConfirmation = Fix102UIPasswordPair.decomposed
            #expect(model.exportPasswordMismatch == nil)
            #expect(model.canApprove)
        }

        @Test func theWrongSpellingDoesNotOpenTheBackup() async throws {
            let setup = try await setup()
            let model = setup.model
            model.begin(.exportJSON(setup.main))
            model.exportPassword = Fix102UIPasswordPair.decomposed
            model.exportPasswordConfirmation = Fix102UIPasswordPair.decomposed
            await model.approve(with: .password(password))
            #expect(model.exportedJSON != nil)
            let restored = try await restore(setup, typing: Fix102UIPasswordPair.composed)
            guard case .failure(let refusal) = restored else {
                Issue.record("the precomposed spelling opened a keystore sealed with the decomposed one")
                return
            }
            #expect(refusal.message == ErrorText.message(for: WalletError.wrongJSONPassword), "why the confirmation must be the same bytes")
        }

        enum Field: String, CaseIterable, Sendable { case password, confirmation }

        @Test(arguments: Field.allCases)
        func aPasswordRetypedWhileTheApprovalRunsDropsTheExport(_ field: Field) async throws {
            let setup = try await setup()
            let model = setup.model
            let first = Fix102UIPasswordPair.composed
            let second = "Another-Backup-Pass-77"
            setup.gates.hold(setup.main.id)
            model.begin(.exportJSON(setup.main))
            model.exportPassword = first
            model.exportPasswordConfirmation = first
            let late = Task { await model.approve(with: .password(password)) }
            #expect(await waitUntil { setup.gates.waiting(setup.main.id) == 1 })

            switch field {
            case .password: model.exportPassword = second
            case .confirmation: model.exportPasswordConfirmation = second
            }
            #expect(!model.isWorking, "the approval of the earlier password is no longer this sheet's")
            setup.gates.release(setup.main.id)
            await late.value
            #expect(model.exportedJSON == nil, "a keystore sealed with the earlier password is never ready")
            #expect(model.approvalError == nil)

            // Approving again exports with what the fields hold now.
            model.exportPassword = second
            model.exportPasswordConfirmation = second
            await model.approve(with: .password(password))
            let keystore = try #require(model.exportedJSON)
            #expect(throws: WalletError.wrongJSONPassword) { try Fix102UIKeystoreWallets.open(keystore, password: first) }
            #expect((try? Fix102UIKeystoreWallets.open(keystore, password: second)) != nil)
        }

        @Test func aLookalikeSpellingTypedWhileTheApprovalRunsDropsTheExport() async throws {
            let setup = try await setup()
            let model = setup.model
            setup.gates.hold(setup.main.id)
            model.begin(.exportJSON(setup.main))
            model.exportPassword = Fix102UIPasswordPair.composed
            model.exportPasswordConfirmation = Fix102UIPasswordPair.composed
            let late = Task { await model.approve(with: .password(password)) }
            #expect(await waitUntil { setup.gates.waiting(setup.main.id) == 1 })

            // Both fields now hold the decomposed spelling: the same text to
            // Swift's ==, other bytes to the keystore.
            model.exportPassword = Fix102UIPasswordPair.decomposed
            model.exportPasswordConfirmation = Fix102UIPasswordPair.decomposed
            setup.gates.release(setup.main.id)
            await late.value
            #expect(model.exportedJSON == nil, "the keystore sealed with the precomposed bytes is dropped")
            #expect(!model.isWorking)
        }

        @Test func writingTheSameBytesBackKeepsTheApproval() async throws {
            let setup = try await setup()
            let model = setup.model
            setup.gates.hold(setup.main.id)
            model.begin(.exportJSON(setup.main))
            model.exportPassword = Fix102UIPasswordPair.decomposed
            model.exportPasswordConfirmation = Fix102UIPasswordPair.decomposed
            let late = Task { await model.approve(with: .password(password)) }
            #expect(await waitUntil { setup.gates.waiting(setup.main.id) == 1 })

            // What a text field binding may write when nothing was typed.
            model.exportPassword = String(Fix102UIPasswordPair.decomposed.unicodeScalars)
            model.exportPasswordConfirmation = model.exportPasswordConfirmation
            #expect(model.isWorking)
            setup.gates.release(setup.main.id)
            await late.value
            let keystore = try #require(model.exportedJSON)
            #expect((try? Fix102UIKeystoreWallets.open(keystore, password: Fix102UIPasswordPair.decomposed)) != nil)
        }

        enum Edit: String, CaseIterable, Sendable { case password, confirmation, account }

        /// A ready keystore is of the bytes and the account the sheet held
        /// when approval began, like one still being approved. A field
        /// written with other bytes after it is ready (a keystroke that
        /// lands as the sheet turns to Save As…) drops it, and a save panel
        /// opened for it saves nothing.
        @Test(arguments: Edit.allCases)
        func anEditOnceTheBackupIsReadyDropsIt(_ edit: Edit) async throws {
            let setup = try await setup()
            let model = setup.model
            model.begin(.exportJSON(setup.main))
            model.exportPassword = Fix102UIPasswordPair.composed
            model.exportPasswordConfirmation = Fix102UIPasswordPair.composed
            await model.approve(with: .password(password))
            #expect(model.exportedJSON != nil)
            let ticket = model.exportTicket

            // The same bytes and account written back keep it.
            model.exportPassword = String(Fix102UIPasswordPair.composed.unicodeScalars)
            model.exportPasswordConfirmation = model.exportPasswordConfirmation
            model.exportEcosystem = model.exportEcosystem
            #expect(model.exportedJSON != nil)
            #expect(model.exportTicket == ticket)

            switch edit {
            case .password: model.exportPassword = Fix102UIPasswordPair.decomposed
            case .confirmation: model.exportPasswordConfirmation = Fix102UIPasswordPair.decomposed
            case .account: model.exportEcosystem = .evm
            }
            #expect(model.exportedJSON == nil, "a keystore of other bytes or another account is not left ready")
            #expect(model.secretAction == .exportJSON(setup.main), "the sheet stays, back at its fields")

            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("fearless-tests-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: folder) }
            let url = folder.appendingPathComponent("fearless-main-wallet-substrate.json")
            model.writeExport(to: url, ticket: ticket)
            #expect(!FileManager.default.fileExists(atPath: url.path))
        }

        /// The secure field of the export sheet with this placeholder.
        private func secureField(_ placeholder: String, in sheet: CovM2Host) -> NSSecureTextField? {
            func fields(in view: NSView) -> [NSSecureTextField] {
                view.subviews.flatMap { [$0 as? NSSecureTextField].compactMap { $0 } + fields(in: $0) }
            }
            return fields(in: sheet.hosting).first { $0.placeholderString == placeholder }
        }

        /// Types `text` into `field` one character at a time, as the keyboard would.
        private func type(_ text: String, into field: NSSecureTextField, in sheet: CovM2Host) throws {
            #expect(sheet.window.makeFirstResponder(field))
            let editor = try #require(field.currentEditor() as? NSTextView, "the field is editing")
            for character in text {
                editor.insertText(String(character), replacementRange: editor.selectedRange())
            }
        }

        /// Lets the hosted sheet render until `condition` holds (20 s bound).
        private func until(_ sheet: CovM2Host, _ condition: () -> Bool) async -> Bool {
            let deadline = Date().addingTimeInterval(20)
            while !condition() {
                if Date() > deadline { return false }
                await sheet.settle(2)
            }
            return true
        }

        /// The sheet's own password fields, typed into: focus moving between
        /// them, and the sheet turning to Save As… while one of them has
        /// focus, write their text back with the same bytes, which keeps the
        /// approval. A typed character changes the bytes and disowns it, even
        /// when it is deleted again.
        @Test func theSheetsFieldsDisownTheApprovalOnlyWhenTheirBytesChange() async throws {
            let setup = try await setup()
            let model = setup.model
            let typed = Fix102UIPasswordPair.decomposed
            let sheet = CovM2Host(WalletSecretSheet(model: model) {}, size: CGSize(width: 560, height: 560))
            sheet.resignsFocusBeforeReading = false
            defer { sheet.close() }

            /// Opens the export, types both fields and starts an approval that waits at the gate.
            func approveTyping() async throws -> (Task<Void, Never>, NSSecureTextField, NSSecureTextField) {
                model.begin(.exportJSON(setup.main))
                #expect(await until(sheet) {
                    secureField("Password for the file", in: sheet) != nil && secureField("Confirm the password", in: sheet) != nil
                })
                let first = try #require(secureField("Password for the file", in: sheet))
                let second = try #require(secureField("Confirm the password", in: sheet))
                try type(typed, into: first, in: sheet)
                try type(typed, into: second, in: sheet)
                #expect(await until(sheet) { model.canApprove })
                #expect(ExactText.same(model.exportPassword, typed) && ExactText.same(model.exportPasswordConfirmation, typed), "the fields pass their bytes on unchanged")
                setup.gates.hold(setup.main.id)
                let late = Task { await model.approve(with: .password(password)) }
                #expect(await waitUntil { setup.gates.waiting(setup.main.id) == 1 })
                return (late, first, second)
            }

            // Same bytes: focus moves back and forth, the sheet renders again.
            let (kept, first, second) = try await approveTyping()
            #expect(sheet.window.makeFirstResponder(first))
            #expect(sheet.window.makeFirstResponder(second))
            await sheet.settle()
            #expect(model.isWorking, "nothing typed, so the approval is still the sheet's")
            // The confirmation field still has focus as the sheet turns to Save As….
            setup.gates.release(setup.main.id)
            await kept.value
            #expect(await until(sheet) { secureField("Confirm the password", in: sheet) == nil })
            await sheet.settle()
            let keystore = try #require(model.exportedJSON, "the backup is ready")
            #expect((try? Fix102UIKeystoreWallets.open(keystore, password: typed)) != nil)

            // A character typed and deleted again while the approval runs.
            model.finishSecretAction()
            let (dropped, field, _) = try await approveTyping()
            #expect(sheet.window.makeFirstResponder(field))
            await sheet.settle()
            #expect(model.isWorking, "focus alone changes nothing")
            let editor = try #require(field.currentEditor() as? NSTextView)
            editor.setSelectedRange(NSRange(location: (editor.string as NSString).length, length: 0))
            editor.insertText("x", replacementRange: editor.selectedRange())
            #expect(await until(sheet) { ExactText.same(model.exportPassword, typed + "x") })
            #expect(!model.isWorking, "a typed character disowns the approval")
            editor.deleteBackward(nil)
            #expect(await until(sheet) { ExactText.same(model.exportPassword, typed) })
            setup.gates.release(setup.main.id)
            await dropped.value
            #expect(model.exportedJSON == nil, "the keystore of the bytes before the edit is not ready")
            #expect(model.canApprove, "approving again exports what the fields hold now")
        }

        @Test func theExportSheetSaysThePasswordsMustMatchExactly() async throws {
            let setup = try await setup()
            let model = setup.model
            model.begin(.exportJSON(setup.main))
            let sheet = CovM2Host(WalletSecretSheet(model: model) {}, size: CGSize(width: 560, height: 560))
            defer { sheet.close() }
            model.exportPassword = Fix102UIPasswordPair.decomposed
            model.exportPasswordConfirmation = Fix102UIPasswordPair.composed
            model.approvalPassword = password
            #expect(await sheet.waitFor { $0.hasFragment("must match exactly") })
            #expect(sheet.tree.button("Export")?.enabled == false)

            model.exportPasswordConfirmation = Fix102UIPasswordPair.decomposed
            #expect(await sheet.waitFor { $0.button("Export")?.enabled == true && !$0.hasFragment("must match exactly") })
        }
    }
}
