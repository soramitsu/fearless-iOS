import Foundation
import XCTest
@testable import fearless

final class SelectedValidatorRenderingTests: XCTestCase {
    func testRelayRewardUsesFractionalApyWithoutChangingStakeUnits() throws {
        let fixture = try SelectedValidatorPresenterFixture(count: 1)
        let cell = try XCTUnwrap(fixture.model().cellViewModels.first)
        XCTAssertEqual(cell.detailsAttributedString?.string, "APY 12.50%")
        XCTAssertTrue(try XCTUnwrap(cell.detailsAux).contains("20.000 TST"))
        XCTAssertEqual(cell.name, "Alice")
    }

    func testRelayWithoutIdentityFallsBackToItsAddress() throws {
        let fixture = try SelectedValidatorPresenterFixture()
        let cell = try fixture.model().cellViewModels[2]
        XCTAssertEqual(cell.name, "C")
        XCTAssertEqual(cell.address, "C")
    }

    func testRelayWarningsAndSlashesBelongToTheCorrectRow() throws {
        let fixture = try SelectedValidatorPresenterFixture()
        let cells = try fixture.model().cellViewModels
        XCTAssertEqual(cells.map(\.shouldShowWarning), [false, true, false])
        XCTAssertEqual(cells.map(\.shouldShowError), [false, true, false])
    }

    func testExactTargetLimitIsNotShownAsExceeded() throws {
        for mode in SelectedValidatorPresenterFixture.Mode.allCases {
            let fixture = try SelectedValidatorPresenterFixture(mode, count: 3, limit: 3)
            XCTAssertFalse(try fixture.model().limitIsExceeded)
            XCTAssertEqual(try fixture.model().selectedValidatorsLimit, 3)
        }
    }

    func testRemovingExcessTargetClearsTheLimitWarning() throws {
        for mode in SelectedValidatorPresenterFixture.Mode.allCases {
            let fixture = try SelectedValidatorPresenterFixture(mode, count: 3, limit: 2)
            XCTAssertTrue(try fixture.model().limitIsExceeded)
            fixture.presenter.removeItem(at: 2)
            XCTAssertFalse(try fixture.model().limitIsExceeded)
            XCTAssertEqual(fixture.shown(), ["A", "B"])
        }
    }

    func testRealViewDisablesOverLimitContinuationAndEnablesItAfterRemoval() throws {
        let fixture = try SelectedValidatorPresenterFixture(count: 3, limit: 2)
        let controller = SelectedValidatorListViewController(presenter: fixture.presenter)
        fixture.presenter.view = controller
        controller.loadViewIfNeeded()
        XCTAssertFalse(controller.rootView.proceedButton.isEnabled)
        fixture.presenter.removeItem(at: 2)
        XCTAssertTrue(controller.rootView.proceedButton.isEnabled)
    }

    func testEmptySelectionCannotEnableTheRealContinueButton() throws {
        let fixture = try SelectedValidatorPresenterFixture(count: 0, limit: 2)
        let controller = SelectedValidatorListViewController(presenter: fixture.presenter)
        fixture.presenter.view = controller
        controller.loadViewIfNeeded()
        XCTAssertFalse(controller.rootView.proceedButton.isEnabled)
    }
}
