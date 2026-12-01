import XCTest
@testable import fearless

@MainActor
final class ExportMnemonicMaterialTests: XCTestCase {
    private let zeroEntropyMnemonic = Array(repeating: "abandon", count: 11).joined(separator: " ") + " about"

    func testWalletMnemonicRetainsBothPathsAndEthereumCryptoPolicy() async throws {
        let fixture = try ExportMaterialFixture(mnemonic: true)
        defer { fixture.cleanup() }
        try fixture.mnemonic.fetchExportDataForWallet(
            wallet: fixture.backup.wallet,
            accounts: fixture.backup.accounts()
        )
        await fulfillment(of: [fixture.output.terminal], timeout: 3)
        let models = try XCTUnwrap(fixture.output.mnemonics.first)
        XCTAssertEqual(models.map { $0.mnemonic.toString() }, [zeroEntropyMnemonic, zeroEntropyMnemonic])
        XCTAssertEqual(models.map(\.derivationPath), ["//reviewed", "m/44'/60'/0'/0/7"])
        XCTAssertEqual(models.map(\.cryptoType), [.sr25519, nil])
        XCTAssertTrue(fixture.backup.repository.saved.isEmpty)
    }

    func testForeignWalletCannotBorrowCapturedEntropy() async throws {
        let fixture = try ExportMaterialFixture(mnemonic: true)
        defer { fixture.cleanup() }
        try fixture.mnemonic.fetchExportDataForWallet(wallet: fixture.backup.wallet, accounts: [
            fixture.backup.account(), fixture.backup.account(ethereum: true, walletId: "foreign")
        ])
        await assertRejected(fixture)
        XCTAssertTrue(fixture.backup.keychain.reads.isEmpty)
    }

    func testEmptySelectionCannotReportSuccessfulMnemonicExport() async throws {
        let fixture = try ExportMaterialFixture(mnemonic: true)
        defer { fixture.cleanup() }
        fixture.mnemonic.fetchExportDataForWallet(wallet: fixture.backup.wallet, accounts: [])
        await assertRejected(fixture)
    }

    func testEntropyFailureIsReportedRatherThanSuccessfulEmptyExport() async throws {
        let fixture = try ExportMaterialFixture(mnemonic: true)
        defer { fixture.cleanup() }
        fixture.backup.keychain.failures[fixture.backup.entropyTag] = BackupCreateFixtureError.export
        try fixture.mnemonic.fetchExportDataForWallet(
            wallet: fixture.backup.wallet,
            accounts: fixture.backup.accounts()
        )
        await assertRejected(fixture)
        XCTAssertTrue(fixture.output.errors.first is BackupCreateFixtureError)
    }

    func testSecondPathReadFailureNamesTheOmittedAccountAndPreventsBackupProof() async throws {
        let fixture = try ExportMaterialFixture(mnemonic: true)
        defer { fixture.cleanup() }
        fixture.backup.keychain.failures[fixture.backup.ethereumPathTag] = BackupCreateFixtureError.export
        try fixture.mnemonic.fetchExportDataForWallet(
            wallet: fixture.backup.wallet,
            accounts: fixture.backup.accounts()
        )
        await fulfillment(of: [fixture.output.terminal], timeout: 3)
        XCTAssertEqual(fixture.output.mnemonics.first?.count, 1)
        XCTAssertEqual(fixture.output.missingMnemonics.map(\.chain.chainId), [fixture.backup.ethereum.chainId])
        XCTAssertNil(fixture.output.mnemonics.first?.first?.backupProof)
    }

    func testMissingOptionalPathStillExportsValidMnemonic() async throws {
        let fixture = try ExportMaterialFixture(mnemonic: true, path: "")
        defer { fixture.cleanup() }
        fixture.backup.keychain.values.removeValue(forKey: fixture.backup.substratePathTag)
        try fixture.mnemonic.fetchExportDataForWallet(
            wallet: fixture.backup.wallet,
            accounts: [fixture.backup.account()]
        )
        await fulfillment(of: [fixture.output.terminal], timeout: 3)
        XCTAssertEqual(fixture.output.mnemonics.first?.first?.mnemonic.toString(), zeroEntropyMnemonic)
        XCTAssertNil(fixture.output.mnemonics.first?.first?.derivationPath)
    }

    func testAddressMnemonicUsesMatchedDedicatedAccountEntropy() async throws {
        let fixture = try ExportMaterialFixture(mnemonic: true)
        defer { fixture.cleanup() }
        let account = try fixture.alternateAccount(mnemonic: true)
        let wallet = fixture.backup.wallet.replacingChainAccounts([account])
        let tag = fearless.KeystoreTagV2.entropyTagForMetaId(wallet.metaId, accountId: account.accountId)
        fixture.backup.keychain.values[tag] = Data(repeating: 0, count: 16)
        let address = try AddressFactory.address(for: account.accountId, chain: fixture.backup.substrate)
        fixture.mnemonic.fetchExportDataForAddress(address, chain: fixture.backup.substrate, wallet: wallet)
        await fulfillment(of: [fixture.output.terminal], timeout: 3)
        XCTAssertEqual(fixture.output.mnemonics.first?.first?.mnemonic.toString(), zeroEntropyMnemonic)
        XCTAssertTrue(fixture.output.errors.isEmpty)
        XCTAssertFalse(fixture.backup.keychain.reads.contains(fixture.backup.entropyTag))
    }

    func testUnknownAddressCannotReadMnemonicMaterial() async throws {
        let fixture = try ExportMaterialFixture(mnemonic: true)
        defer { fixture.cleanup() }
        fixture.mnemonic.fetchExportDataForAddress(
            "unknown", chain: fixture.backup.substrate, wallet: fixture.backup.wallet
        )
        await assertRejected(fixture)
        XCTAssertTrue(fixture.backup.keychain.reads.isEmpty)
    }

    private func assertRejected(_ fixture: ExportMaterialFixture) async {
        await fulfillment(of: [fixture.output.terminal], timeout: 3)
        XCTAssertEqual(fixture.output.errors.count, 1)
        XCTAssertTrue(fixture.output.mnemonics.isEmpty)
        XCTAssertTrue(fixture.backup.repository.saved.isEmpty)
    }
}
