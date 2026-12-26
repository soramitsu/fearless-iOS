import BigInt
@testable import fearless
import RobinHood
import SSFModels
import XCTest

final class PoolMainRefreshContractTests: XCTestCase {
    func testLatePoolInfoCannotReviveRemovedMembership() throws {
        let fixture = try populated()
        let operation = try XCTUnwrap(fixture.operations.operations["pool"]?.last as? BaseOperation<StakingPool?>)
        remove(fixture); let count = fixture.output.pools.count
        fixture.manager.finish(operation, result: .success(try PoolMainModelFixture().pool("Open")))
        fixture.flush(); XCTAssertEqual(fixture.output.pools.count, count)
        XCTAssertNil(fixture.output.pools.last ?? nil)
    }

    func testLatePoolRewardSuccessCannotReviveRemovedMembership() throws {
        let fixture = try populated()
        let operation = try XCTUnwrap(
            fixture.operations.operations["rewards"]?.last as? BaseOperation<StakingPoolRewards?>
        )
        remove(fixture); let count = fixture.output.rewards.count
        let value = try JSONDecoder().decode(StakingPoolRewards.self, from: Data(
            #"{"lastRecordedRewardCounter":"12","lastRecordedTotalPayouts":"45","totalRewardsClaimed":"6"}"#.utf8))
        fixture.manager.finish(operation, result: .success(value)); fixture.flush()
        XCTAssertEqual(fixture.output.rewards.count, count); XCTAssertNil(fixture.output.rewards.last ?? nil)
    }

    func testLatePoolRewardErrorCannotAlertAfterRemoval() throws {
        let fixture = try populated()
        let operation = try XCTUnwrap(
            fixture.operations.operations["rewards"]?.last as? BaseOperation<StakingPoolRewards?>
        )
        remove(fixture); fixture.manager.finish(operation, result: .failure(fixture.failure)); fixture.flush()
        XCTAssertTrue(fixture.output.errors.isEmpty)
    }

    func testLatePoolBalanceCannotReviveRemovedMembership() throws {
        let fixture = try populated()
        fixture.interactor.fetchPoolBalance(poolRewardAccountId: Data(repeating: 5, count: 32))
        let operation = try XCTUnwrap(fixture.accountFactory.operations.last)
        remove(fixture); let count = fixture.output.poolBalances.count
        fixture.manager.finish(operation, result: .success(AccountInfo(ethBalance: 300)))
        fixture.flush(); XCTAssertEqual(fixture.output.poolBalances.count, count)
    }

    func testLatePriorPoolInfoCannotReplaceNewMembership() throws {
        let fixture = try populated()
        let operation = try XCTUnwrap(fixture.operations.operations["pool"]?.last as? BaseOperation<StakingPool?>)
        fixture.interactor.handlePoolMember(
            result: .success(try fixture.member(pool: 18)),
            accountId: fixture.account,
            chainId: fixture.asset.chain.chainId
        )
        fixture.flush(); let count = fixture.output.pools.count
        fixture.manager.finish(operation, result: .success(try PoolMainModelFixture().pool("Open")))
        fixture.flush(); XCTAssertEqual(fixture.output.pools.count, count)
    }

    func testLateInitialMemberReadCannotOverwriteNewerSubscription() throws {
        let fixture = try populated()
        let operation = try XCTUnwrap(
            fixture.operations.operations["member"]?.first as? BaseOperation<StakingPoolMember?>
        )
        fixture.manager.finish(operation, result: .success(nil)); fixture.flush()
        XCTAssertEqual(fixture.output.members.last??.poolId.value, 17)
    }

    func testLateInitialMemberErrorCannotAlertAfterNewerSubscription() throws {
        let fixture = try populated()
        let operation = try XCTUnwrap(
            fixture.operations.operations["member"]?.first as? BaseOperation<StakingPoolMember?>
        )
        fixture.manager.finish(operation, result: .failure(fixture.failure)); fixture.flush()
        XCTAssertTrue(fixture.output.errors.isEmpty)
    }

    func testOldMemberProviderFailureCannotReviveAfterRefresh() throws {
        let fixture = try PoolMainFixture(); let old = try XCTUnwrap(fixture.local.poolMember.failure)
        fixture.interactor.updateWithChainAsset(fixture.asset); old(fixture.failure); fixture.flush()
        XCTAssertTrue(fixture.output.errors.isEmpty)
    }

    func testOldEraProviderCannotReviveAfterRefresh() throws {
        let fixture = try PoolMainFixture(); let old = try XCTUnwrap(fixture.local.activeEra.update)
        fixture.interactor.updateWithChainAsset(fixture.asset)
        old([.insert(newItem: DecodedActiveEra(identifier: "era", item: ActiveEraInfo(index: 88)))])
        XCTAssertTrue(fixture.output.eras.isEmpty)
    }

    func testOldNominationProviderCannotReviveAfterRefreshAndResubscribe() throws {
        let fixture = try PoolMainFixture(); let stash = Data(repeating: 8, count: 32)
        fixture.interactor.fetchPoolNomination(poolStashAccountId: stash)
        let old = try XCTUnwrap(fixture.local.nomination.failure)
        fixture.interactor.updateWithChainAsset(fixture.asset)
        fixture.interactor.fetchPoolNomination(poolStashAccountId: stash)
        old(fixture.failure); XCTAssertTrue(fixture.output.errors.isEmpty)
    }

    func testCurrentMemberProviderRemainsAcceptedAfterRefresh() throws {
        let fixture = try PoolMainFixture(); fixture.interactor.updateWithChainAsset(fixture.asset)
        let value = DecodedPoolMember(identifier: "member", item: try fixture.member())
        fixture.local.poolMember.update?([.insert(newItem: value)])
        fixture.flush(); XCTAssertEqual(fixture.output.members.last??.poolId.value, 17)
    }

    func testCurrentEraProviderRemainsAcceptedAfterRefresh() throws {
        let fixture = try PoolMainFixture(); fixture.interactor.updateWithChainAsset(fixture.asset)
        let value = DecodedActiveEra(identifier: "era", item: ActiveEraInfo(index: 11))
        fixture.local.activeEra.update?([.insert(newItem: value)])
        XCTAssertEqual(fixture.output.eras, [11])
    }

    func testCurrentNominationProviderRemainsAcceptedAfterRefresh() throws {
        let fixture = try PoolMainFixture(); fixture.interactor.updateWithChainAsset(fixture.asset)
        fixture.interactor.fetchPoolNomination(poolStashAccountId: Data(repeating: 8, count: 32))
        fixture.local.nomination.failure?(fixture.failure)
        XCTAssertEqual(fixture.failureCount("nomination"), 1)
    }

    func testSavingNewAssetUnsubscribesOriginalBalance() throws {
        let fixture = try PoolMainFixture(); let before = fixture.subscriptions.unsubscribed.count
        fixture.interactor.save(chainAsset: fixture.other); fixture.flush()
        XCTAssertEqual(Array(fixture.subscriptions.unsubscribed.dropFirst(before)), [fixture.asset.chainAssetId])
    }

    func testSavingNewAssetStartsExactlyOneReadCycle() throws {
        let fixture = try PoolMainFixture(); let before = fixture.minimum.completions.count
        fixture.interactor.save(chainAsset: fixture.other); fixture.flush()
        XCTAssertEqual(fixture.serviceFactory.reward.fetches, 1)
        XCTAssertEqual(fixture.minimum.completions.count - before, 1)
        XCTAssertEqual(
            fixture.output.assets.map(\.chainAssetId),
            [fixture.asset.chainAssetId, fixture.other.chainAssetId]
        )
    }

    func testSavingCurrentAssetDoesNotRestartReads() throws {
        let fixture = try PoolMainFixture(); let before = fixture.reward.fetches
        fixture.interactor.save(chainAsset: fixture.asset); fixture.flush()
        XCTAssertEqual(fixture.reward.fetches, before); XCTAssertTrue(fixture.serviceFactory.chains.isEmpty)
    }

    func testReplacedSameStashObserverCannotDeliverOldFailure() throws {
        let fixture = try PoolMainFixture(); let stash = Data(repeating: 8, count: 32)
        fixture.interactor.fetchPoolNomination(poolStashAccountId: stash)
        let old = try XCTUnwrap(fixture.local.nomination.failure)
        fixture.interactor.fetchPoolNomination(poolStashAccountId: stash)
        old(fixture.failure)
        XCTAssertTrue(fixture.output.errors.isEmpty)
    }

    func testReplacedSameStashObserverCannotClearCurrentNomination() throws {
        let fixture = try PoolMainFixture(); let stash = Data(repeating: 8, count: 32)
        fixture.interactor.fetchPoolNomination(poolStashAccountId: stash)
        let old = try XCTUnwrap(fixture.local.nomination.update)
        fixture.interactor.fetchPoolNomination(poolStashAccountId: stash)
        let nomination = try PoolMainModelFixture().nomination()
        let value = DecodedNomination(identifier: "nomination", item: nomination)
        fixture.local.nomination.update?([.insert(newItem: value)])
        old([])
        XCTAssertEqual(fixture.output.nominations.count, 1)
        XCTAssertNotNil(fixture.output.nominations.last ?? nil)
    }

    func testReplacementSameStashObserverDeliversCurrentFailure() throws {
        let fixture = try PoolMainFixture(); let stash = Data(repeating: 8, count: 32)
        fixture.interactor.fetchPoolNomination(poolStashAccountId: stash)
        fixture.interactor.fetchPoolNomination(poolStashAccountId: stash)
        fixture.local.nomination.failure?(fixture.failure)
        XCTAssertEqual(fixture.failureCount("nomination"), 1)
    }

    func testPoolReplacementRejectsPreviousNominationFailure() throws {
        let fixture = try populated()
        fixture.interactor.fetchPoolNomination(poolStashAccountId: Data(repeating: 8, count: 32))
        let old = try XCTUnwrap(fixture.local.nomination.failure)
        replacePool(fixture)
        old(fixture.failure)
        XCTAssertTrue(fixture.output.errors.isEmpty)
    }

    func testPoolReplacementRejectsPreviousNominationSuccess() throws {
        let fixture = try populated()
        fixture.interactor.fetchPoolNomination(poolStashAccountId: Data(repeating: 8, count: 32))
        let old = try XCTUnwrap(fixture.local.nomination.update)
        replacePool(fixture)
        let count = fixture.output.nominations.count
        let value = DecodedNomination(identifier: "nomination", item: try PoolMainModelFixture().nomination())
        old([.insert(newItem: value)])
        XCTAssertEqual(fixture.output.nominations.count, count)
    }

    func testPoolReplacementClearsPreviousPoolMetadataBeforeInfoCompletes() throws {
        let fixture = try populated()
        let operation = try XCTUnwrap(fixture.operations.operations["pool"]?.last as? BaseOperation<StakingPool?>)
        fixture.manager.finish(operation, result: .success(try PoolMainModelFixture().pool("Open")))
        fixture.flush(); XCTAssertNotNil(fixture.output.pools.last ?? nil)
        replacePool(fixture)
        XCTAssertNil(fixture.output.pools.last ?? nil)
        XCTAssertEqual(fixture.output.members.last??.poolId.value, 18)
    }

    func testPoolReplacementClearsPriorNominationBeforeInfoCompletes() throws {
        let fixture = try populated()
        fixture.interactor.fetchPoolNomination(poolStashAccountId: Data(repeating: 8, count: 32))
        let value = DecodedNomination(identifier: "nomination", item: try PoolMainModelFixture().nomination())
        fixture.local.nomination.update?([.insert(newItem: value)])
        XCTAssertNotNil(fixture.output.nominations.last ?? nil)
        replacePool(fixture)
        XCTAssertNil(fixture.output.nominations.last ?? nil)
    }

    func testSamePoolUpdatePreservesCurrentNominationObserver() throws {
        let fixture = try populated()
        fixture.interactor.fetchPoolNomination(poolStashAccountId: Data(repeating: 8, count: 32))
        let current = try XCTUnwrap(fixture.local.nomination.failure)
        fixture.interactor.handlePoolMember(
            result: .success(try fixture.member()), accountId: fixture.account, chainId: fixture.asset.chain.chainId
        )
        current(fixture.failure)
        XCTAssertEqual(fixture.failureCount("nomination"), 1)
    }

    func testNewPoolObserverAcceptsCurrentNomination() throws {
        let fixture = try populated()
        fixture.interactor.fetchPoolNomination(poolStashAccountId: Data(repeating: 8, count: 32))
        replacePool(fixture)
        fixture.interactor.fetchPoolNomination(poolStashAccountId: Data(repeating: 9, count: 32))
        let value = DecodedNomination(identifier: "nomination", item: try PoolMainModelFixture().nomination())
        fixture.local.nomination.update?([.insert(newItem: value)])
        XCTAssertNotNil(fixture.output.nominations.last ?? nil)
    }

    private func replacePool(_ fixture: PoolMainFixture) {
        do {
            fixture.interactor.handlePoolMember(
                result: .success(try fixture.member(pool: 18)),
                accountId: fixture.account, chainId: fixture.asset.chain.chainId
            )
        } catch { XCTFail("Invalid member fixture: \(error)") }
        fixture.flush()
    }

    private func populated() throws -> PoolMainFixture {
        let fixture = try PoolMainFixture()
        fixture.interactor.handlePoolMember(
            result: .success(try fixture.member()),
            accountId: fixture.account,
            chainId: fixture.asset.chain.chainId
        )
        fixture.flush(); return fixture
    }

    private func remove(_ fixture: PoolMainFixture) {
        fixture.interactor.handlePoolMember(
            result: .success(nil),
            accountId: fixture.account,
            chainId: fixture.asset.chain.chainId
        )
        fixture.flush()
    }
}
