@testable import fearless
import XCTest

final class DemeterCapabilityTests: XCTestCase {
    override func tearDown() {
        ExactAssetPriceCache.shared.clear()
        super.tearDown()
    }

    func testMissingPalletExplainsWhyBrowsingIsUnavailable() {
        let value = DemeterRuntimeCapabilities(palletAvailable: false, storage: [], calls: [])
        XCTAssertFalse(value.canBrowse)
        XCTAssertFalse(value.canMutate)
        XCTAssertEqual(value.unavailableReason, "The connected SORA runtime does not expose Demeter Farming.")
    }

    func testBothPoolAndRewardStorageAreRequiredForBrowsing() {
        for storage: Set<String> in [[], ["Pools"], ["TokenInfos"]] {
            let value = DemeterRuntimeCapabilities(palletAvailable: true, storage: storage, calls: [])
            XCTAssertFalse(value.canBrowse)
            XCTAssertEqual(
                value.unavailableReason,
                "Demeter pool storage is unavailable on this SORA runtime."
            )
        }
    }

    func testCompleteCapabilitiesAllowBrowsingAndActions() {
        let value = DemeterDisplayFixture().capabilities
        XCTAssertTrue(value.canBrowse)
        XCTAssertTrue(value.canMutate)
        XCTAssertNil(value.unavailableReason)
    }

    func testMissingActionKeepsDiscoveryButExplainsMutationLimit() {
        let value = DemeterRuntimeCapabilities(
            palletAvailable: true, storage: ["Pools", "TokenInfos"], calls: ["deposit", "withdraw"]
        )
        XCTAssertTrue(value.canBrowse)
        XCTAssertFalse(value.canMutate)
        XCTAssertEqual(
            value.unavailableReason,
            "Pool discovery is available, but this runtime cannot deposit, withdraw, or claim."
        )
    }

    func testRuntimeNamesMatchAcrossCaseAndUnderscoreConventions() {
        let value = DemeterRuntimeCapabilities(
            palletAvailable: true, storage: ["POOLS", "token_infos"],
            calls: ["DEPOSIT", "Withdraw", "get_rewards"]
        )
        XCTAssertTrue(value.canBrowse)
        XCTAssertTrue(value.hasCall("getRewards"))
        XCTAssertEqual(value.resolvedCallName("getRewards"), "get_rewards")
        XCTAssertNil(value.resolvedCallName("unknown"))
    }

    func testPositionIsActiveOnlyWithPositiveDepositOrRewards() {
        let fixture = DemeterDisplayFixture()
        let identity = fixture.pool().identity
        for (deposit, reward, expected) in [
            ("0", "0", false), ("1", "0", true), ("0", "1", true),
            ("bad", "0", false), ("-1", "0", false), ("0", "bad", false), ("bad", "1", true)
        ] {
            let position = DemeterAccountPosition(identity: identity, pooledTokens: deposit, rewards: reward)
            XCTAssertEqual(position.isActive, expected, "\(deposit), \(reward)")
        }
    }
}
