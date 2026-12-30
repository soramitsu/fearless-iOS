import RobinHood
import SSFModels
import SSFUtils
import XCTest
@testable import fearless

@MainActor
final class WalletAccountLookupIdentityTests: XCTestCase {
    func testDirectNativeLookupReturnsIdentityAndExactlyOneCallback() throws {
        let fixture = WalletAccountLookupFixture()
        let wallet = AccountGenerator.generateMetaAccount()
        var results: [Result<ChainAccountResponse?, Error>] = []
        XCTAssertTrue(fixture.subject.fetchChainAccountFor(
            meta: wallet,
            chain: fixture.chain,
            address: try fixture.address(wallet)
        ) { results.append($0) })
        XCTAssertEqual(results.count, 1)
        XCTAssertEqual(try results.first?.get()?.accountId, wallet.substrateAccountId)
        XCTAssertEqual(try results.first?.get()?.walletId, wallet.metaId)
        XCTAssertEqual(try results.first?.get()?.name, wallet.name)
    }

    func testDirectForeignSubstrateLookupUsesRequestedPrefixAndRetainsKey() throws {
        let fixture = WalletAccountLookupFixture()
        let foreign = fixture.account()
        let wallet = AccountGenerator.generateMetaAccount(with: [foreign])
        let address = try foreign.accountId.toAddress(using: .substrate(fixture.chain.addressPrefix))
        var result: ChainAccountResponse?
        let found = fixture.subject.fetchChainAccountFor(meta: wallet, chain: fixture.chain, address: address) {
            result = try? $0.get()
        }
        XCTAssertTrue(found)
        XCTAssertEqual(result?.accountId, foreign.accountId)
        XCTAssertEqual(result?.publicKey, foreign.publicKey)
        XCTAssertEqual(result?.chainId, fixture.chain.chainId)
        XCTAssertEqual(result?.isChainAccount, true)
    }

    func testDirectMissingAccountFailsExactlyOnce() {
        let fixture = WalletAccountLookupFixture()
        var results: [Result<ChainAccountResponse?, Error>] = []
        XCTAssertFalse(fixture.subject.fetchChainAccountFor(
            meta: AccountGenerator.generateMetaAccount(),
            chain: fixture.chain,
            address: "missing"
        ) { results.append($0) })
        XCTAssertEqual(results.count, 1)
        guard case .failure(ChainAccountFetchingError.accountNotExists)? = results.first else {
            return XCTFail("Expected not-found")
        }
    }

    func testDirectUniversalLookupRejectsSubstrateRootFallback() throws {
        let fixture = WalletAccountLookupFixture()
        let wallet = AccountGenerator.generateMetaAccount()
        let chain = SendPresenterFixture.chainAsset(
            chainId: UniversalWalletRegistry.solanaMainnet.chainId,
            symbol: "SOL",
            precision: 9
        ).chain
        var results: [Result<ChainAccountResponse?, Error>] = []
        XCTAssertFalse(fixture.subject.fetchChainAccountFor(
            meta: wallet,
            chain: chain,
            address: try fixture.address(wallet)
        ) { results.append($0) })
        XCTAssertEqual(results.count, 1)
        guard case .failure(ChainAccountFetchingError.accountNotExists)? = results.first else {
            return XCTFail("Universal chain must not borrow substrate account")
        }
    }

    func testDirectSubstrateLookupRejectsForeignUniversalKey() throws {
        let fixture = WalletAccountLookupFixture()
        let foreign = fixture.account(chainId: UniversalWalletRegistry.solanaMainnet.chainId)
        let wallet = AccountGenerator.generateMetaAccount(with: [foreign])
        let address = try foreign.accountId.toAddress(using: .substrate(fixture.chain.addressPrefix))
        XCTAssertFalse(fixture.subject.fetchChainAccountFor(meta: wallet, chain: fixture.chain, address: address) { _ in
        })
    }

    func testMetaLookupSkipsUnmatchedWalletsWithoutIntermediateCallbacks() async throws {
        let fixture = WalletAccountLookupFixture()
        let match = AccountGenerator.generateMetaAccount()
        var results: [Result<MetaAccountModel?, Error>] = []
        fixture.subject.fetchMetaAccount(
            chain: fixture.chain,
            address: try fixture.address(match),
            from: fixture.erased,
            operationManager: fixture.manager
        ) { results.append($0) }
        try await fixture.complete(.success([AccountGenerator.generateMetaAccount(), match]))
        XCTAssertEqual(results.count, 1)
        XCTAssertEqual(try results.first?.get()?.metaId, match.metaId)
    }

    func testMetaLookupFindsForeignSubstrateAccountOwner() async throws {
        let fixture = WalletAccountLookupFixture()
        let foreign = fixture.account()
        let match = AccountGenerator.generateMetaAccount(with: [foreign])
        let address = try foreign.accountId.toAddress(using: .substrate(fixture.chain.addressPrefix))
        var results: [Result<MetaAccountModel?, Error>] = []
        fixture.subject.fetchMetaAccount(
            chain: fixture.chain,
            address: address,
            from: fixture.erased,
            operationManager: fixture.manager
        ) { results.append($0) }
        try await fixture.complete(.success([AccountGenerator.generateMetaAccount(), match]))
        XCTAssertEqual(results.count, 1)
        XCTAssertEqual(try results.first?.get()?.metaId, match.metaId)
    }

    func testEmptyMetaLookupReportsNotFound() async throws {
        let fixture = WalletAccountLookupFixture()
        var results: [Result<MetaAccountModel?, Error>] = []
        fixture.subject.fetchMetaAccount(
            chain: fixture.chain,
            address: "missing",
            from: fixture.erased,
            operationManager: fixture.manager
        ) { results.append($0) }
        try await fixture.complete(.success([]))
        XCTAssertEqual(results.count, 1)
        guard case .failure(ChainAccountFetchingError.accountNotExists)? = results.first else {
            return XCTFail("Expected not-found")
        }
    }

    func testMetaLookupReportsOriginalRepositoryFailure() async throws {
        let fixture = WalletAccountLookupFixture()
        var error: Error?
        fixture.subject.fetchMetaAccount(
            chain: fixture.chain,
            address: "missing",
            from: fixture.erased,
            operationManager: fixture.manager
        ) { if case let .failure(value) = $0 { error = value } }
        try await fixture.complete(.failure(URLError(.cannotOpenFile)))
        XCTAssertEqual((error as? URLError)?.code, .cannotOpenFile)
    }

    func testMetaLookupReportsCancelledOperation() async throws {
        let fixture = WalletAccountLookupFixture()
        var results: [Result<MetaAccountModel?, Error>] = []
        fixture.subject.fetchMetaAccount(
            chain: fixture.chain,
            address: "missing",
            from: fixture.erased,
            operationManager: fixture.manager
        ) { results.append($0) }
        try await fixture.complete(nil)
        guard case .failure(BaseOperationError.parentOperationCancelled)? = results.first else {
            return XCTFail("Expected cancellation")
        }
    }

    func testUniversalMetaLookupRejectsForeignSubstrateOwner() async throws {
        let fixture = WalletAccountLookupFixture()
        let wallet = AccountGenerator.generateMetaAccount()
        let chain = SendPresenterFixture.chainAsset(
            chainId: UniversalWalletRegistry.solanaMainnet.chainId,
            symbol: "SOL",
            precision: 9
        ).chain
        var results: [Result<MetaAccountModel?, Error>] = []
        fixture.subject.fetchMetaAccount(
            chain: chain,
            address: try fixture.address(wallet),
            from: fixture.erased,
            operationManager: fixture.manager
        ) { results.append($0) }
        try await fixture.complete(.success([wallet]))
        guard case .failure(ChainAccountFetchingError.accountNotExists)? = results.first else {
            return XCTFail("Universal chain must not borrow substrate account")
        }
    }
}
