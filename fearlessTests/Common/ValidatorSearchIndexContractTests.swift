import Foundation
import XCTest
@testable import fearless

final class ValidatorSearchIndexContractTests: XCTestCase {
    func testNegativeInfoIndexCannotReturnAnotherValidator() throws {
        for mode in ValidatorSearchFixture.Mode.allCases {
            let fixture = ValidatorSearchFixture(mode)
            _ = try fixture.search("addr-A")
            XCTAssertNil(fixture.state.validatorInfoFlow(index: -1))
            XCTAssertNotNil(fixture.state.validatorInfoFlow(index: 0))
            XCTAssertEqual(fixture.filtered(), ["addr-A"])
        }
    }

    func testPastEndInfoIndexCannotReturnAnotherValidator() throws {
        for mode in ValidatorSearchFixture.Mode.allCases {
            let fixture = ValidatorSearchFixture(mode)
            _ = try fixture.search("addr-A")
            XCTAssertNil(fixture.state.validatorInfoFlow(index: 1))
            XCTAssertNil(fixture.state.validatorInfoFlow(index: Int.max))
            XCTAssertEqual(fixture.filtered(), ["addr-A"])
        }
    }

    func testNegativeSelectionIndexPreservesAppliedTargets() throws {
        for mode in ValidatorSearchFixture.Mode.allCases {
            let fixture = ValidatorSearchFixture(mode, selectedAddresses: ["addr-A"])
            _ = try fixture.search("addr-A")
            fixture.state.changeValidatorSelection(at: -1)
            fixture.state.applyChanges()
            XCTAssertEqual(fixture.output.applied, [["addr-A"]])
            XCTAssertTrue(fixture.output.models.isEmpty)
        }
    }

    func testPastEndSelectionIndexPreservesAppliedTargets() throws {
        for mode in ValidatorSearchFixture.Mode.allCases {
            let fixture = ValidatorSearchFixture(mode, selectedAddresses: ["addr-A"])
            _ = try fixture.search("addr-A")
            fixture.state.changeValidatorSelection(at: 1)
            fixture.state.changeValidatorSelection(at: Int.max)
            fixture.state.applyChanges()
            XCTAssertEqual(fixture.output.applied, [["addr-A"]])
            XCTAssertTrue(fixture.output.models.isEmpty)
        }
    }

    func testMissingRenderedRowCannotToggleAFilteredTarget() throws {
        for mode in ValidatorSearchFixture.Mode.allCases {
            let fixture = ValidatorSearchFixture(mode)
            _ = try fixture.search("addr-A")
            fixture.state.updateViewModel(ValidatorSearchViewModel(headerViewModel: nil, cellViewModels: []))
            fixture.state.changeValidatorSelection(at: 0)
            fixture.state.applyChanges()
            XCTAssertEqual(fixture.output.applied, [[]])
            XCTAssertTrue(fixture.output.models.isEmpty)
        }
    }
}
