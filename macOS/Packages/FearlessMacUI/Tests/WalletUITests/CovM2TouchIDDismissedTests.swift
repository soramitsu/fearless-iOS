import AppKit
import Foundation
import SwiftUI
import Testing
import WalletCore
@testable import WalletPreviewSupport
@testable import WalletUI

/// A Touch ID prompt the user dismisses is not an error: the lock screen,
/// the secret sheet and the transfer review stay as they were, with no
/// message and nothing typed lost.
extension CovM2 {
    @MainActor
    @Suite struct CovM2TouchIDDismissedTests {
        /// Preview services, Touch ID enabled, whose every Touch ID prompt is dismissed.
        private func services(_ vault: PreviewScenario.VaultStart = .unlocked) -> WalletServices {
            let base = PreviewWalletServices.make(scenario: PreviewScenario(vault: vault, biometrics: .enabled).instant())
            return WalletServices(
                vault: CovM2DismissingVault(base: base.vault),
                wallets: CovM2DismissingWallets(base: base.wallets),
                catalog: base.catalog,
                nodes: base.nodes,
                balances: base.balances,
                prices: base.prices,
                transfers: CovM2DismissingTransfers(base: base.transfers),
                activity: base.activity
            )
        }

        @Test func theLockScreenStaysQuietAndLocked() async throws {
            let vault = Fix101UIVault(base: services(.locked).vault)
            let model = LockModel(vault: vault)
            let active = CovM2Flag(true)
            let host = CovM2Host(CovM2KeyFollowingLock(model: model, isKey: active))
            defer { host.close() }
            try #require(await waitUntil { vault.unlockAttempts == 1 && !model.isWorking })

            active.value = false
            await host.settle()
            active.value = true
            await host.settle()
            #expect(vault.unlockAttempts == 1, "returning focus after dismissal does not reopen the prompt")
            #expect(model.errorMessage == nil, "a dismissed prompt is not reported")
            #expect(model.failedAttempts == 0)
            #expect(await vault.state() == .locked)
            #expect(!host.tree.elements.contains { $0.label.hasPrefix("Error:") })

            #expect(await host.press("Unlock with Touch ID"))
            #expect(await waitUntil { vault.unlockAttempts == 2 && !model.isWorking })
            model.password = PreviewWalletServices.samplePassword
            #expect(await host.press("Unlock"))
            #expect(await vault.state() == .unlocked)
        }

        @Test func theSecretSheetKeepsThePasswordAndShowsNoError() async throws {
            let services = services()
            let model = WalletsSettingsModel(services: services) {}
            await model.load()
            #expect(model.canUseBiometrics)
            let wallet = try #require(model.wallets.first { $0.id == PreviewSampleData.savingsWalletID })
            model.begin(.revealPhrase(wallet))
            model.approvalPassword = "typed-before-touch-id"
            let sheet = CovM2Host(WalletSecretSheet(model: model) {}, size: CGSize(width: 560, height: 480))
            defer { sheet.close() }
            #expect(await sheet.press("Touch ID"))
            #expect(await waitUntil { !model.isWorking })
            #expect(model.approvalError == nil)
            #expect(model.revealedPhrase.isEmpty)
            #expect(model.approvalPassword == "typed-before-touch-id", "the typed password is kept")
            #expect(await sheet.waitFor { $0.button("Show Phrase")?.enabled == true })
            #expect(sheet.tree.hasFragment("Make sure nobody can see your screen"))
        }

        @Test func theTransferReviewStaysOpen() async throws {
            let services = services()
            let wallets = try await services.wallets.wallets()
            let wallet = try #require(wallets.first { $0.id == PreviewSampleData.mainWalletID })
            let store = PortfolioStore(services: services)
            await store.refresh(wallet: wallet, fiat: .usd, includeTestnets: true)
            let model = SendModel(wallet: wallet, rows: store.rows(for: wallet), initialAssetID: PreviewCatalog.dot.id, fiat: .usd, services: services, locale: Locale(identifier: "en_US"), debounce: .zero)
            let host = CovM2Host(SendSheet(model: model) {}, size: CGSize(width: 540, height: 640))
            defer { host.close() }
            model.recipientText = PreviewSampleData.sampleRecipientPolkadot
            model.amountText = "5"
            await model.review()
            try #require(model.stage == .review)
            #expect(model.canApproveWithBiometrics)
            #expect(await host.press("Touch ID"))
            #expect(await waitUntil { !model.isSubmitting })
            #expect(model.stage == .review, "nothing was sent")
            #expect(model.approvalError == nil)
            #expect(model.submittedRequest == nil)
            #expect(await host.waitFor { $0.hasFragment("Review Transfer") && $0.button("Back")?.enabled == true })
        }
    }
}

private func covM2Dismissed(_ approval: UserApproval) throws {
    if case .biometrics = approval { throw WalletError.biometricsCancelled }
}

/// A vault whose Touch ID prompts are dismissed.
final class CovM2DismissingVault: VaultServicing, @unchecked Sendable {
    private let base: any VaultServicing
    init(base: any VaultServicing) { self.base = base }

    func state() async -> VaultState { await base.state() }
    func stateUpdates() -> AsyncStream<VaultState> { base.stateUpdates() }
    func initialize(password: String) async throws { try await base.initialize(password: password) }
    func unlock(_ approval: UserApproval) async throws {
        try covM2Dismissed(approval)
        try await base.unlock(approval)
    }
    func lock() async { await base.lock() }
    func changePassword(current: String, new: String) async throws { try await base.changePassword(current: current, new: new) }
    func biometricsAvailability() async -> BiometricsAvailability { await base.biometricsAvailability() }
    func setBiometricsEnabled(_ enabled: Bool, password: String) async throws { try await base.setBiometricsEnabled(enabled, password: password) }
    func verify(_ approval: UserApproval) async throws {
        try covM2Dismissed(approval)
        try await base.verify(approval)
    }
    func eraseAllData() async throws { try await base.eraseAllData() }
}

/// Wallet services whose Touch ID approvals are dismissed.
final class CovM2DismissingWallets: WalletServicing, @unchecked Sendable {
    private let base: any WalletServicing
    init(base: any WalletServicing) { self.base = base }

    var mnemonicWordList: [String] { base.mnemonicWordList }
    func wallets() async throws -> [Wallet] { try await base.wallets() }
    func generateMnemonic(length: MnemonicLength) async throws -> [String] { try await base.generateMnemonic(length: length) }
    func validateMnemonic(_ words: [String]) async -> MnemonicValidation { await base.validateMnemonic(words) }
    func previewAddresses(for source: WalletImportSource) async throws -> WalletAddressPreview { try await base.previewAddresses(for: source) }
    func importCandidates(for source: WalletImportSource) async throws -> [WalletImportCandidate] { try await base.importCandidates(for: source) }
    func addWallet(name: String, source: WalletImportSource) async throws -> Wallet { try await base.addWallet(name: name, source: source) }
    func renameWallet(_ id: WalletID, to name: String) async throws { try await base.renameWallet(id, to: name) }
    func deleteWallet(_ id: WalletID) async throws { try await base.deleteWallet(id) }
    func markBackedUp(_ id: WalletID) async throws { try await base.markBackedUp(id) }
    func exportMnemonic(_ id: WalletID, approval: UserApproval) async throws -> MnemonicBackup {
        try covM2Dismissed(approval)
        return try await base.exportMnemonic(id, approval: approval)
    }
    func exportJSON(_ id: WalletID, ecosystem: Ecosystem, approval: UserApproval, exportPassword: String) async throws -> Data {
        try covM2Dismissed(approval)
        return try await base.exportJSON(id, ecosystem: ecosystem, approval: approval, exportPassword: exportPassword)
    }
    func address(of id: WalletID, on chainID: ChainID) async throws -> String { try await base.address(of: id, on: chainID) }
}

/// Transfers whose Touch ID approval is dismissed.
struct CovM2DismissingTransfers: TransferServicing {
    let base: any TransferServicing

    func validateRecipient(_ address: String, on chainID: ChainID) async -> RecipientValidation {
        await base.validateRecipient(address, on: chainID)
    }
    func prepare(_ request: TransferRequest) async -> TransferPreparation { await base.prepare(request) }
    func submit(_ request: TransferRequest, approval: UserApproval) async throws -> AsyncThrowingStream<TransferProgress, Error> {
        try covM2Dismissed(approval)
        return try await base.submit(request, approval: approval)
    }
}
