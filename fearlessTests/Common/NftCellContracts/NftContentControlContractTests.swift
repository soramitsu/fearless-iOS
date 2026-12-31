import UIKit
import XCTest
@testable import fearless

@MainActor
final class NftContentControlContractTests: XCTestCase {
    func testDefaultGridSelectionOffersTheListAndFilterActions() {
        let control = NFTContentControl(frame: .zero)
        XCTAssertFalse(control.collectionButton.isUserInteractionEnabled)
        XCTAssertTrue(control.tableButton.isUserInteractionEnabled)
        XCTAssertTrue(control.filterButton.isUserInteractionEnabled)
        XCTAssertEqual(control.collectionButton.alpha, 1)
        XCTAssertEqual(control.tableButton.alpha, 0.3, accuracy: 0.001)
        XCTAssertNotNil(control.collectionButton.image(for: .normal))
        XCTAssertNotNil(control.tableButton.image(for: .normal))
        XCTAssertNotNil(control.filterButton.image(for: .normal))
    }

    func testSwitchingDisplayModeChangesOnlyTheAvailableModeAction() {
        let control = NFTContentControl(frame: .zero)
        control.apply(state: .table)
        XCTAssertTrue(control.collectionButton.isUserInteractionEnabled)
        XCTAssertFalse(control.tableButton.isUserInteractionEnabled)
        XCTAssertEqual(control.collectionButton.alpha, 0.3, accuracy: 0.001)
        XCTAssertEqual(control.tableButton.alpha, 1)
        XCTAssertTrue(control.filterButton.isUserInteractionEnabled)
        control.apply(state: .collection)
        XCTAssertFalse(control.collectionButton.isUserInteractionEnabled)
        XCTAssertTrue(control.tableButton.isUserInteractionEnabled)
        XCTAssertEqual(control.collectionButton.alpha, 1)
        XCTAssertEqual(control.tableButton.alpha, 0.3, accuracy: 0.001)
        XCTAssertTrue(control.filterButton.isUserInteractionEnabled)
    }

    func testDisplayAndFilterControlsHaveSeparateNonoverlappingTapAreas() {
        let buttonSize = NFTContentControl.LayoutConstants.buttonSize
        let controlWidth = buttonSize * 3 + UIConstants.defaultOffset * 3 + 1
        let control = NFTContentControl(frame: CGRect(x: 0, y: 0, width: controlWidth, height: buttonSize))
        control.layoutIfNeeded()
        let buttons = [control.collectionButton, control.tableButton, control.filterButton]
        for button in buttons {
            XCTAssertEqual(button.bounds.size, CGSize(width: buttonSize, height: buttonSize))
            XCTAssertTrue(control.bounds.contains(button.frame))
        }
        XCTAssertLessThan(control.collectionButton.frame.maxX, control.tableButton.frame.minX)
        XCTAssertLessThan(control.tableButton.frame.maxX, control.filterButton.frame.minX)
    }
}
