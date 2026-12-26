import SSFModels
import XCTest
@testable import fearless

@MainActor
final class ChainAccountIdentityContractTests: XCTestCase {
    func testSameWalletDedicatedAccountReplacementClearsOldAmounts() async throws {
        let fixture = try ChainAccountContractFixture()
        try await fixture.ready()
        let wallet = replacement(fixture)
        XCTAssertEqual(wallet.metaId, fixture.wallet.metaId)
        XCTAssertNotEqual(try fixture.accountId(wallet), try fixture.accountId())
        fixture.presenter.didReceiveWallet(wallet: wallet)
        await fixture.flush()
        XCTAssertNil(fixture.view.balances.last ?? nil)
    }

    func testHeldExportCannotUseReplacementAccountInSameWallet() throws {
        let fixture = try ChainAccountContractFixture()
        fixture.presenter.didReceiveExportOptions(options: [.seed])
        let callback = try XCTUnwrap(fixture.router.actionCallbacks.last)
        fixture.presenter.didReceiveWallet(wallet: replacement(fixture))
        callback(0)
        XCTAssertTrue(fixture.router.exports.isEmpty)
    }

    func testRenamePreservesHeldActionForSameAccountIdentity() throws {
        let fixture = try ChainAccountContractFixture()
        fixture.presenter.didReceiveExportOptions(options: [.seed])
        let callback = try XCTUnwrap(fixture.router.actionCallbacks.last)
        fixture.presenter.didReceiveWallet(wallet: fixture.wallet.replacingName("Renamed"))
        callback(0)
        XCTAssertEqual(fixture.router.exports.count, 1)
        XCTAssertEqual(
            fixture.router.exports.first?.address,
            fixture.wallet.fetch(for: fixture.asset.chain.accountRequest())?.toAddress()
        )
    }

    func testReplacementAccountAcceptsFreshCurrentBalance() async throws {
        let fixture = try ChainAccountContractFixture()
        try await fixture.ready()
        let wallet = replacement(fixture)
        fixture.presenter.didReceiveWallet(wallet: wallet)
        fixture.presenter.didReceiveWalletBalancesResult(.success([wallet.metaId: fixture.balances()]))
        fixture.presenter.didReceiveAssetFrozen(0)
        fixture.presenter.didReceiveBalanceLocks(0)
        fixture.presenter.didReceive(
            accountInfo: AccountInfo(ethBalance: 1234),
            for: fixture.asset,
            accountId: try fixture.accountId(wallet)
        )
        await fixture.flush()
        XCTAssertEqual(fixture.amounts().free, "12.34")
    }

    func testRemovedAccountCannotRepopulateBalanceAfterSameWalletReplacement() async throws {
        let fixture = try ChainAccountContractFixture()
        try await fixture.ready()
        fixture.presenter.didReceiveWallet(wallet: replacement(fixture))
        fixture.presenter.didReceive(
            accountInfo: AccountInfo(ethBalance: 99999),
            for: fixture.asset,
            accountId: try fixture.accountId()
        )
        await fixture.flush()
        XCTAssertNil(fixture.view.balances.last ?? nil)
    }

    private func replacement(_ fixture: ChainAccountContractFixture) -> MetaAccountModel {
        let account = ChainAccountModel(
            chainId: fixture.asset.chain.chainId,
            accountId: Data(repeating: 0x77, count: 32),
            publicKey: Data(repeating: 0x77, count: 32),
            cryptoType: 0,
            ethereumBased: false
        )
        return fixture.wallet.replacingChainAccounts([account])
    }
}
