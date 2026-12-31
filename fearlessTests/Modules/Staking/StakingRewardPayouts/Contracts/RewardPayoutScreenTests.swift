@testable import fearless
import Foundation
import SoraFoundation
import SoraUI
import UIKit
import XCTest

@MainActor
final class RewardPayoutScreenFixture {
    let output = RewardPayoutScreenOutput()
    let timer = CountdownTimer()
    let locale: LocalizationManager
    let controller: StakingRewardPayoutsViewController
    let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
    init() throws {
        locale = try XCTUnwrap(LocalizationManager(localization: "en"))
        controller = StakingRewardPayoutsViewController(presenter: output, localizationManager: locale, countdownTimer: timer)
        window.rootViewController = controller
        window.isHidden = false
        controller.loadViewIfNeeded()
        layout()
    }

    func layout() {
        window.layoutIfNeeded()
        controller.view.layoutIfNeeded()
        controller.rootView.tableView.layoutIfNeeded()
    }

    func show(names: [String] = ["Validator A", "Validator B"], expiry: TimeInterval? = nil) {
        controller.reload(with: .payoutsList(LocalizableResource { locale in
            StakingPayoutViewModel(cellViewModels: names.enumerated().map { index, name in
                StakingRewardHistoryCellViewModel(
                    addressOrName: name,
                    daysLeftText: NSAttributedString(string: "expiry-\(locale.languageCode ?? "")-\(index)"),
                    tokenAmountText: "+\(index + 1).000 DOT",
                    usdAmountText: index == 0 ? "$2" : nil,
                    timeInterval: nil,
                    locale: locale
                )
            }, eraComletionTime: expiry, bottomButtonTitle: "payout-\(locale.languageCode ?? "")")
        }))
        layout()
    }

    func cell(_ row: Int = 0) throws -> StakingRewardHistoryTableCell {
        try XCTUnwrap(controller.rootView.tableView.cellForRow(at: IndexPath(row: row, section: 1)) as? StakingRewardHistoryTableCell)
    }

    func close() {
        timer.stop(); window.isHidden = true; window.rootViewController = nil
    }

    static func texts(in view: UIView) -> [String] {
        if let label = view as? UILabel {
            return label.text.map { [$0] } ?? []
        }
        return view.subviews.flatMap { texts(in: $0) }
    }
}

final class RewardPayoutScreenOutput: StakingRewardPayoutsPresenterProtocol {
    var setups = 0
    var reloads = 0
    var payoutActions = 0
    var selected: [Int] = []
    var timerRows: [Int] = []
    var timerTexts: [Int: String] = [:]
    func setup() {
        setups += 1
    }

    func reload() {
        reloads += 1
    }

    func handlePayoutAction() {
        payoutActions += 1
    }

    func handleSelectedHistory(at index: Int) {
        selected.append(index)
    }

    func getTimeLeftString(at index: Int) -> LocalizableResource<NSAttributedString>? {
        timerRows.append(index)
        return timerTexts[index].map { text in LocalizableResource { _ in NSAttributedString(string: text) } }
    }
}

@MainActor
final class RewardPayoutScreenTests: XCTestCase {
    func testMountedScreenConnectsNativeTableTimerAndPresenterOnce() throws {
        let f = try RewardPayoutScreenFixture(); defer { f.close() }
        XCTAssertEqual(f.output.setups, 1)
        XCTAssertTrue(f.timer.delegate === f.controller)
        XCTAssertTrue(f.controller.rootView.tableView.delegate === f.controller)
        XCTAssertTrue(f.controller.rootView.tableView.dataSource === f.controller)
        f.controller.loadViewIfNeeded()
        XCTAssertEqual(f.output.setups, 1)
        XCTAssertTrue(f.controller.rootView.payoutButton.isHidden)
        XCTAssertFalse(f.controller.shouldDisplayEmptyState)
        XCTAssertNil(f.controller.viewForEmptyState)
    }

    func testInitialScreenDisplaysLocalizedExplanationWithoutInventedRewardRows() throws {
        let f = try RewardPayoutScreenFixture(); defer { f.close() }
        let table = f.controller.rootView.tableView
        XCTAssertEqual(table.numberOfSections, 1)
        XCTAssertEqual(table.numberOfRows(inSection: 0), 1)
        let cell = try XCTUnwrap(table.cellForRow(at: IndexPath(row: 0, section: 0)) as? MultilineTableViewCell)
        XCTAssertEqual(cell.titleLabel.text, R.string.localizable.stakingPendingRewardsExplanationMessage(preferredLanguages: ["en"]))
    }

    func testCurrentPayoutRowsDisplayExactIdentityRewardAndOptionalFiat() throws {
        let f = try RewardPayoutScreenFixture(); defer { f.close() }; f.show()
        let table = f.controller.rootView.tableView
        XCTAssertEqual(table.numberOfSections, 2)
        XCTAssertEqual(table.numberOfRows(inSection: 0), 1)
        XCTAssertEqual(table.numberOfRows(inSection: 1), 2)
        let first = try RewardPayoutScreenFixture.texts(in: f.cell())
        XCTAssertTrue(first.contains("Validator A") && first.contains("+1.000 DOT") && first.contains("$2"))
        let second = try RewardPayoutScreenFixture.texts(in: f.cell(1))
        XCTAssertTrue(second.contains("Validator B") && second.contains("+2.000 DOT"))
        XCTAssertFalse(second.contains("$2"))
        XCTAssertFalse(f.controller.rootView.payoutButton.isHidden)
        XCTAssertEqual(f.controller.rootView.payoutButton.imageWithTitleView?.title, "payout-en")
    }

    func testSelectingSecondRewardPassesItsActualRowIndex() throws {
        let f = try RewardPayoutScreenFixture(); defer { f.close() }; f.show()
        let table = f.controller.rootView.tableView
        table.delegate?.tableView?(table, didSelectRowAt: IndexPath(row: 1, section: 1))
        XCTAssertEqual(f.output.selected, [1])
        XCTAssertEqual(f.output.payoutActions, 0)
    }

    func testExplanationSelectionCannotOpenAReward() throws {
        let f = try RewardPayoutScreenFixture(); defer { f.close() }; f.show()
        let table = f.controller.rootView.tableView
        table.delegate?.tableView?(table, didSelectRowAt: IndexPath(row: 0, section: 0))
        XCTAssertTrue(f.output.selected.isEmpty)
    }

    func testNativePayoutButtonDeliversExactlyOneActionPerTap() throws {
        let f = try RewardPayoutScreenFixture(); defer { f.close() }; f.show()
        f.controller.rootView.payoutButton.sendActions(for: .touchUpInside)
        f.controller.rootView.payoutButton.sendActions(for: .touchUpInside)
        XCTAssertEqual(f.output.payoutActions, 2)
        XCTAssertTrue(f.output.selected.isEmpty)
    }

    func testMissingExpiryKeepsActualCountdownStopped() throws {
        let f = try RewardPayoutScreenFixture(); defer { f.close() }; f.show()
        guard case .stopped = f.timer.state else { return XCTFail("Unknown expiry must not start a timer") }
        XCTAssertEqual(f.timer.remainedInterval, 0)
    }

    func testKnownExpiryStartsActualCountdownAndReplacementUsesCurrentExpiry() throws {
        let f = try RewardPayoutScreenFixture(); defer { f.close() }
        f.show(expiry: 300)
        guard case .inProgress = f.timer.state else { return XCTFail("Known expiry must start timer") }
        XCTAssertEqual(f.timer.remainedInterval, 300)
        f.show(names: ["Current validator"], expiry: 600)
        guard case .inProgress = f.timer.state else { return XCTFail("Replacement expiry must remain active") }
        XCTAssertEqual(f.timer.remainedInterval, 600)
        XCTAssertTrue(try RewardPayoutScreenFixture.texts(in: f.cell()).contains("Current validator"))
    }

    func testEmptySnapshotStopsTimerAndRemovesRewardActionAndRows() throws {
        let f = try RewardPayoutScreenFixture(); defer { f.close() }; f.show(expiry: 300)
        f.controller.reload(with: .emptyList); f.layout()
        guard case .stopped = f.timer.state else { return XCTFail("Empty snapshot must stop timer") }
        XCTAssertTrue(f.controller.rootView.payoutButton.isHidden)
        XCTAssertEqual(f.controller.rootView.tableView.numberOfSections, 1)
        XCTAssertTrue(f.controller.shouldDisplayEmptyState)
        let view = try XCTUnwrap(f.controller.viewForEmptyState as? EmptyStateView)
        XCTAssertEqual(view.title, R.string.localizable.stakingRewardPayoutsEmptyRewards(preferredLanguages: ["en"]))
    }

    func testErrorSnapshotShowsExactLocalizedMessageAndStopsTimer() throws {
        let f = try RewardPayoutScreenFixture(); defer { f.close() }; f.show(expiry: 300)
        f.controller.reload(with: .error(LocalizableResource { locale in "error-\(locale.languageCode ?? "")" })); f.layout()
        XCTAssertTrue(f.controller.shouldDisplayEmptyState)
        XCTAssertTrue(f.controller.rootView.payoutButton.isHidden)
        let view = try XCTUnwrap(f.controller.viewForEmptyState as? ErrorStateView)
        XCTAssertEqual(view.errorDescriptionLabel.text, "error-en")
        XCTAssertTrue(view.delegate === f.controller)
        guard case .stopped = f.timer.state else { return XCTFail("Error must stop stale countdown") }
    }

    func testNativeErrorRetryButtonRequestsOneReloadWithoutPayout() throws {
        let f = try RewardPayoutScreenFixture(); defer { f.close() }
        f.controller.reload(with: .error(LocalizableResource { _ in "Retryable" }))
        let view = try XCTUnwrap(f.controller.viewForEmptyState as? ErrorStateView)
        view.retryButton.sendActions(for: .touchUpInside)
        XCTAssertEqual(f.output.reloads, 1)
        XCTAssertEqual(f.output.payoutActions, 0)
        XCTAssertEqual(view.retryButton.title(for: .normal), R.string.localizable.commonRetry(preferredLanguages: ["en"]))
    }

    func testLoadingTransitionsRemoveEmptyErrorState() throws {
        let f = try RewardPayoutScreenFixture(); defer { f.close() }
        f.controller.reload(with: .emptyList)
        XCTAssertTrue(f.controller.shouldDisplayEmptyState)
        f.controller.reload(with: .loading(true))
        XCTAssertFalse(f.controller.shouldDisplayEmptyState)
        XCTAssertNil(f.controller.viewForEmptyState)
        f.controller.reload(with: .loading(false))
        XCTAssertFalse(f.controller.shouldDisplayEmptyState)
        XCTAssertNil(f.controller.viewForEmptyState)
    }

    func testCountdownDeliveryUpdatesEachVisibleRowsOwnExpiryOnly() throws {
        let f = try RewardPayoutScreenFixture(); defer { f.close() }; f.show()
        f.output.timerTexts = [0: "first-current-expiry", 1: "second-current-expiry"]
        f.output.timerRows.removeAll()
        f.controller.didCountdown(remainedInterval: 100)
        XCTAssertEqual(f.output.timerRows.sorted(), [0, 1])
        let first = try RewardPayoutScreenFixture.texts(in: f.cell())
        let second = try RewardPayoutScreenFixture.texts(in: f.cell(1))
        XCTAssertTrue(first.contains("first-current-expiry") && first.contains("Validator A"))
        XCTAssertFalse(first.contains("second-current-expiry"))
        XCTAssertTrue(second.contains("second-current-expiry") && second.contains("Validator B"))
        XCTAssertFalse(second.contains("first-current-expiry"))
    }

    func testUnavailableCountdownDoesNotEraseExistingVisibleRewardLabels() throws {
        let f = try RewardPayoutScreenFixture(); defer { f.close() }; f.show()
        let before = try RewardPayoutScreenFixture.texts(in: f.cell())
        f.controller.didCountdown(remainedInterval: 100)
        XCTAssertEqual(try RewardPayoutScreenFixture.texts(in: f.cell()), before)
    }

    func testStoppingActualTimerRefreshesVisibleExpiryFromCurrentPresenter() throws {
        let f = try RewardPayoutScreenFixture(); defer { f.close() }; f.show(expiry: 300)
        f.output.timerTexts = [0: "expired-current", 1: "expired-second"]
        f.timer.stop()
        XCTAssertTrue(try RewardPayoutScreenFixture.texts(in: f.cell()).contains("expired-current"))
        guard case .stopped = f.timer.state else { return XCTFail("Timer must be stopped") }
    }

    func testLocaleChangeUpdatesTitleAndCurrentPayoutButton() throws {
        let f = try RewardPayoutScreenFixture(); defer { f.close() }; f.show()
        XCTAssertEqual(f.controller.title, R.string.localizable.stakingRewardPayoutsTitle(preferredLanguages: ["en"]))
        f.locale.selectedLocalization = "ja"; f.controller.applyLocalization(); f.layout()
        XCTAssertEqual(f.controller.title, R.string.localizable.stakingRewardPayoutsTitle(preferredLanguages: ["ja"]))
        XCTAssertEqual(f.controller.rootView.payoutButton.imageWithTitleView?.title, "payout-ja")
    }

    func testLocaleChangeRefreshesAlreadyVisibleRewardAndExplanationRows() throws {
        let f = try RewardPayoutScreenFixture(); defer { f.close() }; f.show()
        XCTAssertTrue(try RewardPayoutScreenFixture.texts(in: f.cell()).contains("expiry-en-0"))
        f.locale.selectedLocalization = "ja"; f.controller.applyLocalization(); f.layout()
        XCTAssertTrue(try RewardPayoutScreenFixture.texts(in: f.cell()).contains("expiry-ja-0"))
        XCTAssertFalse(try RewardPayoutScreenFixture.texts(in: f.cell()).contains("expiry-en-0"))
        let table = f.controller.rootView.tableView
        let explanation = try XCTUnwrap(table.cellForRow(at: IndexPath(row: 0, section: 0)) as? MultilineTableViewCell)
        XCTAssertEqual(explanation.titleLabel.text, R.string.localizable.stakingPendingRewardsExplanationMessage(preferredLanguages: ["ja"]))
    }

    func testMountedLayoutReservesVisiblePayoutActionSpace() throws {
        let f = try RewardPayoutScreenFixture(); defer { f.close() }; f.show()
        let root = f.controller.rootView
        XCTAssertGreaterThan(root.payoutButton.bounds.height, 0)
        XCTAssertGreaterThanOrEqual(root.payoutButton.frame.minX, 0)
        XCTAssertLessThanOrEqual(root.payoutButton.frame.maxX, root.bounds.width)
        XCTAssertGreaterThanOrEqual(root.tableView.contentInset.bottom, root.payoutButton.bounds.height)
        XCTAssertGreaterThan(try f.cell().bounds.width, 0)
    }
}
