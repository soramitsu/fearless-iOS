import RobinHood
import XCTest
import Web3
import SSFModels
@testable import fearless

@MainActor
final class EthereumBalanceCacheTests: EthereumBalanceTestCase {
    func testIdenticalCompletedRefreshDoesNotWriteTheSameBalanceAgain() async throws {
        let context = fixture()
        let asset = EthereumBalanceFixture.asset()
        _ = try await context.service.fetch(for: asset, accountId: EthereumBalanceFixture.account)
        await context.operations.drain()
        XCTAssertEqual(context.repository.rows.count, 1)
        _ = try await context.service.fetch(for: asset, accountId: EthereumBalanceFixture.account)
        await context.operations.drain()
        XCTAssertEqual(context.provider.requests.count, 2)
        XCTAssertEqual(context.repository.rows.count, 1)
    }

    func testFailedInitialSaveDoesNotPreventRetryingTheSameBalance() async throws {
        let context = fixture()
        let asset = EthereumBalanceFixture.asset()
        context.repository.failSaves(with: EthereumBalanceProbeError.rpc("persistence unavailable"))
        _ = try await context.service.fetch(for: asset, accountId: EthereumBalanceFixture.account)
        await context.operations.drain()
        XCTAssertTrue(context.repository.rows.isEmpty)
        context.repository.failSaves(with: nil)
        _ = try await context.service.fetch(for: asset, accountId: EthereumBalanceFixture.account)
        await context.operations.drain()
        XCTAssertEqual(try context.decodedRows().first?.1.data.free, 42)
        XCTAssertEqual(context.repository.rows.count, 1)
        _ = try await context.service.fetch(for: asset, accountId: EthereumBalanceFixture.account)
        await context.operations.drain()
        XCTAssertEqual(context.repository.rows.count, 1)
    }

    func testFailedChangedBalanceSaveDoesNotMarkNewValueAsPersisted() async throws {
        let context = fixture()
        let asset = EthereumBalanceFixture.asset()
        _ = try await context.service.fetch(for: asset, accountId: EthereumBalanceFixture.account)
        await context.operations.drain()
        context.provider.reply("eth_getBalance", with: .success("0x54"))
        context.repository.failSaves(with: EthereumBalanceProbeError.rpc("updated save unavailable"))
        _ = try await context.service.fetch(for: asset, accountId: EthereumBalanceFixture.account)
        await context.operations.drain()
        XCTAssertEqual(try context.decodedRows().last?.1.data.free, 42)
        XCTAssertEqual(context.repository.rows.count, 1)
        context.repository.failSaves(with: nil)
        _ = try await context.service.fetch(for: asset, accountId: EthereumBalanceFixture.account)
        await context.operations.drain()
        XCTAssertEqual(try context.decodedRows().last?.1.data.free, 84)
        XCTAssertEqual(context.repository.rows.count, 2)
    }

    func testNativeCacheKeyAndEncodedAccountDataMatchIndependentOracle() async throws {
        let context = fixture()
        _ = try await context.service.fetch(
            for: EthereumBalanceFixture.asset(), accountId: EthereumBalanceFixture.account
        )
        await context.operations.drain()
        let rows = try context.decodedRows()
        XCTAssertEqual(rows.count, 1)
        XCTAssertEqual(rows.first?.0, try EthereumBalanceFixture.localKey(
            "native:1:" + String(repeating: "11", count: 20)
        ))
        XCTAssertEqual(rows.first?.1, AccountInfo(ethBalance: 42))
        XCTAssertTrue(context.repository.deletions.isEmpty)
    }

    func testTokenCacheUsesContractIdentityRatherThanNativeAssetKey() async throws {
        let context = fixture()
        _ = try await context.service.fetch(
            for: EthereumBalanceFixture.asset(.erc20), accountId: EthereumBalanceFixture.account
        )
        await context.operations.drain()
        XCTAssertEqual(context.repository.rows.first?.identifier, try EthereumBalanceFixture.localKey(
            EthereumBalanceFixture.contract + ":1:" + String(repeating: "11", count: 20)
        ))
    }

    func testSameAddressOnTwoChainsProducesSeparateCacheEntries() async throws {
        let context = fixture()
        _ = try await context.service.fetch(
            for: [EthereumBalanceFixture.asset(), EthereumBalanceFixture.asset(chainId: "56")],
            wallet: EthereumBalanceFixture.wallet()
        )
        await context.operations.drain()
        XCTAssertEqual(Set(context.repository.rows.map(\.identifier)), try Set([
            EthereumBalanceFixture.localKey("native:1:" + String(repeating: "11", count: 20)),
            EthereumBalanceFixture.localKey("native:56:" + String(repeating: "11", count: 20))
        ]))
    }

    func testDifferentAccountsOnSameAssetCannotOverwriteEachOthersCacheKey() async throws {
        let context = fixture()
        _ = try await context.service.fetch(
            for: EthereumBalanceFixture.asset(), accountId: EthereumBalanceFixture.account
        )
        context.provider.reply("eth_getBalance", with: .success("0x54"))
        _ = try await context.service.fetch(
            for: EthereumBalanceFixture.asset(), accountId: EthereumBalanceFixture.replacement
        )
        await context.operations.drain()
        let rows = try context.decodedRows()
        XCTAssertEqual(rows.count, 2)
        XCTAssertEqual(Set(rows.map { $0.0 }).count, 2)
        XCTAssertEqual(rows.first?.1.data.free, 42)
        XCTAssertEqual(rows.last?.1.data.free, 84)
    }

    func testZeroBalanceIsPersistedWithItsAccountIdentity() async throws {
        let context = fixture()
        context.provider.reply("eth_getBalance", with: .success("0x0"))
        _ = try await context.service.fetch(
            for: EthereumBalanceFixture.asset(), accountId: EthereumBalanceFixture.account
        )
        await context.operations.drain()
        XCTAssertEqual(try context.decodedRows().first?.1.data.free, 0)
        XCTAssertEqual(context.repository.rows.count, 1)
    }

    func testFailedRefreshDoesNotReplacePreviouslySavedBalanceWithZero() async throws {
        let context = fixture()
        _ = try await context.service.fetch(
            for: EthereumBalanceFixture.asset(), accountId: EthereumBalanceFixture.account
        )
        await context.operations.drain()
        context.provider.reply("eth_getBalance", with: .failure(EthereumBalanceProbeError.rpc("refresh")))
        await expectRPCFailure({
            _ = try await context.service.fetch(
                for: EthereumBalanceFixture.asset(), accountId: EthereumBalanceFixture.account
            )
        }, message: "refresh")
        await context.operations.drain()
        XCTAssertEqual(context.repository.rows.count, 1)
        XCTAssertEqual(try context.decodedRows().first?.1.data.free, 42)
    }

    func testLaterSuccessfulRefreshPersistsNewRawValueForSameKey() async throws {
        let context = fixture()
        _ = try await context.service.fetch(
            for: EthereumBalanceFixture.asset(), accountId: EthereumBalanceFixture.account
        )
        await context.operations.drain()
        context.provider.reply("eth_getBalance", with: .success("0x54"))
        _ = try await context.service.fetch(
            for: EthereumBalanceFixture.asset(), accountId: EthereumBalanceFixture.account
        )
        await context.operations.drain()
        let rows = try context.decodedRows()
        XCTAssertEqual(rows.count, 2)
        XCTAssertEqual(Set(rows.map { $0.0 }).count, 1)
        XCTAssertEqual(rows.last?.1.data.free, 84)
    }

    func testNilBalanceCacheWritesOnceAndDoesNotConfuseMissingEntryWithSavedNil() async throws {
        let context = fixture()
        let cache = BalanceRepositoryCacheWrapper(
            logger: EraPagingLogger(), repository: AnyDataProviderRepository(context.repository),
            operationManager: context.operations
        )
        try cache.save(data: nil, identifier: "nil-balance")
        await context.operations.drain()
        XCTAssertEqual(context.repository.rows.count, 1)
        XCTAssertEqual(context.repository.rows.first?.data, Data("null".utf8))
        try cache.save(data: nil, identifier: "nil-balance")
        await context.operations.drain()
        XCTAssertEqual(context.repository.rows.count, 1)
    }

    func testBatchCacheRetriesFailedChangesAndSkipsOnlyPersistedValues() async throws {
        let context = fixture()
        let cache = BalanceRepositoryCacheWrapper(
            logger: EraPagingLogger(), repository: AnyDataProviderRepository(context.repository),
            operationManager: context.operations
        )
        let values = ["first": AccountInfo(ethBalance: 42), "second": AccountInfo(ethBalance: 84)]
        context.repository.failSaves(with: EthereumBalanceProbeError.rpc("batch save unavailable"))
        try cache.save(map: values)
        await context.operations.drain()
        XCTAssertTrue(context.repository.rows.isEmpty)
        context.repository.failSaves(with: nil)
        try cache.save(map: values)
        await context.operations.drain()
        XCTAssertEqual(Set(context.repository.rows.map(\.identifier)), ["first", "second"])
        try cache.save(map: values)
        await context.operations.drain()
        XCTAssertEqual(context.repository.rows.count, 2)
        try cache.save(map: ["first": AccountInfo(ethBalance: 43), "second": AccountInfo(ethBalance: 84)])
        await context.operations.drain()
        XCTAssertEqual(context.repository.rows.count, 3)
        XCTAssertEqual(try context.decodedRows().last?.1.data.free, 43)
    }
}
