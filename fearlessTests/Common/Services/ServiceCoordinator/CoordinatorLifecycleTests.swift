import Foundation
import UIKit
import XCTest
@testable import fearless

@MainActor
class CoordinatorContractCase: XCTestCase {
    func fixture(
        wallet: fearless.MetaAccountModel? = nil,
        others: [fearless.MetaAccountModel] = []
    ) throws -> CoordinatorLifecycleFixture {
        let fixture = try CoordinatorLifecycleFixture(wallet: wallet, others: others)
        addTeardownBlock { await fixture.cleanup() }
        return fixture
    }
}

@MainActor
final class CoordinatorLifecycleTests: CoordinatorContractCase {
    func testSetupStartsRegistryAndAllRequiredServicesWithoutOpeningSessions() throws {
        let f = try fixture()
        try XCTUnwrap(f.coordinator).setup()
        XCTAssertEqual(f.registryStarts, 1)
        XCTAssertEqual(f.account.setups, 1)
        XCTAssertEqual(f.phishing.setups, 1)
        XCTAssertEqual(f.scam.calls, 1)
        XCTAssertEqual(f.polkaswap.calls, 1)
        XCTAssertEqual(f.connections.setups, 1)
        XCTAssertEqual(f.legacyStarts, 1)
        XCTAssertEqual(f.assets.setups, 1)
        XCTAssertEqual(f.prices.setups, 1)
        XCTAssertEqual(f.prices.updates, 0)
        XCTAssertEqual(f.connections.sessionMutationCalls, 0)
        XCTAssertEqual(f.assets.visibilityCalls, 0)
    }

    func testSetupWithoutSelectedWalletDoesNotReadRootMaterial() async throws {
        let f = try fixture()
        try XCTUnwrap(f.coordinator).setup()
        await f.drain()
        XCTAssertTrue(f.mnemonic.wallets.isEmpty)
        XCTAssertTrue(f.provisioning.calls.isEmpty)
        XCTAssertTrue(f.account.wallets.isEmpty)
    }

    func testObserversRegisterForAuthorizedUnlockProtectedDataAndForegroundOnlyOnce() throws {
        let f = try fixture()
        try XCTUnwrap(f.coordinator).setup()
        try XCTUnwrap(f.coordinator).setup()
        XCTAssertEqual(f.center.names, [.walletAuthorizedUnlock, UIApplication.protectedDataDidBecomeAvailableNotification, UIApplication.didBecomeActiveNotification])
        XCTAssertEqual(f.center.removed, 0)
    }

    func testThrottleStopsActiveServicesAndRemovesRetryObservers() throws {
        let f = try fixture()
        try XCTUnwrap(f.coordinator).setup()
        try XCTUnwrap(f.coordinator).throttle()
        XCTAssertEqual(f.phishing.throttles, 1)
        XCTAssertEqual(f.account.throttles, 1)
        XCTAssertEqual(f.connections.throttles, 1)
        XCTAssertEqual(f.assets.throttles, 1)
        XCTAssertEqual(f.legacyStops, 1)
        XCTAssertEqual(f.center.removed, 3)
        XCTAssertEqual(f.scam.calls, 1)
        XCTAssertEqual(f.polkaswap.calls, 1)
    }

    func testRepeatedThrottleDoesNotRemoveObserverTokensTwice() throws {
        let f = try fixture()
        try XCTUnwrap(f.coordinator).setup()
        try XCTUnwrap(f.coordinator).throttle()
        try XCTUnwrap(f.coordinator).throttle()
        XCTAssertEqual(f.center.removed, 3)
    }

    func testSetupAfterThrottleRestoresAllRetryObservers() throws {
        let f = try fixture()
        try XCTUnwrap(f.coordinator).setup()
        try XCTUnwrap(f.coordinator).throttle()
        try XCTUnwrap(f.coordinator).setup()
        XCTAssertEqual(f.center.names.count, 6)
        XCTAssertEqual(f.center.removed, 3)
        XCTAssertEqual(f.registryStarts, 2)
    }

    func testReleasingInactiveCoordinatorRemovesObservers() async throws {
        let f = try fixture()
        try XCTUnwrap(f.coordinator).setup()
        weak var observed = f.coordinator
        f.coordinator = nil
        await f.wait { observed == nil }
        XCTAssertNil(observed)
        XCTAssertEqual(f.center.removed, 3)
    }

    func testAccountChangeWithoutSelectionDoesNotUpdateOrProvision() async throws {
        let f = try fixture()
        try XCTUnwrap(f.coordinator).updateOnAccountChange()
        await f.drain()
        XCTAssertTrue(f.account.wallets.isEmpty)
        XCTAssertTrue(f.assets.wallets.isEmpty)
        XCTAssertTrue(f.mnemonic.wallets.isEmpty)
    }

    func testAccountChangePropagatesExactSelectedWalletToBothConsumers() async throws {
        let wallet = CoordinatorLifecycleFixture.wallet()
        let f = try fixture(wallet: wallet)
        try XCTUnwrap(f.coordinator).updateOnAccountChange()
        await f.drain()
        XCTAssertEqual(f.account.wallets, [wallet])
        XCTAssertEqual(f.assets.wallets, [wallet])
        XCTAssertEqual(f.mnemonic.wallets, [wallet])
        XCTAssertEqual(f.settings.value, wallet)
    }

    func testUnlockNotificationRetriesCurrentSelection() async throws {
        let wallet = CoordinatorLifecycleFixture.wallet()
        let f = try fixture()
        try XCTUnwrap(f.coordinator).setup()
        try f.select(wallet)
        f.center.post(name: UIApplication.protectedDataDidBecomeAvailableNotification, object: nil)
        await f.drain()
        XCTAssertEqual(f.mnemonic.wallets, [wallet])
    }

    func testForegroundNotificationUsesReplacementWallet() async throws {
        let first = CoordinatorLifecycleFixture.wallet()
        let second = CoordinatorLifecycleFixture.wallet(id: "replacement-wallet")
        let f = try fixture(wallet: first)
        try XCTUnwrap(f.coordinator).setup()
        await f.drain()
        try f.select(second)
        f.center.post(name: UIApplication.didBecomeActiveNotification, object: nil)
        await f.drain()
        XCTAssertEqual(f.mnemonic.wallets, [first, second])
    }

    func testNotificationsAfterThrottleCannotReadRootMaterial() async throws {
        let f = try fixture()
        try XCTUnwrap(f.coordinator).setup()
        try f.select(CoordinatorLifecycleFixture.wallet())
        try XCTUnwrap(f.coordinator).throttle()
        f.center.post(name: UIApplication.didBecomeActiveNotification, object: nil)
        f.center.post(name: UIApplication.protectedDataDidBecomeAvailableNotification, object: nil)
        await f.drain()
        XCTAssertTrue(f.mnemonic.wallets.isEmpty)
    }

    func testUnrelatedNotificationsCannotTriggerProvisioning() async throws {
        let f = try fixture()
        try XCTUnwrap(f.coordinator).setup()
        try f.select(CoordinatorLifecycleFixture.wallet())
        f.center.post(name: UIApplication.didEnterBackgroundNotification, object: nil)
        await f.drain()
        XCTAssertTrue(f.mnemonic.wallets.isEmpty)
    }
}
