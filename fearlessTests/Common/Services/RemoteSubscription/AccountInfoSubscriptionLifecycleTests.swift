import Foundation
import RobinHood
import SSFModels
import XCTest
@testable import fearless

@MainActor
final class AccountInfoSubscriptionLifecycleTests: AccountInfoSubscriptionCase {
    func testSetupRegistersTheSameServiceWithChainsAndEvents() async throws {
        let f = fixture()
        try await f.start([])
        let identity = try ObjectIdentifier(XCTUnwrap(f.service))
        XCTAssertEqual(f.registry.subscribed, [identity])
        XCTAssertEqual(f.events.added, [identity])
    }

    func testRepeatedSetupDoesNotRegisterDuplicateObservers() async throws {
        let f = fixture()
        try await f.start([])
        try XCTUnwrap(f.service).setup()
        XCTAssertEqual(f.registry.subscribed.count, 1)
        XCTAssertEqual(f.events.added.count, 1)
    }

    func testAvailableSubstrateAssetsAttachExactSelectedAccountAndAssetKeys() async throws {
        let f = fixture()
        let chain = AccountInfoSubscriptionFixture.chain(assets: ["0", "1"])
        try await f.start([chain])
        let account = try XCTUnwrap(f.wallet.fetch(for: chain.accountRequest())?.accountId)
        XCTAssertEqual(f.substrate.attachments.count, 2)
        XCTAssertEqual(Set(f.substrate.attachments.map(\.account)), [account])
        XCTAssertEqual(Set(f.substrate.attachments.map { $0.asset.asset.id }), ["0", "1"])
        XCTAssertTrue(f.ethereum.attachments.isEmpty)
    }

    func testUnavailableChainDoesNotAttach() async throws {
        let f = fixture()
        try await f.start([AccountInfoSubscriptionFixture.chain()], available: [])
        XCTAssertTrue(f.substrate.attachments.isEmpty)
    }

    func testWalletWithoutCompatibleAccountDoesNotAttach() async throws {
        let f = fixture(wallet: AccountInfoSubscriptionFixture.wallet(compatible: false))
        try await f.start([AccountInfoSubscriptionFixture.chain()])
        XCTAssertTrue(f.substrate.attachments.isEmpty)
    }

    func testEthereumChainDoesNotCreateSubstrateAccountInfoSubscription() async throws {
        let f = fixture()
        try await f.start([AccountInfoSubscriptionFixture.chain(ethereum: true)])
        XCTAssertTrue(f.substrate.attachments.isEmpty)
        XCTAssertTrue(f.ethereum.attachments.isEmpty)
    }

    func testThrottleDetachesAllSubscriptionsWithTheirExactAccountKeys() async throws {
        let f = fixture()
        try await f.start([AccountInfoSubscriptionFixture.chain(assets: ["0", "1"])])
        let expected = Set(f.substrate.attachments.map { $0.asset.uniqueKey(accountId: $0.account) })
        try XCTUnwrap(f.service).throttle()
        await f.tasks.drain()
        XCTAssertEqual(Set(f.substrate.detachments.map(\.key)), expected)
        XCTAssertEqual(Set(f.substrate.detachments.map(\.id)), Set(f.substrate.attachments.compactMap(\.result)))
    }

    func testThrottleUnregistersTheServiceFromBothSourcesAndIsIdempotent() async throws {
        let f = fixture()
        try await f.start([])
        let identity = try ObjectIdentifier(XCTUnwrap(f.service))
        try XCTUnwrap(f.service).throttle()
        try XCTUnwrap(f.service).throttle()
        XCTAssertEqual(f.registry.unsubscribed, [identity])
        XCTAssertEqual(f.events.removed, [identity])
    }

    func testRestartAfterThrottleCreatesOneFreshSubscription() async throws {
        let f = fixture()
        let chain = AccountInfoSubscriptionFixture.chain()
        try await f.start([chain])
        try XCTUnwrap(f.service).throttle()
        try await f.start([chain])
        XCTAssertEqual(f.substrate.attachments.count, 2)
        XCTAssertEqual(f.substrate.detachments.map(\.id), ["subscription-1"])
    }

    func testNilSubscriptionIdentifierIsNotDetachedAndCanBeRetried() async throws {
        let f = fixture()
        let chain = AccountInfoSubscriptionFixture.chain()
        f.substrate.configure(nilResult: true)
        try await f.start([chain])
        XCTAssertTrue(f.substrate.detachments.isEmpty)
        f.substrate.configure()
        try await f.deliver([.update(newItem: chain)])
        XCTAssertEqual(f.substrate.attachments.count, 2)
        try XCTUnwrap(f.service).throttle()
        XCTAssertEqual(f.substrate.detachments.map(\.id), ["subscription-2"])
    }
}
