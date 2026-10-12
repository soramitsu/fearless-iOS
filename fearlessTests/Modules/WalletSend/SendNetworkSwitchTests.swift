import XCTest
import SSFModels
import BigInt
@testable import fearless

final class SendNetworkSwitchTests: XCTestCase {
    @MainActor
    func testLiveBalanceListenerRejectsOldSelectionAndWrongAccount() async throws {
        let asset = try XCTUnwrap(SendNetworkFixture.assets().first { $0.chain.name == "Ethereum" })
        let wallet = AccountGenerator.generateMetaAccount()
        let account = try XCTUnwrap(wallet.fetch(for: asset.chain.accountRequest()))
        let scope = SendRequestScope()
        var deliveries: [String] = []
        let old = SendScopedAccountInfoListener(wallet: wallet, scope: scope, request: scope.snapshot()) { _, _ in deliveries.append("old") }
        old.handleAccountInfo(result: .success(nil), accountId: account.accountId, chainAsset: asset)
        scope.begin()
        let current = SendScopedAccountInfoListener(wallet: wallet, scope: scope, request: scope.begin()) { _, returnedAsset in
            XCTAssertTrue(Thread.isMainThread)
            XCTAssertEqual(returnedAsset.assetKey, asset.assetKey)
            deliveries.append("current")
        }
        old.handleAccountInfo(result: .success(nil), accountId: account.accountId, chainAsset: asset)
        current.handleAccountInfo(result: .success(nil), accountId: Data([0]), chainAsset: asset)
        current.handleAccountInfo(result: .success(nil), accountId: account.accountId, chainAsset: asset)
        let drained = expectation(description: "balance delivery")
        DispatchQueue.main.async { drained.fulfill() }
        await fulfillment(of: [drained], timeout: 2)
        XCTAssertEqual(deliveries, ["current"])
    }

    func testAdapterKeepsQueuedRecipientAndDropsQueuedDeliveryAfterReset() throws {
        let asset = try XCTUnwrap(SendNetworkFixture.assets().first { $0.chain.name == "Ethereum" })
        let wallet = AccountGenerator.generateMetaAccount()
        let account = try XCTUnwrap(wallet.fetch(for: asset.chain.accountRequest()))
        let adapter = AccountInfoSubscriptionAdapter(walletLocalSubscriptionFactory: WalletLocalSubscriptionFactoryStub(), selectedMetaAccount: wallet)
        let first = SendBalanceDeliverySpy(), second = SendBalanceDeliverySpy()
        let queue = DispatchQueue(label: "send-subscription-test")
        queue.suspend()
        adapter.subscribe(chainsAssets: [], handler: first, deliveryOn: queue, notifyJustWhenUpdated: false)
        adapter.handleAccountInfo(result: .success(nil), accountId: account.accountId, chainAsset: asset)
        adapter.subscribe(chainsAssets: [], handler: second, deliveryOn: queue, notifyJustWhenUpdated: false)
        let firstDrained = expectation(description: "original recipient delivered")
        queue.async { firstDrained.fulfill() }
        queue.resume()
        wait(for: [firstDrained], timeout: 2)
        XCTAssertEqual(first.count, 1)
        XCTAssertEqual(second.count, 0)
        queue.suspend()
        adapter.handleAccountInfo(result: .success(nil), accountId: account.accountId, chainAsset: asset)
        adapter.reset()
        adapter.subscribe(chainsAssets: [], handler: first, deliveryOn: queue, notifyJustWhenUpdated: false)
        adapter.handleAccountInfo(result: .success(nil), accountId: account.accountId, chainAsset: asset)
        let resetDrained = expectation(description: "reset rejected old queue")
        queue.async { resetDrained.fulfill() }
        queue.resume()
        wait(for: [resetDrained], timeout: 2)
        XCTAssertEqual(first.count, 2)
        XCTAssertEqual(second.count, 0)
    }

    func testRequestScopeRejectsOldRequestEvenAfterSwitchingBack() {
        let scope = SendRequestScope()
        let first = scope.snapshot()
        XCTAssertTrue(scope.isCurrent(first))
        let second = scope.begin()
        XCTAssertNotEqual(first, second)
        XCTAssertFalse(scope.isCurrent(first))
        XCTAssertTrue(scope.isCurrent(second))
        let third = scope.begin()
        XCTAssertFalse(scope.isCurrent(first))
        XCTAssertFalse(scope.isCurrent(second))
        XCTAssertTrue(scope.isCurrent(third))
    }

    @MainActor
    func testFeeListenerDropsStaleSuccessAndFailureBeforeDelivery() async {
        let scope = SendRequestScope()
        var delivered = 0
        let stale = SendScopedFeeListener(scope: scope, request: scope.snapshot()) { _ in delivered += 1 }
        stale.didReceiveFee(fee: 10)
        stale.didReceiveFeeError(feeError: NSError(domain: "fixture", code: 1))
        let current = SendScopedFeeListener(scope: scope, request: scope.begin()) { _ in
            XCTAssertTrue(Thread.isMainThread)
            delivered += 1
        }
        current.didReceiveFee(fee: 20)
        current.didReceiveFeeError(feeError: NSError(domain: "fixture", code: 2))
        let drained = expectation(description: "callbacks delivered")
        DispatchQueue.main.async { drained.fulfill() }
        await fulfillment(of: [drained], timeout: 2)
        XCTAssertEqual(delivered, 2)
    }

    func testSwitchCandidatesUseApprovedIdentitiesOnly() throws {
        let assets = try SendNetworkFixture.assets()
        let source = try XCTUnwrap(assets.first { $0.chain.name == "Ethereum" && $0.asset.symbol.lowercased() == "usdt" })
        let impostor = ChainAsset(chain: source.chain, asset: AssetModel(id: "impostor", name: "Tether", symbol: "USDT", precision: 6, isUtility: false, isNative: false))
        let members = SendNetworkSelection.members(for: source, among: assets + [impostor])
        XCTAssertEqual(members.count, 3)
        XCTAssertTrue(members.allSatisfy { CanonicalTokenGroupCatalog.bundled.group(for: $0)?.id == "usdt" })
        XCTAssertFalse(members.contains { $0.assetKey == impostor.assetKey })
    }

    func testSameSymbolOnTargetNetworkNeverOverridesCuratedMember() throws {
        let assets = try SendNetworkFixture.assets()
        let members = assets.filter { CanonicalTokenGroupCatalog.bundled.group(for: $0)?.id == "usdt" }
        let source = try XCTUnwrap(members.first)
        let target = try XCTUnwrap(members.last)
        target.chain.assets.insert(AssetModel(id: "fake-usdt", name: "Tether", symbol: target.asset.symbol, precision: target.asset.precision, isUtility: false, isNative: false))
        XCTAssertEqual(SendNetworkSelection.member(for: source, on: target.chain)?.assetKey, target.assetKey)
    }

    func testUngroupedAssetAndMissingCatalogNeverSwitchByTicker() throws {
        let assets = try SendNetworkFixture.assets()
        let original = try XCTUnwrap(assets.first { $0.chain.name == "Ethereum" && $0.asset.symbol.lowercased() == "usdt" })
        let other = try XCTUnwrap(assets.first { $0.chain.name == "Polkadot AssetHub" && $0.asset.symbol.lowercased() == "usdt" })
        let empty = CanonicalTokenGroupCatalog(data: nil, testnets: .bundled)
        XCTAssertEqual(SendNetworkSelection.members(for: original, among: [original, other], catalog: empty).map(\.assetKey), [original.assetKey])
        XCTAssertNil(SendNetworkSelection.member(for: original, on: other.chain, catalog: empty))
        XCTAssertEqual(SendNetworkSelection.member(for: original, on: original.chain, catalog: empty)?.assetKey, original.assetKey)
    }

    func testNoMemberOnTargetReturnsNoSelection() throws {
        let assets = try SendNetworkFixture.assets()
        let source = try XCTUnwrap(assets.first { $0.chain.name == "Ethereum" && $0.asset.symbol.lowercased() == "usdt" })
        let kusama = try XCTUnwrap(assets.first { $0.chain.name == "Kusama" })
        XCTAssertNil(SendNetworkSelection.member(for: source, on: kusama.chain))
    }
}

private final class SendBalanceDeliverySpy: AccountInfoSubscriptionAdapterHandler {
    var count = 0
    func handleAccountInfo(result _: Result<AccountInfo?, Error>, accountId _: AccountId, chainAsset _: ChainAsset) { count += 1 }
}

enum SendNetworkFixture {
    static func assets() throws -> [ChainAsset] {
        let url = try XCTUnwrap(Bundle(for: SendNetworkSwitchTests.self).url(forResource: "chains_v13_20261009", withExtension: "json", subdirectory: "Registry"))
        let data = try Data(contentsOf: url)
        let chains = try JSONDecoder().decode([ChainModel].self, from: ChainSyncService.coerceChainsPayloadForCompatibility(data))
        return chains.flatMap(\.chainAssets) + UniversalWalletRegistry.appOwnedProductionChains.flatMap(\.chainAssets)
    }
}
