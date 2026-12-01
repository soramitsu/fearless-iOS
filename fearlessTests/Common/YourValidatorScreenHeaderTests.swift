import XCTest
@testable import fearless

final class YourValidatorScreenHeaderTests: XCTestCase {
    func testAllocatedHeaderIncludesAllocatedAndUnallocatedCount() throws {
        let fixture = try YourValidatorScreenFixture()
        fixture.show([
            YourValidatorListSection(status: .stakeAllocated, validators: [YourValidatorScreenFixture.validator()]),
            YourValidatorListSection(
                status: .stakeNotAllocated, validators: [YourValidatorScreenFixture.validator("b")]
            )
        ])
        let header = try XCTUnwrap(fixture.view.tableView(fixture.view.rootView.tableView, viewForHeaderInSection: 0)
            as? YourValidatorListStatusSectionView)
        XCTAssertTrue(header.statusView.titleLabel.text?.contains("2") ?? false)
        XCTAssertFalse(header.statusView.valueLabel.text?.isEmpty ?? true)
        XCTAssertEqual(header.mainStackView.layoutMargins.top, 16)
        XCTAssertFalse(header is YourValidatorListWarningSectionView)
    }

    func testAllWithoutRewardsUsesWarningHeaderAndMessage() throws {
        let fixture = try YourValidatorScreenFixture()
        fixture.show([
            YourValidatorListSection(status: .stakeAllocated, validators: [YourValidatorScreenFixture.validator()])
        ], warning: true)
        let header = try XCTUnwrap(fixture.view.tableView(fixture.view.rootView.tableView, viewForHeaderInSection: 0)
            as? YourValidatorListWarningSectionView)
        XCTAssertFalse(header.hintView.titleLabel.text?.isEmpty ?? true)
        XCTAssertEqual(header.mainStackView.layoutMargins.top, 0)
        XCTAssertEqual(header.borderView.borderType, .none)
    }

    func testUnallocatedSectionSeparatesItselfOnlyWhenNotFirst() throws {
        for position in [0, 1] {
            let fixture = try YourValidatorScreenFixture()
            let section = YourValidatorListSection(status: .stakeNotAllocated, validators: [])
            fixture.show(position == 0 ? [section] : [section, section])
            let header = try XCTUnwrap(fixture.view.tableView(
                fixture.view.rootView.tableView, viewForHeaderInSection: position
            ) as? YourValidatorListDescSectionView)
            XCTAssertEqual(header.borderView.borderType, position == 0 ? .none : .top)
            XCTAssertEqual(header.mainStackView.layoutMargins.top, 16)
            XCTAssertFalse(header.descriptionLabel.text?.isEmpty ?? true)
        }
    }

    func testPendingAndUnelectedHeadersUseCountAndPositionSpecificSpacing() throws {
        for status in [YourValidatorListSectionStatus.pending, .unelected] {
            for position in [0, 1] {
                let fixture = try YourValidatorScreenFixture()
                let section = YourValidatorListSection(
                    status: status, validators: [YourValidatorScreenFixture.validator()]
                )
                fixture.show(position == 0 ? [section] : [section, section])
                let header = try XCTUnwrap(fixture.view.tableView(
                    fixture.view.rootView.tableView, viewForHeaderInSection: position
                ) as? YourValidatorListStatusSectionView)
                XCTAssertTrue(header.statusView.titleLabel.text?.contains("1") ?? false)
                XCTAssertEqual(header.statusView.valueLabel.text, "")
                XCTAssertEqual(header.borderView.borderType, position == 0 ? .none : .top)
                XCTAssertEqual(header.mainStackView.layoutMargins.top, position == 0 ? 16 : 32)
            }
        }
    }

    func testLoadingHasNoSectionHeader() throws {
        let fixture = try YourValidatorScreenFixture()
        fixture.view.reload(state: .loading)
        XCTAssertNil(fixture.view.tableView(fixture.view.rootView.tableView, viewForHeaderInSection: 0))
    }
}
