import RobinHood
import SSFModels
import XCTest
@testable import fearless

@MainActor
final class WalletAccountLookupCatalogTests: XCTestCase {
    func testAllWalletsPreserveRepositoryOrderAndNames() async throws {
        let fixture = WalletAccountLookupFixture()
        let wallets = [AccountGenerator.generateMetaAccount(), AccountGenerator.generateMetaAccount()]
        var results: [Result<[MetaAccountModel], Error>] = []
        fixture.subject
            .fetchAllMetaAccounts(from: fixture.erased, operationManager: fixture.manager) { results.append($0) }
        try await fixture.complete(.success(wallets))
        XCTAssertEqual(results.count, 1)
        XCTAssertEqual(try results.first?.get().map(\.metaId), wallets.map(\.metaId))
        XCTAssertEqual(try results.first?.get().map(\.name), wallets.map(\.name))
    }

    func testAllWalletsReturnsSuccessfulEmptyCatalog() async throws {
        let fixture = WalletAccountLookupFixture()
        var results: [Result<[MetaAccountModel], Error>] = []
        fixture.subject
            .fetchAllMetaAccounts(from: fixture.erased, operationManager: fixture.manager) { results.append($0) }
        try await fixture.complete(.success([]))
        XCTAssertEqual(results.count, 1)
        XCTAssertEqual(try results.first?.get().count, 0)
    }

    func testAllWalletsPreservesRepositoryError() async throws {
        let fixture = WalletAccountLookupFixture()
        var error: Error?
        fixture.subject.fetchAllMetaAccounts(from: fixture.erased, operationManager: fixture.manager) {
            if case let .failure(value) = $0 { error = value }
        }
        try await fixture.complete(.failure(URLError(.cannotOpenFile)))
        XCTAssertEqual((error as? URLError)?.code, .cannotOpenFile)
    }

    func testAllWalletsReportsCancelledOperation() async throws {
        let fixture = WalletAccountLookupFixture()
        var results: [Result<[MetaAccountModel], Error>] = []
        fixture.subject
            .fetchAllMetaAccounts(from: fixture.erased, operationManager: fixture.manager) { results.append($0) }
        try await fixture.complete(nil)
        guard case .failure(BaseOperationError.parentOperationCancelled)? = results.first else {
            return XCTFail("Expected cancellation")
        }
    }

    func testChainCatalogIncludesEachWalletNativeAccountInOrder() async throws {
        let fixture = WalletAccountLookupFixture()
        let wallets = [AccountGenerator.generateMetaAccount(), AccountGenerator.generateMetaAccount()]
        var results: [Result<[ChainAccountResponse], Error>] = []
        fixture.subject.fetchChainAccounts(
            chain: fixture.chain,
            from: fixture.erased,
            operationManager: fixture.manager
        ) { results.append($0) }
        try await fixture.complete(.success(wallets))
        let accounts = try XCTUnwrap(results.first?.get())
        XCTAssertEqual(accounts.map(\.walletId), wallets.map(\.metaId))
        XCTAssertEqual(accounts.map(\.accountId), wallets.compactMap(\.substrateAccountId))
        XCTAssertTrue(accounts.allSatisfy { !$0.isChainAccount && $0.chainId == fixture.chain.chainId })
    }

    func testDedicatedAccountIsNotRepeatedAsForeignAccount() async throws {
        let fixture = WalletAccountLookupFixture()
        let account = fixture.account(chainId: fixture.chain.chainId)
        let wallet = AccountGenerator.generateMetaAccount(with: [account])
        var results: [Result<[ChainAccountResponse], Error>] = []
        fixture.subject.fetchChainAccounts(
            chain: fixture.chain,
            from: fixture.erased,
            operationManager: fixture.manager
        ) { results.append($0) }
        try await fixture.complete(.success([wallet]))
        let accounts = try XCTUnwrap(results.first?.get())
        XCTAssertEqual(accounts.count, 1)
        XCTAssertEqual(accounts.first?.accountId, account.accountId)
        XCTAssertEqual(accounts.first?.isChainAccount, true)
    }

    func testForeignSubstrateAccountIsEncodedForRequestedNetwork() async throws {
        let fixture = WalletAccountLookupFixture()
        let foreign = fixture.account()
        let wallet = AccountGenerator.generateMetaAccount(with: [foreign])
        var results: [Result<[ChainAccountResponse], Error>] = []
        fixture.subject.fetchChainAccounts(
            chain: fixture.chain,
            from: fixture.erased,
            operationManager: fixture.manager
        ) { results.append($0) }
        try await fixture.complete(.success([wallet]))
        let accounts = try XCTUnwrap(results.first?.get())
        XCTAssertEqual(accounts.count, 2)
        let result = try XCTUnwrap(accounts.first { $0.accountId == foreign.accountId })
        XCTAssertEqual(result.chainId, fixture.chain.chainId)
        XCTAssertEqual(result.addressPrefix, fixture.chain.addressPrefix)
        XCTAssertEqual(result.walletId, wallet.metaId)
        XCTAssertTrue(result.isChainAccount)
    }

    func testForeignUniversalAccountNeverAppearsAsSubstrateAccount() async throws {
        let fixture = WalletAccountLookupFixture()
        let foreign = fixture.account(chainId: UniversalWalletRegistry.solanaMainnet.chainId)
        let wallet = AccountGenerator.generateMetaAccount(with: [foreign])
        var results: [Result<[ChainAccountResponse], Error>] = []
        fixture.subject.fetchChainAccounts(
            chain: fixture.chain,
            from: fixture.erased,
            operationManager: fixture.manager
        ) { results.append($0) }
        try await fixture.complete(.success([wallet]))
        let accounts = try XCTUnwrap(results.first?.get())
        XCTAssertEqual(accounts.count, 1)
        XCTAssertFalse(accounts.contains { $0.accountId == foreign.accountId })
    }

    func testUniversalCatalogNeverFallsBackToWalletSubstrateRoot() async throws {
        let fixture = WalletAccountLookupFixture()
        let chain = SendPresenterFixture.chainAsset(
            chainId: UniversalWalletRegistry.solanaMainnet.chainId,
            symbol: "SOL",
            precision: 9
        ).chain
        var results: [Result<[ChainAccountResponse], Error>] = []
        fixture.subject.fetchChainAccounts(
            chain: chain,
            from: fixture.erased,
            operationManager: fixture.manager
        ) { results.append($0) }
        try await fixture.complete(.success([AccountGenerator.generateMetaAccount(with: [fixture.account()])]))
        XCTAssertEqual(try results.first?.get().count, 0)
    }

    func testChainCatalogReportsRepositoryFailure() async throws {
        let fixture = WalletAccountLookupFixture()
        var error: Error?
        fixture.subject.fetchChainAccounts(
            chain: fixture.chain,
            from: fixture.erased,
            operationManager: fixture.manager
        ) {
            if case let .failure(value) = $0 { error = value }
        }
        try await fixture.complete(.failure(URLError(.cannotOpenFile)))
        XCTAssertEqual((error as? URLError)?.code, .cannotOpenFile)
    }

    func testChainCatalogReportsCancelledOperation() async throws {
        let fixture = WalletAccountLookupFixture()
        var results: [Result<[ChainAccountResponse], Error>] = []
        fixture.subject.fetchChainAccounts(
            chain: fixture.chain,
            from: fixture.erased,
            operationManager: fixture.manager
        ) { results.append($0) }
        try await fixture.complete(nil)
        guard case .failure(BaseOperationError.parentOperationCancelled)? = results.first else {
            return XCTFail("Expected cancellation")
        }
    }
}
