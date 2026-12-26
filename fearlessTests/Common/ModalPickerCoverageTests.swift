import IrohaCrypto
import SSFModels
import SoraFoundation
import UIKit
import XCTest
@testable import fearless

final class ModalPickerCoverageTests: XCTestCase {
    func testCryptoPickerUsesRequestedSelectionAndLocalizedRows() throws {
        let types: [CryptoType] = [.sr25519, .ed25519, .ecdsa]
        let view = try XCTUnwrap(ModalPickerFactory.createPickerForList(
            types,
            selectedType: .ed25519,
            delegate: nil,
            context: nil
        ) as? TextPicker)
        XCTAssertEqual(view.selectedIndex, 1)
        for locale in [Locale(identifier: "en"), Locale(identifier: "ja")] {
            XCTAssertEqual(
                view.viewModels.map { $0.value(for: locale).title },
                types.map { $0.titleForLocale(locale) }
            )
            XCTAssertEqual(
                view.viewModels.map { $0.value(for: locale).subtitle },
                types.map { $0.subtitleForLocale(locale) }
            )
            XCTAssertFalse(view.localizedTitle?.value(for: locale).isEmpty ?? true)
        }
        XCTAssertEqual(
            view.preferredContentSize.height,
            view.headerHeight + 3 * view.cellHeight + view.footerHeight
        )
        try verifyRenderedRows(view)
    }

    func testMissingCryptoSelectionDefaultsToFirstAvailableOption() throws {
        for selected: CryptoType? in [nil, .ecdsa] {
            let view = try XCTUnwrap(ModalPickerFactory.createPickerForList(
                [CryptoType.sr25519],
                selectedType: selected,
                delegate: nil,
                context: nil
            ) as? TextPicker)
            XCTAssertEqual(view.selectedIndex, 0)
        }
        XCTAssertNil(ModalPickerFactory.createPickerForList(
            [CryptoType](),
            selectedType: nil,
            delegate: nil,
            context: nil
        ))
    }

    func testImportPickerKeepsEverySourceAndSelection() throws {
        let sources = AccountImportSource.allCases
        let view = try XCTUnwrap(ModalPickerFactory.createPickerForList(
            sources,
            selectedType: .keystore,
            delegate: nil,
            context: nil
        ) as? TextPicker)
        XCTAssertEqual(view.selectedIndex, sources.firstIndex(of: .keystore))
        XCTAssertEqual(
            view.viewModels.map { $0.value(for: locale).title },
            sources.map { $0.titleForLocale(locale) }
        )
        XCTAssertTrue(view.viewModels.allSatisfy { $0.value(for: locale).subtitle.isEmpty })
        try verifyRenderedRows(view)
    }

    func testEmptyImportAndStakingMenusAreUnavailable() {
        XCTAssertNil(ModalPickerFactory.createPickerForList(
            [AccountImportSource](),
            selectedType: nil,
            delegate: nil,
            context: nil
        ))
        XCTAssertNil(ModalPickerFactory.createPickerForList(
            [StakingManageOption](),
            delegate: nil,
            context: nil
        ))
    }

    func testStakingMenuPreservesDetailsAndLocalizedTitles() throws {
        let options: [StakingManageOption] = [.stakingBalance, .pendingRewards, .rewardDestination,
                                              .setupValidators, .changeValidators(count: nil),
                                              .changeValidators(count: 12),
                                              .controllerAccount, .yourValidator]
        let view = try XCTUnwrap(ModalPickerFactory.createPickerForList(options, delegate: nil, context: nil)
            as? ModalPickerViewController<StakingManageCell, StakingManageViewModel>)
        XCTAssertEqual(view.selectedIndex, NSNotFound)
        XCTAssertEqual(
            view.viewModels.map { $0.value(for: locale).title },
            options.map { $0.titleForLocale(locale) }
        )
        XCTAssertNil(view.viewModels[4].value(for: locale).details)
        XCTAssertEqual(view.viewModels[5].value(for: locale).details, "12")
        XCTAssertEqual(
            view.preferredContentSize.height,
            view.headerHeight + CGFloat(options.count) * view.cellHeight
        )
    }

    func testChainActionPickerPreservesActionOrderAndCallback() throws {
        let url = try XCTUnwrap(URL(string: "https://example.invalid"))
        let actions: [ChainAction] = [
            .copyAddress,
            .polkascan(url: url),
            .subscan(url: url),
            .etherscan(url: url),
            .oklink(url: url),
            .switchNode,
            .export,
            .replace,
            .reefscan(url: url),
            .claimCrowdloanRewards
        ]
        var selected: [Int] = []
        let view = try XCTUnwrap(ModalPickerFactory.createPickerForList(
            title: "Chain actions",
            actions,
            callback: { selected.append($0) },
            context: nil
        ) as? IconPicker)
        XCTAssertEqual(view.localizedTitle?.value(for: locale), "Chain actions")
        XCTAssertFalse(view.showSelection)
        XCTAssertEqual(
            view.viewModels.map { $0.value(for: locale).title },
            actions.map { $0.localizableTitle(for: locale) }
        )
        view.tableView(UITableView(), didSelectRowAt: IndexPath(row: 2, section: 0))
        XCTAssertEqual(selected, [2])
        XCTAssertEqual(view.selectedIndex, 2)
    }

    func testReplaceAccountMenuKeepsLocalizedOptions() throws {
        let actions = ReplaceChainOption.allCases
        let view = try XCTUnwrap(ModalPickerFactory.createPickerForList(
            actions,
            callback: nil,
            context: nil
        ) as? IconPicker)
        XCTAssertEqual(
            view.viewModels.map { $0.value(for: locale).title },
            actions.map { $0.localizableTitle(for: locale) }
        )
        XCTAssertFalse(view.showSelection)
        XCTAssertTrue(view.viewModels.allSatisfy { $0.value(for: locale).icon != nil })
        XCTAssertNil(ModalPickerFactory.createPickerForList(
            [ReplaceChainOption](),
            callback: nil,
            context: nil
        ))
    }

    func testGenericTextMenuPreservesSubtitlesAndUsesDismissalStyle() throws {
        let rows = [
            TitleWithSubtitleViewModel(title: "First", subtitle: "one"),
            TitleWithSubtitleViewModel(title: "Second", subtitle: "two")
        ]
        let view = try XCTUnwrap(ModalPickerFactory.createPicker(
            viewModels: rows,
            callback: nil
        ) as? TextPicker)
        XCTAssertEqual(view.viewModels.map { $0.value(for: locale).subtitle }, ["one", "two"])
        XCTAssertFalse(view.showSelection)
        XCTAssertTrue(view.hideWhenDidSelected)
        try verifyRenderedRows(view)
    }

    func testPickerSelectionDeliversContextToDelegateAndCallbackOnce() throws {
        let context = NSObject()
        let delegate = PickerDelegateSpy()
        let view = try XCTUnwrap(ModalPickerFactory.createPickerForList(
            AccountImportSource.allCases,
            selectedType: nil,
            delegate: delegate,
            context: context
        ) as? TextPicker)
        var callbacks: [Int] = []
        view.selectionCallback = { callbacks.append($0) }
        view.hideWhenDidSelected = false
        view.tableView(UITableView(), didSelectRowAt: IndexPath(row: 1, section: 0))
        XCTAssertEqual(delegate.indices, [1])
        XCTAssertTrue(delegate.context === context)
        XCTAssertEqual(callbacks, [1])
        XCTAssertEqual(view.selectedIndex, 1)
    }
}

private extension ModalPickerCoverageTests {
    typealias TextPicker = ModalPickerViewController<
        TitleWithSubtitleTableViewCell,
        TitleWithSubtitleViewModel
    >
    typealias IconPicker = ModalPickerViewController<IconWithTitleTableViewCell, IconWithTitleViewModel>
    var locale: Locale {
        Locale(identifier: "en")
    }

    func verifyRenderedRows(_ view: TextPicker) throws {
        view.loadViewIfNeeded()
        let table = try XCTUnwrap(descendants(view.view).compactMap { $0 as? UITableView }.first)
        XCTAssertEqual(view.tableView(table, numberOfRowsInSection: 0), view.viewModels.count)
        for index in view.viewModels.indices {
            let cell = try XCTUnwrap(view.tableView(
                table,
                cellForRowAt: IndexPath(row: index, section: 0)
            ) as? TitleWithSubtitleTableViewCell)
            XCTAssertEqual(cell.checkmarked, view.showSelection && view.selectedIndex == index)
            XCTAssertEqual(
                view.tableView(table, heightForRowAt: IndexPath(row: index, section: 0)),
                view.cellHeight
            )
        }
        view.applyLocalization()
    }

    func descendants(_ view: UIView) -> [UIView] {
        view.subviews.flatMap { [$0] + descendants($0) }
    }
}

private final class PickerDelegateSpy: ModalPickerViewControllerDelegate {
    var indices: [Int] = []
    var context: AnyObject?
    func modalPickerDidSelectModelAtIndex(_ index: Int, context: AnyObject?) {
        indices.append(index)
        self.context = context
    }
}
