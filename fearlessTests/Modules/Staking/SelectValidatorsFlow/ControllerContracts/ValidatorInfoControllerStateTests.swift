import UIKit
import XCTest
@testable import fearless

final class ValidatorInfoControllerStateTests: XCTestCase {
    func testSynchronousSetupResponseRendersOnceWhenViewLoadsRepeatedly() throws {
        let fixture = try ValidatorInfoControllerFixture(initialState: .validatorInfo(
            ValidatorInfoControllerFixture.model(title: "Synchronous response")
        ))
        fixture.view.loadViewIfNeeded()
        XCTAssertEqual(fixture.presenter.setups, 1)
        XCTAssertEqual(fixture.view.title, "Synchronous response")
        XCTAssertFalse(fixture.view.rootView.contentView.isHidden)
        XCTAssertTrue(fixture.labels.contains("123.000 DOT"))
    }

    func testLoadingHidesPreviousDetailsAndDisablesContentInteraction() throws {
        let fixture = try ValidatorInfoControllerFixture(); fixture.show()
        fixture.change(.loading)
        XCTAssertTrue(fixture.view.rootView.contentView.isHidden)
        XCTAssertFalse(fixture.view.view.isUserInteractionEnabled)
        XCTAssertEqual(fixture.indicators.count, 1)
        XCTAssertFalse(fixture.view.shouldDisplayEmptyState)
    }

    func testRepeatedLoadingKeepsExactlyOneActiveIndicator() throws {
        let fixture = try ValidatorInfoControllerFixture()
        fixture.change(.loading); fixture.change(.loading)
        XCTAssertEqual(fixture.indicators.count, 1)
        XCTAssertFalse(fixture.view.view.isUserInteractionEnabled)
        XCTAssertNil(fixture.view.viewForEmptyState)
    }

    func testErrorAfterLoadingRestoresInteractionAndRemovesActiveIndicator() throws {
        let fixture = try ValidatorInfoControllerFixture()
        fixture.change(.loading); fixture.change(.error("RPC disconnected"))
        XCTAssertTrue(fixture.indicators.isEmpty)
        XCTAssertTrue(fixture.view.view.isUserInteractionEnabled)
        XCTAssertTrue(fixture.view.rootView.contentView.isHidden)
        XCTAssertTrue(fixture.view.shouldDisplayEmptyState)
    }

    func testEmptyAfterLoadingStopsProgressWithoutDisplayingAnError() throws {
        let fixture = try ValidatorInfoControllerFixture()
        fixture.change(.loading); fixture.change(.empty)
        XCTAssertTrue(fixture.indicators.isEmpty)
        XCTAssertTrue(fixture.view.view.isUserInteractionEnabled)
        XCTAssertTrue(fixture.view.rootView.contentView.isHidden)
        XCTAssertFalse(fixture.view.shouldDisplayEmptyState)
        XCTAssertNil(fixture.view.viewForEmptyState)
    }

    func testDataAfterLoadingShowsDetailsAndRestoresInteraction() throws {
        let fixture = try ValidatorInfoControllerFixture()
        fixture.change(.loading); fixture.show()
        XCTAssertTrue(fixture.indicators.isEmpty)
        XCTAssertTrue(fixture.view.view.isUserInteractionEnabled)
        XCTAssertFalse(fixture.view.rootView.contentView.isHidden)
        XCTAssertTrue(fixture.labels.contains("14.25%"))
    }

    func testErrorRecoveryClearsErrorAndRendersLatestModelTitle() throws {
        let fixture = try ValidatorInfoControllerFixture()
        fixture.change(.error("Old failure"))
        fixture.show(ValidatorInfoControllerFixture.model(title: "Recovered validator"))
        XCTAssertFalse(fixture.view.shouldDisplayEmptyState)
        XCTAssertNil(fixture.view.viewForEmptyState)
        XCTAssertFalse(fixture.view.rootView.contentView.isHidden)
        XCTAssertEqual(fixture.view.title, "Recovered validator")
    }

    func testLatestErrorUsesLocalizedRetryControlAndRoutesOneReload() throws {
        let fixture = try ValidatorInfoControllerFixture(language: "ja")
        fixture.change(.error("First failure")); fixture.change(.error("Latest failure"))
        let error = try XCTUnwrap(fixture.view.viewForEmptyState as? ErrorStateView)
        XCTAssertEqual(error.errorDescriptionLabel.text, "Latest failure")
        XCTAssertEqual(error.retryButton.title(for: .normal), R.string.localizable.commonRetry(
            preferredLanguages: ["ja"]
        ))
        XCTAssertFalse(error.retryButton.isHidden)
        error.retryButton.sendActions(for: .touchUpInside)
        XCTAssertEqual(fixture.presenter.reloads, 1)
        XCTAssertEqual(fixture.presenter.setups, 1)
    }
}
