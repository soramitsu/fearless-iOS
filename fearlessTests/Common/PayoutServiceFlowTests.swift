import RobinHood
import XCTest
@testable import fearless

final class PayoutServiceResolver: PayoutValidatorsFactoryProtocol {
    var accounts: [Data] = []
    var receivedAddress: String?
    var receivedRange: EraRange?
    var failure: Error?
    func createResolutionOperation(
        for address: AccountAddress, eraRangeClosure: @escaping () throws -> EraRange?
    ) -> CompoundOperationWrapper<[AccountId]> {
        CompoundOperationWrapper(targetOperation: ClosureOperation {
            self.receivedAddress = address
            self.receivedRange = try eraRangeClosure()
            if let failure = self.failure { throw failure }
            return self.accounts
        })
    }
}

final class PayoutServiceFlowTests: XCTestCase {
    func testFullFetchConnectsHistoryLedgerExposureAndRewardCalculation() throws {
        let fixture = try configured()
        let result = try fixture.execute(fixture.service.fetchPayoutsOperationWrapper())
        XCTAssertEqual(result.activeEra, 10)
        XCTAssertEqual(result.historyDepth, 3)
        let payout = try XCTUnwrap(result.payouts.first)
        XCTAssertEqual(result.payouts.count, 1)
        XCTAssertEqual(payout.era, 9)
        XCTAssertEqual(payout.reward, 10)
        XCTAssertEqual(payout.validator, fixture.base.first)
        XCTAssertEqual(payout.identity?.name, "Validator")
        let resolver = try XCTUnwrap(fixture.resolver as? PayoutServiceResolver)
        XCTAssertEqual(resolver.receivedAddress, try fixture.base.address(fixture.base.nominator))
        XCTAssertEqual(resolver.receivedRange?.start, 7)
        XCTAssertEqual(resolver.receivedRange?.end, 9)
    }

    func testNoResolverProducesExplicitUnavailableResult() throws {
        let fixture = try PayoutOperationFixture()
        XCTAssertThrowsError(try fixture.execute(fixture.service.fetchPayoutsOperationWrapper()))
        XCTAssertTrue(fixture.storage.requestedPaths.isEmpty)
    }

    func testRequiredRewardHistoryFailureCannotPublishPartialPayouts() throws {
        let fixture = try configured()
        fixture.storage
            .failures[StorageCodingPath.totalValidatorReward.itemName] = NSError(
                domain: "reward history",
                code: 3
            )
        XCTAssertThrowsError(try fixture.execute(fixture.service.fetchPayoutsOperationWrapper())) {
            XCTAssertEqual(($0 as NSError).domain, "reward history")
        }
    }

    func testExposureFailureCannotPublishPartialPayouts() throws {
        let fixture = try configured()
        fixture.storage
            .failures[StorageCodingPath.validatorExposureClipped.itemName] = NSError(
                domain: "exposure",
                code: 3
            )
        XCTAssertThrowsError(try fixture.execute(fixture.service.fetchPayoutsOperationWrapper()))
    }

    func testIdentityFailurePropagatesRatherThanLosingItsCause() throws {
        let fixture = try configured(); fixture.identity.failure = NSError(domain: "identity", code: 4)
        XCTAssertThrowsError(try fixture.execute(fixture.service.fetchPayoutsOperationWrapper())) {
            XCTAssertEqual(($0 as NSError).domain, "identity")
        }
    }

    func testResolverFailureCannotReturnSuccessfulEmptyPayouts() throws {
        let fixture = try configured()
        let resolver = try XCTUnwrap(fixture.resolver as? PayoutServiceResolver)
        resolver.failure = NSError(domain: "validator resolution", code: 5)
        XCTAssertThrowsError(try fixture.execute(fixture.service.fetchPayoutsOperationWrapper())) {
            XCTAssertEqual(($0 as NSError).domain, "validator resolution")
        }
    }

    private func configured() throws -> PayoutOperationFixture {
        let fixture = try PayoutOperationFixture()
        let resolver = PayoutServiceResolver(); resolver.accounts = [fixture.base.first]; fixture
            .resolver = resolver
        try fixture.storage.put(.currentEra, value: "10")
        try fixture.storage.put(.activeEra, value: ["index": "10", "start": "50"])
        try fixture.storage.put(.controller, value: fixture.base.second.base64EncodedString())
        try fixture.storage.put(.stakingLedger, value: [
            "stash": fixture.base.first.base64EncodedString(), "total": "400", "active": "400",
            "unlocking": [], "claimedRewards": ["7", "8"]
        ])
        try fixture.storage.put(.totalValidatorReward, value: "10000")
        try fixture.storage.put(.rewardPointsPerValidator, value: [
            "total": "100", "individual": [[fixture.base.first.base64EncodedString(), "25"]]
        ])
        try fixture.storage.put(.validatorExposureClipped, value: [
            "total": "400", "own": "100", "others": [[
                "who": fixture.base.nominator.base64EncodedString(), "value": "200"
            ]]
        ])
        try fixture.storage.put(.erasPrefs, value: ["commission": "200000000", "blocked": false])
        fixture.identity
            .identities =
            [try fixture.base
                .address(fixture.base.first): AccountIdentity(name: "Validator", parentName: nil)]
        return fixture
    }
}
