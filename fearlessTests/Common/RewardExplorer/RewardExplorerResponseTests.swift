import Foundation
import XCTest
@testable import fearless

final class RewardExplorerResponseTests: XCTestCase {
    func testEmptyHistoryIsAValidResponseForEveryExplorer() throws {
        for kind in RewardExplorerFixture.Kind.allCases {
            let f = try RewardExplorerFixture(kind)
            XCTAssertTrue(try f.decode(f.history(), f.emptyHistory()).data.isEmpty)
        }
    }

    func testHistoryGraphqlErrorsPreserveTheServerMessage() throws {
        for kind in RewardExplorerFixture.Kind.allCases {
            let f = try RewardExplorerFixture(kind)
            XCTAssertThrowsError(try f.decode(f.history(), ["errors": [["message": "history unavailable"]]])) {
                XCTAssertEqual(($0 as? GraphQLError)?.message, "history unavailable")
            }
        }
    }

    func testMalformedHistoryJsonDoesNotProduceAnEmptySuccess() throws {
        for kind in RewardExplorerFixture.Kind.allCases {
            let f = try RewardExplorerFixture(kind)
            XCTAssertThrowsError(try f.decodeData(f.history(), Data("not-json".utf8)))
        }
    }

    func testHistoryWithoutDataOrErrorsIsRejected() throws {
        for kind in RewardExplorerFixture.Kind.allCases {
            let f = try RewardExplorerFixture(kind); XCTAssertThrowsError(try f.decode(f.history(), [:]))
        }
    }

    func testSubqueryHistoryPreservesRewardAndSlashIdentity() throws {
        let f = try RewardExplorerFixture(.subquery)
        let nodes: [[String: Any]] = [true, false].enumerated().map { index, reward in
            ["id": "item-\(index)", "timestamp": "1700000000", "address": f.address,
             "reward": ["amount": "12345678901234567890", "isReward": reward, "era": 17]]
        }
        let response = try f.decode(f.history(), ["data": ["historyElements": ["nodes": nodes]]])
        XCTAssertEqual(response.data.count, 2)
        XCTAssertEqual(response.data.map { $0.rewardInfo?.isReward }, [true, false])
        XCTAssertEqual(response.data.map { $0.rewardInfo?.amount }, ["12345678901234567890", "12345678901234567890"])
        XCTAssertEqual(response.data.map { $0.rewardInfo?.era }, [17, 17])
    }

    func testGiantsquidHistoryPreservesExactRewardAmountAndTimestamp() throws {
        let f = try RewardExplorerFixture(.giantsquid)
        let response = try f.decode(f.history(), ["data": ["stakingRewards": [
            ["id": "reward-1", "amount": "99999999999999999999", "era": 17, "timestamp": "2023-11-14T22:13:20.000Z", "blockNumber": 42]
        ]]])
        let item = try XCTUnwrap(response.data.first)
        XCTAssertEqual(response.data.count, 1); XCTAssertEqual(item.rewardInfo?.amount, "99999999999999999999")
        XCTAssertEqual(item.rewardInfo?.era, 17); XCTAssertEqual(try XCTUnwrap(item as? WalletRemoteHistoryItemProtocol).itemTimestamp, 1_700_000_000)
    }

    func testArrowsquidHistoryPreservesExactRewardMetadata() throws {
        let f = try RewardExplorerFixture(.arrowsquid)
        let response = try f.decode(f.history(), ["data": ["historyElements": [
            ["id": "reward-2", "timestamp": 1_700_000_000, "address": f.address, "success": true,
             "reward": ["amount": "250", "era": 19, "stash": f.address, "validator": "validator"]]
        ]]])
        let item = try XCTUnwrap(response.data.first)
        XCTAssertEqual(response.data.count, 1); XCTAssertEqual(item.rewardInfo?.amount, "250")
        XCTAssertEqual(item.rewardInfo?.era, 19); XCTAssertEqual(item.rewardInfo?.stash, f.address)
        XCTAssertEqual(try XCTUnwrap(item as? WalletRemoteHistoryItemProtocol).itemTimestamp, 1_700_000_000)
    }

    func testEmptyAprResponsesRemainEmptyWithoutInventedCollators() throws {
        for kind in RewardExplorerFixture.Kind.allCases {
            let f = try RewardExplorerFixture(kind); XCTAssertTrue(try f.decode(f.apr(), f.aprEnvelope([])).collatorAprInfos.isEmpty)
        }
    }

    func testAprResponsesPreserveEachCollatorAndItsFractionalYield() throws {
        for kind in RewardExplorerFixture.Kind.allCases {
            let f = try RewardExplorerFixture(kind)
            let result = try f.decode(f.apr(), f.aprEnvelope([f.aprNode(id: "first", value: 0), f.aprNode(id: "second", value: 12.75)]))
            XCTAssertEqual(result.collatorAprInfos.map(\.collatorId), ["first", "second"])
            XCTAssertEqual(result.collatorAprInfos.map(\.apr), [0, 12.75])
        }
    }

    func testMissingAprDoesNotInventAPositiveYield() throws {
        for kind in RewardExplorerFixture.Kind.allCases {
            let f = try RewardExplorerFixture(kind)
            let node = [kind == .subquery ? "collatorId" : "stashId": "validator"]
            XCTAssertThrowsError(try f.decode(f.apr(), f.aprEnvelope([node])))
        }
    }

    func testMalformedAprValueIsRejectedInsteadOfCoerced() throws {
        for kind in RewardExplorerFixture.Kind.allCases {
            let f = try RewardExplorerFixture(kind); var node = f.aprNode(id: "validator", value: 2)
            node[kind == .subquery ? "apr" : "apr24h"] = "not-a-number"
            XCTAssertThrowsError(try f.decode(f.apr(), f.aprEnvelope([node])))
        }
    }

    func testAprGraphqlErrorsAreNotConvertedToEmptyData() throws {
        for kind in RewardExplorerFixture.Kind.allCases {
            let f = try RewardExplorerFixture(kind)
            XCTAssertThrowsError(try f.decode(f.apr(), ["errors": [["message": "apr unavailable"]]])) {
                XCTAssertEqual(($0 as? GraphQLError)?.message, "apr unavailable")
            }
        }
    }

    func testMalformedAprJsonIsRejected() throws {
        for kind in RewardExplorerFixture.Kind.allCases {
            let f = try RewardExplorerFixture(kind); XCTAssertThrowsError(try f.decodeData(f.apr(), Data("[".utf8)))
        }
    }

    func testSubqueryDelegatorEmptyResponseDoesNotInventRewards() throws {
        let f = try RewardExplorerFixture(.subquery)
        let response = try f.decode(f.delegator(), ["data": ["delegators": ["nodes": []]]])
        XCTAssertTrue(response.rewardHistory(for: f.address).isEmpty)
    }

    func testArrowsquidDelegatorRequiresBothOwnerAndStashToMatch() throws {
        let f = try RewardExplorerFixture(.arrowsquid)
        let pairs = [(f.address, f.address), ("foreign", f.address), (f.address, "foreign")]
        let nodes: [[String: Any]] = pairs.enumerated().map { index, pair in
            ["id": "reward-\(index)", "timestamp": 1_700_000_000, "blockHeight": 42, "address": pair.0,
             "reward": ["amount": "250", "era": 19, "stash": pair.1, "validator": "validator"]]
        }
        let response = try f.decode(f.delegator(), ["data": ["historyElements": nodes]])
        let rewards = response.rewardHistory(for: f.address)
        XCTAssertEqual(rewards.map(\.id), ["reward-0"])
        XCTAssertEqual(rewards.first?.amount.description, "250")
        XCTAssertEqual(rewards.first?.blockNumber, 42)
        XCTAssertEqual(rewards.first?.attribution?.validatorAddress, "validator")
        XCTAssertEqual(rewards.first?.attribution?.era, 19)
    }

    func testArrowsquidDelegatorRejectsAnInvalidUnsignedAmount() throws {
        let f = try RewardExplorerFixture(.arrowsquid)
        for amount in ["-1", "1.5", "01", ""] {
            let node: [String: Any] = ["id": "reward", "timestamp": 1, "blockHeight": 1, "address": f.address,
                                       "reward": ["amount": amount, "stash": f.address]]
            XCTAssertThrowsError(try f.decode(f.delegator(), ["data": ["historyElements": [node]]]))
        }
    }

    func testDelegatorGraphqlErrorsPreserveTheServerMessage() throws {
        for kind in [RewardExplorerFixture.Kind.subquery, .arrowsquid] {
            let f = try RewardExplorerFixture(kind)
            XCTAssertThrowsError(try f.decode(f.delegator(), ["errors": [["message": "delegator unavailable"]]])) {
                XCTAssertEqual(($0 as? GraphQLError)?.message, "delegator unavailable")
            }
        }
    }

    func testMalformedDelegatorJsonCannotBecomeEmptyRewards() throws {
        for kind in [RewardExplorerFixture.Kind.subquery, .arrowsquid] {
            let f = try RewardExplorerFixture(kind)
            XCTAssertThrowsError(try f.decodeData(f.delegator(), Data("not-json".utf8)))
        }
    }
}
