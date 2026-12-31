import RobinHood
import SSFModels
import XCTest
@testable import fearless

/// The chain registry reports a removed chain by its id, but AccountInfoUpdatingService stores its account
/// subscriptions by chain-asset key, so a removal found nothing: it only logged "Expected to remove subscription", the
/// node subscriptions of every asset of the chain stayed, and the next wallet change attached the removed chain again.
final class AccountInfoChainRemovalTests: XCTestCase {
    func testRemovingAChainEndsTheSubscriptionOfEachOfItsAssets() throws {
        let harness = CovFBalAccountInfoHarness()
        let wallet = AccountGenerator.generateMetaAccount()
        let accountId = try XCTUnwrap(wallet.substrateAccountId)
        let removed = CovFBalChains.chain(assets: [
            CovFBalChains.asset(id: "0"),
            CovFBalChains.asset(id: "1", utility: false)
        ])
        let kept = CovFBalChains.chain(assets: [CovFBalChains.asset(id: "0")])
        let service = harness.makeService(wallet: wallet)
        attach(service, harness: harness, chains: [removed, kept])

        let detached = expectation(description: "each asset of the removed chain detached")
        detached.expectedFulfillmentCount = 2
        harness.substrate.onDetach = { detached.fulfill() }

        harness.registry.deliver([.delete(deletedIdentifier: removed.chainId)])
        wait(for: [detached], timeout: 5)
        harness.substrate.onDetach = nil
        covFBalSettle()

        let removedKeys = removed.chainAssets.map { $0.uniqueKey(accountId: accountId) }
        XCTAssertEqual(Set(harness.substrate.detachedKeys), Set(removedKeys))
        XCTAssertEqual(harness.substrate.detachedKeys.count, 2)
        XCTAssertFalse(harness.logger.errors.contains { $0.contains("Expected to remove") }, "\(harness.logger.errors)")
        XCTAssertTrue(harness.ethereum.detachedIds.isEmpty)
    }

    func testARemovedChainIsNotAttachedAgainWhenTheWalletChanges() throws {
        let harness = CovFBalAccountInfoHarness()
        let removed = CovFBalChains.chain(assets: [CovFBalChains.asset(id: "0")])
        let kept = CovFBalChains.chain(assets: [CovFBalChains.asset(id: "0")])
        let service = harness.makeService(wallet: AccountGenerator.generateMetaAccount())
        attach(service, harness: harness, chains: [removed, kept])

        harness.registry.deliver([.delete(deletedIdentifier: removed.chainId)])
        covFBalSettle()

        let next = AccountGenerator.generateMetaAccount()
        let nextAccountId = try XCTUnwrap(next.substrateAccountId)
        let reattached = expectation(description: "the kept chain attached for the next wallet")
        reattached.assertForOverFulfill = false
        harness.substrate.onAttach = { reattached.fulfill() }

        service.update(selectedMetaAccount: next)
        wait(for: [reattached], timeout: 5)
        covFBalSettle(0.5)
        harness.substrate.onAttach = nil

        let attachedForNext = zip(harness.substrate.attachedAccountIds, harness.substrate.attachedChainAssets)
            .filter { $0.0 == nextAccountId }
            .map(\.1.chain.chainId)
        XCTAssertEqual(attachedForNext, [kept.chainId], "only the chain still in the registry is attached")
    }

    /// A chain removed while its subscription is still being attached: the removal finds nothing stored yet, so the
    /// attach used to store a subscription nothing would end.
    func testASubscriptionStillBeingAttachedWhenItsChainIsRemovedIsEnded() throws {
        let gated = GatedAccountInfoSubscriptionStub()
        let harness = CovFBalAccountInfoHarness()
        let removed = CovFBalChains.chain(assets: [CovFBalChains.asset(id: "0")])
        let service = AccountInfoUpdatingService(
            selectedAccount: AccountGenerator.generateMetaAccount(),
            chainRegistry: harness.registry,
            remoteSubscriptionService: gated,
            ethereumRemoteSubscriptionService: harness.ethereum,
            logger: harness.logger,
            eventCenter: harness.events
        )
        harness.registry.availableIds = [removed.chainId]
        service.setup()

        harness.registry.deliver([.insert(newItem: removed)])
        XCTAssertTrue(covFBalEventually { gated.waitingAttaches == 1 }, "the attach is under way")
        harness.registry.deliver([.delete(deletedIdentifier: removed.chainId)])
        covFBalSettle()

        let detached = expectation(description: "the late subscription is ended")
        gated.onDetach = { detached.fulfill() }
        gated.releaseAttaches()
        wait(for: [detached], timeout: 5)
        gated.onDetach = nil

        XCTAssertEqual(gated.detachedIds, ["gated-1"])

        // Nothing of the removed chain is left to end: a wallet change detaches nothing more.
        service.update(selectedMetaAccount: AccountGenerator.generateMetaAccount())
        covFBalSettle(0.5)
        XCTAssertEqual(gated.detachedIds, ["gated-1"])
        withExtendedLifetime(service) {}
    }

    /// Sets the service up with `chains` available and waits until every asset's subscription is stored.
    private func attach(_ service: AccountInfoUpdatingService, harness: CovFBalAccountInfoHarness, chains: [ChainModel]) {
        harness.registry.availableIds = Set(chains.map(\.chainId))
        service.setup()
        let attached = expectation(description: "attached")
        attached.expectedFulfillmentCount = chains.map(\.assets.count).reduce(0, +)
        harness.substrate.onAttach = { attached.fulfill() }
        harness.registry.deliver(chains.map { .insert(newItem: $0) })
        wait(for: [attached], timeout: 5)
        harness.substrate.onAttach = nil
        covFBalSettle()
    }
}

/// Holds every attach until `releaseAttaches()`, then answers `gated-1`, `gated-2`, …
private final class GatedAccountInfoSubscriptionStub: WalletRemoteSubscriptionServiceProtocol {
    var onDetach: (() -> Void)?

    private let lock = NSLock()
    private var waiting: [CheckedContinuation<Void, Never>] = []
    private var released = false
    private var attaches = 0
    private var storedDetachedIds: [String] = []

    var waitingAttaches: Int { lock.lock(); defer { lock.unlock() }; return waiting.count }
    var detachedIds: [String] { lock.lock(); defer { lock.unlock() }; return storedDetachedIds }

    func releaseAttaches() {
        lock.lock()
        released = true
        let continuations = waiting
        waiting = []
        lock.unlock()
        continuations.forEach { $0.resume() }
    }

    func attachToAccountInfo(
        of _: AccountId,
        chainAsset _: ChainAsset,
        queue _: DispatchQueue?,
        closure _: RemoteSubscriptionClosure?
    ) async -> String? {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            let resumeNow: Bool = lock.withLock {
                if released { return true }
                waiting.append(continuation)
                return false
            }
            if resumeNow {
                continuation.resume()
            }
        }
        return lock.withLock {
            attaches += 1
            return "gated-\(attaches)"
        }
    }

    func detachFromAccountInfo(
        for subscriptionId: String,
        chainAssetKey _: ChainAssetKey,
        queue _: DispatchQueue?,
        closure: RemoteSubscriptionClosure?
    ) {
        lock.lock()
        storedDetachedIds.append(subscriptionId)
        let callback = onDetach
        lock.unlock()
        closure?(.success(()))
        callback?()
    }
}
