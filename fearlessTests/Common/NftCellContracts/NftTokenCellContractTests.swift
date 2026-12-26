import UIKit
import XCTest
@testable import fearless

@MainActor
final class NftTokenCellContractTests: XCTestCase {
    func testOwnedTokenDisplaysSendActionAndTheExactSelectedToken() {
        let cell = NftCell(frame: CGRect(x: 0, y: 0, width: 152, height: 330))
        let output = NftCellActionProbe()
        cell.delegate = output
        let model = NftCellContractModels.token()
        cell.bind(cellModel: model)
        cell.layoutIfNeeded()
        XCTAssertEqual(cell.nameLabel.text, "Token A")
        XCTAssertEqual(cell.descriptionLabel.text, "Token description")
        XCTAssertEqual(cell.button.imageWithTitleView?.title, R.string.localizable.commonActionSend(preferredLanguages: ["en"]))
        XCTAssertNotNil(cell.imageView.image)
        cell.button.sendActions(for: .touchUpInside)
        XCTAssertEqual(output.received.map(\.nft), [model.nft])
    }

    func testAvailableTokenChangesTheButtonToShareAndRoutesTheCurrentModelOnce() {
        let cell = NftCell(frame: .zero)
        let output = NftCellActionProbe()
        cell.delegate = output
        cell.bind(cellModel: NftCellContractModels.token("1"))
        let model = NftCellContractModels.token("2", type: .available, name: "Token B")
        cell.bind(cellModel: model)
        cell.bind(cellModel: model)
        XCTAssertEqual(cell.nameLabel.text, "Token B")
        XCTAssertEqual(cell.button.imageWithTitleView?.title, R.string.localizable.commonShare(preferredLanguages: ["en"]))
        cell.button.sendActions(for: .touchUpInside)
        XCTAssertEqual(output.received.map(\.nft), [model.nft])
    }

    func testRebindingMissingMetadataClearsThePreviousNameAndDescription() {
        let cell = NftCell(frame: .zero)
        cell.bind(cellModel: NftCellContractModels.token())
        cell.bind(cellModel: NftCellContractModels.token("2", name: nil, description: nil))
        XCTAssertNil(cell.nameLabel.text)
        XCTAssertNil(cell.descriptionLabel.text)
    }

    func testRebindingLocaleUpdatesTheVisibleAction() {
        let cell = NftCell(frame: .zero)
        cell.bind(cellModel: NftCellContractModels.token())
        cell.bind(cellModel: NftCellContractModels.token(locale: Locale(identifier: "ja")))
        XCTAssertEqual(cell.button.imageWithTitleView?.title, R.string.localizable.commonActionSend(preferredLanguages: ["ja"]))
    }

    func testUnboundButtonCannotRouteAToken() {
        let cell = NftCell(frame: .zero)
        let output = NftCellActionProbe()
        cell.delegate = output
        cell.didTapButton()
        XCTAssertTrue(output.received.isEmpty)
    }

    func testReuseCannotRouteThePreviousTokenBeforeTheNextBinding() {
        let cell = NftCell(frame: .zero)
        let output = NftCellActionProbe()
        cell.delegate = output
        cell.bind(cellModel: NftCellContractModels.token())
        cell.prepareForReuse()
        cell.button.sendActions(for: .touchUpInside)
        XCTAssertTrue(output.received.isEmpty)
    }

    func testTokenCellDoesNotRetainItsDelegate() {
        let cell = NftCell(frame: .zero)
        var output: NftCellActionProbe? = NftCellActionProbe()
        weak var weakOutput = output
        cell.delegate = output
        output = nil
        XCTAssertNil(weakOutput)
        cell.bind(cellModel: NftCellContractModels.token())
        cell.button.sendActions(for: .touchUpInside)
        XCTAssertNil(cell.delegate)
    }
}
