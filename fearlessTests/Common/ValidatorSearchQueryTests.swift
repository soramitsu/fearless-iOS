import Foundation
import XCTest
@testable import fearless

final class ValidatorSearchQueryTests: XCTestCase {
    func testEmptyQueryReturnsAllValidatorsInRewardOrder() throws {
        try each { fixture in
            let model = try fixture.search("")
            XCTAssertEqual(fixture.filtered(), ["addr-B", "other-C", "addr-A"])
            XCTAssertEqual(model.cellViewModels.map(\.address), fixture.filtered())
            XCTAssertNotNil(model.headerViewModel)
        }
    }

    func testIdentitySearchIgnoresCaseAndFindsPartialNames() throws {
        try each { fixture in
            _ = try fixture.search("aL")
            XCTAssertEqual(fixture.filtered(), ["addr-B", "addr-A"])
            XCTAssertEqual(fixture.output.changed, 1)
        }
    }

    func testParentIdentityIsSearchableWithoutChangingAddress() throws {
        try each { fixture in
            let model = try fixture.search("gRoUp")
            XCTAssertEqual(fixture.filtered(), ["addr-A"])
            XCTAssertEqual(model.cellViewModels.first?.name, "Group / Alice")
        }
    }

    func testAddressPrefixFindsNamedAndUnnamedValidators() throws {
        try each { fixture in
            _ = try fixture.search("addr-")
            XCTAssertEqual(fixture.filtered(), ["addr-B", "addr-A"])
            _ = try fixture.search("other-")
            XCTAssertEqual(fixture.filtered(), ["other-C"])
        }
    }

    func testNoMatchProducesAnEmptyModelWithoutInventingAnError() throws {
        try each { fixture in
            let model = try fixture.search("missing")
            XCTAssertTrue(fixture.filtered().isEmpty)
            XCTAssertTrue(model.cellViewModels.isEmpty)
            XCTAssertNil(model.headerViewModel)
            XCTAssertTrue(fixture.output.errors.isEmpty)
        }
    }

    func testExactAddressSearchDoesNotMatchAPrefix() throws {
        try each { fixture in
            fixture.state.performFullAddressSearch(by: "addr-", accountId: Data([9]))
            XCTAssertTrue(fixture.filtered().isEmpty)
            XCTAssertEqual(fixture.output.misses, [Data([9])])
            fixture.state.performFullAddressSearch(by: "addr-A", accountId: Data([1]))
            XCTAssertEqual(fixture.filtered(), ["addr-A"])
            XCTAssertEqual(fixture.output.changed, 1)
        }
    }

    func testAddressMissClearsEarlierSearchRowsAndRequestsTheExactAccount() throws {
        try each { fixture in
            _ = try fixture.search("")
            let account = Data(repeating: 8, count: 32)
            fixture.state.performFullAddressSearch(by: "new-address", accountId: account)
            XCTAssertTrue(fixture.filtered().isEmpty)
            XCTAssertEqual(fixture.output.misses, [account])
        }
    }

    func testRemoteResultPreservesIdentityAndStopsLoading() throws {
        try each { fixture in
            fixture.receive("remote-D", 30)
            XCTAssertEqual(fixture.filtered(), ["remote-D"])
            XCTAssertEqual(fixture.full(), ["addr-A", "addr-B", "other-C", "remote-D"])
            XCTAssertEqual(fixture.output.stopped, 1)
            XCTAssertEqual(try fixture.render().cellViewModels.first?.address, "remote-D")
        }
    }

    func testMissingRemoteResultClearsPreviousRowsWithoutInventingAValidator() throws {
        try each { fixture in
            _ = try fixture.search("")
            fixture.receive(nil, 0)
            XCTAssertTrue(fixture.filtered().isEmpty)
            XCTAssertEqual(fixture.full().count, 3)
            XCTAssertEqual(fixture.output.stopped, 1)
            XCTAssertEqual(fixture.output.changed, 2)
        }
    }

    func testRepeatedRemoteIdentityReplacesItsDataWithoutDuplicateRows() throws {
        try each { fixture in
            fixture.receive("remote-D", 30)
            fixture.receive("remote-D", 1)
            _ = try fixture.search("")
            XCTAssertEqual(fixture.filtered(), ["addr-B", "other-C", "addr-A", "remote-D"])
            XCTAssertEqual(fixture.full().filter { $0 == "remote-D" }.count, 1)
        }
    }

    func testRemoteFailureIsForwardedWithoutAddingAnUnverifiedResult() throws {
        try each { fixture in
            _ = try fixture.search("addr-A")
            fixture.fail(NSError(domain: "search", code: 73))
            XCTAssertEqual(fixture.filtered(), ["addr-A"])
            XCTAssertEqual(fixture.output.errors.map { ($0 as NSError).code }, [73])
            XCTAssertEqual(fixture.full().count, 3)
        }
    }

    func testResetClearsRowsButPreservesTheCatalogueForAnotherSearch() throws {
        try each { fixture in
            _ = try fixture.search("")
            fixture.state.reset()
            XCTAssertTrue(fixture.filtered().isEmpty)
            XCTAssertTrue(try fixture.render().cellViewModels.isEmpty)
            _ = try fixture.search("ALPINE")
            XCTAssertEqual(fixture.filtered(), ["addr-B"])
        }
    }

    private func each(_ action: (ValidatorSearchFixture) throws -> Void) throws {
        for mode in ValidatorSearchFixture.Mode.allCases {
            try action(ValidatorSearchFixture(mode))
        }
    }
}
