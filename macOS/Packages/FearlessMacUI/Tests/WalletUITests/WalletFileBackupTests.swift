import FearlessWalletBackup
import Foundation
import Testing
import WalletCore
@testable import WalletPreviewSupport
@testable import WalletUI

@MainActor
@Suite("Encrypted wallet backup")
struct WalletFileBackupTests {
    private let passphrase = "Encrypted backup fixture"

    @Test func exportedFileRestoresOnAFreshVaultWithoutShowingWords() async throws {
        let source = PreviewWalletServices.make(scenario: PreviewScenario.emptyWalletList.instant())
        let wallet = try await source.wallets.addWallet(name: "Travel", source: .created(
            words: PreviewWalletServices.samplePhrase(.words24), options: .standard
        ))
        let backup = WalletFileBackupModel(wallet: wallet, services: source, didSave: {})
        #expect(!backup.canSave)
        backup.passphrase = passphrase
        #expect(!backup.canSave)
        backup.confirmation = passphrase
        #expect(backup.canSave)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let approval = UserApproval.password(PreviewWalletServices.samplePassword)

        await backup
            .save(approval: .password("wrong password")) {
                Issue.record("Export must require wallet approval"); return url
            }
        #expect(!backup.done)
        await backup.save(approval: approval) { nil }
        #expect(!backup.done)
        #expect(try await source.wallets.wallets().first?.isBackedUp == false)
        await backup.save(approval: approval) { url }
        #expect(backup.done)
        #expect(backup.passphrase.isEmpty)
        #expect(try await source.wallets.wallets().first?.isBackedUp == true)

        let saved = try WalletBackupFile.read(WalletBackupDocument.read(url))
        let key = try WalletBackupFile.passphraseSecret(passphrase, salt: saved.salt)
        let payload = try MacWalletRecoveryFile.decode(saved.unlock(credential: Data(), secret: key).payload)
        let fresh = PreviewWalletServices.make(scenario: PreviewScenario.emptyWalletList.instant())
        let restore = OnboardingModel(mode: .firstWallet, services: fresh) { _ in }
        await restore.choose(.encryptedFile)
        try await restore.confirmFile(payload, generation: restore.confirmationGeneration)
        #expect(restore.step == .confirm)
        #expect(restore.walletName == "Travel")
        await restore.finish()
        let installed = try #require(try await fresh.wallets.wallets().first)
        #expect(installed.accounts == wallet.accounts)
    }

    @Test func requestedKeychainFailureLeavesBackupIncompleteAndCanBeRetried() async throws {
        let services = PreviewWalletServices.make(scenario: PreviewScenario.emptyWalletList.instant())
        let wallet = try await services.wallets.addWallet(name: "Travel", source: .created(
            words: PreviewWalletServices.samplePhrase(.words12), options: .standard
        ))
        var attempts = 0
        var completions = 0
        var savedSalt: Data?
        let backup = WalletFileBackupModel(wallet: wallet, services: services, savePassphrase: { value, salt in
            attempts += 1
            if attempts == 1 { throw WalletBackupFileError.keychain }
            #expect(value == passphrase)
            savedSalt = salt
        }, didSave: { completions += 1 })
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        backup.passphrase = passphrase
        backup.confirmation = passphrase
        backup.saveToKeychain = true
        let approval = UserApproval.password(PreviewWalletServices.samplePassword)
        await backup.save(approval: approval) { url }
        #expect(!backup.done && backup.canSave && completions == 0)
        #expect(backup.message?.contains("Keychain") == true)
        #expect(try await services.wallets.wallets().first?.isBackedUp == false)
        await backup.save(approval: approval) { url }
        #expect(backup.done && completions == 1 && attempts == 2)
        #expect(try await services.wallets.wallets().first?.isBackedUp == true)
        let encrypted = try WalletBackupFile.read(WalletBackupDocument.read(url))
        #expect(savedSalt == encrypted.salt)
        let secret = try WalletBackupFile.passphraseSecret(passphrase, salt: encrypted.salt)
        let opened = try MacWalletRecoveryFile.decode(encrypted.unlock(credential: Data(), secret: secret).payload)
        #expect(opened.name == wallet.name)
    }

    @Test func closedBackupAndMismatchedAccountsCannotCommit() async throws {
        let services = PreviewWalletServices.make(scenario: PreviewScenario.emptyWalletList.instant())
        let words = PreviewWalletServices.samplePhrase(.words12)
        let wallet = try await services.wallets.addWallet(
            name: "Original",
            source: .created(words: words, options: .standard)
        )
        let backup = WalletFileBackupModel(wallet: wallet, services: services, didSave: {})
        backup.passphrase = passphrase
        backup.confirmation = passphrase
        backup.close()
        await backup.save(approval: .password(PreviewWalletServices.samplePassword)) {
            Issue.record("Closed backup opened a save panel")
            return nil
        }
        #expect(!backup.done)
        let model = OnboardingModel(mode: .firstWallet, services: services) { _ in }
        await model.choose(.encryptedFile)
        let file = MacWalletRecoveryFile(
            name: "Mismatch",
            addresses: .init(substrate: nil, evm: nil),
            material: .phrase(words: words, options: .standard)
        )
        await #expect(throws: WalletError.self) {
            try await model.confirmFile(file, generation: model.confirmationGeneration)
        }
        #expect(model.step == .encryptedFile)
        #expect(!model.canFinish)
    }
}
