import Foundation
import RobinHood
import SSFUtils
import XCTest
@testable import fearless

final class RewardExplorerRequestTests: XCTestCase {
    func testEveryRoundRequestUsesJsonPostAndSelectsItsDecoderIdentity() throws {
        for kind in RewardExplorerFixture.Kind.allCases {
            let f = try RewardExplorerFixture(kind)
            let query = try f.query(f.factory.createLastRoundOperation())
            XCTAssertTrue(query.contains("rounds")); XCTAssertTrue(query.contains("id"))
            XCTAssertTrue(query.contains(kind == .subquery ? "last: 1" : "limit: 1"))
        }
    }

    func testEveryHistoryRequestUsesTheExactSelectedAccount() throws {
        for kind in RewardExplorerFixture.Kind.allCases {
            let f = try RewardExplorerFixture(kind)
            let query = try f.query(f.history())
            XCTAssertTrue(query.contains(kind == .giantsquid ? RewardExplorerFixture.accountId.toHex(includePrefix: true) : f.address))
            XCTAssertFalse(query.contains("timestamp_gte")); XCTAssertFalse(query.contains("greaterThanOrEqualTo"))
        }
    }

    func testSubqueryHistoryPreservesBothInclusiveTimestampBounds() throws {
        let f = try RewardExplorerFixture(.subquery); let query = try f.query(f.history(start: 10, end: 20))
        XCTAssertTrue(query.contains("greaterThanOrEqualTo:\"10\"")); XCTAssertTrue(query.contains("lessThanOrEqualTo:\"20\""))
        XCTAssertTrue(query.contains("reward: { isNull: false }"))
    }

    func testArrowsquidHistoryPreservesBothInclusiveTimestampBounds() throws {
        let f = try RewardExplorerFixture(.arrowsquid); let query = try f.query(f.history(start: 10, end: 20))
        XCTAssertTrue(query.contains("timestamp_gte: 10")); XCTAssertTrue(query.contains("timestamp_lte: 20"))
        XCTAssertTrue(query.contains("reward_isNull: false"))
    }

    func testGiantsquidHistoryHasBothInclusiveDateBounds() throws {
        let f = try RewardExplorerFixture(.giantsquid); let query = try f.query(f.history(start: 1_700_000_000, end: 1_700_000_100))
        XCTAssertTrue(query.contains("timestamp_gte:")); XCTAssertTrue(query.contains("timestamp_lte:"))
        XCTAssertTrue(query.contains("2023-11-14")); XCTAssertTrue(query.contains("stakingRewards"))
    }

    func testStartOnlyHistoryDoesNotInventAnEndBound() throws {
        for kind in RewardExplorerFixture.Kind.allCases {
            let f = try RewardExplorerFixture(kind); let query = try f.query(f.history(start: 10))
            XCTAssertTrue(query.contains(kind == .subquery ? "greaterThanOrEqualTo" : "timestamp_gte"))
            XCTAssertFalse(query.contains(kind == .subquery ? "lessThanOrEqualTo" : "timestamp_lte"))
        }
    }

    func testEndOnlyHistoryDoesNotInventAStartBound() throws {
        for kind in RewardExplorerFixture.Kind.allCases {
            let f = try RewardExplorerFixture(kind); let query = try f.query(f.history(end: 20))
            XCTAssertTrue(query.contains(kind == .subquery ? "lessThanOrEqualTo" : "timestamp_lte"))
            XCTAssertFalse(query.contains(kind == .subquery ? "greaterThanOrEqualTo" : "timestamp_gte"))
        }
    }

    func testZeroTimestampRemainsAnExplicitHistoryBound() throws {
        for kind in RewardExplorerFixture.Kind.allCases {
            let f = try RewardExplorerFixture(kind); let query = try f.query(f.history(start: 0, end: 0))
            XCTAssertTrue(query.contains(kind == .subquery ? "greaterThanOrEqualTo" : "timestamp_gte"))
            XCTAssertTrue(query.contains(kind == .subquery ? "lessThanOrEqualTo" : "timestamp_lte"))
        }
    }

    func testNegativeHistoryBoundsCannotReachTheNetwork() throws {
        for kind in RewardExplorerFixture.Kind.allCases {
            let f = try RewardExplorerFixture(kind)
            f.assertRejected(f.history(start: -1)); f.assertRejected(f.history(end: -1))
        }
    }

    func testReversedHistoryBoundsCannotReachTheNetwork() throws {
        for kind in RewardExplorerFixture.Kind.allCases {
            let f = try RewardExplorerFixture(kind); f.assertRejected(f.history(start: 21, end: 20))
        }
    }

    func testInvalidAddressCannotInjectGraphqlFields() throws {
        for kind in RewardExplorerFixture.Kind.allCases {
            let f = try RewardExplorerFixture(kind)
            f.assertRejected(f.history(address: "\" } injected { id } #")); f.assertRejected(f.history(address: ""))
        }
    }

    func testArrowsquidRejectsDatesBeyondItsGraphqlIntRange() throws {
        let f = try RewardExplorerFixture(.arrowsquid)
        f.assertRejected(f.history(start: Int64(Int32.max) + 1)); f.assertRejected(f.delegator(end: Int64(Int32.max) + 1))
    }

    func testMissingEndpointsRejectEverySupportedRequest() throws {
        for kind in RewardExplorerFixture.Kind.allCases {
            let f = try RewardExplorerFixture(kind, endpoint: nil)
            f.assertRejected(f.factory.createLastRoundOperation()); f.assertRejected(f.apr()); f.assertRejected(f.history())
            if kind != .giantsquid {
                f.assertRejected(f.delegator())
            }
        }
    }

    func testReleasedFactoryCannotSendAnUnownedRequest() throws {
        var f: RewardExplorerFixture? = try RewardExplorerFixture(.giantsquid)
        let operation = try XCTUnwrap(f).history(); f = nil
        let remote = try XCTUnwrap(operation as? NetworkOperation<RewardOrSlashResponse>)
        XCTAssertThrowsError(try remote.requestFactory.createRequest())
    }

    func testSubqueryAprBindsBothAccountsAndTheCompletedRound() throws {
        let f = try RewardExplorerFixture(.subquery)
        let second = Data(repeating: 2, count: 32)
        let query = try f.query(f.apr(ids: { [RewardExplorerFixture.accountId, second] }))
        XCTAssertTrue(query.contains(RewardExplorerFixture.accountId.toHex(includePrefix: true)))
        XCTAssertTrue(query.contains(second.toHex(includePrefix: true)))
        XCTAssertTrue(query.contains("roundId: { equalTo: \"41\"}"))
        XCTAssertTrue(query.contains("greaterThan: 0"))
    }

    func testFailedRoundDoesNotBecomeAnAprRequestForAnEmptyRound() throws {
        let f = try RewardExplorerFixture(.subquery)
        f.assertRejected(f.apr(round: RewardExplorerFixture.completed(.failure(NSError(domain: "round", code: 4)))))
    }

    func testCancelledRoundDoesNotBecomeAnAprRequestForAnEmptyRound() throws {
        let f = try RewardExplorerFixture(.subquery); let round = BaseOperation<String>(); round.cancel()
        f.assertRejected(f.apr(round: round))
    }

    func testFailedAccountLookupDoesNotBecomeAnAprRequestForAllAccounts() throws {
        let f = try RewardExplorerFixture(.subquery)
        f.assertRejected(f.apr(ids: { throw NSError(domain: "account", code: 7) }))
    }

    func testSubsquidAprUsesTheCollatorRoleAndExplicitYieldFields() throws {
        for kind in [RewardExplorerFixture.Kind.arrowsquid, .giantsquid] {
            let f = try RewardExplorerFixture(kind); let query = try f.query(f.apr())
            XCTAssertTrue(query.contains("role_eq: \"collator\"")); XCTAssertTrue(query.contains("apr24h")); XCTAssertTrue(query.contains("stashId"))
        }
    }

    func testDelegatorRequestsRemainBoundToTheirOwnerAndRewardType() throws {
        for kind in [RewardExplorerFixture.Kind.subquery, .arrowsquid] {
            let f = try RewardExplorerFixture(kind); let query = try f.query(f.delegator(start: 10, end: 20))
            XCTAssertTrue(query.contains(f.address)); XCTAssertTrue(query.contains("amount"))
            XCTAssertTrue(query.contains(kind == .subquery ? "greaterThanOrEqualTo: \"10\"" : "timestamp_gte: 10"))
            XCTAssertTrue(query.contains(kind == .subquery ? "lessThanOrEqualTo: \"20\"" : "timestamp_lte: 20"))
        }
    }

    func testDelegatorSingleBoundsAndUnboundedRequestsStayDistinct() throws {
        for kind in [RewardExplorerFixture.Kind.subquery, .arrowsquid] {
            let f = try RewardExplorerFixture(kind)
            let start = kind == .subquery ? "greaterThanOrEqualTo" : "timestamp_gte"
            let end = kind == .subquery ? "lessThanOrEqualTo" : "timestamp_lte"
            XCTAssertFalse(try f.query(f.delegator()).contains(start))
            XCTAssertFalse(try f.query(f.delegator()).contains(end))
            XCTAssertTrue(try f.query(f.delegator(start: 0)).contains(start))
            XCTAssertFalse(try f.query(f.delegator(start: 0)).contains(end))
            XCTAssertTrue(try f.query(f.delegator(end: 20)).contains(end))
            XCTAssertFalse(try f.query(f.delegator(end: 20)).contains(start))
        }
    }

    func testInvalidDelegatorRangesAndAddressesAreRejectedBeforeIo() throws {
        for kind in [RewardExplorerFixture.Kind.subquery, .arrowsquid] {
            let f = try RewardExplorerFixture(kind)
            f.assertRejected(f.delegator(start: -1)); f.assertRejected(f.delegator(start: 20, end: 10))
            f.assertRejected(f.delegator(address: "bad\"owner"))
        }
    }

    func testGiantsquidDelegationReportsUnsupportedStakingInsteadOfEmptyRewards() throws {
        let f = try RewardExplorerFixture(.giantsquid)
        XCTAssertThrowsError(try XCTUnwrap(f.delegator().result).get()) {
            guard case GiantsquidRewardOperationFactoryError.stakingTypeUnsupported = $0 else {
                return XCTFail("Unexpected unsupported-staking error: \($0)")
            }
        }
    }

    func testArrowsquidHistoryRequestsTheSuccessFieldItsResultDecoderRequires() throws {
        let f = try RewardExplorerFixture(.arrowsquid)
        XCTAssertNotNil(try f.query(f.history()).range(of: "\\bsuccess\\b", options: .regularExpression))
    }
}
