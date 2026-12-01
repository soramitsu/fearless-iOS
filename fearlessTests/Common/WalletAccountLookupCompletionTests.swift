import RobinHood
import XCTest
@testable import fearless

@MainActor
final class WalletAccountLookupCompletionTests: XCTestCase {
    func testLaterWalletMatchCompletesExactlyOnceWithMatchingAccount() async throws {
        let fixture = WalletAccountLookupFixture()
        let first = AccountGenerator.generateMetaAccount()
        let match = AccountGenerator.generateMetaAccount()
        var results: [Result<ChainAccountResponse?, Error>] = []
        fixture.subject.fetchChainAccount(
            chain: fixture.chain,
            address: try fixture.address(match),
            from: fixture.erased,
            operationManager: fixture.manager
        ) { results.append($0) }
        try await fixture.complete(.success([first, match]))
        XCTAssertEqual(results.count, 1)
        XCTAssertEqual(try results.last?.get()?.walletId, match.metaId)
    }

    func testEmptyWalletCatalogCompletesOnceWithNotFound() async throws {
        let fixture = WalletAccountLookupFixture()
        var results: [Result<ChainAccountResponse?, Error>] = []
        fixture.subject.fetchChainAccount(
            chain: fixture.chain,
            address: "missing",
            from: fixture.erased,
            operationManager: fixture.manager
        ) { results.append($0) }
        try await fixture.complete(.success([]))
        XCTAssertEqual(results.count, 1)
        guard case .failure(ChainAccountFetchingError.accountNotExists)? = results.first else {
            return XCTFail("Missing wallet must settle with not-found")
        }
    }

    func testMultipleNonmatchingWalletsProduceOneTerminalFailure() async throws {
        let fixture = WalletAccountLookupFixture()
        var results: [Result<ChainAccountResponse?, Error>] = []
        fixture.subject.fetchChainAccount(
            chain: fixture.chain,
            address: "missing",
            from: fixture.erased,
            operationManager: fixture.manager
        ) { results.append($0) }
        try await fixture
            .complete(.success([AccountGenerator.generateMetaAccount(), AccountGenerator.generateMetaAccount()]))
        XCTAssertEqual(results.count, 1)
        guard case .failure(ChainAccountFetchingError.accountNotExists)? = results.first else {
            return XCTFail("Expected one not-found result")
        }
    }

    func testFirstMatchWinsWhenWalletsShareTheSameAccount() async throws {
        let fixture = WalletAccountLookupFixture()
        let first = AccountGenerator.generateMetaAccount()
        var results: [Result<ChainAccountResponse?, Error>] = []
        fixture.subject.fetchChainAccount(
            chain: fixture.chain,
            address: try fixture.address(first),
            from: fixture.erased,
            operationManager: fixture.manager
        ) { results.append($0) }
        try await fixture.complete(.success([first, first.replacingName("Duplicate label")]))
        XCTAssertEqual(results.count, 1)
        XCTAssertEqual(try results.first?.get()?.name, first.name)
    }

    func testLookupPreservesRepositoryFailureInsteadOfReportingMissingAccount() async throws {
        let fixture = WalletAccountLookupFixture()
        var results: [Result<ChainAccountResponse?, Error>] = []
        fixture.subject.fetchChainAccount(
            chain: fixture.chain,
            address: "missing",
            from: fixture.erased,
            operationManager: fixture.manager
        ) { results.append($0) }
        try await fixture.complete(.failure(URLError(.cannotOpenFile)))
        XCTAssertEqual(results.count, 1)
        guard case let .failure(error)? = results.first else { return XCTFail("Expected repository failure") }
        XCTAssertEqual((error as? URLError)?.code, .cannotOpenFile)
    }

    func testCancelledLookupSettlesWithCancellation() async throws {
        let fixture = WalletAccountLookupFixture()
        var results: [Result<ChainAccountResponse?, Error>] = []
        fixture.subject.fetchChainAccount(
            chain: fixture.chain,
            address: "missing",
            from: fixture.erased,
            operationManager: fixture.manager
        ) { results.append($0) }
        try await fixture.complete(nil)
        XCTAssertEqual(results.count, 1)
        guard case .failure(BaseOperationError.parentOperationCancelled)? = results.first else {
            return XCTFail("Missing operation result must settle as cancellation")
        }
    }

    func testMatchingDedicatedAccountReportsDedicatedKeyNamespace() async throws {
        let fixture = WalletAccountLookupFixture()
        let account = fixture.account(chainId: fixture.chain.chainId)
        let wallet = AccountGenerator.generateMetaAccount(with: [account])
        var results: [Result<ChainAccountResponse?, Error>] = []
        fixture.subject.fetchChainAccount(
            chain: fixture.chain,
            address: try fixture.address(wallet),
            from: fixture.erased,
            operationManager: fixture.manager
        ) { results.append($0) }
        try await fixture.complete(.success([wallet]))
        let result = try XCTUnwrap(results.first?.get())
        XCTAssertTrue(result.isChainAccount)
        XCTAssertEqual(result.accountId, account.accountId)
        XCTAssertEqual(result.publicKey, account.publicKey)
    }

    func testLookupDeliversOnMainEvenWhenRepositoryCompletesInBackground() async throws {
        let fixture = WalletAccountLookupFixture()
        let wallet = AccountGenerator.generateMetaAccount()
        let done = expectation(description: "Main delivery")
        fixture.subject.fetchChainAccount(
            chain: fixture.chain,
            address: try fixture.address(wallet),
            from: fixture.erased,
            operationManager: fixture.manager
        ) { result in
            XCTAssertTrue(Thread.isMainThread)
            XCTAssertEqual(try? result.get()?.walletId, wallet.metaId)
            done.fulfill()
        }
        let operation = try XCTUnwrap(fixture.manager.batches.last?.first as? BaseOperation<[MetaAccountModel]>)
        let completion = try XCTUnwrap(operation.completionBlock)
        operation.completionBlock = nil
        operation.result = .success([wallet])
        DispatchQueue.global().async(execute: completion)
        await fulfillment(of: [done], timeout: 1)
    }
}
