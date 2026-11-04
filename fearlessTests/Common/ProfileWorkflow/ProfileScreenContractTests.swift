import SoraFoundation
import SSFUtils
import UIKit
import XCTest
@testable import fearless

@MainActor
final class ProfileScreenContractTests: XCTestCase {
    func testLoadingConnectsPresenterOnlyOnceAndExposesNoRows() throws {
        let f = try ProfileScreenFixture(); f.controller.loadViewIfNeeded()
        XCTAssertEqual(f.presenter.events, ["load"])
        XCTAssertTrue(f.presenter.view === f.controller)
        XCTAssertEqual(f.controller.numberOfSections(in: f.table), 8)
        for section in 0 ..< 8 {
            XCTAssertEqual(f.controller.tableView(f.table, numberOfRowsInSection: section), 0)
        }
    }

    func testLoadedProfileGroupsAllOptionsIntoTheCorrectSections() throws {
        let f = try ProfileScreenFixture(); f.bind()
        XCTAssertEqual((0 ..< 8).map { f.controller.tableView(f.table, numberOfRowsInSection: $0) }, [2, 1, 1, 3, 2, 4, 1, 1])
        for (section, expected) in f.expectedOptions {
            let actual = try expected.indices.map { try f.option(section, $0).viewModel?.option }
            XCTAssertEqual(actual.compactMap { $0 }, expected)
        }
    }

    func testSectionsKeepWalletDetailsAndLogoutSeparateFromDestinations() throws {
        let f = try ProfileScreenFixture(); f.bind()
        XCTAssertTrue(f.controller.tableView(f.table, cellForRowAt: IndexPath(row: 0, section: 0)) is ProfileSectionTableViewCell)
        let details = try XCTUnwrap(f.controller.tableView(f.table, cellForRowAt: IndexPath(row: 1, section: 0)) as? WalletsManagmentTableCell)
        XCTAssertTrue(details.delegate === f.controller)
        XCTAssertTrue(f.labels(details).contains(f.display.wallet.name))
        XCTAssertNil(try f.option(7, 0).viewModel?.option)
    }

    func testEverySectionHasItsOwnHeadingExceptProfileAndLogout() throws {
        let f = try ProfileScreenFixture()
        let headings = (0 ..< 8).map { f.controller.tableView(f.table, titleForHeaderInSection: $0) }
        XCTAssertNil(headings[0]); XCTAssertNil(headings[7])
        XCTAssertEqual(Set(headings.compactMap { $0 }).count, 6)
        XCTAssertTrue(headings[1 ..< 7].allSatisfy { $0?.isEmpty == false })
    }

    func testEveryDestinationTapForwardsItsSemanticOption() throws {
        let f = try ProfileScreenFixture(); f.bind()
        for (section, options) in f.expectedOptions.sorted(by: { $0.key < $1.key }) {
            for row in options.indices {
                f.controller.tableView(f.table, didSelectRowAt: IndexPath(row: row, section: section))
            }
        }
        XCTAssertEqual(f.presenter.options, f.expectedOptions.sorted(by: { $0.key < $1.key }).flatMap(\.value))
    }

    func testReorderedInputOptionsKeepTapIdentityAlignedWithVisibleCell() throws {
        let f = try ProfileScreenFixture(); let original = f.display.model()
        f.bind(options: Array(original.profileOptionViewModel.reversed()))
        for section in 1 ..< 7 {
            for row in 0 ..< f.controller.tableView(f.table, numberOfRowsInSection: section) {
                let option = try XCTUnwrap(f.option(section, row).viewModel?.option)
                f.controller.tableView(f.table, didSelectRowAt: IndexPath(row: row, section: section))
                XCTAssertEqual(f.presenter.options.last, option)
            }
        }
    }

    func testWalletSummaryAndLogoutTapsHaveSeparateActions() throws {
        let f = try ProfileScreenFixture(); f.bind()
        f.controller.tableView(f.table, didSelectRowAt: IndexPath(row: 0, section: 0))
        XCTAssertEqual(f.presenter.events, ["load"])
        f.controller.tableView(f.table, didSelectRowAt: IndexPath(row: 1, section: 0))
        f.controller.tableView(f.table, didSelectRowAt: IndexPath(row: 0, section: 7))
        XCTAssertEqual(f.presenter.events, ["load", "details", "logout"])
        XCTAssertTrue(f.presenter.options.isEmpty)
    }

    func testUnavailableBiometryRemovesOnlyItsOwnRow() throws {
        let f = try ProfileScreenFixture(); f.bind(); f.display.biometry.availableBiometryType = .none; f.bind()
        XCTAssertEqual(f.controller.tableView(f.table, numberOfRowsInSection: 4), 1)
        XCTAssertEqual(try f.option(4, 0).viewModel?.option, .changePincode)
        XCTAssertEqual(f.controller.tableView(f.table, numberOfRowsInSection: 3), 3)
    }

    func testBiometryControlUsesOptionIdentityInsteadOfItsSectionRow() throws {
        let f = try ProfileScreenFixture(); f.bind(); let cell = try f.option(4, 1)
        XCTAssertFalse(cell.switcher.isHidden)
        XCTAssertEqual(cell.switcher.tag, Int(ProfileOption.biometry.rawValue))
        cell.switcher.isOn = true; cell.switcher.sendActions(for: .valueChanged)
        XCTAssertEqual(f.presenter.switches.count, 1)
        XCTAssertEqual(f.presenter.switches.first?.tag, Int(ProfileOption.biometry.rawValue))
        XCTAssertEqual(f.presenter.switches.first?.enabled, true)
    }

    func testScoreControlForwardsItsOwnOffValue() throws {
        let f = try ProfileScreenFixture(); f.bind(); let cell = try f.option(5, 3)
        XCTAssertEqual(cell.viewModel?.option, .accountScore)
        XCTAssertFalse(cell.switcher.isHidden)
        cell.switcher.isOn = false; cell.switcher.sendActions(for: .valueChanged)
        XCTAssertEqual(f.presenter.switches.count, 1)
        XCTAssertEqual(f.presenter.switches.first?.tag, Int(ProfileOption.accountScore.rawValue))
        XCTAssertEqual(f.presenter.switches.first?.enabled, false)
    }

    func testRebindingSettingsShowsTheCurrentSwitchState() throws {
        let f = try ProfileScreenFixture()
        f.controller.view.frame = CGRect(x: 0, y: 0, width: 390, height: 2200)
        f.controller.view.layoutIfNeeded()
        let indexPath = IndexPath(row: 1, section: 4)
        f.display.settings.biometryEnabled = true; f.bind(); f.table.layoutIfNeeded()
        XCTAssertTrue(try XCTUnwrap(f.table.cellForRow(at: indexPath) as? ProfileTableViewCell).switcher.isOn)
        f.display.settings.biometryEnabled = false; f.bind(); f.table.layoutIfNeeded()
        XCTAssertFalse(try XCTUnwrap(f.table.cellForRow(at: indexPath) as? ProfileTableViewCell).switcher.isOn)
    }

    func testMissingOptionsDoNotLeaveOldRowsOrActions() throws {
        let f = try ProfileScreenFixture(); f.bind(); f.bind(options: [])
        XCTAssertEqual((1 ..< 7).map { f.controller.tableView(f.table, numberOfRowsInSection: $0) }, Array(repeating: 0, count: 6))
        f.controller.tableView(f.table, didSelectRowAt: IndexPath(row: 0, section: 3))
        XCTAssertTrue(f.presenter.options.isEmpty)
    }

    func testOptionWithoutDestinationIsNotInsertedIntoASettingsSection() throws {
        let f = try ProfileScreenFixture(); f.bind(options: [f.display.model().logoutViewModel])
        XCTAssertEqual((1 ..< 7).map { f.controller.tableView(f.table, numberOfRowsInSection: $0) }, Array(repeating: 0, count: 6))
        XCTAssertEqual(f.controller.tableView(f.table, numberOfRowsInSection: 7), 1)
    }

    func testInvalidSectionAndRowsDoNotNavigateOrProduceOptionCells() throws {
        let f = try ProfileScreenFixture(); f.bind()
        for index in [IndexPath(row: 0, section: 99), IndexPath(row: 99, section: 3), IndexPath(row: 99, section: 0)] {
            XCTAssertFalse(f.controller.tableView(f.table, cellForRowAt: index) is ProfileTableViewCell)
            f.controller.tableView(f.table, didSelectRowAt: index)
        }
        XCTAssertEqual(f.controller.tableView(f.table, numberOfRowsInSection: 99), 0)
        XCTAssertNil(f.controller.tableView(f.table, titleForHeaderInSection: 99))
        XCTAssertEqual(f.presenter.events, ["load"]); XCTAssertTrue(f.presenter.options.isEmpty)
    }

    func testLoadingStateReturnsAnEmptyFallbackCell() throws {
        let f = try ProfileScreenFixture()
        XCTAssertFalse(f.controller.tableView(f.table, cellForRowAt: IndexPath(row: 0, section: 1)) is ProfileTableViewCell)
        f.controller.didReceive(state: .loading)
        XCTAssertEqual(f.controller.tableView(f.table, numberOfRowsInSection: 1), 0)
    }

    func testWalletDetailsOptionsButtonForwardsTheActualTap() throws {
        let f = try ProfileScreenFixture(); f.bind()
        let cell = try XCTUnwrap(f.controller.tableView(f.table, cellForRowAt: IndexPath(row: 1, section: 0)) as? WalletsManagmentTableCell)
        let buttons = f.descendants(cell).compactMap { $0 as? UIButton }
        let button = try XCTUnwrap(buttons.first { !$0.isHidden })
        button.sendActions(for: .touchUpInside)
        XCTAssertEqual(f.presenter.events, ["load", "details"])
    }

    func testWalletScoreDelegatePreservesAddressAndMissingAddress() throws {
        let f = try ProfileScreenFixture(); f.controller.didTapAccountScore(address: "wallet-address"); f.controller.didTapAccountScore(address: nil)
        XCTAssertEqual(f.presenter.addresses, ["wallet-address", nil])
    }

    func testRowHeightsPreserveLargerProfileSummaryAndCompactOptions() throws {
        let f = try ProfileScreenFixture()
        XCTAssertEqual(f.controller.tableView(f.table, heightForRowAt: IndexPath(row: 0, section: 0)), 56)
        XCTAssertEqual(f.controller.tableView(f.table, heightForRowAt: IndexPath(row: 1, section: 0)), 86)
        XCTAssertEqual(f.controller.tableView(f.table, heightForRowAt: IndexPath(row: 2, section: 0)), 48)
        XCTAssertEqual(f.controller.tableView(f.table, heightForRowAt: IndexPath(row: 0, section: 3)), 48)
    }

    func testFooterUsesCurrentTableWidthAndConsistentSpacing() throws {
        let f = try ProfileScreenFixture(); f.table.frame.size.width = 320
        let footer = try XCTUnwrap(f.controller.tableView(f.table, viewForFooterInSection: 3))
        XCTAssertEqual(footer.frame.width, 320); XCTAssertEqual(footer.frame.height, 40)
        XCTAssertEqual(f.controller.tableView(f.table, heightForFooterInSection: 3), 40)
    }

    func testLocaleRefreshKeepsTheCurrentDestinationInventory() throws {
        let f = try ProfileScreenFixture(); f.bind()
        let counts = (0 ..< 8).map { f.controller.tableView(f.table, numberOfRowsInSection: $0) }
        f.controller.applyLocalization()
        XCTAssertEqual((0 ..< 8).map { f.controller.tableView(f.table, numberOfRowsInSection: $0) }, counts)
        XCTAssertEqual(f.presenter.events, ["load"])
    }
}

@MainActor
final class ProfileScreenFixture {
    let presenter = ProfileScreenPresenter()
    let display = ProfileDisplayFixture()
    let controller: ProfileViewController
    var table: UITableView {
        controller.rootView.tableView
    }

    let expectedOptions: [Int: [ProfileOption]] = [1: [.accountList], 2: [.networkAssets], 3: [.walletConnect, .tonConnect, .irohaConnect], 4: [.changePincode, .biometry], 5: [.currency, .language, .polkaswapDisclaimer, .accountScore], 6: [.about]]

    init() throws {
        display.biometry.availableBiometryType = .faceId
        controller = try ProfileViewController(presenter: presenter, iconGenerating: UniversalIconGenerator(), localizationManager: XCTUnwrap(LocalizationManager(localization: "en")))
        controller.loadViewIfNeeded()
    }

    func bind(options: [ProfileOptionViewModelProtocol]? = nil) {
        let model = display.model()
        controller.didReceive(state: .loaded(ProfileViewModel(profileUserViewModel: model.profileUserViewModel, profileOptionViewModel: options ?? model.profileOptionViewModel, logoutViewModel: model.logoutViewModel)))
    }

    func option(_ section: Int, _ row: Int) throws -> ProfileTableViewCell {
        try XCTUnwrap(controller.tableView(table, cellForRowAt: IndexPath(row: row, section: section)) as? ProfileTableViewCell)
    }

    func descendants(_ root: UIView) -> [UIView] {
        root.subviews.flatMap { [$0] + descendants($0) }
    }

    func labels(_ root: UIView) -> [String] {
        descendants(root).compactMap { ($0 as? UILabel)?.text }
    }
}

final class ProfileScreenPresenter: ProfilePresenterProtocol {
    weak var view: ProfileViewProtocol?
    var events: [String] = []
    var options: [ProfileOption] = []
    var switches: [(tag: Int, enabled: Bool)] = []
    var addresses: [String?] = []
    func didLoad(view: ProfileViewProtocol) {
        self.view = view; events.append("load")
    }

    func activateAccountDetails() {
        events.append("details")
    }

    func activateOption(_ option: ProfileOption) {
        options.append(option)
    }

    func logout() {
        events.append("logout")
    }

    func switcherValueChanged(isOn: Bool, index: Int) {
        switches.append((index, isOn))
    }

    func didTapAccountScore(address: String?) {
        addresses.append(address)
    }
}
