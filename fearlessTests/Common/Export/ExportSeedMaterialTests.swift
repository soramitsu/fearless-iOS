import SoraKeystore
import XCTest
@testable import fearless

@MainActor
final class ExportSeedMaterialTests: XCTestCase {
    func testWalletExportPreservesBothEcosystemsAndDerivationPolicy() async throws {
        let fixture = try ExportMaterialFixture()
        defer { fixture.cleanup() }
        try fixture.seed.fetchExportDataForWallet(fixture.backup.wallet, accounts: fixture.backup.accounts())
        await fulfillment(of: [fixture.output.terminal], timeout: 3)
        let seeds = try XCTUnwrap(fixture.output.seeds.first)
        XCTAssertEqual(seeds.map(\.seed), [Data(repeating: 0x11, count: 32), Data(repeating: 0x22, count: 32)])
        XCTAssertEqual(seeds.map(\.derivationPath), ["//reviewed", nil])
        XCTAssertEqual(seeds.map(\.cryptoType), [.sr25519, .ecdsa])
        XCTAssertTrue(fixture.output.mainThreadFlags.allSatisfy { $0 })
        XCTAssertTrue(fixture.backup.repository.saved.isEmpty)
    }

    func testWalletMissingEd25519SeedUsesSupportedSecretKey() async throws {
        let fixture = try ExportMaterialFixture(crypto: .ed25519)
        defer { fixture.cleanup() }
        fixture.backup.keychain.values.removeValue(forKey: fixture.backup.substrateSeedTag)
        fixture.backup.keychain.values[fixture.backup.substrateKeyTag] = Data(repeating: 0x33, count: 32)
        try fixture.seed.fetchExportDataForWallet(fixture.backup.wallet, accounts: [fixture.backup.account()])
        await fulfillment(of: [fixture.output.terminal], timeout: 3)
        XCTAssertEqual(fixture.output.seeds.first?.first?.seed, Data(repeating: 0x33, count: 32))
        XCTAssertTrue(fixture.output.errors.isEmpty)
    }

    func testUnsupportedSr25519SecretKeyCannotBecomeSeed() async throws {
        let fixture = try ExportMaterialFixture()
        defer { fixture.cleanup() }
        fixture.backup.keychain.values.removeValue(forKey: fixture.backup.substrateSeedTag)
        fixture.backup.keychain.values[fixture.backup.substrateKeyTag] = Data(repeating: 0x33, count: 64)
        try fixture.seed.fetchExportDataForWallet(fixture.backup.wallet, accounts: [fixture.backup.account()])
        await assertRejected(fixture)
        XCTAssertFalse(fixture.backup.keychain.reads.contains(fixture.backup.substrateKeyTag))
    }

    func testSeedReadFailureIsReportedInsteadOfFallbackOrPartialSuccess() async throws {
        let fixture = try ExportMaterialFixture(crypto: .ed25519)
        defer { fixture.cleanup() }
        fixture.backup.keychain.failures[fixture.backup.substrateSeedTag] = BackupCreateFixtureError.export
        fixture.backup.keychain.values[fixture.backup.substrateKeyTag] = Data(repeating: 0x33, count: 32)
        try fixture.seed.fetchExportDataForWallet(fixture.backup.wallet, accounts: [fixture.backup.account()])
        await assertRejected(fixture)
        XCTAssertTrue(fixture.output.errors.first is BackupCreateFixtureError)
        XCTAssertFalse(fixture.backup.keychain.reads.contains(fixture.backup.substrateKeyTag))
    }

    func testMissingSecondSeedIsNamedWhenShowingAReviewedPartialExport() async throws {
        let fixture = try ExportMaterialFixture()
        defer { fixture.cleanup() }
        fixture.backup.keychain.values.removeValue(forKey: fixture.backup.ethereumSeedTag)
        try fixture.seed.fetchExportDataForWallet(fixture.backup.wallet, accounts: fixture.backup.accounts())
        await fulfillment(of: [fixture.output.terminal], timeout: 3)
        XCTAssertEqual(fixture.output.seeds.first?.map(\.chain.chainId), [fixture.backup.substrate.chainId])
        XCTAssertEqual(fixture.output.missingSeeds.map(\.chain.chainId), [fixture.backup.ethereum.chainId])
        XCTAssertTrue(fixture.marker.saved.isEmpty)
    }

    func testForeignWalletSelectionCannotBorrowRootSeed() async throws {
        let fixture = try ExportMaterialFixture()
        defer { fixture.cleanup() }
        try fixture.seed.fetchExportDataForWallet(fixture.backup.wallet, accounts: [
            fixture.backup.account(), fixture.backup.account(ethereum: true, walletId: "foreign")
        ])
        await assertRejected(fixture)
        XCTAssertTrue(fixture.backup.keychain.reads.isEmpty)
    }

    func testMismatchedChainCannotChooseAnotherSeedStore() async throws {
        let fixture = try ExportMaterialFixture()
        defer { fixture.cleanup() }
        try fixture.seed.fetchExportDataForWallet(
            fixture.backup.wallet, accounts: [fixture.backup.account(chainId: "foreign")]
        )
        await assertRejected(fixture)
        XCTAssertTrue(fixture.backup.keychain.reads.isEmpty)
    }

    func testEmptySelectionCannotReportSuccessfulExport() async throws {
        let fixture = try ExportMaterialFixture()
        defer { fixture.cleanup() }
        fixture.seed.fetchExportDataForWallet(fixture.backup.wallet, accounts: [])
        await assertRejected(fixture)
    }

    func testAddressExportReadsSelectedRootSeed() async throws {
        let fixture = try ExportMaterialFixture()
        defer { fixture.cleanup() }
        let address = try XCTUnwrap(fixture.backup.account().account.toAddress())
        fixture.seed.fetchExportDataForAddress(address, chain: fixture.backup.substrate, wallet: fixture.backup.wallet)
        await fulfillment(of: [fixture.output.terminal], timeout: 3)
        XCTAssertEqual(fixture.output.seeds.first?.first?.seed, Data(repeating: 0x11, count: 32))
        XCTAssertEqual(fixture.output.seeds.first?.first?.derivationPath, "//reviewed")
        XCTAssertTrue(fixture.output.mainThreadFlags.allSatisfy { $0 })
    }

    func testAddressExportUsesSupportedEd25519KeyFallback() async throws {
        let fixture = try ExportMaterialFixture(crypto: .ed25519)
        defer { fixture.cleanup() }
        let address = try XCTUnwrap(fixture.backup.account().account.toAddress())
        fixture.backup.keychain.values.removeValue(forKey: fixture.backup.substrateSeedTag)
        fixture.backup.keychain.values[fixture.backup.substrateKeyTag] = Data(repeating: 0x33, count: 32)
        fixture.seed.fetchExportDataForAddress(address, chain: fixture.backup.substrate, wallet: fixture.backup.wallet)
        await fulfillment(of: [fixture.output.terminal], timeout: 3)
        XCTAssertEqual(fixture.output.seeds.first?.first?.seed, Data(repeating: 0x33, count: 32))
        XCTAssertTrue(fixture.output.errors.isEmpty)
    }

    func testAddressExportUsesMatchedDedicatedAccountRatherThanRootAccountId() async throws {
        let fixture = try ExportMaterialFixture()
        defer { fixture.cleanup() }
        let account = try fixture.alternateAccount()
        let wallet = fixture.backup.wallet.replacingChainAccounts([account])
        let tag = fearless.KeystoreTagV2.substrateSeedTagForMetaId(wallet.metaId, accountId: account.accountId)
        fixture.backup.keychain.values[tag] = Data(repeating: 0x77, count: 32)
        let address = try AddressFactory.address(for: account.accountId, chain: fixture.backup.substrate)
        fixture.seed.fetchExportDataForAddress(address, chain: fixture.backup.substrate, wallet: wallet)
        await fulfillment(of: [fixture.output.terminal], timeout: 3)
        XCTAssertEqual(fixture.output.seeds.first?.first?.seed, Data(repeating: 0x77, count: 32))
        XCTAssertTrue(fixture.output.errors.isEmpty)
        XCTAssertFalse(fixture.backup.keychain.reads.contains(fixture.backup.substrateSeedTag))
    }

    func testUnknownAddressRejectsBeforeReadingSecrets() async throws {
        let fixture = try ExportMaterialFixture()
        defer { fixture.cleanup() }
        fixture.seed.fetchExportDataForAddress(
            "unknown",
            chain: fixture.backup.substrate,
            wallet: fixture.backup.wallet
        )
        await assertRejected(fixture)
        XCTAssertTrue(fixture.output.errors.first is ExportSeedInteractorError)
        XCTAssertTrue(fixture.backup.keychain.reads.isEmpty)
    }

    func testBackupMarkNotifiesOnlyAfterPersistenceSucceeds() async throws {
        let fixture = try ExportMaterialFixture()
        defer { fixture.cleanup() }
        fixture.seed.didBackupSeed(wallet: fixture.backup.wallet) { result in
            if case let .failure(error) = result { XCTFail("Unexpected failure: \(error)") }
            fixture.output.terminal.fulfill()
        }
        await fulfillment(of: [fixture.output.terminal], timeout: 3)
        XCTAssertEqual(fixture.marker.saved, [fixture.backup.wallet.replacingIsBackuped(true)])
        XCTAssertEqual(fixture.events.events.count, 1)
        XCTAssertTrue(fixture.output.errors.isEmpty)
    }

    func testFailedBackupMarkDoesNotPublishSuccessfulWalletChange() async throws {
        let fixture = try ExportMaterialFixture()
        defer { fixture.cleanup() }
        fixture.marker.failure = BackupCreateFixtureError.repository
        fixture.seed.didBackupSeed(wallet: fixture.backup.wallet) { result in
            guard case .failure = result else { return XCTFail("Expected backup failure") }
            fixture.output.terminal.fulfill()
        }
        await fulfillment(of: [fixture.output.terminal], timeout: 3)
        XCTAssertTrue(fixture.marker.saved.isEmpty)
        XCTAssertTrue(fixture.events.events.isEmpty)
    }

    private func assertRejected(_ fixture: ExportMaterialFixture) async {
        await fulfillment(of: [fixture.output.terminal], timeout: 3)
        XCTAssertEqual(fixture.output.errors.count, 1)
        XCTAssertTrue(fixture.output.seeds.isEmpty)
        XCTAssertTrue(fixture.backup.repository.saved.isEmpty)
    }
}
