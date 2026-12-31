import XCTest
@testable import fearless

final class YourValidatorCellRebindTests: XCTestCase {
    func testNamedValidatorUsesReadableNameAndTailTruncation() {
        let cell = YourValidatorTableCell(style: .default, reuseIdentifier: nil)
        cell.bind(viewModel: YourValidatorScreenFixture.validator(), for: Locale(identifier: "en"))
        XCTAssertEqual(cell.titleLabel.text, "ALICE")
        XCTAssertEqual(cell.titleLabel.lineBreakMode, .byTruncatingTail)
        XCTAssertEqual(cell.apyLabel.attributedText?.string, "8.5%")
        XCTAssertFalse(cell.apyLabel.isHidden)
    }

    func testAnonymousRebindClearsNameAndUsesMiddleTruncation() {
        let cell = YourValidatorTableCell(style: .default, reuseIdentifier: nil)
        cell.bind(viewModel: YourValidatorScreenFixture.validator(), for: Locale(identifier: "en"))
        cell.bind(
            viewModel: YourValidatorScreenFixture.validator("new-address", named: false), for: Locale(identifier: "en")
        )
        XCTAssertEqual(cell.titleLabel.text, "new-address")
        XCTAssertEqual(cell.titleLabel.lineBreakMode, .byTruncatingMiddle)
    }

    func testRebindClearsOldApyAndStakeWhenUnavailable() {
        let cell = YourValidatorTableCell(style: .default, reuseIdentifier: nil)
        cell.bind(viewModel: YourValidatorScreenFixture.validator(), for: Locale(identifier: "en"))
        cell.bind(viewModel: YourValidatorViewModel(
            address: "b", name: nil, amount: nil, apy: nil, staked: nil,
            shouldHaveWarning: true, shouldHaveError: true
        ), for: Locale(identifier: "en"))
        XCTAssertTrue(cell.apyLabel.isHidden)
        XCTAssertNil(cell.apyLabel.attributedText)
        XCTAssertNil(cell.detailsLabel.text)
        XCTAssertFalse(cell.warningImageView.isHidden)
        XCTAssertFalse(cell.errorImageView.isHidden)
    }

    func testRebindClearsPreviousWarningAndErrorIndicators() {
        let cell = YourValidatorTableCell(style: .default, reuseIdentifier: nil)
        cell.bind(viewModel: YourValidatorViewModel(
            address: "b", name: nil, amount: nil, apy: nil, staked: nil,
            shouldHaveWarning: true, shouldHaveError: true
        ), for: Locale(identifier: "en"))
        cell.bind(viewModel: YourValidatorScreenFixture.validator(), for: Locale(identifier: "en"))
        XCTAssertTrue(cell.warningImageView.isHidden)
        XCTAssertTrue(cell.errorImageView.isHidden)
        XCTAssertFalse(cell.apyLabel.isHidden)
    }
}
