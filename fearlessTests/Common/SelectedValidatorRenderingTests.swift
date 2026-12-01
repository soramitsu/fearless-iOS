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

    func testParachainRewardUsesAprPercentageExactlyOnce() throws {
        let fixture = try SelectedValidatorPresenterFixture(.parachain, count: 1, limit: 1)
        let cell = try XCTUnwrap(fixture.model().cellViewModels.first)
        XCTAssertEqual(cell.detailsAttributedString?.string, "APR 12.50%")
        XCTAssertTrue(try XCTUnwrap(cell.detailsAux).contains("20.000 TST"))
    }

    func testParachainMissingMetadataDoesNotInventStakeOrApr() throws {
        let fixture = try SelectedValidatorPresenterFixture(.parachain)
        let cell = try fixture.model().cellViewModels[2]
        XCTAssertNil(cell.detailsAttributedString)
        XCTAssertTrue(try XCTUnwrap(cell.detailsAux).contains("0.000 TST"))
        XCTAssertFalse(cell.shouldShowWarning)
        XCTAssertFalse(cell.shouldShowError)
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

    func testFactoriesRejectTheOtherFlowInsteadOfReturningMisleadingRows() throws {
        let relay = try SelectedValidatorPresenterFixture()
        let parachain = try SelectedValidatorPresenterFixture(.parachain)
        let relayFactory = SelectedValidatorListRelaychainViewModelFactory(
            iconGenerator: relay.models.icon, balanceViewModelFactory: relay.models.balance
        )
        let parachainFactory = SelectedValidatorListParachainViewModelFactory(
            iconGenerator: relay.models.icon, chainAsset: relay.asset, balanceViewModelFactory: relay.models.balance
        )
        XCTAssertNil(relayFactory.buildViewModel(viewModelState: parachain.state, locale: relay.models.locale))
        XCTAssertNil(parachainFactory.buildViewModel(viewModelState: relay.state, locale: relay.models.locale))
    }
}
