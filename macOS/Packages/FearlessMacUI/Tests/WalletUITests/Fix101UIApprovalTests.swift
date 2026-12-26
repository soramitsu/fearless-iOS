import AppKit
import Foundation
import SwiftUI
import Testing
import WalletCore
@testable import WalletPreviewSupport
@testable import WalletUI

/// The 1.0.1 fix-lane UI suites are nested here, so they run one at a time:
/// several hold a service call open or render a window on the main actor.
@MainActor
@Suite(.serialized) struct Fix101UI {}

// MARK: - Doubles

/// A gate a double waits at until the test opens it.
final class Fix101UIGate: @unchecked Sendable {
    private let mutex = NSLock()
    private var isClosed = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    /// Calls waiting at the gate now.
    var waiting: Int { mutex.withLock { waiters.count } }

    func close() { mutex.withLock { isClosed = true } }

    func open() {
        let released: [CheckedContinuation<Void, Never>] = mutex.withLock {
            isClosed = false
            defer { waiters = [] }
            return waiters
        }
        released.forEach { $0.resume() }
    }

    func pass() async {
        await withCheckedContinuation { continuation in
            let passes: Bool = mutex.withLock {
                guard isClosed else { return true }
                waiters.append(continuation)
                return false
            }
            if passes { continuation.resume() }
        }
    }
}

/// Wallet services that hand over a wallet's phrase or keystore only when
/// the test lets them. The inner service has already checked the approval
/// and read the secret: the answer is on its way back to the interface.
final class Fix101UIWallets: WalletServicing, @unchecked Sendable {
    private let base: any WalletServicing
    private let mutex = NSLock()
    private var exportGates: [WalletID: Fix101UIGate] = [:]
    private var backupOptions: [WalletID: DerivationOptions] = [:]
    /// Holds `markBackedUp` before it reaches the inner service.
    let backupGate = Fix101UIGate()

    init(base: any WalletServicing) {
        self.base = base
    }

    private func gate(_ id: WalletID) -> Fix101UIGate {
        mutex.withLock {
            if let gate = exportGates[id] { return gate }
            let gate = Fix101UIGate()
            exportGates[id] = gate
            return gate
        }
    }

    /// Answers for this wallet's phrase and keystore wait until `release`.
    func hold(_ id: WalletID) { gate(id).close() }
    func release(_ id: WalletID) { gate(id).open() }
    /// Answers for this wallet that are ready and held back.
    func waiting(_ id: WalletID) -> Int { gate(id).waiting }

    /// The derivation options this wallet's backup reports.
    func setBackupOptions(_ options: DerivationOptions, for id: WalletID) {
        mutex.withLock { backupOptions[id] = options }
    }

    var mnemonicWordList: [String] { base.mnemonicWordList }
    func wallets() async throws -> [Wallet] { try await base.wallets() }
    func generateMnemonic(length: MnemonicLength) async throws -> [String] { try await base.generateMnemonic(length: length) }
    func validateMnemonic(_ words: [String]) async -> MnemonicValidation { await base.validateMnemonic(words) }
    func previewAddresses(for source: WalletImportSource) async throws -> WalletAddressPreview { try await base.previewAddresses(for: source) }
    func importCandidates(for source: WalletImportSource) async throws -> [WalletImportCandidate] { try await base.importCandidates(for: source) }
    func addWallet(name: String, source: WalletImportSource) async throws -> Wallet { try await base.addWallet(name: name, source: source) }
    func renameWallet(_ id: WalletID, to name: String) async throws { try await base.renameWallet(id, to: name) }
    func deleteWallet(_ id: WalletID) async throws { try await base.deleteWallet(id) }
    func address(of id: WalletID, on chainID: ChainID) async throws -> String { try await base.address(of: id, on: chainID) }

    func markBackedUp(_ id: WalletID) async throws {
        await backupGate.pass()
        try await base.markBackedUp(id)
    }

    func exportMnemonic(_ id: WalletID, approval: UserApproval) async throws -> MnemonicBackup {
        let outcome: Result<MnemonicBackup, any Error>
        do {
            outcome = .success(try await base.exportMnemonic(id, approval: approval))
        } catch {
            outcome = .failure(error)
        }
        await gate(id).pass()
        var backup = try outcome.get()
        if let options = mutex.withLock({ backupOptions[id] }) { backup.options = options }
        return backup
    }

    func exportJSON(_ id: WalletID, ecosystem: Ecosystem, approval: UserApproval, exportPassword: String) async throws -> Data {
        let outcome: Result<Data, any Error>
        do {
            outcome = .success(try await base.exportJSON(id, ecosystem: ecosystem, approval: approval, exportPassword: exportPassword))
        } catch {
            outcome = .failure(error)
        }
        await gate(id).pass()
        return try outcome.get()
    }
}

/// A vault that answers "is Touch ID available?" only when the test lets it,
/// and counts unlock attempts.
final class Fix101UIVault: VaultServicing, @unchecked Sendable {
    private let base: any VaultServicing
    private let mutex = NSLock()
    private var unlocks = 0
    let availabilityGate = Fix101UIGate()
    let biometricPrompt = Fix101UIGate()

    init(base: any VaultServicing) {
        self.base = base
    }

    var unlockAttempts: Int { mutex.withLock { unlocks } }

    func state() async -> VaultState { await base.state() }
    func stateUpdates() -> AsyncStream<VaultState> { base.stateUpdates() }
    func initialize(password: String) async throws { try await base.initialize(password: password) }
    func lock() async { await base.lock() }
    func changePassword(current: String, new: String) async throws { try await base.changePassword(current: current, new: new) }
    func setBiometricsEnabled(_ enabled: Bool, password: String) async throws { try await base.setBiometricsEnabled(enabled, password: password) }
    func verify(_ approval: UserApproval) async throws { try await base.verify(approval) }
    func eraseAllData() async throws { try await base.eraseAllData() }

    func unlock(_ approval: UserApproval) async throws {
        mutex.withLock { unlocks += 1 }
        if case .biometrics = approval {
            await biometricPrompt.pass()
            // The engine invalidates the native prompt when its task is cancelled.
            guard !Task.isCancelled else { throw WalletError.biometricsCancelled }
        }
        try await base.unlock(approval)
    }

    func biometricsAvailability() async -> BiometricsAvailability {
        await availabilityGate.pass()
        return await base.biometricsAvailability()
    }
}

/// Transfers whose preparation the test can rewrite before the interface sees it.
final class Fix101UITransfers: TransferServicing, @unchecked Sendable {
    private let base: any TransferServicing
    private let rewrite: @Sendable (TransferPreparation) -> TransferPreparation

    init(base: any TransferServicing, rewrite: @escaping @Sendable (TransferPreparation) -> TransferPreparation) {
        self.base = base
        self.rewrite = rewrite
    }

    func validateRecipient(_ address: String, on chainID: ChainID) async -> RecipientValidation {
        await base.validateRecipient(address, on: chainID)
    }

    func prepare(_ request: TransferRequest) async -> TransferPreparation {
        rewrite(await base.prepare(request))
    }

    func submit(_ request: TransferRequest, approval: UserApproval) async throws -> AsyncThrowingStream<TransferProgress, Error> {
        try await base.submit(request, approval: approval)
    }
}

enum Fix101UIServices {
    /// Preview services (answering at once) with the wallet, vault and
    /// transfer services wrapped in the doubles above.
    static func make(
        _ scenario: PreviewScenario = .standard,
        preparing rewrite: @escaping @Sendable (TransferPreparation) -> TransferPreparation = { $0 }
    ) -> (services: WalletServices, wallets: Fix101UIWallets, vault: Fix101UIVault) {
        let base = PreviewWalletServices.make(scenario: scenario.instant())
        let wallets = Fix101UIWallets(base: base.wallets)
        let vault = Fix101UIVault(base: base.vault)
        let services = WalletServices(
            vault: vault,
            wallets: wallets,
            catalog: base.catalog,
            nodes: base.nodes,
            balances: base.balances,
            prices: base.prices,
            transfers: Fix101UITransfers(base: base.transfers, rewrite: rewrite),
            activity: base.activity
        )
        return (services, wallets, vault)
    }
}

// MARK: - Finding 1: a late approval

/// Codex review 1, finding 1: an approval that returns after its sheet was
/// cancelled, replaced or locked away must not publish what it brings.
extension Fix101UI {
    @MainActor
    @Suite struct ApprovalTests {
        private let password = PreviewWalletServices.samplePassword
        private let filePassword = "File-Password-2026"

        private struct Setup {
            let model: WalletsSettingsModel
            let wallets: Fix101UIWallets
            let main: Wallet
            let savings: Wallet
        }

        private func setup() async throws -> Setup {
            let (services, wallets, _) = Fix101UIServices.make()
            let model = WalletsSettingsModel(services: services) {}
            await model.load()
            let main = try #require(model.wallets.first { $0.id == PreviewSampleData.mainWalletID })
            let savings = try #require(model.wallets.first { $0.id == PreviewSampleData.savingsWalletID })
            return Setup(model: model, wallets: wallets, main: main, savings: savings)
        }

        /// Starts revealing the main wallet's phrase and waits until the answer is held back.
        private func revealMainInFlight(_ setup: Setup, approval: UserApproval? = nil) async -> Task<Void, Never> {
            let model = setup.model
            setup.wallets.hold(setup.main.id)
            model.begin(.revealPhrase(setup.main))
            let approval = approval ?? .password(password)
            let late = Task { await model.approve(with: approval) }
            #expect(await waitUntil { setup.wallets.waiting(setup.main.id) == 1 })
            return late
        }

        @Test func aLatePhraseNeverLandsInAnotherWalletsSheet() async throws {
            let setup = try await setup()
            let model = setup.model
            let late = await revealMainInFlight(setup)

            // Cancel while the approval runs, then open the other wallet's sheet.
            model.finishSecretAction()
            model.begin(.revealPhrase(setup.savings))
            setup.wallets.release(setup.main.id)
            await late.value

            #expect(model.secretAction == .revealPhrase(setup.savings))
            #expect(model.revealedBackup == nil, "the main wallet's phrase is not published under the savings wallet's title")
            #expect(model.revealedDerivation == nil, "nor are its paths")
            #expect(!model.isWorking)

            await model.approve(with: .password(password))
            #expect(model.revealedPhrase == PreviewWalletServices.samplePhrase(.words24), "the sheet shows its own wallet's phrase")
        }

        @Test func aCancelledApprovalDoesNotHoldUpOrReplaceTheNextOne() async throws {
            let setup = try await setup()
            let model = setup.model
            let late = await revealMainInFlight(setup)

            model.finishSecretAction()
            model.begin(.revealPhrase(setup.savings))
            #expect(!model.isWorking, "the cancelled approval is no longer this sheet's business")
            #expect(model.canApprove)
            await model.approve(with: .password(password))
            #expect(model.revealedPhrase == PreviewWalletServices.samplePhrase(.words24))

            setup.wallets.release(setup.main.id)
            await late.value
            #expect(model.revealedPhrase == PreviewWalletServices.samplePhrase(.words24), "the earlier wallet's late phrase does not replace it")
            #expect(model.revealedDerivation == nil)
            #expect(!model.isWorking)
        }

        @Test func aLateFailureNeverTouchesTheNextSheet() async throws {
            let setup = try await setup()
            let model = setup.model
            let late = await revealMainInFlight(setup, approval: .password("not the password"))

            model.finishSecretAction()
            model.begin(.revealPhrase(setup.savings))
            model.approvalPassword = "being typed"
            setup.wallets.release(setup.main.id)
            await late.value

            #expect(model.approvalError == nil, "the other wallet's refusal is not reported here")
            #expect(model.approvalPassword == "being typed", "and what is being typed stays")
        }

        @Test func aPhraseThatArrivesAfterTheLockIsDropped() async throws {
            let (services, wallets, _) = Fix101UIServices.make()
            let app = AppModel(services: services, settings: makeSettings())
            app.start(monitorSystem: false)
            #expect(await waitUntil { app.route == .main && app.selectedWallet != nil })
            // The main wallet's Polkadot path ends in a `///password`.
            let main = try #require(app.selectedWallet)
            let model = app.walletsSettings

            wallets.hold(main.id)
            app.presentBackup(for: main)
            let late = Task { await model.approve(with: .password(password)) }
            #expect(await waitUntil { wallets.waiting(main.id) == 1 })

            app.lock()
            #expect(await waitUntil { app.route == .locked })
            wallets.release(main.id)
            await late.value

            #expect(model.revealedBackup == nil, "the lock already cleaned up; the phrase is dropped, not kept")
            #expect(model.revealedPhrase.isEmpty)
            #expect(model.revealedDerivation == nil, "and so is its password-bearing path")
            #expect(model.secretAction == nil)
            #expect(model.approvalError == nil)
            #expect(!model.isWorking)
        }

        @Test func aKeystoreThatArrivesAfterTheLockIsDropped() async throws {
            let setup = try await setup()
            let model = setup.model
            setup.wallets.hold(setup.main.id)
            model.begin(.exportJSON(setup.main))
            model.exportPassword = filePassword
            model.exportPasswordConfirmation = filePassword
            let late = Task { await model.approve(with: .password(password)) }
            #expect(await waitUntil { setup.wallets.waiting(setup.main.id) == 1 })

            // What the app model does to this model on every lock.
            model.reset()
            setup.wallets.release(setup.main.id)
            await late.value

            #expect(model.exportedJSON == nil)
            #expect(model.secretAction == nil)
            #expect(model.exportPassword.isEmpty)
            #expect(!model.isWorking)
        }

        @Test func changingTheAccountDropsAnExportInFlight() async throws {
            let setup = try await setup()
            let model = setup.model
            setup.wallets.hold(setup.main.id)
            model.begin(.exportJSON(setup.main))
            #expect(model.exportEcosystem == .substrate)
            model.exportPassword = filePassword
            model.exportPasswordConfirmation = filePassword
            let late = Task { await model.approve(with: .password(password)) }
            #expect(await waitUntil { setup.wallets.waiting(setup.main.id) == 1 })

            model.exportEcosystem = .evm
            setup.wallets.release(setup.main.id)
            await late.value
            #expect(model.exportedJSON == nil, "the Polkadot keystore is not offered under the Ethereum account's file name")
            #expect(!model.isWorking)

            await model.approve(with: .password(password))
            let keystore = try JSONSerialization.jsonObject(with: try #require(model.exportedJSON)) as? [String: Any]
            #expect(keystore?["address"] as? String == PreviewSampleData.evmAccount0)
            #expect(model.exportFileName == "fearless-main-wallet-evm.json")
        }

        @Test func aLateBackupConfirmationNeverClosesAnotherSheet() async throws {
            let setup = try await setup()
            let model = setup.model
            model.begin(.revealPhrase(setup.savings))
            await model.approve(with: .password(password))
            model.beginVerification()
            let verification = try #require(model.verification)
            for challenge in verification.challenges {
                verification.select(model.revealedPhrase[challenge.position], for: challenge.position)
            }

            setup.wallets.backupGate.close()
            let late = Task { await model.completeVerification() }
            #expect(await waitUntil { setup.wallets.backupGate.waiting == 1 })
            model.finishSecretAction()
            model.begin(.revealPhrase(setup.main))
            setup.wallets.backupGate.open()
            await late.value

            #expect(model.secretAction == .revealPhrase(setup.main), "finishing the savings backup does not close the main wallet's sheet")
            #expect(model.wallets.first { $0.id == setup.savings.id }?.isBackedUp == true, "the confirmed backup is still recorded")
        }

        @Test func aSavePanelLeftOpenCannotSaveALaterExport() async throws {
            let setup = try await setup()
            let model = setup.model
            func export(_ wallet: Wallet) async {
                model.begin(.exportJSON(wallet))
                model.exportPassword = filePassword
                model.exportPasswordConfirmation = filePassword
                await model.approve(with: .password(password))
            }
            // The save panel opens for the main wallet's keystore; the sheet
            // behind it is cancelled and another wallet's export gets ready.
            await export(setup.main)
            #expect(model.exportedJSON != nil)
            let stale = model.exportTicket
            model.finishSecretAction()
            await export(setup.savings)

            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("fearless-tests-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: folder) }
            let url = folder.appendingPathComponent("fearless-main-wallet-substrate.json")
            model.writeExport(to: url, ticket: stale)
            #expect(!FileManager.default.fileExists(atPath: url.path), "the savings keystore is not saved under the main wallet's file name")
            #expect(model.secretAction == .exportJSON(setup.savings), "the export that is ready stays, for its own panel")
            #expect(model.exportedJSON != nil)

            model.writeExport(to: url, ticket: model.exportTicket)
            let saved = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any]
            #expect(saved?["address"] as? String == PreviewSampleData.bob.polkadot)
            #expect(model.secretAction == nil)
        }

        @Test func openingAnotherSheetEndsTheBackup() async throws {
            let (services, wallets, _) = Fix101UIServices.make()
            let app = AppModel(services: services, settings: makeSettings())
            app.start(monitorSystem: false)
            #expect(await waitUntil { app.route == .main && app.portfolio.lastUpdated != nil })
            let main = try #require(app.selectedWallet)
            let model = app.walletsSettings

            // The phrase is on screen when ⇧⌘R opens Receive over it.
            app.presentBackup(for: main)
            await model.approve(with: .password(password))
            #expect(!model.revealedPhrase.isEmpty)
            app.presentReceive()
            guard case .receive = app.sheet else {
                Issue.record("Receive should have replaced the backup sheet")
                return
            }
            #expect(model.revealedBackup == nil, "a replaced backup sheet leaves no phrase behind")
            #expect(model.secretAction == nil)

            // An approval still running when ⌘N opens Add Wallet is dropped too.
            wallets.hold(main.id)
            app.presentBackup(for: main)
            let late = Task { await model.approve(with: .password(password)) }
            #expect(await waitUntil { wallets.waiting(main.id) == 1 })
            app.presentAddWallet(creating: false)
            wallets.release(main.id)
            await late.value
            #expect(model.revealedBackup == nil)
            #expect(model.secretAction == nil)
        }

        @Test func aLateApprovalLeavesTheNextOneRunning() async throws {
            let setup = try await setup()
            let model = setup.model
            let late = await revealMainInFlight(setup)
            model.finishSecretAction()

            // The savings wallet's own approval is still running when the main wallet's answer comes back.
            setup.wallets.hold(setup.savings.id)
            model.begin(.revealPhrase(setup.savings))
            let current = Task { await model.approve(with: .password(password)) }
            #expect(await waitUntil { setup.wallets.waiting(setup.savings.id) == 1 })
            setup.wallets.release(setup.main.id)
            await late.value
            #expect(model.isWorking, "the late answer does not end the running approval's progress")
            #expect(!model.canApprove, "so it cannot be started a second time")
            #expect(model.revealedBackup == nil)

            setup.wallets.release(setup.savings.id)
            await current.value
            #expect(!model.isWorking)
            #expect(model.revealedPhrase == PreviewWalletServices.samplePhrase(.words24))
        }

        @Test func aSheetClosedByItsBindingEndsTheBackup() async throws {
            let (services, _, _) = Fix101UIServices.make()
            let app = AppModel(services: services, settings: makeSettings())
            app.start(monitorSystem: false)
            #expect(await waitUntil { app.route == .main && app.selectedWallet != nil })
            let main = try #require(app.selectedWallet)
            let model = app.walletsSettings

            app.presentBackup(for: main)
            await model.approve(with: .password(password))
            #expect(!model.revealedPhrase.isEmpty)
            // What SwiftUI's sheet binding writes when the sheet goes some way
            // other than the sheet's own Cancel or Done.
            app.sheet = nil
            #expect(model.revealedBackup == nil, "no phrase is left behind a closed sheet")
            #expect(model.secretAction == nil)
        }

        @Test func replacingASheetEndsWhatItHeld() async throws {
            let (services, _, _) = Fix101UIServices.make()
            let app = AppModel(services: services, settings: makeSettings())
            app.start(monitorSystem: false)
            #expect(await waitUntil { app.route == .main && app.portfolio.lastUpdated != nil })

            // ⌘N's Add Wallet holds a typed key and file password when ⇧⌘R opens Receive over it.
            app.presentAddWallet(creating: false)
            guard case .addWallet(let adding) = app.sheet else {
                Issue.record("Add Wallet should be open")
                return
            }
            adding.seedHex = "0x" + String(repeating: "ab", count: 32)
            adding.jsonPassword = "typed file password"
            app.presentReceive()
            guard case .receive = app.sheet else {
                Issue.record("Receive should have replaced Add Wallet")
                return
            }
            #expect(adding.seedHex.isEmpty, "the replaced sheet's typed key is wiped")
            #expect(adding.jsonPassword.isEmpty)

            // A send with its approval password typed, replaced the same way.
            app.presentSend()
            guard case .send(let send) = app.sheet else {
                Issue.record("Send should have replaced Receive")
                return
            }
            send.approvalPassword = password
            app.presentReceive()
            #expect(send.approvalPassword.isEmpty, "the replaced send forgets the typed password")
        }

        @Test func theNextWalletsSheetStaysAtApproval() async throws {
            let setup = try await setup()
            let model = setup.model
            let late = await revealMainInFlight(setup)
            model.finishSecretAction()
            model.begin(.revealPhrase(setup.savings))

            let sheet = CovM2Host(WalletSecretSheet(model: model) {}, size: CGSize(width: 560, height: 560))
            defer { sheet.close() }
            setup.wallets.release(setup.main.id)
            await late.value

            #expect(await sheet.waitFor { $0.hasFragment("Recovery Phrase of “Savings”") })
            await sheet.settle()
            let tree = sheet.tree
            #expect(tree.hasFragment("Make sure nobody can see your screen"), "the sheet still asks for approval")
            #expect(tree.button("Show Phrase") != nil)
            #expect(tree.button("Reveal Phrase") == nil, "no phrase panel under the other wallet's title")
            #expect(!tree.hasFragment("Write these words on paper"))
        }
    }
}
