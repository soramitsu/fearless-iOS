import Foundation
import XCTest
@testable import fearless

final class ValidatorSearchPresenterActionTests: XCTestCase {
    func testInitialSelectionIsShownWithoutCreatingAnEdit() throws {
        for mode in ValidatorSearchPresenterFixture.Mode.allCases {
            let fixture = try ValidatorSearchPresenterFixture(mode, initiallySelected: true)
            fixture.query("alice")
            XCTAssertEqual(try fixture.model().cellViewModels.map(\.isSelected), [true])
            XCTAssertFalse(try fixture.model().differsFromInitial)
        }
    }

    func testSelectingAResultAppliesBeforeClosingTheScreen() throws {
        for mode in ValidatorSearchPresenterFixture.Mode.allCases {
            let fixture = try ValidatorSearchPresenterFixture(mode)
            fixture.query("alice")
            fixture.presenter.changeValidatorSelection(at: 0)
            XCTAssertTrue(try fixture.model().differsFromInitial)
            XCTAssertEqual(try fixture.model().cellViewModels.map(\.isSelected), [true])
            fixture.presenter.applyChanges()
            XCTAssertEqual(fixture.delegate.applied, [[fixture.addresses[0]]])
            XCTAssertEqual(fixture.router.events, ["apply", "close"])
        }
    }

    func testApplyingWithoutEditsPreservesTheInitialSelection() throws {
        for mode in ValidatorSearchPresenterFixture.Mode.allCases {
            let fixture = try ValidatorSearchPresenterFixture(mode, initiallySelected: true)
            fixture.presenter.applyChanges()
            XCTAssertEqual(fixture.delegate.applied, [[fixture.addresses[0]]])
            XCTAssertEqual(fixture.router.events, ["apply", "close"])
        }
    }

    func testTogglingTwiceRestoresTheOriginalSelectionAndEditFlag() throws {
        for mode in ValidatorSearchPresenterFixture.Mode.allCases {
            let fixture = try ValidatorSearchPresenterFixture(mode)
            fixture.query("alice")
            fixture.presenter.changeValidatorSelection(at: 0)
            fixture.presenter.changeValidatorSelection(at: 0)
            XCTAssertFalse(try fixture.model().differsFromInitial)
            XCTAssertEqual(try fixture.model().cellViewModels.map(\.isSelected), [false])
            fixture.presenter.applyChanges()
            XCTAssertEqual(fixture.delegate.applied, [[]])
        }
    }

    func testClearingSearchDoesNotDiscardAnUnappliedSelection() throws {
        for mode in ValidatorSearchPresenterFixture.Mode.allCases {
            let fixture = try ValidatorSearchPresenterFixture(mode)
            fixture.query("alice")
            fixture.presenter.changeValidatorSelection(at: 0)
            fixture.query("")
            fixture.presenter.applyChanges()
            XCTAssertEqual(fixture.delegate.applied, [[fixture.addresses[0]]])
        }
    }

    func testSwitchingQueriesRetainsSelectionAndItsOrder() throws {
        for mode in ValidatorSearchPresenterFixture.Mode.allCases {
            let fixture = try ValidatorSearchPresenterFixture(mode)
            fixture.query("charlie")
            fixture.presenter.changeValidatorSelection(at: 0)
            fixture.query("alice")
            fixture.presenter.changeValidatorSelection(at: 0)
            fixture.presenter.applyChanges()
            XCTAssertEqual(fixture.delegate.applied, [[fixture.addresses[2], fixture.addresses[0]]])
        }
    }

    func testInfoActionCarriesTheRenderedValidatorAndCurrentWalletAndAsset() throws {
        for mode in ValidatorSearchPresenterFixture.Mode.allCases {
            let fixture = try ValidatorSearchPresenterFixture(mode)
            fixture.query("alice")
            fixture.presenter.didSelectValidator(at: 0)
            XCTAssertEqual(fixture.router.infos.count, 1)
            let routed = try XCTUnwrap(fixture.router.infos.first)
            XCTAssertEqual(ValidatorPresenterPayload.address(routed.flow), fixture.addresses[0])
            XCTAssertEqual(routed.wallet.metaId, fixture.wallet.metaId)
            XCTAssertEqual(routed.asset.chain.chainId, fixture.asset.chain.chainId)
            XCTAssertEqual(routed.asset.asset.id, fixture.asset.asset.id)
        }
    }

    func testRemoteResultCanBeInspectedAndSelectedBeforeApplying() throws {
        let fixture = try ValidatorSearchPresenterFixture(.relay)
        fixture.request()
        try fixture.receive(3, in: self)
        fixture.presenter.didSelectValidator(at: 0)
        XCTAssertEqual(
            fixture.router.infos.map { ValidatorPresenterPayload.address($0.flow) },
            [fixture.addresses[3]]
        )
        fixture.presenter.changeValidatorSelection(at: 0)
        fixture.presenter.applyChanges()
        XCTAssertEqual(fixture.delegate.applied, [[fixture.addresses[3]]])
    }

    func testBlockedRelayValidatorCannotEnterAppliedSelection() throws {
        let fixture = try ValidatorSearchPresenterFixture(blocked: true)
        fixture.query("alice")
        fixture.presenter.changeValidatorSelection(at: 0)
        fixture.presenter.applyChanges()
        XCTAssertEqual(fixture.delegate.applied, [[]])
        XCTAssertNil(fixture.view.model)
    }

    func testFailedRemoteSearchCanBeRetriedAndThenApplied() throws {
        let fixture = try ValidatorSearchPresenterFixture(.relay)
        fixture.request()
        try fixture.fail(URLError(.notConnectedToInternet), in: self)
        XCTAssertNil(fixture.view.model)
        fixture.request()
        try fixture.receive(3, request: 1, in: self)
        fixture.presenter.changeValidatorSelection(at: 0)
        fixture.presenter.applyChanges()
        XCTAssertEqual(fixture.remote.requests.count, 2)
        XCTAssertEqual(fixture.delegate.applied, [[fixture.addresses[3]]])
    }
}
