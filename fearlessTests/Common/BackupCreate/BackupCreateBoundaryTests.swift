import RobinHood
import SoraKeystore
import XCTest
@testable import fearless

@MainActor
final class BackupCreateBoundaryTests: XCTestCase {
    func testEmptyAccountSelectionCannotUploadOrMarkBackedUp() async throws {
        let fixture = try BackupCreateFixture()
        defer { fixture.cleanup() }
        try fixture.start(accounts: [])
        await assertRejected(fixture)
    }

    func testMissingBackupOptionCannotUpload() async throws {
        let fixture = try BackupCreateFixture()
        defer { fixture.cleanup() }
        try fixture.start(options: [])
        await assertRejected(fixture)
    }

    func testDuplicateReferencesToOneSubstrateAccountBackUpItsSeedOnce() async throws {
        let fixture = try BackupCreateFixture()
        defer { fixture.cleanup() }
        let substrate = try fixture.account()
        try fixture.start(accounts: [substrate, substrate])
        await fulfillment(of: [fixture.output.terminal], timeout: 3)
        XCTAssertEqual(fixture.cloud.calls.count, 1)
        XCTAssertEqual(fixture.output.completions, 1)
        XCTAssertEqual(fixture.cloud.calls.first?.account.encryptedSeed?.substrateSeed, Data(repeating: 0x11, count: 32).toHex(includePrefix: true))
    }

    func testSingleChainBackupRemainsExplicitlyUnsupported() async throws {
        let fixture = try BackupCreateFixture()
        defer { fixture.cleanup() }
        let subject = try fixture.make(
            .seed, flow: .single(chain: fixture.substrate, address: "fixture", wallet: fixture.wallet)
        )
        subject.createAndBackupAccount(password: BackupCreateFixture.password)
        await assertRejected(fixture)
    }

    func testMnemonicBackupRequiresBothEcosystemAccounts() async throws {
        let fixture = try BackupCreateFixture()
        defer { fixture.cleanup() }
        try fixture.start(.mnemonic, accounts: [fixture.account()])
        await assertRejected(fixture)
    }

    func testForeignWalletAccountCannotBorrowCapturedWalletSecrets() async throws {
        let fixture = try BackupCreateFixture()
        defer { fixture.cleanup() }
        try fixture.start(accounts: [fixture.account(walletId: "foreign-wallet"), fixture.account(ethereum: true)])
        await assertRejected(fixture)
        XCTAssertTrue(fixture.keychain.reads.isEmpty)
    }

    func testMismatchedAccountChainCannotBeExportedUnderAnotherNetwork() async throws {
        let fixture = try BackupCreateFixture()
        defer { fixture.cleanup() }
        try fixture.start(accounts: [fixture.account(chainId: "foreign-chain"), fixture.account(ethereum: true)])
        await assertRejected(fixture)
        XCTAssertTrue(fixture.keychain.reads.isEmpty)
    }

    func testMismatchedAccountEcosystemCannotChooseAnotherSecretStore() async throws {
        let fixture = try BackupCreateFixture()
        defer { fixture.cleanup() }
        try fixture.start(accounts: [fixture.account(), fixture.account(ethereum: true, ethereumFlag: false)])
        await assertRejected(fixture)
        XCTAssertTrue(fixture.keychain.reads.isEmpty)
    }

    func testForeignAccountUnderSameWalletAndChainCannotBorrowRootSecrets() async throws {
        let fixture = try BackupCreateFixture()
        defer { fixture.cleanup() }
        let reviewed = try fixture.account()
        let foreign = fearless.ChainAccountInfo(chain: reviewed.chain, account: fearless.ChainAccountResponse(
            chainId: reviewed.account.chainId, accountId: Data(repeating: 0x77, count: 32),
            publicKey: Data(repeating: 0x77, count: 32), name: reviewed.account.name,
            cryptoType: reviewed.account.cryptoType, addressPrefix: reviewed.account.addressPrefix,
            isEthereumBased: false, isChainAccount: false, walletId: fixture.wallet.metaId
        ))
        try fixture.start(accounts: [foreign, fixture.account(ethereum: true)])
        await assertRejected(fixture)
        XCTAssertTrue(fixture.keychain.reads.isEmpty)
    }

    func testPincodeAvailabilityUsesOnlyPincodeTag() throws {
        let fixture = try BackupCreateFixture()
        defer { fixture.cleanup() }
        let subject = try fixture.make(.seed)
        XCTAssertFalse(subject.hasPincode())
        fixture.secrets.available = true
        XCTAssertTrue(subject.hasPincode())
        XCTAssertEqual(fixture.secrets.requested, [KeystoreTag.pincode.rawValue, KeystoreTag.pincode.rawValue])
        XCTAssertTrue(fixture.keychain.reads.isEmpty)
    }

    func testPendingAccountCreationCannotEnqueueDuplicateImports() throws {
        let fixture = try BackupCreateFixture()
        defer { fixture.cleanup() }
        fixture.manager.recordOnly = true
        let subject = try fixture.make(.seed)
        let wallet = fixture.wallet
        subject.createAccountUsingOperation(ClosureOperation { wallet })
        subject.createAccountUsingOperation(ClosureOperation { wallet })
        XCTAssertEqual(fixture.manager.batches.count, 1)
        XCTAssertTrue(fixture.repository.saved.isEmpty)
    }

    func testFailedAccountImportReleasesPendingRequestForRetry() async throws {
        let fixture = try BackupCreateFixture()
        defer { fixture.cleanup() }
        let subject = try fixture.make(.seed)
        subject.createAccountUsingOperation(ClosureOperation { throw BackupCreateFixtureError.export })
        await fulfillment(of: [fixture.output.terminal], timeout: 3)
        XCTAssertEqual(fixture.output.errors.count, 1)
        XCTAssertTrue(fixture.output.mainThreadFlags.allSatisfy { $0 })
        fixture.manager.recordOnly = true
        let wallet = fixture.wallet
        subject.createAccountUsingOperation(ClosureOperation { wallet })
        XCTAssertEqual(fixture.manager.batches.count, 2)
        XCTAssertTrue(fixture.repository.saved.isEmpty)
    }

    func testForeignWalletCannotExportMnemonicMaterial() async throws {
        let fixture = try BackupCreateFixture()
        defer { fixture.cleanup() }
        try fixture.start(.mnemonic, accounts: [
            fixture.account(walletId: "foreign-wallet"), fixture.account(ethereum: true)
        ])
        await assertRejected(fixture)
        XCTAssertTrue(fixture.keychain.reads.isEmpty)
    }

    func testForeignWalletCannotExportJsonMaterial() async throws {
        let fixture = try BackupCreateFixture()
        defer { fixture.cleanup() }
        try fixture.start(.keystore, accounts: [
            fixture.account(), fixture.account(ethereum: true, walletId: "foreign-wallet")
        ])
        await assertRejected(fixture)
        XCTAssertTrue(fixture.keychain.reads.isEmpty)
        XCTAssertTrue(fixture.exporter.calls.isEmpty)
    }

    func testAccountDisplayNameDoesNotChangeWalletOwnership() async throws {
        let fixture = try BackupCreateFixture()
        defer { fixture.cleanup() }
        let reviewed = try fixture.account()
        let renamed = fearless.ChainAccountInfo(chain: reviewed.chain, account: fearless.ChainAccountResponse(
            chainId: reviewed.account.chainId, accountId: reviewed.account.accountId,
            publicKey: reviewed.account.publicKey, name: "Earlier display name",
            cryptoType: reviewed.account.cryptoType, addressPrefix: reviewed.account.addressPrefix,
            isEthereumBased: false, isChainAccount: false, walletId: fixture.wallet.metaId
        ))
        try fixture.start(accounts: [renamed])
        await fulfillment(of: [fixture.output.terminal], timeout: 3)
        XCTAssertEqual(fixture.output.completions, 1)
        XCTAssertTrue(fixture.output.errors.isEmpty)
        XCTAssertEqual(fixture.cloud.calls.count, 1)
    }

    private func assertRejected(_ fixture: BackupCreateFixture) async {
        await fulfillment(of: [fixture.output.terminal], timeout: 3)
        XCTAssertEqual(fixture.output.errors.count, 1)
        XCTAssertEqual(fixture.output.completions, 0)
        XCTAssertTrue(fixture.cloud.calls.isEmpty)
        XCTAssertTrue(fixture.repository.saved.isEmpty)
    }
}
