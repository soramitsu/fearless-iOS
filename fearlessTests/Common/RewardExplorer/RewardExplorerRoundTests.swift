import Foundation
import XCTest
@testable import fearless

final class RewardExplorerRoundTests: XCTestCase {
    func testSubqueryReadsTheSelectedRoundIdAndUsesThePreviousCompletedRound() throws {
        let f = try RewardExplorerFixture(.subquery)
        XCTAssertEqual(try f.decode(f.factory.createLastRoundOperation(), f.roundEnvelope([["id": "42"]])), "41")
    }

    func testArrowsquidReadsTheRoundFieldItsQueryActuallySelected() throws {
        let f = try RewardExplorerFixture(.arrowsquid)
        XCTAssertEqual(try f.decode(f.factory.createLastRoundOperation(), f.roundEnvelope([["id": "42"]])), "41")
    }

    func testGiantsquidReadsTheRoundFieldItsQueryActuallySelected() throws {
        let f = try RewardExplorerFixture(.giantsquid)
        XCTAssertEqual(try f.decode(f.factory.createLastRoundOperation(), f.roundEnvelope([["id": "42"]])), "41")
    }

    func testRoundOneResolvesToCompletedRoundZero() throws {
        for kind in RewardExplorerFixture.Kind.allCases {
            let f = try RewardExplorerFixture(kind)
            XCTAssertEqual(try f.decode(f.factory.createLastRoundOperation(), f.roundEnvelope([["id": "1"]])), "0")
        }
    }

    func testInitialRoundDoesNotProduceANegativePreviousRound() throws {
        for kind in RewardExplorerFixture.Kind.allCases {
            let f = try RewardExplorerFixture(kind)
            XCTAssertEqual(try f.decode(f.factory.createLastRoundOperation(), f.roundEnvelope([["id": "0"]])), "")
        }
    }

    func testNegativeRoundIdentifiersAreNotAccepted() throws {
        for kind in RewardExplorerFixture.Kind.allCases {
            let f = try RewardExplorerFixture(kind)
            XCTAssertEqual(try f.decode(f.factory.createLastRoundOperation(), f.roundEnvelope([["id": "-1"]])), "")
        }
    }

    func testEmptyRoundHistoryRemainsEmpty() throws {
        for kind in RewardExplorerFixture.Kind.allCases {
            let f = try RewardExplorerFixture(kind)
            XCTAssertEqual(try f.decode(f.factory.createLastRoundOperation(), f.roundEnvelope([])), "")
        }
    }

    func testNonnumericRoundIdentifiersCannotBecomeACompletedRound() throws {
        for kind in RewardExplorerFixture.Kind.allCases {
            let f = try RewardExplorerFixture(kind)
            XCTAssertEqual(try f.decode(f.factory.createLastRoundOperation(), f.roundEnvelope([["id": "round42"]])), "")
        }
    }

    func testRoundGraphqlErrorsAreNotReportedAsEmptyHistory() throws {
        for kind in RewardExplorerFixture.Kind.allCases {
            let f = try RewardExplorerFixture(kind)
            XCTAssertThrowsError(try f.decode(f.factory.createLastRoundOperation(), ["errors": [["message": "round unavailable"]]])) {
                XCTAssertEqual(($0 as? GraphQLError)?.message, "round unavailable")
            }
        }
    }

    func testMalformedRoundJsonCannotBecomeEmptyHistory() throws {
        for kind in RewardExplorerFixture.Kind.allCases {
            let f = try RewardExplorerFixture(kind)
            XCTAssertThrowsError(try f.decodeData(f.factory.createLastRoundOperation(), Data("{".utf8)))
        }
    }
}
