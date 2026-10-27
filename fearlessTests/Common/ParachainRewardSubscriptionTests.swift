import XCTest
@testable import fearless

final class ParachainRewardSubscriptionTests: XCTestCase {
    func testSetupObservesChainQualifiedTotalIssuance() throws {
        let fixture = try RewardSubscriptionFixture(.parachain)
        fixture.service.setup(); fixture.waitForSubscriptions(1)
        XCTAssertEqual(fixture.provider.storageKeys, [fixture.key])
    }

    func testRepeatedSetupRetainsOneSubscription() throws {
        let fixture = try RewardSubscriptionFixture(.parachain)
        fixture.service.setup(); fixture.service.setup(); fixture.waitForSubscriptions(1)
        fixture.assertNoExtraSubscriptions(1)
    }

    func testThrottleBeforeSetupDoesNotPreventInitialSubscription() throws {
        let fixture = try RewardSubscriptionFixture(.parachain)
        fixture.service.throttle(); fixture.assertNoExtraSubscriptions(0)
        fixture.service.setup(); fixture.waitForSubscriptions(1)
    }

    func testThrottleThenSetupRestoresSubscription() throws {
        let fixture = try RewardSubscriptionFixture(.parachain)
        fixture.service.setup(); fixture.waitForSubscriptions(1)
        fixture.service.throttle(); fixture.service.setup(); fixture.waitForSubscriptions(2)
    }

    func testRepeatedThrottleStillAllowsExactlyOneRestart() throws {
        let fixture = try RewardSubscriptionFixture(.parachain)
        fixture.service.setup(); fixture.waitForSubscriptions(1)
        fixture.service.throttle(); fixture.service.throttle()
        fixture.service.setup(); fixture.service.setup(); fixture.waitForSubscriptions(2)
        fixture.assertNoExtraSubscriptions(2)
    }

    func testEveryRestartCycleRestoresOneSubscription() throws {
        let fixture = try RewardSubscriptionFixture(.parachain)
        for _ in 0 ..< 3 { fixture.service.setup(); fixture.service.throttle() }
        fixture.waitForSubscriptions(3)
    }
}
