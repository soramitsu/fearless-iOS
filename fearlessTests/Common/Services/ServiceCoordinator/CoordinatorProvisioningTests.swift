import Foundation
import SSFModels
import XCTest
@testable import fearless

@MainActor
final class CoordinatorProvisioningTests: CoordinatorContractCase {
    private func enriched(_ wallet: fearless.MetaAccountModel) -> fearless.MetaAccountModel {
        wallet.replacingChainAccounts([
            ChainAccountModel(chainId: String(repeating: "a", count: 64), accountId: Data(repeating: 0x44, count: 32), publicKey: Data(repeating: 0x44, count: 32), cryptoType: 0, ethereumBased: false)
        ])
    }

    func testUnavailableRootMaterialDoesNotProvisionOrRewriteWallet() async throws {
        let wallet = CoordinatorLifecycleFixture.wallet()
        let f = try fixture(wallet: wallet)
        try XCTUnwrap(f.coordinator).updateOnAccountChange()
        await f.drain()
        XCTAssertEqual(f.mnemonic.wallets, [wallet])
        XCTAssertTrue(f.provisioning.calls.isEmpty)
        XCTAssertEqual(f.settings.value, wallet)
        XCTAssertEqual(f.account.wallets, [wallet])
    }

    func testUnchangedProvisioningPreservesExactRootInputWithoutRedundantSaveNotification() async throws {
        let wallet = CoordinatorLifecycleFixture.wallet()
        let f = try fixture(wallet: wallet)
        f.mnemonic.configure(.success("synthetic root material"))
        try XCTUnwrap(f.coordinator).updateOnAccountChange()
        await f.drain()
        XCTAssertEqual(f.provisioning.calls.count, 1)
        let call = try XCTUnwrap(f.provisioning.calls.first)
        XCTAssertEqual(call.0, wallet)
        XCTAssertEqual(call.1, "synthetic root material")
        XCTAssertEqual(f.account.wallets, [wallet])
        XCTAssertEqual(f.assets.wallets, [wallet])
        XCTAssertEqual(f.settings.value, wallet)
    }

    func testProvisionedAccountsPersistAndPublishExactUpdatedWalletOnMain() async throws {
        let wallet = CoordinatorLifecycleFixture.wallet()
        let updated = enriched(wallet)
        let f = try fixture(wallet: wallet)
        f.mnemonic.configure(.success("synthetic root material"))
        f.provisioning.configure(wallet: updated)
        let published = expectation(description: "Provisioned wallet is published to both observers")
        f.assets.onUpdate = { wallet in
            if wallet == updated {
                published.fulfill()
            }
        }
        try XCTUnwrap(f.coordinator).updateOnAccountChange()
        await fulfillment(of: [published], timeout: 3)
        await f.drain()
        XCTAssertEqual(f.settings.value, updated)
        XCTAssertEqual(f.account.wallets, [wallet, updated])
        XCTAssertEqual(f.assets.wallets, [wallet, updated])
        XCTAssertEqual(f.account.updateThreads, [true, true])
        let reloaded: fearless.MetaAccountModel? = try await withCheckedThrowingContinuation { continuation in
            f.settings.setup(runningCompletionIn: .main) { continuation.resume(with: $0) }
        }
        XCTAssertEqual(reloaded, updated)
    }

    func testRootProviderFailureReleasesOwnershipForRetry() async throws {
        let wallet = CoordinatorLifecycleFixture.wallet()
        let f = try fixture(wallet: wallet)
        f.mnemonic.configure(.failure(NSError(domain: "coordinator.root", code: 1)))
        try XCTUnwrap(f.coordinator).updateOnAccountChange()
        await f.drain()
        f.mnemonic.configure(.success(nil))
        try XCTUnwrap(f.coordinator).updateOnAccountChange()
        await f.drain()
        XCTAssertEqual(f.mnemonic.wallets, [wallet, wallet])
        XCTAssertTrue(f.provisioning.calls.isEmpty)
        XCTAssertEqual(f.settings.value, wallet)
    }

    func testProvisioningFailureReleasesOwnershipForRetry() async throws {
        let wallet = CoordinatorLifecycleFixture.wallet()
        let f = try fixture(wallet: wallet)
        f.mnemonic.configure(.success("synthetic root material"))
        f.provisioning.configure(error: NSError(domain: "coordinator.provision", code: 2))
        try XCTUnwrap(f.coordinator).updateOnAccountChange()
        await f.drain()
        f.provisioning.configure()
        try XCTUnwrap(f.coordinator).updateOnAccountChange()
        await f.drain()
        XCTAssertEqual(f.provisioning.calls.map(\.0), [wallet, wallet])
        XCTAssertEqual(f.settings.value, wallet)
        XCTAssertEqual(f.account.wallets, [wallet, wallet])
    }

    func testRepeatedUpdatesCoalesceOneInFlightWalletProvisioning() async throws {
        let wallet = CoordinatorLifecycleFixture.wallet()
        let f = try fixture(wallet: wallet)
        let gate = f.gate()
        f.mnemonic.configure(.success("synthetic root material"), gate: gate)
        try XCTUnwrap(f.coordinator).updateOnAccountChange()
        await f.wait { f.mnemonic.wallets.count == 1 }
        for _ in 0 ..< 4 {
            try XCTUnwrap(f.coordinator).updateOnAccountChange()
        }
        XCTAssertEqual(f.mnemonic.wallets, [wallet])
        gate.signal()
        await f.drain()
        XCTAssertEqual(f.provisioning.calls.count, 1)
        XCTAssertEqual(f.account.wallets.count, 5)
    }

    func testDifferentWalletsHaveIndependentInFlightOwnership() async throws {
        let first = CoordinatorLifecycleFixture.wallet()
        let second = CoordinatorLifecycleFixture.wallet(id: "second-wallet")
        let f = try fixture(wallet: first)
        let gate = f.gate()
        f.mnemonic.configure(.success(nil), gate: gate)
        try XCTUnwrap(f.coordinator).updateOnAccountChange()
        await f.wait { f.mnemonic.wallets.count == 1 }
        try f.select(second)
        try XCTUnwrap(f.coordinator).updateOnAccountChange()
        f.mnemonic.configure(.success(nil))
        gate.signal()
        await f.drain()
        XCTAssertEqual(f.mnemonic.wallets, [first, second])
        XCTAssertEqual(f.settings.value, second)
        XCTAssertEqual(f.account.wallets, [first, second])
    }

    func testOldProvisioningCannotReplaceNewlySelectedWallet() async throws {
        let first = CoordinatorLifecycleFixture.wallet()
        let second = CoordinatorLifecycleFixture.wallet(id: "replacement-wallet")
        let f = try fixture(wallet: first)
        let gate = f.gate()
        f.mnemonic.configure(.success("synthetic root material"), gate: gate)
        f.provisioning.configure(wallet: enriched(first))
        try XCTUnwrap(f.coordinator).updateOnAccountChange()
        await f.wait { f.mnemonic.wallets.count == 1 }
        try f.select(second)
        gate.signal()
        await f.drain()
        XCTAssertEqual(f.settings.value, second)
        XCTAssertEqual(f.account.wallets, [first])
        XCTAssertEqual(f.assets.wallets, [first])
    }

    func testOldProvisioningCannotOverwriteNewMetadataWithTheSameWalletID() async throws {
        let original = CoordinatorLifecycleFixture.wallet()
        let renamed = original.replacingName("User's new wallet name")
        let f = try fixture(wallet: original)
        let gate = f.gate()
        f.mnemonic.configure(.success("synthetic root material"), gate: gate)
        f.provisioning.configure(wallet: enriched(original))
        try XCTUnwrap(f.coordinator).updateOnAccountChange()
        await f.wait { f.mnemonic.wallets.count == 1 }
        try f.select(renamed)
        gate.signal()
        await f.drain()
        XCTAssertEqual(f.settings.value, renamed)
        XCTAssertEqual(f.account.wallets, [original])
    }

    func testProvisioningCannotJumpAheadOfAnUncommittedUserSave() async throws {
        let wallet = CoordinatorLifecycleFixture.wallet()
        let f = try fixture(wallet: wallet)
        let gate = f.gate()
        f.mnemonic.configure(.success("synthetic root material"), gate: gate)
        f.provisioning.configure(wallet: enriched(wallet))
        try XCTUnwrap(f.coordinator).updateOnAccountChange()
        await f.wait { f.mnemonic.wallets.count == 1 }
        f.queue.isSuspended = true
        XCTAssertTrue(f.settings.save(value: wallet, runningCompletionIn: nil, completionClosure: nil))
        gate.signal()
        await withCheckedContinuation { continuation in
            f.provisioningTasks.notify(queue: f.background) { continuation.resume() }
        }
        XCTAssertEqual(f.settings.value, wallet)
        XCTAssertEqual(f.account.wallets, [wallet])
        f.queue.isSuspended = false
        await f.drain()
        XCTAssertEqual(f.settings.value, wallet)
    }
}
