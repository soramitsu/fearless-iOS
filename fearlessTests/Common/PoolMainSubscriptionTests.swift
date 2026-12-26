import BigInt
import RobinHood
import SSFModels
import XCTest
@testable import fearless

final class PoolMainSubscriptionTests: XCTestCase {
    func testCurrentBalanceIsDelivered() throws {
        let fixture = try PoolMainFixture()
        fixture.interactor.handleAccountInfo(
            result: .success(AccountInfo(ethBalance: 15)),
            accountId: fixture.account,
            chainAsset: fixture.asset
        )
        XCTAssertEqual(fixture.output.balances.last??.data.free, 15)
    }

    func testForeignAccountBalanceIsRejected() throws {
        let fixture = try PoolMainFixture()
        fixture.interactor.handleAccountInfo(
            result: .success(AccountInfo(ethBalance: 15)),
            accountId: Data([1]),
            chainAsset: fixture.asset
        )
        XCTAssertTrue(fixture.output.balances.isEmpty)
    }

    func testForeignAssetBalanceIsRejected() throws {
        let fixture = try PoolMainFixture()
        fixture.interactor.handleAccountInfo(
            result: .failure(fixture.failure),
            accountId: fixture.account,
            chainAsset: fixture.other
        )
        XCTAssertTrue(fixture.output.errors.isEmpty)
    }

    func testCurrentBalanceFailureIsReported() throws {
        let fixture = try PoolMainFixture()
        fixture.interactor.handleAccountInfo(
            result: .failure(fixture.failure),
            accountId: fixture.account,
            chainAsset: fixture.asset
        )
        XCTAssertEqual(fixture.failureCount("balance"), 1)
    }

    func testCurrentMemberLoadsItsPoolAndRewards() throws {
        let fixture = try PoolMainFixture()
        fixture.execute(); let member = try fixture.member()
        fixture.interactor.handlePoolMember(
            result: .success(member),
            accountId: fixture.account,
            chainId: fixture.asset.chain.chainId
        )
        fixture.execute()
        XCTAssertEqual(fixture.operations.poolIds, ["17", "17"])
        XCTAssertEqual(fixture.output.members.last ?? nil, member)
    }

    func testForeignMemberAccountIsRejected() throws {
        let fixture = try PoolMainFixture()
        fixture.interactor.handlePoolMember(
            result: .success(try fixture.member()),
            accountId: Data([1]),
            chainId: fixture.asset.chain.chainId
        )
        fixture
            .flush(); XCTAssertTrue(fixture.operations.poolIds.isEmpty); XCTAssertEqual(
                fixture.output.members
                    .count,
                1
            )
    }

    func testForeignMemberChainIsRejected() throws {
        let fixture = try PoolMainFixture()
        fixture.interactor.handlePoolMember(
            result: .failure(fixture.failure),
            accountId: fixture.account,
            chainId: fixture.other.chain.chainId
        )
        fixture.flush(); XCTAssertTrue(fixture.output.errors.isEmpty)
    }

    func testMemberRemovalClearsPoolAndRewards() throws {
        let fixture = try PoolMainFixture()
        fixture.interactor.handlePoolMember(
            result: .success(try fixture.member()),
            accountId: fixture.account,
            chainId: fixture.asset.chain.chainId
        )
        fixture.execute(); let pools = fixture.output.pools.count; let rewards = fixture.output.rewards.count
        fixture.interactor.handlePoolMember(
            result: .success(nil),
            accountId: fixture.account,
            chainId: fixture.asset.chain.chainId
        )
        fixture.flush()
        XCTAssertEqual(fixture.output.pools.count, pools + 1); XCTAssertNil(fixture.output.pools.last ?? nil)
        XCTAssertEqual(
            fixture.output.rewards.count,
            rewards + 1
        ); XCTAssertNil(fixture.output.rewards.last ?? nil)
    }

    func testMemberFailureIsReported() throws {
        let fixture = try PoolMainFixture()
        fixture.interactor.handlePoolMember(
            result: .failure(fixture.failure),
            accountId: fixture.account,
            chainId: fixture.asset.chain.chainId
        )
        fixture.flush(); XCTAssertEqual(fixture.failureCount("member"), 1)
    }

    func testCurrentNominationIsDelivered() throws {
        let fixture = try PoolMainFixture()
        let stash = Data(repeating: 8, count: 32); fixture.interactor
            .fetchPoolNomination(poolStashAccountId: stash)
        fixture.interactor.handleNomination(
            result: .success(nil),
            accountId: stash,
            chainId: fixture.asset.chain.chainId
        )
        XCTAssertEqual(fixture.output.nominations.count, 1)
    }

    func testWalletNominationIsRejectedWhenDifferentPoolStashIsSubscribed() throws {
        let fixture = try PoolMainFixture()
        fixture.interactor.fetchPoolNomination(poolStashAccountId: Data(repeating: 8, count: 32))
        fixture.interactor.handleNomination(
            result: .success(nil), accountId: fixture.account, chainId: fixture.asset.chain.chainId
        )
        XCTAssertTrue(fixture.output.nominations.isEmpty)
    }

    func testForeignNominationChainIsRejected() throws {
        let fixture = try PoolMainFixture(); fixture.interactor
            .fetchPoolNomination(poolStashAccountId: fixture.account)
        fixture.interactor.handleNomination(
            result: .success(nil),
            accountId: fixture.account,
            chainId: fixture.other.chain.chainId
        )
        XCTAssertTrue(fixture.output.nominations.isEmpty)
    }

    func testForeignNominationStashIsRejected() throws {
        let fixture = try PoolMainFixture(); fixture.interactor
            .fetchPoolNomination(poolStashAccountId: fixture.account)
        fixture.interactor.handleNomination(
            result: .failure(fixture.failure),
            accountId: Data([1]),
            chainId: fixture.asset.chain.chainId
        )
        XCTAssertTrue(fixture.output.errors.isEmpty)
    }

    func testCurrentNominationErrorIsReported() throws {
        let fixture = try PoolMainFixture()
        let stash = Data(repeating: 8, count: 32); fixture.interactor
            .fetchPoolNomination(poolStashAccountId: stash)
        fixture.interactor.handleNomination(
            result: .failure(fixture.failure),
            accountId: stash,
            chainId: fixture.asset.chain.chainId
        )
        XCTAssertEqual(fixture.failureCount("nomination"), 1)
    }

    func testCurrentEraIsDelivered() throws {
        let fixture = try PoolMainFixture()
        fixture.interactor.handleActiveEra(
            result: .success(ActiveEraInfo(index: 7)),
            chainId: fixture.asset.chain.chainId
        )
        XCTAssertEqual(fixture.output.eras, [7])
    }

    func testAbsentCurrentEraIsDelivered() throws {
        let fixture = try PoolMainFixture()
        fixture.interactor.handleActiveEra(result: .success(nil), chainId: fixture.asset.chain.chainId)
        XCTAssertEqual(fixture.output.eras.count, 1); XCTAssertNil(fixture.output.eras[0])
    }

    func testForeignEraIsRejected() throws {
        let fixture = try PoolMainFixture()
        fixture.interactor.handleActiveEra(
            result: .success(ActiveEraInfo(index: 7)),
            chainId: fixture.other.chain.chainId
        )
        XCTAssertTrue(fixture.output.eras.isEmpty)
    }

    func testForeignEraErrorIsRejected() throws {
        let fixture = try PoolMainFixture()
        fixture.interactor.handleActiveEra(
            result: .failure(fixture.failure),
            chainId: fixture.other.chain.chainId
        )
        XCTAssertTrue(fixture.output.errors.isEmpty)
    }

    func testCurrentEraErrorIsReported() throws {
        let fixture = try PoolMainFixture()
        fixture.interactor.handleActiveEra(
            result: .failure(fixture.failure),
            chainId: fixture.asset.chain.chainId
        )
        XCTAssertEqual(fixture.failureCount("era"), 1)
    }

    func testRepeatedGlobalSetupDoesNotLeakPreviousSubscription() throws {
        let fixture = try PoolMainFixture()
        fixture.interactor.setupChainRemoteSubscription()
        let detached = Set(fixture.remote.detaches.map(\.id))
        XCTAssertEqual(fixture.remote.attaches.filter { !detached.contains($0.id) }.count, 1)
    }

    func testChainReplacementDetachesUsingOriginalChain() throws {
        let fixture = try PoolMainFixture(); let original = try XCTUnwrap(fixture.remote.attaches.first)
        fixture.interactor.updateWithChainAsset(fixture.other)
        let detached = try XCTUnwrap(fixture.remote.detaches.first)
        XCTAssertEqual(detached.id, original.id); XCTAssertEqual(detached.chain, original.chain)
    }

    func testExplicitClearIsIdempotent() throws {
        let fixture = try PoolMainFixture()
        fixture.interactor.clearChainRemoteSubscription(for: fixture.asset.chain.chainId)
        fixture.interactor.clearChainRemoteSubscription(for: fixture.asset.chain.chainId)
        XCTAssertEqual(fixture.remote.detaches.count, 1)
    }

    func testSelectedWalletEventUsesInjectedSettings() throws {
        let fixture = try PoolMainFixture(); let next = AccountGenerator.generateMetaAccount()
        try fixture.select(next); fixture.interactor
            .processSelectedAccountChanged(event: SelectedAccountChanged(account: next))
        XCTAssertEqual(fixture.output.wallets.last?.metaId, next.metaId)
        XCTAssertEqual(fixture.poolUpdating.accounts.last, next.substrateAccountId)
    }

    func testAssetRefreshUsesSelectedWalletForMemberAndRewardRequests() throws {
        let fixture = try PoolMainFixture(); let next = AccountGenerator.generateMetaAccount()
        try fixture.select(next); fixture.interactor.updateWithChainAsset(fixture.asset)
        XCTAssertEqual(
            fixture.operations.requests.last(where: { $0.0 == "member" })?.1,
            next.substrateAccountId
        )
        XCTAssertEqual(
            fixture.operations.requests.last(where: { $0.0 == "pending" })?.1,
            next.substrateAccountId
        )
    }

    func testOldBalanceHandlerCannotReviveAfterSameAssetRefresh() throws {
        let fixture = try PoolMainFixture()
        let old = try XCTUnwrap(fixture.subscriptions.latestHandler)
        fixture.interactor.updateWithChainAsset(fixture.asset)
        old.handleAccountInfo(
            result: .success(AccountInfo(ethBalance: 15)),
            accountId: fixture.account,
            chainAsset: fixture.asset
        )
        fixture.flush(); XCTAssertTrue(fixture.output.balances.isEmpty)
    }
}
