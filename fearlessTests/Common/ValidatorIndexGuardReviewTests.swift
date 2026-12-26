import Foundation
import XCTest
@testable import fearless

final class ValidatorIndexGuardReviewTests: XCTestCase {
    func testNegativeSelectedInfoIndexDoesNotNavigate() throws {
        for mode in SelectedValidatorPresenterFixture.Mode.allCases {
            let fixture = try SelectedValidatorPresenterFixture(mode)
            fixture.presenter.didSelectValidator(at: -1)
            XCTAssertTrue(fixture.router.infos.isEmpty)
            fixture.presenter.didSelectValidator(at: 0)
            XCTAssertEqual(fixture.router.infos.count, 1)
        }
    }

    func testPastEndSelectedInfoIndexDoesNotNavigate() throws {
        for mode in SelectedValidatorPresenterFixture.Mode.allCases {
            let fixture = try SelectedValidatorPresenterFixture(mode)
            fixture.presenter.didSelectValidator(at: 3)
            fixture.presenter.didSelectValidator(at: Int.max)
            XCTAssertTrue(fixture.router.infos.isEmpty)
            XCTAssertEqual(fixture.shown(), ["A", "B", "C"])
        }
    }

    func testNegativeSelectedRemovalIndexCannotRemoveAnotherTarget() throws {
        for mode in SelectedValidatorPresenterFixture.Mode.allCases {
            let fixture = try SelectedValidatorPresenterFixture(mode)
            fixture.presenter.removeItem(at: -1)
            XCTAssertEqual(fixture.shown(), ["A", "B", "C"])
            XCTAssertTrue(fixture.delegate.addresses.isEmpty)
        }
    }

    func testPastEndSelectedRemovalIndexCannotRemoveAnotherTarget() throws {
        for mode in SelectedValidatorPresenterFixture.Mode.allCases {
            let fixture = try SelectedValidatorPresenterFixture(mode)
            fixture.presenter.removeItem(at: 3)
            fixture.presenter.removeItem(at: Int.max)
            XCTAssertEqual(fixture.shown(), ["A", "B", "C"])
            XCTAssertTrue(fixture.delegate.addresses.isEmpty)
            fixture.presenter.removeItem(at: 0)
            XCTAssertEqual(fixture.shown(), ["B", "C"])
        }
    }
}
