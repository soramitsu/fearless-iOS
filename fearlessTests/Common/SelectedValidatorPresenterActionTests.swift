import Foundation
import XCTest
@testable import fearless

final class SelectedValidatorPresenterActionTests: XCTestCase {
    func testSetupRendersEverySelectedTargetInSelectionOrder() throws {
        for mode in SelectedValidatorPresenterFixture.Mode.allCases {
            let fixture = try SelectedValidatorPresenterFixture(mode)
            XCTAssertEqual(fixture.shown(), ["A", "B", "C"])
            XCTAssertEqual(fixture.view.models.count, 1)
            XCTAssertTrue(fixture.router.confirmations.isEmpty)
        }
    }

    func testRemovingOneTargetRefreshesRowsAndNotifiesTheDelegateOnce() throws {
        for mode in SelectedValidatorPresenterFixture.Mode.allCases {
            let fixture = try SelectedValidatorPresenterFixture(mode)
            fixture.presenter.removeItem(at: 1)
            XCTAssertEqual(fixture.shown(), ["A", "C"])
            XCTAssertEqual(fixture.delegate.addresses, ["B"])
            XCTAssertEqual(fixture.delegate.objectRemovals, 0)
            XCTAssertEqual(fixture.view.models.count, 2)
            XCTAssertEqual(fixture.view.removedIndices, [1])
        }
    }

    func testRelayInfoActionUsesTheSelectedIndexAndCurrentContext() throws {
        let fixture = try SelectedValidatorPresenterFixture()
        fixture.presenter.didSelectValidator(at: 1)
        let routed = try XCTUnwrap(fixture.router.infos.first)
        guard case let .relaychain(info, address) = routed.flow else { return XCTFail("Expected relay details") }
        XCTAssertEqual(info?.address, "B")
        XCTAssertNil(address)
        XCTAssertEqual(routed.wallet.metaId, fixture.wallet.metaId)
        XCTAssertEqual(routed.asset.chain.chainId, fixture.asset.chain.chainId)
    }

    func testPoolInfoActionKeepsThePoolDetailsFlow() throws {
        for mode in [SelectedValidatorPresenterFixture.Mode.poolInitiated, .poolExisting] {
            let fixture = try SelectedValidatorPresenterFixture(mode)
            fixture.presenter.didSelectValidator(at: 1)
            let routed = try XCTUnwrap(fixture.router.infos.first)
            guard case let .pool(info, address) = routed.flow else { return XCTFail("Expected pool details") }
            XCTAssertEqual(info?.address, "B")
            XCTAssertNil(address)
        }
    }

    func testParachainInfoActionKeepsTheSelectedCollatorMetadata() throws {
        let fixture = try SelectedValidatorPresenterFixture(.parachain)
        fixture.presenter.didSelectValidator(at: 1)
        let routed = try XCTUnwrap(fixture.router.infos.first)
        guard case let .parachain(candidate) = routed.flow else { return XCTFail("Expected collator details") }
        XCTAssertEqual(candidate.address, "B")
        XCTAssertEqual(candidate.subqueryData?.apr, 25)
        XCTAssertEqual(candidate.metadata?.totalCounted, 2000)
    }

    func testDismissClosesWithoutCreatingOrChangingAConfirmation() throws {
        let fixture = try SelectedValidatorPresenterFixture()
        fixture.presenter.dismiss()
        XCTAssertEqual(fixture.router.dismissals, 1)
        XCTAssertTrue(fixture.router.confirmations.isEmpty)
        XCTAssertEqual(fixture.shown(), ["A", "B", "C"])
        XCTAssertTrue(fixture.delegate.addresses.isEmpty)
    }

    func testLocalizationBeforeLoadingTheViewDoesNotRenderAgain() throws {
        let fixture = try SelectedValidatorPresenterFixture()
        fixture.presenter.applyLocalization()
        XCTAssertEqual(fixture.view.models.count, 1)
        XCTAssertTrue(fixture.router.confirmations.isEmpty)
    }

    func testLocalizationAfterLoadingRefreshesTheEditedSelection() throws {
        let fixture = try SelectedValidatorPresenterFixture()
        fixture.presenter.removeItem(at: 0)
        fixture.view.loadViewIfNeeded()
        let count = fixture.view.models.count
        fixture.presenter.applyLocalization()
        XCTAssertEqual(fixture.view.models.count, count + 1)
        XCTAssertEqual(fixture.shown(), ["B", "C"])
        XCTAssertEqual(fixture.delegate.addresses, ["A"])
    }

    func testDetachedViewDoesNotReceiveASelectionUpdate() throws {
        let fixture = try SelectedValidatorPresenterFixture()
        fixture.presenter.view = nil
        let count = fixture.view.models.count
        fixture.presenter.removeItem(at: 0)
        XCTAssertEqual(fixture.view.models.count, count)
        XCTAssertEqual(fixture.delegate.addresses, ["A"])
        fixture.presenter.view = fixture.view
        fixture.presenter.setup()
        XCTAssertEqual(fixture.shown(), ["B", "C"])
    }

    func testRemovingFinalItemDismissesTheRealSelectionScreen() throws {
        for mode in [SelectedValidatorPresenterFixture.Mode.relayInitiated, .parachain] {
            let fixture = try SelectedValidatorPresenterFixture(mode, count: 1, limit: 1)
            let controller = SelectedValidatorListViewController(presenter: fixture.presenter)
            fixture.presenter.view = controller
            controller.loadViewIfNeeded()
            fixture.presenter.removeItem(at: 0)
            XCTAssertEqual(fixture.router.dismissals, 1)
            XCTAssertTrue(fixture.router.confirmations.isEmpty)
            XCTAssertEqual(fixture.delegate.addresses, ["A"])
        }
    }
}
