import SSFModels
import XCTest
@testable import fearless

@MainActor
final class BackupWalletReplacementContractTests: XCTestCase {
    func testReplacedAccountWarningPrecedesCloudLoading() throws {
        let fixture = try replacementFixture()
        fixture.presenter.viewDidAppear()
        XCTAssertEqual(fixture.router.sheets.count, 1)
        XCTAssertEqual(fixture.interactor.refreshes, 0)
        XCTAssertEqual(fixture.view?.loadingStarts, 0)
    }

    func testWarningDismissalLoadsCloudAccountsWithoutRepeatingTheWarning() throws {
        let fixture = try replacementFixture()
        fixture.presenter.viewDidAppear()
        fixture.router.sheets[0].dismissCompletion?()
        XCTAssertEqual(fixture.router.sheets.count, 1)
        XCTAssertEqual(fixture.interactor.refreshes, 1)
        XCTAssertEqual(fixture.view?.loadingStarts, 1)
    }

    func testBackingUpReplacedAccountsRoutesTheExactWalletWithoutCloudLoading() throws {
        let fixture = try replacementFixture()
        fixture.presenter.viewDidAppear()
        let alert = fixture.router.sheets[0]
        try XCTUnwrap(alert.actions.first?.handler)()
        alert.dismissCompletion?()
        XCTAssertEqual(fixture.router.details.map(\.metaId), [fixture.wallet.metaId])
        XCTAssertEqual(fixture.interactor.refreshes, 0)
    }

    func testSingleReplacedAccountWarningIdentifiesItsNetworkAndAddress() throws {
        let fixture = try replacementFixture()
        let chain = PolkaswapContractFixture().chain
        fixture.presenter.didReceive(chains: [chain])
        fixture.presenter.viewDidAppear()
        let account = try XCTUnwrap(fixture.wallet.chainAccounts.first)
        let format: fearless.ChainFormat = chain.chainFormat
        let address = try account.accountId.toAddress(using: format)
        let message = try XCTUnwrap(fixture.router.sheets.first?.message)
        XCTAssertTrue(message.contains(chain.name))
        XCTAssertTrue(message.contains(address))
    }

    func testUnknownReplacedNetworkUsesTheGeneralWarning() throws {
        let fixture = try replacementFixture()
        fixture.presenter.viewDidAppear()
        XCTAssertEqual(
            fixture.router.sheets.first?.message,
            R.string.localizable.backupWalletReplaceSeveralAlert(preferredLanguages: ["en"])
        )
    }

    private func replacementFixture() throws -> BackupWalletContractFixture {
        let chain = PolkaswapContractFixture().chain
        let account = ChainAccountModel(
            chainId: chain.chainId, accountId: Data(repeating: 3, count: 32),
            publicKey: Data(repeating: 4, count: 32), cryptoType: 0, ethereumBased: false
        )
        return try BackupWalletContractFixture(wallet: AccountGenerator.generateMetaAccount(with: [account]))
    }
}
