import Foundation
import XCTest
@testable import fearless

final class ValidatorSearchPresenterQueryTests: XCTestCase {
    func testEmptySetupResetsWithoutStartingRemoteWork() throws {
        for mode in ValidatorSearchPresenterFixture.Mode.allCases {
            let fixture = try ValidatorSearchPresenterFixture(mode)
            XCTAssertNil(fixture.view.model)
            XCTAssertEqual(fixture.view.resets, 1)
            XCTAssertTrue(fixture.remote.requests.isEmpty)
            XCTAssertFalse(fixture.view.loading)
        }
    }

    func testNameQueryRendersBothFlowsInRewardOrder() throws {
        for mode in ValidatorSearchPresenterFixture.Mode.allCases {
            let fixture = try ValidatorSearchPresenterFixture(mode)
            fixture.query("aL")
            XCTAssertEqual(fixture.shown(), [fixture.addresses[1], fixture.addresses[0]])
            XCTAssertEqual(try fixture.model().cellViewModels.map(\.name), ["ALPINE", "Alice"])
            XCTAssertTrue(fixture.remote.requests.isEmpty)
        }
    }

    func testAddressPrefixUsesLocalSearchWithoutDecodingAnIncompleteAddress() throws {
        for mode in ValidatorSearchPresenterFixture.Mode.allCases {
            let fixture = try ValidatorSearchPresenterFixture(mode)
            let prefix = String(fixture.addresses[2].dropLast())
            fixture.query(prefix)
            XCTAssertEqual(fixture.shown(), [fixture.addresses[2]])
            XCTAssertTrue(fixture.remote.requests.isEmpty)
        }
    }

    func testUnknownNameProducesAnEmptyResultWithoutRemoteLookup() throws {
        for mode in ValidatorSearchPresenterFixture.Mode.allCases {
            let fixture = try ValidatorSearchPresenterFixture(mode)
            fixture.query("nobody-found")
            XCTAssertTrue(try fixture.model().cellViewModels.isEmpty)
            XCTAssertNil(try fixture.model().headerViewModel)
            XCTAssertTrue(fixture.remote.requests.isEmpty)
        }
    }

    func testClearingQueryClearsPreviouslyRenderedResults() throws {
        for mode in ValidatorSearchPresenterFixture.Mode.allCases {
            let fixture = try ValidatorSearchPresenterFixture(mode)
            fixture.query("alice")
            XCTAssertEqual(fixture.shown(), [fixture.addresses[0]])
            fixture.query("")
            XCTAssertNil(fixture.view.model)
            XCTAssertTrue(fixture.sourceAddresses().isEmpty)
        }
    }

    func testKnownFullAddressRendersItsLocalResultImmediately() throws {
        for mode in ValidatorSearchPresenterFixture.Mode.allCases {
            let fixture = try ValidatorSearchPresenterFixture(mode)
            fixture.query(fixture.addresses[0])
            XCTAssertEqual(fixture.shown(), [fixture.addresses[0]])
            XCTAssertTrue(fixture.remote.requests.isEmpty)
            XCTAssertFalse(fixture.view.loading)
        }
    }

    func testKnownFullAddressReplacesThePreviouslyRenderedNameResults() throws {
        for mode in ValidatorSearchPresenterFixture.Mode.allCases {
            let fixture = try ValidatorSearchPresenterFixture(mode)
            fixture.query("alp")
            XCTAssertEqual(fixture.shown(), [fixture.addresses[1]])
            fixture.query(fixture.addresses[2])
            XCTAssertEqual(fixture.shown(), [fixture.addresses[2]])
            XCTAssertTrue(fixture.remote.requests.isEmpty)
        }
    }

    func testUnknownFullAddressRequestsItsExactDecodedAccountId() throws {
        let fixture = try ValidatorSearchPresenterFixture(.relay)
        fixture.request()
        XCTAssertEqual(fixture.remote.requests, [Data(repeating: 4, count: 32)])
        XCTAssertTrue(fixture.view.loading)
        XCTAssertEqual(fixture.view.starts, 1)
    }

    func testMatchingRemoteReplyRendersAndStopsLoading() throws {
        let fixture = try ValidatorSearchPresenterFixture(.relay)
        fixture.request()
        try fixture.receive(3, in: self)
        XCTAssertEqual(fixture.shown(), [fixture.addresses[3]])
        XCTAssertFalse(fixture.view.loading)
        XCTAssertEqual(fixture.view.stops, 1)
    }

    func testMissingRemoteValidatorProducesAnEmptyResultAndStopsLoading() throws {
        for mode in ValidatorSearchPresenterFixture.Mode.allCases {
            let fixture = try ValidatorSearchPresenterFixture(mode)
            fixture.request()
            if mode == .relay {
                try fixture.receive(nil, in: self)
            }
            XCTAssertTrue(try fixture.model().cellViewModels.isEmpty)
            XCTAssertFalse(fixture.view.loading)
            XCTAssertEqual(fixture.view.stops, 1)
        }
    }
}
