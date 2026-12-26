import SSFModels
import XCTest
@testable import fearless

@MainActor
final class BackupWalletExportContractTests: XCTestCase {
    func testMnemonicRowRoutesTheExactWalletAndItsRootChainAccount() throws {
        try assertExport(option: .mnemonic, kind: "mnemonic")
    }

    func testSeedRowRoutesTheExactWalletAndItsRootChainAccount() throws {
        try assertExport(option: .seed, kind: "seed")
    }

    func testKeystoreRowRoutesTheExactWalletAndItsRootChainAccount() throws {
        try assertExport(option: .keystore, kind: "keystore")
    }

    func testReplacedChainAccountsAreExcludedFromRootWalletExport() throws {
        let chain = PolkaswapContractFixture().chain
        let replaced = ChainAccountModel(
            chainId: chain.chainId, accountId: Data(repeating: 7, count: 32),
            publicKey: Data(repeating: 8, count: 32), cryptoType: 0, ethereumBased: false
        )
        let fixture = try BackupWalletContractFixture(
            wallet: AccountGenerator
                .generateMetaAccount(with: [replaced])
        )
        fixture.presenter.didReceive(chains: [chain])
        fixture.presenter.didReceive(options: [.seed])
        fixture.select(0)
        let route = try XCTUnwrap(fixture.router.exports.first)
        guard case let .multiple(wallet, accounts) = route.flow
        else { return XCTFail("Expected root wallet export") }
        XCTAssertEqual(wallet.metaId, fixture.wallet.metaId)
        XCTAssertTrue(accounts.isEmpty)
    }

    func testReplacingOptionsChangesTheSelectedExportRoute() throws {
        let fixture = try BackupWalletContractFixture()
        fixture.presenter.didReceive(options: [.mnemonic])
        fixture.presenter.didReceive(options: [.keystore])
        fixture.select(0)
        XCTAssertEqual(fixture.router.exports.map(\.kind), ["keystore"])
    }

    func testHeaderAndLogoutSectionsCannotStartBackup() throws {
        let fixture = try BackupWalletContractFixture()
        fixture.presenter.didReceive(options: [.seed])
        fixture.receiveAccounts([])
        fixture.select(0, section: 0)
        fixture.select(0, section: 2)
        XCTAssertTrue(fixture.router.exports.isEmpty)
        XCTAssertTrue(fixture.router.passwords.isEmpty)
        XCTAssertTrue(fixture.router.sheets.isEmpty)
    }

    func testUnavailableCloudRowCannotStartBackupBeforeAccountsArrive() throws {
        let fixture = try BackupWalletContractFixture()
        fixture.presenter.didReceive(options: [.seed])
        fixture.select(1)
        XCTAssertTrue(fixture.router.passwords.isEmpty)
        XCTAssertEqual(fixture.interactor.removals, 0)
    }

    func testOutOfBoundsRowCannotBecomeTheCloudAction() throws {
        let fixture = try BackupWalletContractFixture()
        fixture.presenter.didReceive(options: [.seed])
        fixture.receiveAccounts([])
        fixture.select(999)
        XCTAssertTrue(fixture.router.passwords.isEmpty)
        XCTAssertTrue(fixture.router.sheets.isEmpty)
    }

    func testAvailableCloudRowForwardsWalletAccountsOptionsAndCompletion() throws {
        let fixture = try BackupWalletContractFixture()
        let chain = PolkaswapContractFixture().chain
        fixture.presenter.didReceive(chains: [chain])
        fixture.presenter.didReceive(options: [.seed, .keystore])
        fixture.receiveAccounts([])
        fixture.select(2)
        let route = try XCTUnwrap(fixture.router.passwords.first)
        XCTAssertEqual(fixture.router.passwords.count, 1)
        XCTAssertEqual(route.wallet.metaId, fixture.wallet.metaId)
        XCTAssertEqual(route.accounts.map { $0.chain.chainId }, [chain.chainId])
        XCTAssertTrue(route.accounts.allSatisfy { $0.matchesWallet(fixture.wallet) })
        XCTAssertEqual(route.options, [.seed, .keystore])
        XCTAssertTrue(route.output === fixture.presenter)
    }

    private func assertExport(option: ExportOption, kind: String) throws {
        let fixture = try BackupWalletContractFixture()
        let chain = PolkaswapContractFixture().chain
        fixture.presenter.didReceive(chains: [chain])
        fixture.presenter.didReceive(options: [option])
        fixture.select(0)
        XCTAssertEqual(fixture.router.exports.count, 1)
        let route = try XCTUnwrap(fixture.router.exports.first)
        XCTAssertEqual(route.kind, kind)
        guard case let .multiple(wallet, accounts) = route.flow else { return XCTFail("Expected multiple export") }
        XCTAssertEqual(wallet.metaId, fixture.wallet.metaId)
        XCTAssertEqual(accounts.map { $0.chain.chainId }, [chain.chainId])
        XCTAssertTrue(accounts.allSatisfy { $0.matchesWallet(fixture.wallet) })
        XCTAssertTrue(fixture.router.passwords.isEmpty)
    }
}
