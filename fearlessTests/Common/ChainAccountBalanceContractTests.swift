import BigInt
import SSFModels
import XCTest
@testable import fearless

@MainActor
final class ChainAccountBalanceContractTests: XCTestCase {
    func testInitialPartialDataKeepsBalanceLoading() async throws {
        let fixture = try ChainAccountContractFixture()
        fixture.presenter.didReceiveBalanceLocks(3)
        await fixture.flush()
        XCTAssertNil(fixture.view.balances.last ?? nil)
    }

    func testAllBalanceInputsPublishTransferredAndLockedAmounts() async throws {
        let fixture = try ChainAccountContractFixture()
        try await fixture.ready()
        XCTAssertEqual(fixture.amounts().free, "80")
        XCTAssertEqual(fixture.amounts().locked, "23")
        XCTAssertTrue((fixture.view.balances.last ?? nil)?.hasLockedTokens == true)
    }

    func testNilLocksAndFrozenAmountsBecomeZeroAfterDelivery() async throws {
        let fixture = try ChainAccountContractFixture()
        try await fixture.ready(frozen: nil, locked: nil)
        XCTAssertEqual(fixture.amounts().free, "100")
        XCTAssertEqual(fixture.amounts().locked, "0")
        XCTAssertFalse((fixture.view.balances.last ?? nil)?.hasLockedTokens ?? true)
    }

    func testZeroBalanceNeverInventsFunds() async throws {
        let fixture = try ChainAccountContractFixture()
        try await fixture.ready(raw: 0, frozen: 0, locked: 0)
        XCTAssertEqual(fixture.amounts().free, "0")
        XCTAssertEqual(fixture.amounts().locked, "0")
    }

    func testFrozenAmountCannotMakeSpendableBalanceNegative() async throws {
        let fixture = try ChainAccountContractFixture()
        try await fixture.ready(raw: 100, frozen: 3, locked: 0)
        XCTAssertEqual(fixture.amounts().free, "0")
        XCTAssertEqual(fixture.amounts().locked, "3")
    }

    func testRawAmountUsesCurrentAssetPrecisionOnce() async throws {
        let fixture = try ChainAccountContractFixture(asset: ChainAccountContractFixture.asset(precision: 12))
        try await fixture.ready(raw: 1_250_000_000_000, frozen: 0, locked: 0)
        XCTAssertEqual(fixture.amounts().free, "1.25")
    }

    func testAggregateBalanceForExactAccountOverridesEarlierIndividualSnapshot() async throws {
        let fixture = try ChainAccountContractFixture()
        try await fixture.ready(frozen: 0, locked: 0)
        let key = fixture.asset.uniqueKey(accountId: try fixture.accountId())
        fixture.presenter
            .didReceiveWalletBalancesResult(.success([fixture.wallet.metaId: fixture
                    .balances(accountInfos: [key: AccountInfo(ethBalance: 12500)])]))
        await fixture.flush()
        XCTAssertEqual(fixture.amounts().free, "125")
    }

    func testAggregateBalanceForAnotherAssetDoesNotOverrideCurrentBalance() async throws {
        let fixture = try ChainAccountContractFixture()
        try await fixture.ready(frozen: 0, locked: 0)
        let other = ChainAccountContractFixture.asset(id: "other")
        let key = other.uniqueKey(accountId: try fixture.accountId())
        fixture.presenter
            .didReceiveWalletBalancesResult(.success([fixture.wallet.metaId: fixture
                    .balances(accountInfos: [key: AccountInfo(ethBalance: 99999)])]))
        await fixture.flush()
        XCTAssertEqual(fixture.amounts().free, "100")
    }

    func testAggregateBalanceForAnotherAccountDoesNotOverrideCurrentBalance() async throws {
        let fixture = try ChainAccountContractFixture()
        try await fixture.ready(frozen: 0, locked: 0)
        let key = fixture.asset.uniqueKey(accountId: Data(repeating: 0xEE, count: 32))
        fixture.presenter
            .didReceiveWalletBalancesResult(.success([fixture.wallet.metaId: fixture
                    .balances(accountInfos: [key: AccountInfo(ethBalance: 99999)])]))
        await fixture.flush()
        XCTAssertEqual(fixture.amounts().free, "100")
    }

    func testForeignChainCallbackCannotReplaceCurrentBalance() async throws {
        let fixture = try ChainAccountContractFixture()
        try await fixture.ready(frozen: 0, locked: 0)
        fixture.presenter.didReceive(
            accountInfo: AccountInfo(ethBalance: 99999),
            for: ChainAccountContractFixture.asset(chain: "foreign"),
            accountId: try fixture.accountId()
        )
        await fixture.flush()
        XCTAssertEqual(fixture.amounts().free, "100")
    }

    func testSameChainDifferentAssetCallbackCannotReplaceCurrentBalance() async throws {
        let fixture = try ChainAccountContractFixture()
        try await fixture.ready(frozen: 0, locked: 0)
        fixture.presenter.didReceive(
            accountInfo: AccountInfo(ethBalance: 99999),
            for: ChainAccountContractFixture.asset(id: "other"),
            accountId: try fixture.accountId()
        )
        await fixture.flush()
        XCTAssertEqual(fixture.amounts().free, "100")
    }

    func testForeignAccountCallbackCannotReplaceCurrentBalance() async throws {
        let fixture = try ChainAccountContractFixture()
        try await fixture.ready(frozen: 0, locked: 0)
        fixture.presenter.didReceive(
            accountInfo: AccountInfo(ethBalance: 99999),
            for: fixture.asset,
            accountId: Data(repeating: 0xEE, count: 32)
        )
        await fixture.flush()
        XCTAssertEqual(fixture.amounts().free, "100")
    }

    func testCurrentAccountRefreshIsAccepted() async throws {
        let fixture = try ChainAccountContractFixture()
        try await fixture.ready(frozen: 0, locked: 0)
        fixture.presenter.didReceive(
            accountInfo: AccountInfo(ethBalance: 1234),
            for: fixture.asset,
            accountId: try fixture.accountId()
        )
        await fixture.flush()
        XCTAssertEqual(fixture.amounts().free, "12.34")
    }

    func testWalletReplacementClearsPreviousWalletAmounts() async throws {
        let fixture = try ChainAccountContractFixture()
        try await fixture.ready()
        fixture.presenter.didReceiveWallet(wallet: AccountGenerator.generateMetaAccount())
        await fixture.flush()
        XCTAssertNil(fixture.view.balances.last ?? nil)
    }

    func testSameWalletMetadataRefreshPreservesBalance() async throws {
        let fixture = try ChainAccountContractFixture()
        try await fixture.ready()
        let wallet = fixture.wallet.replacingName("Renamed")
        fixture.presenter.didReceiveWallet(wallet: wallet)
        await fixture.flush()
        XCTAssertEqual(fixture.amounts().free, "80")
        XCTAssertEqual(fixture.view.lastModel?.walletName, "Renamed")
    }

    func testAssetReplacementClearsAmountsInPreviousTokenUnits() async throws {
        let fixture = try ChainAccountContractFixture()
        try await fixture.ready()
        fixture.interactor.chainAsset = ChainAccountContractFixture.asset(id: "other", precision: 12)
        fixture.presenter.didUpdate(chainAsset: fixture.asset)
        await fixture.flush()
        XCTAssertNil(fixture.view.balances.last ?? nil)
    }

    func testQueuedOldBalanceCannotReappearAfterWalletReplacement() async throws {
        let fixture = try ChainAccountContractFixture()
        try await fixture.ready()
        fixture.presenter.didReceive(
            accountInfo: AccountInfo(ethBalance: 50000),
            for: fixture.asset,
            accountId: try fixture.accountId()
        )
        fixture.presenter.didReceiveWallet(wallet: AccountGenerator.generateMetaAccount())
        await fixture.flush()
        XCTAssertNil(fixture.view.balances.last ?? nil)
    }

    func testOldWalletBalanceAfterReplacementIsIgnored() async throws {
        let fixture = try ChainAccountContractFixture()
        try await fixture.ready()
        let oldId = try fixture.accountId()
        fixture.presenter.didReceiveWallet(wallet: AccountGenerator.generateMetaAccount())
        fixture.presenter.didReceive(accountInfo: AccountInfo(ethBalance: 99999), for: fixture.asset, accountId: oldId)
        await fixture.flush()
        XCTAssertNil(fixture.view.balances.last ?? nil)
    }

    func testFrozenFailureClearsOnlyFrozenValueAndLogs() async throws {
        let fixture = try ChainAccountContractFixture()
        try await fixture.ready()
        fixture.presenter.didReceiveAssetFrozenError(URLError(.badServerResponse))
        await fixture.flush()
        XCTAssertEqual(fixture.amounts().free, "100")
        XCTAssertEqual(fixture.amounts().locked, "3")
        XCTAssertEqual(fixture.logger.errors.count, 1)
    }

    func testLocksFailureClearsOnlyLocksAndLogs() async throws {
        let fixture = try ChainAccountContractFixture()
        try await fixture.ready()
        fixture.presenter.didReceiveBalanceLocksError(URLError(.badServerResponse))
        await fixture.flush()
        XCTAssertEqual(fixture.amounts().free, "80")
        XCTAssertEqual(fixture.amounts().locked, "20")
        XCTAssertEqual(fixture.logger.errors.count, 1)
    }

    func testWalletBalanceFailureCanRecoverOnNextSnapshot() async throws {
        let fixture = try ChainAccountContractFixture()
        try await fixture.ready(frozen: 0, locked: 0)
        fixture.presenter.didReceiveWalletBalancesResult(.failure(URLError(.notConnectedToInternet)))
        await fixture.flush()
        XCTAssertEqual(fixture.amounts().free, "100")
        fixture.presenter.didReceiveWalletBalancesResult(.success([fixture.wallet.metaId: fixture.balances()]))
        await fixture.flush()
        XCTAssertEqual(fixture.amounts().free, "100")
        XCTAssertEqual(fixture.logger.errors.count, 1)
    }

    func testMinimumBalanceFailureDoesNotDiscardCurrentBalance() async throws {
        let fixture = try ChainAccountContractFixture()
        try await fixture.ready()
        fixture.presenter.didReceiveMinimumBalance(result: .failure(URLError(.badServerResponse)))
        await fixture.flush()
        XCTAssertEqual(fixture.amounts().free, "80")
        XCTAssertEqual(fixture.logger.errors.count, 1)
    }
}
